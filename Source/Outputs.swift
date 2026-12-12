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
        alert.messageText = playback ? "准备好用 DX5 II 播放 DSD 了吗？" : "为 DX5 II 开启 DSD 直通？"
        let mode = playback ? "播放时请用耳放调节音量。" : "开启直通会同时开启独占输出。"
        alert.informativeText = """
            请先摘下耳机，把 SA-2 耳放的音量调到最低。直通时听屿的音量和静音都不起作用，声音可能突然变大。

            \(mode)播放后确认 DX5 II 面板显示 DSD，再逐渐调高音量。如果显示 PCM 或听到杂音，请立即暂停。
            """
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        alert.addButton(withTitle: playback ? "已调低音量，播放" : "已调低音量，开启")
        return alert.runModal() == .alertSecondButtonReturn
    }

    #if DEBUG
        func testOutputPanel() -> NSViewController {
            let panel = OutputPanel(player: self)
            panel.loadTestDevice()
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
    private let surface = Surface(frame: R(x: 0, y: 0, width: 352, height: 456))
    private let picker = NSPopUpButton(frame: R(x: 108, y: 66, width: 226, height: 28), pullsDown: false)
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
        func loadTestDevice() {
            guard let player else { return }
            _ = view
            defaultID = player.prefs.uid.isEmpty ? "test.dx5" : player.prefs.uid
            devices = [
                OutputDevice(
                    uid: defaultID, name: "DX5 II", rates: [44100, 96000, 176400, 352800, 705600],
                    rate: player.actualRate > 0 ? player.actualRate : 44100, supportsDoP: true)
            ]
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
        close.frame = R(x: 309, y: 15, width: 25, height: 25)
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
            button.frame = R(x: 21, y: y, width: 310, height: 46)
            button.setButtonType(.toggle)
            button.isBordered = false
            button.title = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(changeMode(_:))
            surface.addSubview(button)
        }
        addSwitch(exclusive, "独占输出", 107)
        addSwitch(match, "跟随歌曲采样率", 161)
        addSwitch(dop, "DSD 直通（DoP）", 215)
        updateMode()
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
    private func canEnableDoP(_ uid: String) -> Bool {
        !uid.isEmpty && device(uid)?.supportsDoP == true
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
        let supported = canEnableDoP(prefs.uid)
        // Leave the off action available when the selected DAC is unplugged.
        dop.isEnabled = prefs.dop || (supported && prefs.gain > 0)
        dop.state = prefs.dop ? .on : .off
        if supported && prefs.gain == 0 {
            dop.detail = "请先暂停播放并取消听屿静音，再使用直通。"
        } else if prefs.dop {
            dop.detail = "直通时听屿的音量和静音无效，请用耳放调节。"
        } else if !ready {
            dop.detail = "正在检查输出设备…"
        } else if !supported {
            dop.detail = "请在上方选择通过 USB 连接的 DX5 II。"
        } else {
            dop.detail = "支持双声道 DSD64、DSD128 和 DSD256。"
        }
        surface.needsDisplay = true
    }
    private func apply(_ player: Player, _ change: (inout Settings) -> Void) {
        if player.playing {
            player.pause()
            pausedForChange = true
            player.message("输出设置已更改，按播放键继续。")
        }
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
        let name = uid.isEmpty ? "" : item.title
        apply(player) {
            $0.uid = uid
            $0.name = name
            $0.dop = false
        }
        picker.toolTip = item.title
    }
    private func confirmDoP(_ player: Player) {
        let uid = player.prefs.uid
        dop.state = .off
        guard canEnableDoP(uid), player.prefs.gain > 0 else {
            updateMode()
            return
        }
        player.pause()
        dismissPanel()
        guard player.confirmDoPVolume() else { return }
        // Recheck the device after the alert; the user may have unplugged it.
        DispatchQueue.global(qos: .userInitiated).async {
            let available = AudioEngine.devices().contains { $0.uid == uid && $0.supportsDoP }
            DispatchQueue.main.async {
                guard let player = self.player, player.prefs.uid == uid else { return }
                guard available else {
                    player.message("DX5 II 已断开或不支持直通，未开启 DoP。")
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
                player.message("已开启 DSD 直通。请用耳放调节音量。")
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
        let active = player.playing && !player.starting && player.actualRate > 0
        let selected = device(player.prefs.uid)
        let unavailable = ready && selected == nil && !active
        let song = player.now
        let dsd = song?.isDSD == true
        let matching = active && !dsd && abs(player.actualRate - (song?.rate ?? 0)) < 0.1
        let w = view.bounds.width
        (dark ? rgb(0x262629, 0.86) : rgb(0xF9F9FB, 0.80)).setFill()
        view.bounds.fill()
        icon("waveform", R(x: 20, y: 15, width: 20, height: 25), 15, accent, .semibold)
        label("输出设置", R(x: 48, y: 15, width: 170, height: 25), 15, ink, .semibold)
        for y: CGFloat in [54, 275, 412] { box(R(x: 20, y: y, width: w - 40, height: 0.7), 0, edge) }
        label("输出设备", R(x: 21, y: 67, width: 80, height: 26), 13, ink, .medium)
        func row(_ key: String, _ value: String, _ y: CGFloat, _ color: Color = ink) {
            label(key, R(x: 21, y: y, width: 78, height: 24), 12, pale)
            label(value, R(x: 100, y: y, width: w - 121, height: 24), 12, color, .medium, .right)
        }
        let name = active ? player.deviceName : (selected?.name ?? (unavailable ? "未连接" : "—"))
        let mode = active ? (player.realHog ? " · 独占" : " · 共享") : ""
        row(active ? "正在使用" : "所选设备", name + mode, 284, unavailable ? .systemOrange : ink)
        row("源文件", song?.pretty ?? "—", 316)
        let waiting = player.starting ? "正在准备…" : (song == nil ? "未播放" : "已暂停")
        if active && player.dopActive {
            row("实际输出", "DSD 直通（DoP）", 348, linkBlue)
            row("载波采样率", hz(player.actualRate), 380)
        } else {
            row("实际输出", active ? "PCM · " + hz(player.actualRate) : waiting, 348, active ? ink : pale)
            let rate = active ? (dsd ? "DSD 转 PCM" : (matching ? "匹配" : "已重采样")) : "—"
            row("采样率", rate, 380, matching ? linkBlue : (active ? ink : pale))
        }
        let hint: String
        if unavailable {
            hint = "请重新连接设备或选择其他输出。"
        } else if active && player.dopActive {
            hint = "DX5 II 面板应显示 DSD，请用耳放调节音量。"
        } else if player.usesDoP {
            hint = player.prefs.gain == 0 ? "已静音，DSD 直通暂不可用。" : "请先调低耳放音量，再播放 DSD。"
        } else if pausedForChange && !player.playing {
            hint = "已暂停。确认设备和音量后，按播放键继续。"
        } else if dsd {
            hint = "DSD 文件将解码为 PCM 输出。"
        } else if active {
            hint = "更改输出设备或模式时，音乐会暂停。"
        } else if let d = selected {
            hint = "设备当前采样率  " + hz(d.rate)
        } else {
            hint = "播放后可查看实际输出格式。"
        }
        label(hint, R(x: 16, y: 420, width: w - 32, height: 25), 11.5, pale, .regular, .center)
    }
}
