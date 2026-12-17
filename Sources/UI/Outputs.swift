import Cocoa

extension Player {
    func outputs() {
        if let old = outputPopover, old.isShown {
            old.performClose(nil)
            return
        }
        guard let anchor = window?.contentView, anchor.window != nil else { return }
        let panel = NSPopover()
        outputPopover = panel
        panel.behavior = .transient
        panel.appearance = window.appearance ?? NSApp.appearance
        panel.contentViewController = OutputPanel(player: self)
        let bounds = anchor.bounds
        let x = max(18, bar.frame.maxX - 160)
        let offset = mini ? bounds.height - 6 : 75
        let y = anchor.isFlipped ? bounds.maxY - offset : bounds.minY + offset
        let area = R(x: x - 13, y: y - 4, width: 26, height: 8)
        panel.show(relativeTo: area, of: anchor, preferredEdge: anchor.isFlipped ? .minY : .maxY)
    }

    func confirmDoPVolume() -> Bool {
        let playback = prefs.dop
        let alert = NSAlert()
        alert.alertStyle = .warning
        let name = prefs.name.isEmpty ? "所选 USB 设备" : prefs.name
        alert.messageText = playback ? "用“\(name)”直通播放 DSD？" : "为“\(name)”开启 DSD 直通？"
        let mode = playback ? "" : "开启直通会同时开启独占输出。"
        alert.informativeText = """
            请确认设备支持 DoP。Mac 只能检查载波格式。如果设备把 DoP 当作 PCM 播放，可能产生噪声。

            先摘下耳机，将小尾巴或耳放的音量调到最低。直通时听屿的音量和静音都不起作用。\(mode)

            确认设备识别到 DSD 输入后再逐渐调高音量。如果持续显示 PCM 或听到杂音，请立即暂停。
            """
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        alert.addButton(withTitle: playback ? "已确认并调低音量，播放" : "已确认并调低音量，开启")
        return alert.runModal() == .alertSecondButtonReturn
    }

    #if DEBUG
        func testOutputPanel(_ device: OutputDevice) -> NSViewController {
            let panel = OutputPanel(player: self)
            panel.loadTestDevice(device)
            return panel
        }
    #endif
}

/// The whole row is a keyboard-accessible toggle with a blue indicator.
private final class OutputToggle: NSButton {
    var detail = "" {
        didSet {
            guard oldValue != detail else { return }
            setAccessibilityHelp(detail)
            needsDisplay = true
        }
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let w = bounds.width
        let tint = isEnabled ? ink : .disabledControlTextColor
        label(title, R(x: 0, y: 4, width: w - 48, height: 19), 13, tint, .medium)
        label(detail, R(x: 0, y: 24, width: w - 48, height: 18), 11, pale)
        let r = R(x: w - 35, y: 13, width: 35, height: 20)
        let fill = on ? accent : ink.withAlphaComponent(dark ? 0.23 : 0.17)
        box(r, 10, isEnabled ? fill : soft, edge)
        let knob = R(x: on ? r.maxX - 18 : r.minX + 2, y: r.minY + 2, width: 16, height: 16)
        box(knob, 8, .white.withAlphaComponent(isEnabled ? 1 : 0.55), nil, shadow: isEnabled ? 1.5 : 0)
        if isHighlighted { box(r, 10, .black.withAlphaComponent(0.12)) }
    }
}

private final class OutputPanel: NSViewController, NSMenuDelegate {
    private weak var player: Player?
    private let surface = Surface(frame: R(x: 0, y: 0, width: 368, height: 510))
    private let picker = NSPopUpButton(frame: R(x: 110, y: 54, width: 240, height: 28), pullsDown: false)
    private let exclusive = OutputToggle(), match = OutputToggle(), dop = OutputToggle()
    private var timer: Timer?
    private var updating = false, tracking = false, ready = false, pausedForChange = false
    private var devices = [OutputDevice]()
    private var defaultID = ""

    init(player: Player) {
        self.player = player
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    #if DEBUG
        func loadTestDevice(_ device: OutputDevice) {
            _ = view
            defaultID = device.uid
            devices = [device]
            ready = true
            updatePicker()
            updateMode()
        }
    #endif

    override func loadView() {
        view = surface
        surface.paint = { [weak self] view in self?.draw(view) }
        let close = NSButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")!,
            target: self, action: #selector(dismissPanel))
        close.frame = R(x: 325, y: 11, width: 25, height: 25)
        close.contentTintColor = .secondaryLabelColor
        close.isBordered = false
        close.toolTip = "关闭"
        close.keyEquivalent = "\u{1b}"
        surface.addSubview(close)

        picker.font = .systemFont(ofSize: 13, weight: .medium)
        picker.target = self
        picker.action = #selector(selectDevice)
        picker.autoenablesItems = false
        picker.menu?.delegate = self
        picker.cell?.lineBreakMode = .byTruncatingMiddle
        picker.setAccessibilityLabel("输出设备")
        picker.addItem(withTitle: "正在查找设备…")
        picker.isEnabled = false
        surface.addSubview(picker)

        func addSwitch(_ button: OutputToggle, _ title: String, _ y: CGFloat) {
            button.frame = R(x: 21, y: y, width: 326, height: 46)
            button.setButtonType(.toggle)
            button.isBordered = false
            button.title = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(changeMode(_:))
            surface.addSubview(button)
        }
        addSwitch(exclusive, "独占输出", 88)
        addSwitch(match, "跟随歌曲采样率", 136)
        addSwitch(dop, "DSD 直通（DoP）", 184)
        let info = NSButton(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: "如何核对音频信号路径")!,
                            target: self, action: #selector(explainPath))
        info.isBordered = false
        info.frame = R(x: 85, y: 245, width: 23, height: 23)
        info.contentTintColor = .secondaryLabelColor
        info.toolTip = "如何核对音频信号路径"
        surface.addSubview(info)
        updateMode()
    }

    @objc private func explainPath() {
        dismissPanel()
        let alert = NSAlert()
        alert.messageText = "如何核对信号路径"
        alert.informativeText = """
            听屿按输出设备记住独占、采样率跟随和软件音量。切换设备后要重新确认 DSD 直通。

            PCM 的「32 位浮点」是听屿内部的处理格式。即使独占、采样率匹配且软件增益为 0 dB，也无法据此确认设备收到的每一位都与原文件一致。

            DoP 用整数帧传送 DSD。听屿会检查独占、整数格式和载波采样率，无法回读 DAC 数据。列出的档位只表示 Mac 能提供相应载波。请确认设备支持 DoP，并在播放时核对设备的输入格式。若持续显示 PCM 或有杂音，请立即暂停。
            """
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.2
    }
    override func viewWillDisappear() {
        timer?.invalidate()
        timer = nil
        super.viewWillDisappear()
    }
    @objc private func dismissPanel() { player?.outputPopover?.performClose(nil) }
    func menuWillOpen(_ menu: NSMenu) { tracking = true }
    func menuDidClose(_ menu: NSMenu) { tracking = false }

    private func refresh() {
        guard !updating, !tracking else { return }
        updating = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let current = AudioEngine.devices()
            let uid = AudioEngine.defaultUID()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updating = false
                guard !self.tracking else { return }
                let changed =
                    !self.ready || self.defaultID != uid
                    || !self.devices.elementsEqual(current, by: { $0.uid == $1.uid && $0.name == $1.name })
                self.devices = current
                self.defaultID = uid
                self.ready = true
                if changed { self.updatePicker() }
                self.updateMode()
            }
        }
    }
    private func device(_ uid: String) -> OutputDevice? {
        devices.first { $0.uid == (uid.isEmpty ? defaultID : uid) }
    }
    private func updatePicker() {
        guard let prefs = player?.prefs, let menu = picker.menu else { return }
        menu.removeAllItems()
        func add(_ uid: String, _ name: String, enabled: Bool = true) {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.representedObject = uid
            item.isEnabled = enabled
            menu.addItem(item)
            if uid == prefs.uid { picker.select(item) }
        }
        add("", "系统默认" + (device("").map { " · " + $0.name } ?? ""))
        if !devices.isEmpty { menu.addItem(.separator()) }
        for d in devices { add(d.uid, d.name) }
        if !prefs.uid.isEmpty && device(prefs.uid) == nil {
            add(prefs.uid, (prefs.name.isEmpty ? "原设备" : prefs.name) + "（未连接）", enabled: false)
        }
        picker.isEnabled = true
        picker.toolTip = picker.selectedItem?.title
    }

    // The system default can switch to speakers at any time. DoP is opt-in
    // for one named USB device, even when the current default is that DAC.
    private func dopDevice(_ uid: String) -> OutputDevice? {
        guard !uid.isEmpty, let selected = device(uid), selected.hasDoPCarrier else { return nil }
        return selected
    }
    private func updateMode() {
        guard let prefs = player?.prefs else { return }
        exclusive.state = prefs.exclusive ? .on : .off
        exclusive.detail = prefs.dop ? "关闭独占也会关闭 DSD 直通。" : "播放时仅听屿可使用此设备，暂停后释放。"
        match.isEnabled = prefs.exclusive
        match.state = prefs.exclusive && prefs.match ? .on : .off
        if prefs.dop {
            match.detail = "只影响 PCM，直通时自动选择载波采样率。"
        } else {
            match.detail = prefs.exclusive ? "设备支持时自动切换，停止后恢复。" : "开启独占输出后可用。"
        }
        let candidate = dopDevice(prefs.uid)
        // Leave the off action available when the selected DAC is unplugged.
        dop.isEnabled = prefs.dop || (candidate != nil && prefs.gain > 0)
        dop.state = prefs.dop ? .on : .off
        if !ready {
            dop.detail = "正在检查输出设备…"
        } else if prefs.uid.isEmpty {
            dop.detail = "请在上方直接选中支持 DoP 的 USB 设备。"
        } else if let candidate {
            if prefs.gain == 0 {
                dop.detail = "请先暂停播放并取消听屿静音，再使用直通。"
            } else {
                dop.detail = (prefs.dop ? "直通时软件音量无效 · " : "可用载波 · ") + candidate.dopLevels
            }
        } else {
            dop.detail = device(prefs.uid) == nil ? "所选设备未连接。" : "未检测到可用的 USB 双声道整数载波。"
        }
        surface.needsDisplay = true
    }
    private func apply(_ player: Player, _ change: (inout Settings) -> Void) {
        if player.playing {
            player.pause()
            pausedForChange = true
            player.message("输出设置已更改，按播放键继续。")
        }
        player.strictDevice = nil
        change(&player.prefs)
        if !player.prefs.dop { player.dopConfirmed = false }
        player.save()
        player.redraw()
        updateMode()
    }
    @objc private func selectDevice() {
        guard let player, let item = picker.selectedItem, item.isEnabled,
            let uid = item.representedObject as? String, uid != player.prefs.uid
        else { return }
        // Never convert a missing explicit device into an empty (default) UID.
        guard uid.isEmpty || device(uid) != nil else {
            updatePicker()
            return
        }
        let name = uid.isEmpty ? "系统默认" : item.title
        let previous = player.prefs.uid
        let gain = player.prefs.gain
        var louder = false
        if let saved = player.prefs.outputProfiles?[uid]?.boundedGain, gain > 0, saved > gain {
            player.pause()
            dismissPanel()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "切换到“\(name)”时使用哪个音量？"
            alert.informativeText = "这台设备上次的听屿音量更高。若要恢复，请先摘下耳机并调低耳放音量。切换后保持暂停。"
            alert.addButton(withTitle: "保持当前音量 \(OutputPath.percent(gain))").keyEquivalent = "\r"
            alert.addButton(withTitle: "恢复至 \(OutputPath.percent(saved))")
            louder = alert.runModal() == .alertSecondButtonReturn
            guard player.prefs.uid == previous, player.prefs.gain == gain else { return }
        }
        apply(player) { $0.switchOutput(to: uid, name: name, allowLouder: louder) }
        player.engine.volume = player.prefs.gain
        player.message("已切换到\(name) · 听屿音量 \(OutputPath.percent(player.prefs.gain))")
        picker.toolTip = item.title
    }
    private func confirmDoP(_ player: Player) {
        let uid = player.prefs.uid
        dop.state = .off
        guard dopDevice(uid) != nil, player.prefs.gain > 0 else {
            updateMode()
            return
        }
        player.pause()
        dismissPanel()
        guard player.confirmDoPVolume() else { return }
        // Recheck the device after the alert; the user may have unplugged it.
        DispatchQueue.global(qos: .userInitiated).async {
            let available = AudioEngine.devices().contains { $0.uid == uid && $0.hasDoPCarrier }
            DispatchQueue.main.async {
                guard let player = self.player, player.prefs.uid == uid, !player.playing else { return }
                guard available else {
                    player.message("USB 设备已断开或载波不可用，未开启 DoP。")
                    return
                }
                guard player.prefs.gain > 0 else {
                    player.message("听屿已静音，未开启 DoP。")
                    return
                }
                player.dopConfirmed = true
                self.apply(player) {
                    $0.exclusive = true
                    $0.dop = true
                }
                player.message("已开启 DSD 直通。请用小尾巴或耳放调节音量。")
            }
        }
    }
    @objc private func changeMode(_ button: NSButton) {
        guard let player, button.isEnabled else { return }
        let value = button.state == .on
        if button === dop && value {
            confirmDoP(player)
            return
        }
        apply(player) {
            if button === exclusive {
                $0.exclusive = value
                if !value { $0.dop = false }
            } else if button === dop {
                $0.dop = false
            } else if $0.exclusive {
                $0.match = value
            }
        }
    }

    private func draw(_ view: Surface) {
        guard let player else { return }
        let selected = device(player.prefs.uid)
        let path = OutputPath(player, selected: selected, unavailable: ready && selected == nil,
                              pausedForChange: pausedForChange)
        let w = view.bounds.width
        (dark ? rgb(0x262629, 0.86) : rgb(0xF9F9FB, 0.80)).setFill()
        view.bounds.fill()
        icon("waveform", R(x: 20, y: 11, width: 20, height: 25), 15, accent, .semibold)
        label("输出设置", R(x: 48, y: 11, width: 122, height: 25), 15, ink, .semibold)
        label("按设备记忆", R(x: 183, y: 11, width: 128, height: 25), 11, pale, .regular, .right)
        for y: CGFloat in [46, 236, 448] { box(R(x: 20, y: y, width: w - 40, height: 0.7), 0, edge) }
        label("输出设备", R(x: 21, y: 55, width: 80, height: 26), 13, ink, .medium)
        label("信号路径", R(x: 21, y: 244, width: 65, height: 25), 14, ink, .semibold)
        let tint = path.active ? linkBlue : pale
        let tagWidth = width(path.title, 11.5, .medium) + 19
        let tag = R(x: w - 21 - tagWidth, y: 246, width: tagWidth, height: 21)
        if let b = player.engine.bufferStatus {
            let caption = b.retrying ? "正在重读" : (b.target > 0 ? String(format: "缓冲 %.1f / %.1f 秒", b.buffered, b.target) : "正在预读")
            label(caption, R(x: 112, y: 244, width: tag.minX-117, height: 25), 11, b.retrying ? .systemOrange : pale, .regular, .right)
        }
        box(tag, 10.5, path.active ? accent.withAlphaComponent(0.105) : soft)
        label(path.title, tag, 11.5, tint, .medium, .center)

        let rows = [
            ("music.note", "源文件", path.source),
            ("waveform.path", "音频处理", path.processing),
            (path.direct ? "lock.fill" : "speaker.wave.2", "软件音量", path.level),
            ("arrow.up.arrow.down", "实际传输", path.stream),
            ("hifispeaker", path.active ? "输出设备" : "所选设备", path.device)
        ]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(289 + i * 35)
            if i != rows.count - 1 {
                box(R(x: 31.5, y: y + 11, width: 1, height: 13), 0, edge)
            }
            icon(row.0, R(x: 21, y: y - 11, width: 22, height: 22), 13, tint)
            label(row.1, R(x: 52, y: y - 12, width: 66, height: 24), 12, pale)
            let color = path.active && (i == 1 || i == 3) ? linkBlue : ink
            label(row.2, R(x: 116, y: y - 12, width: w - 137, height: 24), 12.5, color, .medium, .right)
        }
        label("Bit-Perfect", R(x: 21, y: 455, width: 105, height: 23), 12, ink, .semibold)
        label(path.verification, R(x: 128, y: 455, width: w - 149, height: 23), 12, ink, .medium, .right)
        label(path.note, R(x: 21, y: 478, width: w - 42, height: 20), 11.5, pale)
    }
}
