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
    private var checks = 0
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
                    if ready && !cancelled { try produceDoP(track, reader: reader) }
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
            owner.lastPosition = position
            owner.active = nil
            if buffering { owner.onBuffering?(false) }
            onEnd(message)
        }
    }

    // Called solely by the producer, without holding the control queue. Stop/shutdown
    // never wait for this queue, so a suspended NAS cannot stall the user interface.
    private func peek() -> Track? {
        DispatchQueue.main.sync {
            guard !cancelled, let engine = engine, engine.active === self,
                engine.onTransition != nil
            else { return nil }
            return engine.nextTrack?()
        }
    }
    private func transition(_ item: Track, at frame: UInt64) {
        DispatchQueue.main.async { [self] in
            guard !cancelled, let engine = engine, engine.active === self else { return }
            origin = frame
            offset = 0
            engine.onTransition?(item)
        }
    }
    private func waitForDrain(rate: Double, leaving seconds: Double = 0) {
        let tail = tySubmitted(output)
        let remaining = UInt64(rate * seconds)
        while !cancelled && tyPlayed(output) + remaining < tail {
            let left = Double(tail - tyPlayed(output)) / rate - seconds
            usleep(UInt32(min(100_000, max(5_000, left * 850_000))))
        }
    }
    // Raw DSD never enters the floating-point decoder or the volume ramp.
    // End the session at every DoP boundary to revalidate the next file and route.
    private func produceDoP(_ track: Track, reader: DoPReader) throws {
        let rate = reader.rate
        let frames = 16384
        let scratch = UnsafeMutablePointer<UInt16>.allocate(capacity: frames * 2)
        defer { scratch.deallocate() }
        var remaining = reader.remainingFrames
        if track.id.hasPrefix(track.path + "#cue:") {
            let duration = max(0, min(1e9, track.duration - initialPosition))
            remaining = min(remaining, UInt64((duration * rate).rounded()))
        }
        let capacity = UInt64(tySpace(output))
        let network = track.path.hasPrefix("/Volumes/")
        let prefill = min(capacity / 2, UInt64(rate * (network ? 0.50 : 0.12)))
        let target = min(capacity, UInt64(rate * (network ? 5 : 1.25)))
        var didStart = false
        while remaining > 0 && !cancelled {
            let available = Int(tySpace(output))
            if available < 4096 || tySubmitted(output) - tyPlayed(output) >= target {
                usleep(40_000)
                continue
            }
            let request = Int(min(remaining, UInt64(min(frames, available))))
            let count = try reader.read(scratch, frames: request)
            guard !cancelled else { return }
            guard count > 0 && count <= request,
                tyWriteDoP(output, scratch, UInt32(count)) == UInt32(count)
            else { throw PlaybackFailure("DSD 数据不完整或传输中断，直通已停止。") }
            remaining -= UInt64(count)
            if !didStart && (remaining == 0 || tySubmitted(output) >= prefill) {
                didStart = begin()
                guard didStart else { return }
            }
        }
        guard !cancelled else { return }
        guard didStart else { throw PlaybackFailure("没有可直通的 DSD 数据。") }
        waitForDrain(rate: rate)
        guard !cancelled else { return }
        usleep(tyTailMS(output) * 1000)
        control.async { [self] in finish(nil) }
    }
    private func produce(_ first: Track, rate: Double) {
        let frames = 16384
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 2 * frames)
        defer { scratch.deallocate() }
        var track = first
        var seek = initialPosition
        var didStart = false
        var fault: String?
        // Keep the producer ahead of the consumer and permit edits to the queue
        // until the last fraction of a second before a planned join.
        while !cancelled {
            let boundary = tySubmitted(output)
            var joined = !didStart
            let isCue = track.id.hasPrefix(track.path + "#cue:")
            let offset = track.start + seek
            let length = isCue ? max(0, track.duration - seek) : 0
            var remaining = isCue ? Int((min(length, 1e9) * rate).rounded()) : Int.max
            var ext: OpaquePointer?
            var helper: ExtraDecoder?
            do {
                if ExtraDecoder.accepts(track.path) {
                    let decoder = try ExtraDecoder(path: track.path, offset: offset, duration: length, rate: rate)
                    helper = decoder
                    control.sync { if !closed { extra = decoder } }
                } else {
                    ext = tyReadOpen(track.path, rate, offset)
                    if ext == nil { throw PlaybackFailure("无法打开歌曲。请检查文件、声道格式或 NAS 连接。") }
                }
                let network = track.path.hasPrefix("/Volumes/")
                let prefill = UInt64(rate * (network ? 0.38 : 0.10))
                let target = UInt64(
                    min(
                        Double(tySpace(output)) + Double(tySubmitted(output) - tyPlayed(output)),
                        rate * (network ? 5.0 : 1.25)))
                while !cancelled && remaining > 0 {
                    if !joined && tySubmitted(output) > boundary && tyPlayed(output) >= boundary {
                        transition(track, at: boundary)
                        joined = true
                    }
                    let buffered = tySubmitted(output) - tyPlayed(output)
                    let available = Int(tySpace(output))
                    if buffered >= target || available < 4096 {
                        usleep(joined ? 65_000 : 12_000)
                        continue
                    }
                    let request = min(remaining, min(available, frames))
                    let count: Int
                    if let decoder = helper {
                        count = try decoder.read(scratch, frames: request)
                    } else {
                        count = Int(tyRead(ext, scratch, UInt32(request)))
                    }
                    guard !cancelled else { break }
                    if count < 0 || count > request { throw PlaybackFailure("音频读取失败，请检查文件和网络连接。") }
                    if count == 0 { break }
                    if boundary > 0 && tySubmitted(output) == boundary && peek()?.id != track.id { break }
                    tyPut(output, scratch, UInt32(count))
                    remaining -= count
                    if !didStart && tySubmitted(output) >= prefill {
                        didStart = begin()
                        if !didStart { break }
                    }
                }
            } catch { fault = error.localizedDescription }
            if let ext = ext { tyReadClose(ext) }
            if let h = helper {
                control.sync { if extra === h { extra = nil } }
                h.close()
            }
            if cancelled { return }
            if tySubmitted(output) == boundary {
                if !didStart && fault == nil { fault = "没有读到可播放的音频，请检查文件或尝试重新播放。" }
                break
            }
            if !didStart {
                didStart = begin()
                if !didStart { return }
            }
            while !cancelled && !joined && tyPlayed(output) < boundary { usleep(12_000) }
            if !joined { transition(track, at: boundary) }
            if fault != nil { break }
            waitForDrain(rate: rate, leaving: 0.68)
            guard !cancelled, let next = peek(), abs(next.rate - track.rate) < 0.1,
                next.rate > 0, next.duration > 0, next.isDSD == track.isDSD
            else { break }
            track = next
            seek = 0
        }
        if didStart && !cancelled {
            waitForDrain(rate: rate)
            usleep(tyTailMS(output) * 1000)
        }
        let reason = fault
        control.async { [self] in finish(reason) }
    }
}
