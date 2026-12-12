import Darwin
import Foundation

struct OutputDevice {
    let uid: String
    let name: String
    let rates: [Double]
    let rate: Double
    let supportsDoP: Bool
}

extension Track {
    var isDSD: Bool {
        if bits == 1 || format.uppercased().hasPrefix("DSD") { return true }
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "dsf" || ext == "dff"
    }
}

private enum Hardware {
    static let candidateRates: [Double] = [
        8000, 11025, 16000, 22050, 24000, 32000,
        44100, 48000, 64000, 88200, 96000, 176400, 192000,
        352800, 384000, 705600, 768000,
    ]
    static func identity(_ id: UInt32) -> (String, String)? {
        var uid = [CChar](repeating: 0, count: 2048)
        var name = uid
        guard tyIdentity(id, &uid, &name, 2048) else { return nil }
        return (String(cString: uid), String(cString: name))
    }
    static func ids() -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: 256)
        let n = tyDevices(&ids, 256)
        return Array(ids.prefix(Int(n)))
    }
    static func route(_ uid: String) -> (UInt32, String, String)? {
        if uid.isEmpty {
            let id = tyDefault()
            if let (uid, name) = identity(id) { return (id, uid, name) }
        } else {
            for id in ids() {
                if let (key, name) = identity(id), key == uid { return (id, key, name) }
            }
        }
        return nil
    }
    static func desiredRate(for track: Track, device: UInt32) -> Double {
        if track.isDSD {
            // Only the optional DSD-to-PCM path comes here.
            let family: [Double] =
                track.rate.truncatingRemainder(dividingBy: 48000) == 0
                ? [192000, 96000, 48000] : [176400, 88200, 44100]
            return family.first { tySupports(device, $0) } ?? 0
        }
        return track.rate
    }
    static func message(_ code: Int32, direct: Bool = false) -> String {
        if direct {
            switch code {
            case 1: return "DX5 II 已断开或设备发生变化。直通已停止。"
            case 2: return "DSD 直通需要独占 DX5 II。请关闭占用该设备的应用。"
            case 4: return "DX5 II 无法保持 DoP 所需的整数格式和采样率，已停止播放。"
            case 5: return "请用 USB 连接 DX5 II，并在音频输出中选中它。"
            case 6: return "设备音量或静音状态不适合直通。请检查输出设置或关闭直通。"
            default: return "无法启动 DoP 直通。请检查 DX5 II，或关闭直通后重试。"
            }
        }
        switch code {
        case 1: return "输出设备已断开或不可用。请检查连接并重新选择设备。"
        case 2: return "无法独占这台设备。请退出占用它的应用，或关闭独占输出。"
        case 4: return "设备的音频格式已改变或无法切换。请检查采样率后重试。"
        default: return "无法启动音频输出。请重新选择设备。"
        }
    }
}

private struct PlaybackFailure: LocalizedError {
    var errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

/// All public methods, properties and callbacks of AudioEngine belong to the main thread.
/// File operations and device control never wait on each other on the render callback.
final class AudioEngine {
    fileprivate let control = DispatchQueue(label: "com.tingyu.audio.device", qos: .userInitiated)
    fileprivate let readers: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3  // bound outstanding reads from a sleeping network file server
        q.name = "com.tingyu.audio.read"
        q.qualityOfService = .userInitiated
        return q
    }()
    fileprivate var active: PlaySession?
    fileprivate var lastPosition: Double = 0
    var nextTrack: (() -> Track?)?
    var onTransition: ((Track) -> Void)?
    var onBuffering: ((Bool) -> Void)?
    var volume: Float = 0.35 {
        didSet { if let current = active, !current.direct { tyGain(current.output, volume) } }
    }
    var position: Double { active?.position ?? lastPosition }
    static func defaultUID() -> String { Hardware.identity(tyDefault())?.0 ?? "" }
    static func devices() -> [OutputDevice] {
        Hardware.ids().compactMap { id -> OutputDevice? in
            guard let (uid, name) = Hardware.identity(id) else { return nil }
            let rate = tyRate(id)
            var rates = Hardware.candidateRates.filter { tySupports(id, $0) }
            if rate > 0 && !rates.contains(rate) {
                rates.append(rate)
                rates.sort()
            }
            return OutputDevice(uid: uid, name: name, rates: rates, rate: rate, supportsDoP: tyCanDoP(id, 176400))
        }
    }
    func play(
        _ track: Track, from: Double, uid: String, exclusive: Bool, match: Bool, dop: Bool = false,
        onStart: @escaping (String, Double, Bool) -> Void,
        onEnd: @escaping (String?) -> Void
    ) {
        stop()
        let session = PlaySession(
            engine: self, from: from.isFinite ? max(0, from) : 0, direct: dop && track.isDSD,
            onStart: onStart, onEnd: onEnd)
        active = session
        if !session.direct { tyGain(session.output, volume) }
        control.async { session.open(track, uid: uid, exclusive: exclusive, match: match) }
    }
    // Main thread, after an edit to the queue, loop mode or shuffle mode.
    func queueChanged() { active?.queueChanged() }
    func stop() {
        let previous = active
        active = nil
        lastPosition = 0
        if let s = previous {
            tyCancel(s.output)  // silence immediately even if the disk is blocked in read()
            control.async { s.teardown() }
        }
    }
    func shutdown() {
        stop()
        control.sync {}  // ensure hog release and rate restoration before the application exits
    }
    deinit {
        if let s = active {
            tyCancel(s.output)
            control.async { s.teardown() }
        }
    }
}

private final class PlaySession {
    let output = tyCreate()!
    let direct: Bool
    private weak var engine: AudioEngine?
    private let control: DispatchQueue
    private let readers: OperationQueue
    private let initialPosition: Double
    private let onStart: (String, Double, Bool) -> Void
    private let onEnd: (String?) -> Void

    // Main-thread timeline. Offset frames are rebased at the exact gapless boundary.
    private var origin: UInt64 = 0
    private var offset: Double
    private var clockRate: Double = 0
    var position: Double {
        guard clockRate > 0 else { return offset }
        let n = tyPlayed(output)
        return offset + Double(n >= origin ? n - origin : 0) / clockRate
    }
    // Device control queue only.
    private var monitor: DispatchSourceTimer?
    private var routeName = ""
    private var hog = false
    private var extra: ExtraDecoder?
    private var running = false
    private var closed = false
    private var buffering = false
    private var lastFrame: UInt64 = 0
    private var lastProgress: UInt64 = 0

    init(
        engine: AudioEngine, from: Double, direct: Bool, onStart: @escaping (String, Double, Bool) -> Void,
        onEnd: @escaping (String?) -> Void
    ) {
        self.engine = engine
        self.direct = direct
        control = engine.control
        readers = engine.readers
        initialPosition = from
        offset = from
        self.onStart = onStart
        self.onEnd = onEnd
    }
    deinit { tyDestroy(output) }
    private var cancelled: Bool { tyCancelled(output) }

    func open(_ track: Track, uid: String, exclusive: Bool, match: Bool) {
        guard !cancelled else { return }
        if direct {
            guard !uid.isEmpty && exclusive else {
                finish("请在音频输出中明确选择 USB DX5 II 并开启独占。")
                return
            }
            // Validate the actual file on a reader thread before taking ownership
            // of the DAC. A sleeping NAS must not delay pause or application exit.
            control.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, !self.closed, self.monitor == nil else { return }
                self.finish("DSD 文件读取超时，请检查文件或 NAS 连接。")
            }
            readers.addOperation { [self] in
                guard !cancelled else { return }
                do {
                    let reader = try DoPReader(path: track.path, offset: track.start + initialPosition)
                    guard reader.remainingFrames > 0,
                        abs(track.rate - reader.rate * 16) < 0.1
                    else { throw PlaybackFailure("DSD 音源已变化或没有可播放的数据，请刷新曲库。") }
                    let ready = control.sync { () -> Bool in
                        guard !closed, !cancelled else { return false }
                        guard let (id, key, name) = Hardware.route(uid), uid == key else {
                            finish(Hardware.message(1, direct: true))
                            return false
                        }
                        let code = tyOpenDoP(output, id, key, reader.rate)
                        guard code == 0 else {
                            finish(Hardware.message(code, direct: true))
                            return false
                        }
                        monitorDevice(name, exclusive: true)
                        return true
                    }
                    if ready && !cancelled { produce(track, rate: reader.rate, firstDSD: reader) }
                } catch {
                    let reason = error.localizedDescription
                    control.async { [self] in finish(reason) }
                }
            }
            return
        }
        guard let (id, key, name) = Hardware.route(uid) else {
            finish(Hardware.message(1))
            return
        }
        let target = Hardware.desiredRate(for: track, device: id)
        let code = tyConfigure(output, id, key, target, exclusive, match)
        guard code == 0 else {
            finish(Hardware.message(code))
            return
        }
        monitorDevice(name, exclusive: exclusive)
        let rate = tyOutputRate(output)
        readers.addOperation { [self] in produce(track, rate: rate) }
    }
    private func monitorDevice(_ name: String, exclusive: Bool) {
        routeName = name
        hog = exclusive
        lastProgress = DispatchTime.now().uptimeNanoseconds
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.schedule(deadline: .now() + .milliseconds(450), repeating: .milliseconds(450), leeway: .milliseconds(60))
        timer.setEventHandler { [weak self] in self?.poll() }
        monitor = timer
        timer.resume()
    }
    private func poll() {
        guard !closed, !cancelled else { return }
        let status = tyHealth(output)
        if status != 0 {
            finish(Hardware.message(status, direct: direct))
            return
        }
        let played = tyPlayed(output)
        let now = DispatchTime.now().uptimeNanoseconds
        if played != lastFrame {
            lastFrame = played
            lastProgress = now
        }
        let stalled = Double(now &- lastProgress) / 1e9
        let waiting = stalled > 1 && (!running || tySubmitted(output) == played)
        if buffering != waiting {
            buffering = waiting
            DispatchQueue.main.async { [self] in
                if engine?.active === self, !cancelled { engine?.onBuffering?(waiting) }
            }
        }
        if stalled > 20 && waiting {
            finish("暂时无法读取歌曲。请检查文件或 NAS 连接，恢复后可继续播放。")
        } else if stalled > 4 && running && !waiting {
            finish("输出设备已停止响应。请检查连接后重试。")
        }
    }
    private func begin() -> Bool {
        control.sync {
            guard !closed && !cancelled else { return false }
            let code = tyBegin(output)
            guard code == 0 else {
                finish(Hardware.message(code, direct: direct))
                return false
            }
            running = true
            lastProgress = DispatchTime.now().uptimeNanoseconds
            let device = routeName
            let rate = tyOutputRate(output)
            let exclusive = hog
            DispatchQueue.main.async { [self] in
                guard engine?.active === self, !cancelled else { return }
                clockRate = rate
                onStart(device, rate, exclusive)
            }
            return true
        }
    }
    func teardown() {
        guard !closed else { return }
        closed = true
        monitor?.cancel()
        monitor = nil
        tyClose(output)
        if let extra = extra {
            self.extra = nil
            DispatchQueue.global(qos: .utility).async { extra.close() }
        }
    }
    private func finish(_ message: String?) {
        guard !closed && !cancelled else { return }
        teardown()
        DispatchQueue.main.async { [self] in
            guard let owner = engine, owner.active === self else { return }
            updateTimeline()
            guard owner.active === self else { return }
            owner.lastPosition = position
            owner.active = nil
            if buffering { owner.onBuffering?(false) }
            onEnd(message)
        }
    }

    // Main thread only. The audio callback owns marker phase and never has to
    // consult the UI. A join changes neither the device nor the output stream.
    private var pending: (item: Track, frame: UInt64)?
    private func updateTimeline() {
        guard let join = pending, tyPlayed(output) > join.frame else { return }
        pending = nil
        origin = join.frame
        offset = 0
        engine?.onTransition?(join.item)
    }
    private func watchBoundary(_ frame: UInt64) {
        guard pending?.frame == frame, !cancelled, engine?.active === self else { return }
        updateTimeline()
        guard pending?.frame == frame else { return }
        let head = tyPlayed(output)
        let delay = head < frame ? Double(frame - head) / max(1, clockRate) : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.006, delay)) { [weak self] in
            self?.watchBoundary(frame)
        }
    }
    private func stillNext(_ item: Track) -> Bool {
        guard let next = engine?.nextTrack?() else { return false }
        return next.id == item.id && next.path == item.path && next.rate == item.rate
            && next.isDSD == item.isDSD && next.start == item.start && next.duration == item.duration
    }
    func queueChanged() {
        guard let join = pending, !cancelled, !stillNext(join.item) else { return }
        if tyPlayed(output) > join.frame {
            updateTimeline()
            return
        }
        pending = nil
        tyLimit(output, join.frame)
        // A blocked speculative read must not hold the DAC open after the edit.
        control.async { [self] in finishAtLimit(join.frame) }
    }
    private func finishAtLimit(_ frame: UInt64) {
        guard !closed, !cancelled else { return }
        if tyPlayed(output) >= frame {
            control.asyncAfter(deadline: .now() + .milliseconds(Int(tyTailMS(output)))) { [self] in finish(nil) }
        } else {
            control.asyncAfter(deadline: .now() + .milliseconds(8)) { [self] in finishAtLimit(frame) }
        }
    }

    // One producer per session. None of the file, queue, or user-interface
    // checks below run on the real-time callback or hold the control queue.
    private var producerStopped: Bool { cancelled || tyLimited(output) }
    private func peek(after previous: Track) -> Track? {
        DispatchQueue.main.sync {
            guard !producerStopped, let engine, engine.active === self, engine.onTransition != nil else { return nil }
            updateTimeline()
            guard !producerStopped, pending == nil, let next = engine.nextTrack?(),
                next.rate > 0, next.duration.isFinite, next.duration > 0,
                next.isDSD == previous.isDSD, next.rate == previous.rate else { return nil }
            return next
        }
    }
    private func authorize(_ item: Track, at frame: UInt64) -> Bool {
        // Revalidate both the active route (including hog, gain and integer
        // formats for DoP) and the requested item after potentially slow I/O.
        let healthy = control.sync { () -> Bool in
            guard !closed, !producerStopped else { return false }
            let status = tyHealth(output)
            if status != 0 { finish(Hardware.message(status, direct: direct)) }
            return status == 0
        }
        guard healthy else { return false }
        return DispatchQueue.main.sync {
            guard !producerStopped, engine?.active === self, stillNext(item) else { return false }
            pending = (item, frame)
            watchBoundary(frame)
            return true
        }
    }
    private func drain(to frame: UInt64, rate: Double, leaving seconds: Double = 0) {
        let remaining = UInt64(rate * seconds)
        while !producerStopped {
            let played = tyPlayed(output)
            if played + remaining >= frame { return }
            let left = Double(frame - played - remaining) / rate
            usleep(UInt32(min(100_000, max(2_000, left * 850_000))))
        }
    }
    private func produce(_ first: Track, rate: Double, firstDSD: DoPReader? = nil) {
        let capacity = Int(tySpace(output))
        let block = SampleBlock(direct: direct, capacity: min(capacity / 2, max(16384, Int(rate * 0.40))))
        var track = first
        var started = false
        var fault: String?
        while !producerStopped {
            let boundary = tySubmitted(output)
            let network = track.path.hasPrefix("/Volumes/")
            let prefill = min(capacity / 2, Int(rate * (network ? (direct ? 0.50 : 0.38) : 0.10)))
            let target = min(UInt64(capacity), UInt64(rate * (network ? 5.0 : 1.25)))
            do {
                let stream = try TrackStream(
                    track, from: started ? 0 : initialPosition, rate: rate, direct: direct,
                    validated: started ? nil : firstDSD)
                if let decoder = stream.helper {
                    control.sync { if !closed { extra = decoder } }
                }
                defer {
                    if let decoder = stream.helper {
                        control.sync { if extra === decoder { extra = nil } }
                        decoder.close()
                    }
                }
                if started {
                    // Open the next file as soon as the current tail is buffered
                    // (up to several seconds early on the NAS). Decode privately,
                    // then publish only after a final queue + endpoint check.
                    let goal = min(block.capacity, max(4096, Int(rate * (network ? 0.40 : 0.14))))
                    var staged = 0
                    while !producerStopped && staged < goal {
                        let n = try stream.read(block, offset: staged, count: min(16384, goal - staged))
                        if n == 0 { break }
                        staged += n
                    }
                    if staged == 0 { break }
                    drain(to: boundary, rate: rate, leaving: min(0.18, Double(capacity / 2) / rate))
                    guard authorize(track, at: boundary) else { break }
                    try block.submit(to: output, count: staged)
                }
                while !producerStopped && stream.remaining > 0 {
                    let buffered = tySubmitted(output) - tyPlayed(output)
                    let available = Int(tySpace(output))
                    if buffered >= target || available < 4096 {
                        usleep(40_000)
                        continue
                    }
                    let count = try stream.read(block, offset: 0, count: min(16384, available))
                    guard !producerStopped else { return }
                    if count == 0 { break }
                    try block.submit(to: output, count: count)
                    if !started && tySubmitted(output) >= prefill {
                        guard begin() else { return }
                        started = true
                    }
                }
            } catch {
                // A speculative failure must not cut off the current song or
                // blame an item no longer in the queue. After draining, normal
                // track selection reopens and validates the current choice.
                if boundary == 0 || tySubmitted(output) > boundary { fault = error.localizedDescription }
                break
            }
            guard !producerStopped else { return }
            if tySubmitted(output) == boundary { break }
            if !started {
                guard begin() else { return }
                started = true
            }
            if boundary != 0 { drain(to: boundary + 1, rate: rate) }
            guard let next = peek(after: track) else { break }
            track = next
        }
        guard !producerStopped else { return }
        if started {
            drain(to: tySubmitted(output), rate: rate)
            guard !producerStopped else { return }
            usleep(tyTailMS(output) * 1000)
        } else if fault == nil {
            fault = "没有读到可播放的音频，请检查文件或尝试重新播放。"
        }
        let reason = fault
        control.async { [self] in if !tyLimited(output) { finish(reason) } }
    }
}

// Exactly one representation exists for the lifetime of an output session.
// A DoP payload never passes through the floating-point decoder or volume ramp.
private final class SampleBlock {
    let words: UnsafeMutablePointer<UInt16>?
    let pcm: UnsafeMutablePointer<Float>?
    let capacity: Int
    init(direct: Bool, capacity: Int) {
        self.capacity = capacity
        words = direct ? .allocate(capacity: 2 * capacity) : nil
        pcm = direct ? nil : .allocate(capacity: 2 * capacity)
    }
    deinit { words?.deallocate(); pcm?.deallocate() }
    func submit(to output: OpaquePointer, count: Int) throws {
        guard count > 0, count <= tySpace(output) else { throw PlaybackFailure("播放缓冲区异常。") }
        if let words {
            guard tyWriteDoP(output, words, UInt32(count)) == UInt32(count)
            else { throw PlaybackFailure("DSD 数据不完整或传输中断，直通已停止。") }
        } else if let pcm {
            tyPut(output, pcm, UInt32(count))
        }
    }
}

private final class TrackStream {
    private let dsd: DoPReader?
    private let ext: OpaquePointer?
    let helper: ExtraDecoder?
    private(set) var remaining: Int
    init(_ track: Track, from: Double, rate: Double, direct: Bool, validated: DoPReader?) throws {
        let offset = track.start + from
        let cue = track.id.hasPrefix(track.path + "#cue:")
        let length = cue ? max(0, track.duration - from) : 0
        guard offset.isFinite, offset >= 0, offset < 1e9, !cue || (length.isFinite && length > 0 && length < 1e9)
        else { throw PlaybackFailure("曲目时间无效，请刷新曲库。") }
        // Round absolute positions to keep adjoining CUE indices consistent.
        remaining = cue ? Int(((track.start + track.duration) * rate).rounded() - (offset * rate).rounded()) : Int.max
        if direct {
            let reader = try validated ?? DoPReader(path: track.path, offset: offset)
            guard reader.rate == rate, track.isDSD, abs(track.rate - rate * 16) < 0.1, reader.remainingFrames > 0
            else { throw PlaybackFailure("DSD 音源已变化或没有可播放的数据，请刷新曲库。") }
            remaining = min(remaining, Int(reader.remainingFrames))
            dsd = reader
            helper = nil
            ext = nil
        } else if ExtraDecoder.accepts(track.path) {
            dsd = nil
            helper = try ExtraDecoder(path: track.path, offset: offset, duration: length, rate: rate)
            ext = nil
        } else {
            dsd = nil
            helper = nil
            ext = tyReadOpen(track.path, rate, offset)
            if ext == nil { throw PlaybackFailure("无法打开歌曲。请检查文件、声道格式或 NAS 连接。") }
        }
    }
    deinit { if let ext { tyReadClose(ext) } }
    func read(_ block: SampleBlock, offset: Int, count: Int) throws -> Int {
        let request = min(count, remaining, block.capacity - offset)
        guard request > 0 else { return 0 }
        let n: Int
        if let dsd, let words = block.words {
            n = try dsd.read(words + 2 * offset, frames: request)
        } else if let pcm = block.pcm, let helper {
            n = try helper.read(pcm + 2 * offset, frames: request)
        } else if let pcm = block.pcm, let ext {
            n = Int(tyRead(ext, pcm + 2 * offset, UInt32(request)))
        } else { throw PlaybackFailure("音频格式不一致。") }
        guard n >= 0, n <= request, dsd == nil || n > 0
        else { throw PlaybackFailure("音频读取失败，请检查文件和网络连接。") }
        remaining = n > 0 ? remaining - n : 0
        return n
    }
}
