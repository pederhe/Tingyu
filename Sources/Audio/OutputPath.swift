import AppKit
import Foundation

/// Only the selected route lives in the legacy settings fields. Other routes
/// are saved by UID on departure. The empty UID is the system default route.
/// DoP and volume confirmations deliberately never travel between routes.
struct OutputProfile: Codable {
    let exclusive: Bool
    let match: Bool
    let gain: Float
    let gainBeforeMute: Float?

    var boundedGain: Float { gain.isFinite ? max(0, min(1, gain)) : 0 }
}

extension Settings {
    mutating func switchOutput(to target: String, name label: String, allowLouder: Bool = false) {
        guard uid != target else { return }
        if outputProfiles == nil { outputProfiles = [:] }
        outputProfiles?[uid] = OutputProfile(exclusive: exclusive, match: match, gain: gain, gainBeforeMute: gainBeforeMute)
        let saved = outputProfiles?[target]
        let level = saved?.boundedGain ?? 0.25
        // Never unmute, ramp up, or start at full volume just because a
        // different output was selected. Raising gain requires a separate click.
        gain = allowLouder && saved != nil && gain > 0 ? level : min(gain, level)
        gainBeforeMute = gain == 0 ? (level == 0 ? saved?.gainBeforeMute : min(level, 0.25)) : nil
        exclusive = saved?.exclusive ?? false
        match = saved?.match ?? true
        dop = false
        uid = target
        name = target.isEmpty ? "" : label
    }
}

/// A snapshot of the output the host *actually* started. Never infer DoP from a
/// rate, infer exclusive access from the preference, or assert DAC readback.
struct OutputPath {
    let active: Bool
    let direct: Bool
    let dsd: Bool
    let title: String
    let source: String
    let processing: String
    let level: String
    let stream: String
    let device: String
    let verification: String
    let note: String

    static func percent(_ gain: Float) -> String {
        if gain <= 0 { return "静音" }
        if gain == 1 { return "100%" }
        // Don't round an attenuated value up to unity.
        return gain < 0.005 ? "<1%" : (gain >= 0.995 ? ">99%" : "\(Int((100 * gain).rounded()))%")
    }

    init(_ player: Player, selected: OutputDevice?, unavailable: Bool, pausedForChange: Bool) {
        let song = player.now
        let settings = player.prefs
        let rate = player.actualRate
        active = player.playing && !player.starting && rate > 0 && song != nil
        dsd = song?.isDSD == true
        direct = active && player.dopActive
        source = song?.pretty ?? "未选择歌曲"
        let name = active ? player.deviceName : (selected?.name ?? (unavailable ? "未连接" : "正在查找…"))
        device = direct ? "USB · " + name : name
        let percent = Self.percent(settings.gain)
        if !active {
            title = player.starting ? "正在准备" : (song == nil ? "未播放" : "已暂停")
            processing = song == nil ? "—" : (player.usesDoP ? "待直通 · DoP" : (dsd ? "待转换为 PCM" : "待输出 PCM"))
            level = player.usesDoP || player.usesInteger ? "直通时旁路" : percent
            stream = "—"
            verification = "尚未输出"
            if unavailable {
                note = "请重新连接设备或选择其他输出。"
            } else if player.usesDoP {
                note = settings.gain == 0 ? "已静音，暂不可直通。" : "播放前请摘下耳机，将小尾巴或耳放音量调到最低。"
            } else if pausedForChange {
                note = "输出已更改，请检查音量后再播放。"
            } else if dsd {
                note = "直通已关闭。即使独占输出，DSD 也将解码为 PCM。"
            } else if let selected {
                note = "设备当前采样率  " + hz(selected.rate) + "  ·  播放后查看实际路径"
            } else {
                note = "播放后可查看实际传输格式和采样率。"
            }
            return
        }
        let mode = player.realHog ? "独占" : "共享"
        let resampled = !dsd && abs((song?.rate ?? 0) - rate) > 0.1
        title = player.buffering ? "正在缓冲" : (direct ? "DSD 直通" : (dsd ? "DSD → PCM" : "PCM"))
        if player.usesInteger {
            processing = "整数 PCM · 原精度"
            level = "已旁路 · 请用耳放调节"
            stream = mode + " · " + hz(rate) + " · \(player.engine.live?.bits ?? 0) 位"
            verification = "端到端未验证"
            note = "主机已校验物理和虚拟整数格式。无重采样和响度调整。"
        } else if direct {
            processing = "DoP 封装 · 保留 DSD 数据"
            level = "已旁路 · 请用硬件调节"
            stream = mode + " · 载波 " + hz(rate)
            verification = "端到端未验证"
            note = "主机已校验 DoP 格式。请确认设备识别到 DSD 输入。"
        } else {
            processing = (dsd ? "DSD 转 PCM" : (resampled ? "重采样" : "采样率匹配")) + " · 32 位浮点"
            level =
                settings.gain > 0
                ? percent + String(format: "  ·  %.2f dB", 20 * log10(Double(settings.gain))) : percent
            stream = mode + " · PCM " + hz(rate)
            if (player.engine.live?.gain ?? 1) != 1 {
                verification = "音频已处理"
                note = "正在应用响度增益。请在实时播放诊断中查看增益值。"
            } else if dsd || resampled || settings.gain != 1 {
                verification = "音频已处理"
                if dsd {
                    note = "当前已将 DSD 解码为 PCM。直通需单独开启。"
                } else if resampled {
                    if !player.realHog {
                        note = "共享输出使用设备当前采样率。"
                    } else if !settings.match {
                        note = "跟随歌曲采样率已关闭，音频已重采样。"
                    } else {
                        note = "设备未能匹配音源采样率，音频已重采样。"
                    }
                } else {
                    note = "听屿正在调节 PCM 音量，输出样本可能已改变。"
                }
            } else {
                verification = "端到端未验证"
                note = player.realHog ? "采样率匹配，增益为零分贝。无法回读设备端数据。" : "共享输出可能经过系统混音或音量处理。"
            }
        }
    }
}

/// Read-only: no hog, no rate switch and no audio output. Test the same
/// header and first frames used by the player, not just a file extension.
enum DoPPreflight {
    static func inspect(_ track: Track, uid: String) throws -> (DoPFormat, OutputDevice?) {
        let reader = try DoPReader(path: track.path, offset: track.start)
        var samples = [UInt16](repeating: 0, count: 2048)
        guard abs(reader.rate * 16 - track.rate) < 0.1, try reader.read(&samples, frames: 1024) > 0 else {
            throw NSError(domain: "Tingyu.DSD", code: 1, userInfo: [NSLocalizedDescriptionKey: "文件信息已变化，请刷新曲库。"])
        }
        let selected = uid.isEmpty ? nil : AudioEngine.devices().first { $0.uid == uid }
        return (reader.format, selected)
    }

    static func report(_ format: DoPFormat, device: OutputDevice?, settings: Settings) -> String {
        let source = "双声道 \(format.label) 需要 \(hz(format.carrierRate)) 载波。\n"
        guard !settings.uid.isEmpty else { return source + "请在音频输出中直接选中支持 DoP 的 USB 设备。" }
        guard let device else { return source + "所选设备未连接。" }
        guard device.dopFormats.contains(format) else {
            let available = device.hasDoPCarrier ? "可用载波对应 \(device.dopLevels)。" : ""
            return source + "“\(device.name)”未提供所需的 USB 整数载波。" + available + "可关闭直通后转为 PCM 播放。"
        }
        let mode = settings.dop ? "播放时会核验独占和设备格式。" : "当前直通关闭，播放时将转换为 PCM。"
        return source + "“\(device.name)”提供该整数载波。请另行确认设备支持 DoP。" + mode
    }
}
extension Player {
    func inspectDoP(_ track: Track) {
        guard library.canAccess(track.path) else { message("请先重新连接原来的 NAS 共享。"); return }
        guard !checkingDSD else {
            message("正在检查直通条件…")
            return
        }
        checkingDSD = true
        let uid = prefs.uid
        message("正在读取音源与设备支持的传输格式…", seconds: 1.5)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try DoPPreflight.inspect(track, uid: uid) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingDSD = false
                guard self.prefs.uid == uid else {
                    self.message("输出设备已切换，请重新检查。")
                    return
                }
                let alert = NSAlert()
                alert.messageText = "DSD 直通检查"
                var report = "\(track.title) · \(track.pretty)\n\n"
                switch result {
                case .failure(let error): report += error.localizedDescription
                case .success(let (format, device)):
                    report += DoPPreflight.report(format, device: device, settings: self.prefs)
                }
                alert.informativeText = report + "\n\n检查过程不播放声音。实际识别结果请以设备显示的输入格式为准。"
                alert.addButton(withTitle: "知道了")
                alert.beginSheetModal(for: self.window)
            }
        }
    }
}
