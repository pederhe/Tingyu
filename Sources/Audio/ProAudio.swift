import Cocoa
import CoreAudio

struct ListeningOptions: Codable {
    var preload = 0
    var memory = 256
    var replay = 0
    var idleAnalysis = false
    var ceiling: UInt32 {
        let physical = Int(ProcessInfo.processInfo.physicalMemory >> 20) / 8
        return UInt32(min(max(1, physical), [128,256,512,1024].contains(memory) ? memory : 256))
    }
}

extension Measurement {
    // Each bin contains the number of overlapping 400 ms blocks rounded to
    // 0.1 LU. Merge blocks, not song LUFS, for a duration-weighted album.
    static func loudness(_ bins: [Int: Double]) -> Double {
        func gated(_ floor: Double) -> Double {
            var energy = 0.0, count = 0.0
            for (bin, weight) in bins where Double(bin) >= floor * 10 {
                energy += weight * pow(10, Double(bin) / 100)
                count += weight
            }
            return count > 0 ? 10 * log10(energy / count) : -120
        }
        return gated(max(-70, gated(-70) - 10))
    }
    static func scale(_ gain: Double, _ peak: Double) -> Float {
        guard gain.isFinite, peak.isFinite else { return 1 }
        let ceiling = peak > 0 ? pow(10, -1.0 / 20) / peak : 1
        return Float(min(ceiling, pow(10, min(12, max(-60, gain)) / 20)))
    }
}

extension Player {
    var listening: ListeningOptions {
        get { prefs.listening ?? ListeningOptions() }
        set { prefs.listening = newValue }
    }
    var usesInteger: Bool { strictDevice != nil && now?.isDSD == false }
    func audioMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option("实时播放诊断…") { self.showDiagnostics() }
        menu.option("PCM 原精度输出（本次运行）", strictDevice != nil) {
            if self.strictDevice != nil {
                self.pause()
                self.strictDevice = nil
                self.redraw()
                self.message("已关闭原精度模式")
                return
            }
            let key = self.prefs.uid
            guard !key.isEmpty, self.prefs.exclusive, self.prefs.match, self.prefs.gain > 0 else {
                self.message("请先在音频输出中选定设备、开启独占与跟随采样率，并确认未静音。", seconds: 9)
                return
            }
            self.pause()
            guard self.confirm("确认耳放已调至最低？",
                "PCM 将绕过听屿音量和响度调整，按原始数字电平输出，音量可能突然变大。请摘下耳机，先将外置耳放调至最低。仅支持可验证的双声道整数无损格式，检查失败将停止播放。", "已调低，启用原精度"),
                self.prefs.uid == key, !self.playing else { return }
            self.endComparison()
            self.strictDevice = key
            self.redraw()
            self.message("已开启原精度模式 · 请用耳放调节音量")
        }
        let load = NSMenu()
        for (i, text) in ["自适应", "稳定 · 30 秒", "整曲预读 · 受内存上限限制"].enumerated() {
            load.option(text, listening.preload == i) { self.listening.preload = i; self.updateAudioPreferences() }
        }
        load.sep()
        for size in [128,256,512,1024] {
            load.option("上限 \(size) MiB", listening.memory == size) {
                self.listening.memory = size
                self.updateAudioPreferences()
            }
        }
        menu.sub("内存预读", load)
        let replay = NSMenu()
        for (i, text) in ["关闭", "按曲目", "按专辑"].enumerated() {
            replay.option(text, listening.replay == i) {
                self.listening.replay = i
                self.updateAudioPreferences()
            }
        }
        replay.sep()
        replay.option("防削波 · 峰值预留 1 dB")
        replay.option("原精度和 DoP 自动旁路")
        menu.sub("ReplayGain 响度平衡", replay)
        return menu
    }
    private func updateAudioPreferences() {
        save()
        message(playing ? "已保存，下次启动播放时生效" : "已保存播放设置")
    }
    func renderOptions(_ t: Track, strict: Bool) -> RenderOptions {
        let options = listening
        let seconds = options.preload == 1 ? 30.0 : 0
        let mode = options.replay
        let measurements = prefs.shelf.measurements
        let tracks = catalog.byID.entries
        let comparison = matchGains
        var albums = [String: Float]()
        return RenderOptions(integer: strict, seconds: seconds, whole: options.preload == 2, memory: options.ceiling) { item in
            if let value = comparison[item.id] { return value }
            guard mode > 0 else { return 1 }
            let group = mode == 2
            let tag = group ? "replaygainalbum" : "replaygaintrack"
            func number(_ key: String) -> Double? {
                Double(item.field(key).split(whereSeparator: \.isWhitespace).first ?? "")
            }
            if let gain = number(tag + "gain") { return Measurement.scale(gain, number(tag + "peak") ?? 0) }
            guard let measure = measurements[item.id] else { return 1 }
            if group {
                if let value = albums[item.albumID] { return value }
                var bins = [Int: Double](), peak = -120.0
                for song in tracks where song.albumID == item.albumID {
                    guard let m = measurements[song.id] else { return 1 }
                    bins.merge(m.energy, uniquingKeysWith: +)
                    peak = max(peak, m.peak)
                }
                let loudness = Measurement.loudness(bins)
                let value: Float = loudness > -70 ? Measurement.scale(-18 - loudness, pow(10, peak / 20)) : 1
                albums[item.albumID] = value
                return value
            }
            return measure.lufs > -70 ? Measurement.scale(-18 - measure.lufs, pow(10, measure.peak / 20)) : 1
        }
    }

    func showDiagnostics() {
        if diagnostics == nil { diagnostics = DiagnosticPanel() }
        diagnostics?.show(self)
    }
}

final class DiagnosticPanel: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect: R(x: 0, y: 0, width: 510, height: 355),
                                styleMask: [.titled,.closable,.utilityWindow], backing: .buffered, defer: false)
    private let body = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?
    private var previous = metrics()
    override init() {
        super.init()
        panel.title = "听屿 · 实时播放诊断"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        body.frame = R(x: 20, y: 8, width: 470, height: 325)
        body.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        body.isSelectable = true
        panel.contentView?.addSubview(body)
    }
    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }
    func show(_ player: Player) {
        panel.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        refresh(player)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak player] _ in
            if let player { self?.refresh(player) }
        }
    }
    private func refresh(_ p: Player) {
        let live = p.engine.live, m = metrics()
        let cpu = 100 * (m.cpu - previous.cpu) / max(0.01, m.time - previous.time)
        previous = m
        let type = live?.transport ?? 0
        let names: [UInt32: String] = [kAudioDeviceTransportTypeUSB:"USB", kAudioDeviceTransportTypeBuiltIn:"内建",
            kAudioDeviceTransportTypeBluetooth:"蓝牙", kAudioDeviceTransportTypeAirPlay:"AirPlay",
            kAudioDeviceTransportTypeVirtual:"虚拟", kAudioDeviceTransportTypeThunderbolt:"雷雳"]
        let gain = Double(live?.gain ?? 1)
        let out = p.actualRate > 0 ? hz(p.actualRate) : "待播放"
        let path = p.usesDoP ? "DoP" : p.usesInteger ? "整数 PCM" : "浮点 PCM"
        let level = p.volumeLocked ? "旁路" : OutputPath.percent(p.prefs.gain)
        let conversion = !p.playing || p.starting ? "—" : p.usesDoP ? "DSD 封装" : p.now?.isDSD == true
            ? "DSD 解码" : p.actualRate == p.now?.rate ? "采样率匹配" : "重采样"
        let bits = (live?.bits ?? 0) > 0 ? "\(live!.bits) 位" : "位深未知"
        body.stringValue = [
            "音源    " + (p.now?.pretty ?? "—"),
            "设备    " + p.device + "  ·  " + (names[type] ?? "其他 / 未连接"),
            "路径    \(p.outText)  ·  \(path)  ·  \(conversion)",
            "硬件    \(out)  ·  \(bits)",
            String(format: "音量    %@   ·   响度增益 %+.2f dB", level, 20 * log10(max(1e-9,gain))),
            "",
            String(format: "缓冲    %.2f / %.2f 秒", live?.ahead ?? 0, live?.target ?? 0),
            String(format: "解码    %.1f MiB/s  ·  读取期间的输出速率", live?.speed ?? 0),
            "欠载    \(live?.underruns ?? 0) 次   ·   重试 \(live?.retries ?? 0) 次",
            "会话    " + clock(live?.uptime ?? 0),
            String(format: "进程    CPU %.1f%%   ·   内存 %.0f MB", cpu, m.memory),
            "", "上次异常    " + (p.lastAudioError ?? "无"), "",
            "仅反映主机输出，无法回读 DAC 内部处理。"
        ].joined(separator: "\n")
    }
}
