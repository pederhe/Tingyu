import Cocoa
import CryptoKit

// A job owns at most one decoder. Cancellation and foreground playback are
// checked between bounded reads. Only completed, unchanged files are committed.
final class AnalysisJob {
    enum Failure: Error { case cancelled, changed, invalid }
    private let gate = NSCondition()
    private var stopped = false, suspended = false
    private var lastFile: (String, String, String)?
    var progress = "准备分析"
    func pause(_ value: Bool) {
        gate.lock()
        suspended = value
        gate.broadcast()
        gate.unlock()
    }
    var cancelled: Bool { gate.lock(); defer { gate.unlock() }; return stopped }
    func cancel() {
        gate.lock()
        stopped = true
        gate.broadcast()
        gate.unlock()
    }
    private func checkpoint() throws {
        gate.lock()
        while suspended && !stopped { gate.wait() }
        let quit = stopped
        gate.unlock()
        if quit { throw Failure.cancelled }
    }
    static func stamp(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: path, isDirectory: false)
        let a = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey, .isRegularFileKey])
        guard let bytes = a.fileSize, let date = a.contentModificationDate, a.isSymbolicLink == false,
              a.isRegularFile == true else { throw Failure.invalid }
        return "\(bytes)/\(date.timeIntervalSince1970.bitPattern)"
    }
    private func digest(_ hasher: SHA256) -> String { hasher.finalize().map { String(format: "%02x", $0) }.joined() }
    private func fileHash(_ path: String, stamp: String) throws -> String {
        if let (file, key, hash) = lastFile, file == path, key == stamp { return hash }
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path, isDirectory: false))
        defer { try? file.close() }
        var hash = SHA256()
        while true {
            try checkpoint()
            guard let chunk = try file.read(upToCount: 512 * 1024), !chunk.isEmpty else { break }
            hash.update(data: chunk)
        }
        let value = digest(hash)
        lastFile = (path, stamp, value)
        return value
    }

    func analyze(_ t: Track) throws -> Measurement {
        try checkpoint()
        let before = try Self.stamp(t.path)
        guard t.stamp == nil || t.stamp == before else { throw Failure.changed }
        let file = try fileHash(t.path, stamp: before)
        let rate = t.isDSD ? 176400 : t.rate
        guard let meter = tyMeterCreate(rate) else { throw Failure.invalid }
        defer { tyMeterFree(meter) }
        var hash = SHA256()
        let intReader = !t.isDSD ? try? TrackStream(t, from: 0, rate: rate, direct: false, integer: true) : nil
        let exactDSD = t.isDSD ? try? TrackStream(t, from: 0, rate: t.rate / 16, direct: true) : nil
        let source = try intReader ?? TrackStream(t, from: 0, rate: rate, direct: false)
        defer { source.helper?.close() }
        let block = SampleBlock(direct: false, integer: intReader != nil, capacity: 16384)
        hash.update(data: Data("\(exactDSD != nil ? "DSD" : intReader != nil ? "I32" : "F32")/\(t.rate)/2/".utf8))
        if let reader = exactDSD {
            let words = SampleBlock(direct: true, capacity: 16384)
            while reader.remaining > 0 {
                try checkpoint()
                let n = try reader.read(words, offset: 0, count: words.capacity)
                guard n > 0 else { throw Failure.invalid }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: words.words, count: n * 4))
            }
        }
        var frames = 0
        while source.remaining > 0 {
            try checkpoint()
            let n = try source.read(block, offset: 0, count: block.capacity)
            if n == 0 { break }
            frames += n
            if exactDSD == nil {
                let ptr = block.integers.map(UnsafeRawPointer.init) ?? UnsafeRawPointer(block.pcm!)
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: ptr, count: n * 8))
            }
            guard tyMeterAdd(meter, block.pcm, block.integers, UInt32(n), Int32(clamping: t.bits)) else { throw Failure.invalid }
        }
        guard frames > 0, abs(Double(frames)/rate - t.duration) < max(0.2, t.duration * 0.002),
              try Self.stamp(t.path) == before else { throw Failure.changed }
        let report = tyMeterFinish(meter)
        var bins = [Int: Double]()
        for i in 0...900 where report.bins[i] > 0 { bins[i-700] = Double(report.bins[i]) }
        return Measurement(fileHash: file, audioHash: digest(hash), stamp: before, lufs: Measurement.loudness(bins),
                           peak: report.peak, crest: report.crest, clipped: Int(report.clipped), usedBits: Int(report.bits),
                           highBand: report.treble, energy: bins, exact: exactDSD != nil || intReader != nil)
    }
}

extension Player {
    func analysisActions(_ menu: NSMenu) {
        if let analysis {
            menu.option("\(analysis.progress) · \(playing ? "已暂停 · " : "")停止分析") {
                analysis.cancel()
                self.listening.idleAnalysis = false
            }
        } else {
            menu.option("分析未测歌曲 · 响度与指纹…") {
                if self.confirm("分析本地曲库？", "需要完整读取文件，NAS 可能产生较大流量。播放时暂停，可随时停止。不写入原文件。", "分析") {
                    self.analyze(self.library.indexedTracks)
                }
            }
        }
        menu.option("空闲时自动分析新曲", listening.idleAnalysis) {
            if !self.listening.idleAnalysis && !self.confirm("允许空闲分析？",
                "将完整读取已连接来源的音频，包括 NAS。只在听屿运行且没有播放时分析。", "开启") { return }
            self.listening.idleAnalysis.toggle()
            if self.listening.idleAnalysis { self.analyze(self.library.indexedTracks) } else { self.analysis?.cancel() }
            self.save()
        }
        if !analysisErrors.isEmpty {
            menu.option("分析失败 · \(analysisErrors.count)") {
                self.review("分析失败或文件已变更", self.analysisErrors.compactMap { self.catalog.byID[$0] })
            }
        }
    }
    func analyze(_ list: [Track], force: Bool = false) {
        guard analysis == nil else { message("已有分析任务 · \(analysis!.progress)"); return }
        let targets = list.filter { force || prefs.shelf.measurements[$0.id] == nil }
        guard !targets.isEmpty else { if !listening.idleAnalysis { message("已分析全部所选歌曲") }; return }
        let job = AnalysisJob()
        job.pause(playing)
        analysisErrors.removeAll()
        analysis = job
        message(playing ? "已加入分析任务，暂停播放后开始" : "开始分析 \(targets.count) 首 · 进度见曲库工具")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var finished = 0
            for (n, t) in targets.enumerated() {
                if job.cancelled { break }
                let allowed = DispatchQueue.main.sync { () -> Bool in
                    guard let self, self.analysis === job else { return false }
                    job.progress = "分析 \(n + 1) / \(targets.count)"
                    return self.library.canAccess(t.path) && !self.library.offline.contains { t.path == $0 || t.path.hasPrefix($0 + "/") }
                }
                if !allowed { continue }
                do {
                    let m = try autoreleasepool { try job.analyze(t) }
                    DispatchQueue.main.sync {
                        guard let self, self.analysis === job, let anchor = self.prefs.shelf.known[t.id],
                              anchor.stamp == t.stamp else { return }
                        self.prefs.shelf.measurements[t.id] = m
                        self.registryRevision &+= 1
                        if n % 10 == 0 { self.save() }
                    }
                    finished += 1
                } catch AnalysisJob.Failure.cancelled { break }
                catch {
                    DispatchQueue.main.sync { self?.analysisErrors.append(t.id) }
                }
            }
            let count = finished
            DispatchQueue.main.async { [weak self] in
                guard let self, self.analysis === job else { return }
                self.analysis = nil
                self.save()
                self.message("分析完成 \(count) 首 · 失败 \(self.analysisErrors.count) 首")
                self.relinkVerified()
            }
        }
    }

    func measurements(_ items: [Track]) {
        guard !items.isEmpty else { return }
        let stats = prefs.shelf.measurements
        let table = ReviewTable([("歌曲",156),("版本",130),("规格",136),("LUFS",58),("dBTP",58),("峰均比",62),
                                 ("满幅样本",72),("用位",47),("高频线索",130),("文件",250)], count: items.count) { i,j in
            let t = items[i]
            let labels = [t.title,t.field("master").isEmpty ? leaf(parent(t.path)) : t.field("master"),t.pretty]
            if j < 3 { return labels[j] }
            if j == 9 { return t.path }
            guard let m = stats[t.id] else { return "待分析" }
            let flag = t.isDSD || t.rate < 88200 || m.highBand >= 0 ? "—" :
                m.highBand < -65 ? "高频弱 · 疑似升频" : String(format:"%.0f dB",m.highBand)
            return [String(format:"%.1f",m.lufs),String(format:"%.1f",m.peak),String(format:"%.1f dB",m.crest),
                    "\(m.clipped)",m.usedBits > 0 ? "\(m.usedBits)" : "—",flag][j-3]
        }
        let action = table.show("音频分析与版本对比",
            "峰均比反映动态余量。真峰值、有效用位和升频提示均为估算，满幅样本不一定削波。DSD 指标基于转 PCM。选择两首同曲可等响试听。",
            ["分析全部", "等响 A/B", "编辑资料"], initial: [0])
        let selected = table.selection.map { items[$0] }
        if action == 0 { analyze(items, force: true) }
        if action == 1 { startComparison(selected) }
        if action == 2 { editTags(selected) }
    }
    func startComparison(_ songs: [Track]) {
        guard songs.count == 2, songs[0].id != songs[1].id, strictDevice == nil, songs.allSatisfy({ !$0.isDSD }),
              let a = prefs.shelf.measurements[songs[0].id], let b = prefs.shelf.measurements[songs[1].id],
              min(a.lufs,b.lufs) > -70 else { message("请选择两首已分析的非静音 PCM，并关闭原精度模式"); return }
        if savedComparison == nil {
            savedComparison = (queue, cursor, elapsed, prefs.queueOrder, prefs.visited)
        }
        let target = min(a.lufs,b.lufs,a.lufs-a.peak-1,b.lufs-b.peak-1)
        matchGains = [songs[0].id: Float(pow(10,(target-a.lufs)/20)), songs[1].id: Float(pow(10,(target-b.lufs)/20))]
        compareSongs = songs
        let position = songs.contains(where: { $0.id == now?.id }) ? elapsed : 0
        switchComparison(to: 0, position: position)
    }
    func switchComparison(to requested: Int? = nil, position: Double? = nil) {
        guard compareSongs.count == 2, strictDevice == nil else { message("请先在版本对比中选择两首 PCM"); return }
        let i = requested ?? (now?.id == compareSongs[0].id ? 1 : 0)
        let t = compareSongs[i]
        let offset = min(position ?? elapsed, max(0,t.duration-0.1))
        pendingRestore = false
        cursor = 0
        prefs.visited = nil
        prefs.priorityCount = nil
        setQueue([t])
        if section == 7 { recompute() }
        start(t, offset)
        message("等响 \(i == 0 ? "A" : "B")  ·  \(leaf(parent(t.path)))  ·  ⌘B 切换")
    }
    func restoreComparison() {
        guard let old = savedComparison else { return }
        pause()
        endComparison()
        let retained = old.queue.indices.filter { catalog.byID[old.queue[$0].id] != nil }
        let items = retained.compactMap { catalog.byID[old.queue[$0].id] }
        let same = items.count == old.queue.count
        cursor = retained.firstIndex(of: old.cursor) ?? 0
        now = items.indices.contains(cursor) ? items[cursor] : nil
        position = retained.contains(old.cursor) ? old.position : 0
        prefs.visited = same ? old.visited : nil
        setQueue(items,order:same ? old.order : nil)
        recompute()
        redraw()
    }
    func endComparison() {
        savedComparison = nil
        compareSongs = []
        matchGains = [:]
    }
}
