import Cocoa

extension Player {
    func applicationDidFinishLaunching(_ notice: Notification) {
        try? FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        if let state = try? recordStore.read() {
            prefs = state
        } else if let dx = AudioEngine.devices().first(where: { $0.name.uppercased().contains("DX5") }) {
            prefs.uid = dx.uid
            prefs.name = dx.name
        }
        prefs.gain = max(0, min(1, prefs.gain))
        if prefs.uid.isEmpty || !prefs.exclusive { prefs.dop = false }
        prefs.loop = max(0, min(2, prefs.loop))
        prefs.sort = max(0, min(sorts.count - 1, prefs.sort))
        prefs.style = max(0, min(2, prefs.style))
        prefs.seconds = max(0, prefs.seconds)
        engine.volume = prefs.gain
        applyAppearance()
        photos = ["Amber", "Blue", "Sunset"].compactMap { n in
            Bundle.main.url(forResource: n, withExtension: "jpg").flatMap { NSImage(contentsOf: $0) }
        }
        makeMenu()
        let maxSize = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1300, height: 900)
        let w = min(maxSize.width - 40, 1210)
        let h = min(maxSize.height - 32, 822)
        window = NSWindow(
            contentRect: R(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.title = "听屿"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 940, height: 620)
        root.frame = R(origin: .zero, size: window.frame.size)
        root.autoresizingMask = [.width, .height]
        window.contentView = root
        window.center()
        window.delegate = self
        for v in [rail, scroll, tree, bar, search, timeView] as [NSView] { root.addSubview(v) }
        root.dragWindow = true
        bar.dragWindow = true
        timeView.wantsLayer = true
        timeView.paint = { [weak self] c in self?.drawTime(c) }
        root.registerForDraggedTypes([.fileURL])
        root.dropFiles = { [weak self] urls in self?.add(urls) }
        root.paint = { [weak self] c in self?.background(c) }
        side.paint = { [weak self] c in self?.paintSide(c) }
        page.paint = { [weak self] c in self?.paintPage(c) }
        folders.paint = { [weak self] c in self?.paintFolders(c) }
        bar.paint = { [weak self] c in self?.transport(c) }
        search.placeholderString = "搜索"
        search.toolTip = "搜索歌名、专辑或艺人，支持拼音和首字母  ⌘F"
        search.setAccessibilityLabel("搜索曲库")
        search.controlSize = .large
        search.font = .systemFont(ofSize: 13)
        search.delegate = self
        search.focusRingType = .none
        library.changed = { [weak self] in self?.rescan() }
        engine.nextTrack = { [weak self] in self?.queueNext() }
        engine.onTransition = { [weak self] t in
            guard let s = self else { return }
            s.joinPlayCount(t)
            if s.prefs.loop != 2 || s.now?.id != t.id {
                s.consumePriority()
                s.rememberCurrent()
                let wrap = s.cursor + 1 >= s.queue.count
                if wrap && s.prefs.shuffle { s.wrapQueue() }
                let i = wrap ? 0 : s.cursor + 1
                if s.queue.indices.contains(i), s.queue[i].id == t.id {
                    s.cursor = i
                } else if let k = s.queue.firstIndex(where: { $0.id == t.id }) {
                    s.cursor = k
                } else {
                    s.pause()
                    return
                }
            }
            s.preview = nil
            s.position = 0
            s.started(t)
        }
        engine.onBuffering = { [weak self] waiting in
            self?.buffering = waiting
            self?.redraw()
        }
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
            [weak self] _ in
            guard let self else { return }
            self.pause()
            self.strictDevice = nil
            self.dopConfirmed = false
            self.save(true)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            _ = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                self?.updateNASStatus()
                self?.redraw()
            }
        }
        #if DEBUG
            if ProcessInfo.processInfo.environment["TINGYU_TEST"] == nil { setupMedia() }
        #else
            setupMedia()
        #endif
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let s = self, NSApp.keyWindow === s.window, !(s.window.firstResponder is NSTextView) else { return e }
            if e.keyCode == 0 && e.modifierFlags.intersection([.command,.control,.option]) == .command,
               !s.albums, !s.onPeople, !s.full, !s.mini {
                s.selectedRows = IndexSet(integersIn: s.selected.indices)
                s.page.needsDisplay = true
                return nil
            }
            guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            switch e.keyCode {
            case 49: s.toggle()
            case 123: s.seek(s.elapsed - 5)
            case 124: s.seek(s.elapsed + 5)
            case 126: s.gain(Double(s.prefs.gain) + 0.03)
            case 125: s.gain(Double(s.prefs.gain) - 0.03)
            case 53:
                if !s.selectedRows.isEmpty { s.selectedRows = []; s.page.needsDisplay = true } else { s.back() }
            default: return e
            }
            return nil
        }
        #if DEBUG
            if ProcessInfo.processInfo.environment["TINGYU_TEST"] == nil { window.makeKeyAndOrderFront(nil) }
        #else
            window.makeKeyAndOrderFront(nil)
        #endif
        window.makeFirstResponder(nil)
        layout()
        updateNASStatus()
        library.load()
        if recordStore.unavailable { message("歌曲身份记录无法读取，请从备份还原。已保留歌单和本地资料。", seconds: 12) }
        #if DEBUG
            if testing() { return }
        #endif
        NSApp.activate(ignoringOtherApps: true)
    }
    func back() {
        if mini {
            toggleMini()
        } else if full {
            full = false
            layout()
        } else if detail != nil {
            detail = nil
            layout()
            scroll.contentView.scroll(to: albumScroll)
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if section == 2 && artistID != nil {
            if quality != .any { applyQuality(.any) } else { returnToPeople() }
        } else if section == 7 {
            navigate(previous)
        } else if !query.isEmpty {
            query = ""
            search.stringValue = ""
            recompute(top: true)
        } else if quality != .any {
            applyQuality(.any)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        samplePlayCount()
        save(true)
        library.cancel()
        analysis?.cancel()
        engine.shutdown()
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        add(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }
    func applyAppearance() {
        NSApp.appearance = prefs.style == 0 ? nil : NSAppearance(named: prefs.style == 1 ? .aqua : .darkAqua)
        redraw()
    }
    func makeMenu() {
        let m = NSMenu()
        func group(_ title: String) -> NSMenu {
            let sub = NSMenu(title: title)
            m.sub(title, sub)
            sub.title = title
            return sub
        }
        let a = group("听屿")
        a.option("关于听屿") { NSApp.orderFrontStandardAboutPanel(nil) }
        a.option("音频输出…", false, ",") { self.outputs() }
        a.sep()
        a.option("隐藏听屿", false, "h") { NSApp.hide(nil) }
        a.option("退出听屿", false, "q") { NSApp.terminate(nil) }
        let f = group("曲库")
        f.option("添加音乐…", false, "o") { self.addFiles() }
        f.option("添加 NAS 文件夹…") { self.addNAS() }
        f.option("添加三首试听曲") { self.demo() }
        f.option("刷新曲库", false, "r") { self.library.refresh() }
        f.option("新建播放列表…", false, "n") { self.newList() }
        f.option("导入 M3U / M3U8…") { self.importM3U() }
        f.option("导出当前列表为 M3U / M3U8…") { self.exportM3U(self.selected, self.title) }
        f.option("新建智能歌单…") { self.smartEditor() }
        f.sep()
        f.option("曲库工具…") { self.libraryTools().show() }
        f.option("备份曲库…") { self.exportLibraryBackup() }
        f.option("还原曲库…") { self.restoreLibraryBackup() }
        f.sep()
        f.option("关闭窗口", false, "w") { self.window.performClose(nil) }
        let e = group("编辑")
        for (name, key, sel) in [
            ("撤销", "z", "undo:"), ("剪切", "x", "cut:"), ("复制", "c", "copy:"), ("粘贴", "v", "paste:"),
            ("全选", "a", "selectAll:"),
        ] {
            e.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
        }
        e.option("搜索", false, "f") {
            if self.mini { self.toggleMini() }
            self.full = false
            self.sidebar = true
            self.layout()
            self.window.makeFirstResponder(self.search)
            self.search.selectText(nil)
        }
        let p = group("播放")
        p.option("等响对比 · 切换 A/B", false, "b") { self.switchComparison() }
        p.option("退出等响对比") { self.restoreComparison() }
        p.option("专业音频…") { self.audioMenu().show() }
        p.option("实时播放诊断…") { self.showDiagnostics() }
        p.sep()
        p.option("播放或暂停") { self.toggle() }
        p.option("上一首", false, "\u{F702}") { self.prev() }
        p.option("下一首", false, "\u{F703}") { self.next() }
        p.option("喜欢或取消喜欢", false, "l") { if let t = self.now { self.like(t) } }
        p.option("清空队列…") { self.clearQueue() }
        p.option("播放队列", false, "j") { self.showQueue() }
        let view = group("显示")
        view.option("正在播放", false, "p") { self.toggleFull() }
        view.option("切换迷你模式", false, "m") { self.toggleMini() }.keyEquivalentModifierMask = [.command, .shift]
        view.option("显示或隐藏边栏", false, "s") {
            self.sidebar.toggle()
            self.layout()
        }.keyEquivalentModifierMask = [.command, .control]
        view.option("最小化", false, "m") { self.window.miniaturize(nil) }
        view.option("进入或退出全屏幕", false, "f") { self.window.toggleFullScreen(nil) }.keyEquivalentModifierMask = [
            .control, .command,
        ]
        NSApp.mainMenu = m
    }
    func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加到曲库"
        panel.message = "选择音乐文件或文件夹。听屿只读取原文件，封面与索引保存在这台 Mac 上。"
        panel.beginSheetModal(for: window) { [weak self] result in if result == .OK { self?.add(panel.urls) } }
    }
    func add(_ urls: [URL]) {
        if mini { toggleMini() }
        let lists = urls.filter { ["m3u","m3u8"].contains($0.pathExtension.lowercased()) }
        let sources = urls.filter { !["m3u","m3u8"].contains($0.pathExtension.lowercased()) }
        if !lists.isEmpty {
            if !sources.isEmpty || pendingRestore || library.scanning { pendingPlaylists += lists }
            else { for url in lists { readPlaylist(url) } }
        }
        guard !sources.isEmpty else { return }
        navigate(1)
        library.add(sources)
        updateNASStatus()
    }
    func demo() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Demo") else { return }
        let local = demoRoot
        do {
            if !FileManager.default.fileExists(atPath: local.path) {
                try FileManager.default.copyItem(at: folder, to: local)
            }
            add([local])
            message("试听曲已添加到本机 · 点击专辑查看歌曲")
        } catch { message("无法添加试听曲，请检查本机剩余空间。") }
    }
    func toggleFull() {
        if mini {
            toggleMini()
            return
        }
        guard now != nil else {
            message("先选择一首歌曲")
            return
        }
        full.toggle()
        layout()
    }
    func showQueue() {
        if mini { toggleMini() }
        if section == 7 && !full { navigate(previous) } else { navigate(7) }
    }
    func toggleMini() {
        if window.styleMask.contains(.fullScreen) {
            message("请先退出全屏幕")
            return
        }
        mini.toggle()
        if mini {
            normalFrame = window.frame
            window.minSize = NSSize(width: 605, height: 98)
            window.maxSize = NSSize(width: 950, height: 98)
            window.level = .floating
            window.setFrame(R(x: normalFrame.midX - 325, y: normalFrame.midY - 49, width: 650, height: 98), display: true)
        } else {
            window.maxSize = NSSize(width: 32000, height: 32000)
            window.minSize = NSSize(width: 940, height: 620)
            window.level = .normal
            window.setFrame(normalFrame, display: true)
        }
        layout()
    }
    func windowDidResize(_ notification: Notification) { layout() }
    func windowDidBecomeMain(_ notification: Notification) { updateSidebarState() }
    func windowDidResignMain(_ notification: Notification) { updateSidebarState() }
    func updateSidebarState() {
        side.needsDisplay = true
        search.needsDisplay = true
        root.needsDisplay = true
    }
    func redraw() {
        if window != nil { positionTime() }
        refreshVolumePopover()
        for v in [root, side, page, folders, bar, timeView] { v.needsDisplay = true }
    }
    var left: CGFloat { sidebar ? 234 : 34 }
    var treeW: CGFloat { section == 4 && !library.tracks.isEmpty ? 214 : 0 }
    var gap: CGFloat { 20 }
    var cols: Int { max(2, Int((page.bounds.width + gap) / 222)) }
    var tile: CGFloat { floor((page.bounds.width - CGFloat(cols - 1) * gap) / CGFloat(cols)) }
    var rowTop: CGFloat { onProfile ? profileTop + 32 : (detail != nil || treeW > 0 ? 194 : 32) }
    var welcome: Bool { library.tracks.isEmpty && section <= 4 && query.isEmpty }
    func layout() {
        guard window != nil else { return }
        volumePopover?.close()
        let w = root.bounds.width
        let h = root.bounds.height
        if now == nil { full = false }
        let normal = !mini && !full
        rail.isHidden = !normal || !sidebar
        search.isHidden = rail.isHidden
        scroll.isHidden = !normal
        tree.isHidden = !normal || treeW == 0
        bar.isHidden = full && !mini
        if normal {
            search.frame = R(x: 10, y: 52, width: 180, height: 32)
            rail.frame = R(x: 8, y: 100, width: 184, height: max(1, h - 213))
            side.frame = R(
                x: 0, y: 0, width: 184, height: max(rail.bounds.height, 344 + CGFloat(max(prefs.lists.count, 1)) * 32))
            let sy: CGFloat = 112
            let sh = max(1, h - sy - 86)
            tree.frame = R(x: left, y: sy, width: max(1, treeW - 20), height: sh)
            folders.frame = R(x: 0, y: 0, width: tree.frame.width, height: max(sh, 43 + CGFloat(catalog.tree.count) * 35))
            scroll.frame = R(x: left + treeW, y: sy, width: max(1, w - left - treeW - 34), height: sh)
            page.setFrameSize(NSSize(width: scroll.frame.width, height: max(page.frame.height, sh)))
            let lines = CGFloat((catalog.albums.count + cols - 1) / cols)
            let ph: CGFloat
            if onPeople { ph = peopleHeight }
            else if albums { ph = lines * (tile + 79) + 8 + (onProfile ? profileTop : 0) }
            else { ph = rowTop + CGFloat(selected.count) * 52 + discHeaderHeight + 12 }
            page.setFrameSize(NSSize(width: scroll.frame.width, height: max(sh, ph)))
        }
        if mini {
            bar.frame = root.bounds
        } else {
            let bw = min(w - left - 22, 1080)
            bar.frame = R(x: left + (w - left - 34 - bw) / 2, y: h - 85, width: bw, height: 78)
        }
        redraw()
    }
    func tick() { timeView.needsDisplay = true }
}
#if DEBUG
    _ = began
#endif
let app = NSApplication.shared
let player = Player()
app.setActivationPolicy(.regular)
app.delegate = player
app.run()
