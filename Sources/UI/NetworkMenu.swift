import AppKit

extension Player {
    func updateNASStatus() {
        let settings = library.network
        let mounts = NAS.mounts
        onlineShares = settings.shares.keys.filter { settings.state($0, in: mounts) == .online }.count
    }
    var nasStatus: String {
        if connecting { return "正在连接…" }
        let settings = library.network
        let count = settings.protected.count
        if count == 0 { return "添加文件夹…" }
        if settings.shares.isEmpty { return "请重新选择文件夹" }
        if count == 1 { return onlineShares == 0 ? "未连接" : "已连接" }
        return "\(onlineShares)/\(count) 个共享已连接"
    }

    func addNAS() {
        guard !connecting else { return }
        let alert = NSAlert()
        alert.messageText = "添加 NAS 文件夹"
        alert.informativeText = "已在访达连接？直接选择文件夹。也可以输入 SMB 地址，连接后再选择要加入曲库的目录。请在系统登录窗口输入账号和密码。"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        input.placeholderString = "smb://服务器或 IP/共享名/子目录"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: "选择文件夹…")
        alert.addButton(withTitle: "取消")
        while alert.runModal() == .alertFirstButtonReturn {
            let address = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if address.isEmpty { chooseNASFolder(); return }
            guard let target = NAS.destination(address) else {
                alert.informativeText = "请输入 smb://服务器/共享名，可附带子目录。地址中请勿填写账号或密码。"
                continue
            }
            connecting = true
            redraw()
            NAS.connect(target.share, interactive: true) { [weak self] path in
                guard let self else { return }
                self.connecting = false
                self.redraw()
                guard let path else {
                    self.message("未能连接共享。请在访达按 ⌘K 连接，再选择文件夹。", seconds: 8)
                    return
                }
                let volume = URL(fileURLWithPath: path, isDirectory: true)
                self.chooseNASFolder(volume.appendingPathComponent(target.subfolder, isDirectory: true))
            }
            return
        }
    }

    private func chooseNASFolder(_ start: URL? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加到曲库"
        panel.message = "选择网络共享或其中的文件夹。只扫描选中的目录及其子目录。"
        panel.directoryURL = start ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK else { return }
            let table = NAS.mounts
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                guard table.volume(for: path) != nil else {
                    self.message("未识别到网络共享。请先在访达连接，或用 ⌘O 添加普通文件夹。", seconds: 8)
                    return
                }
                if let volume = self.library.network.volume(for: path),
                    self.library.network.state(volume, in: table) == .conflict {
                    self.message("挂载位置已由其他共享使用，请检查原来的音乐来源。", seconds: 8)
                    return
                }
            }
            self.add(panel.urls)
        }
    }

    func networkMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = library.network
        let mounts = NAS.mounts
        menu.option("添加 NAS 文件夹…") { self.addNAS() }
        for volume in settings.protected.sorted() {
            guard let share = settings.shares[volume] else {
                menu.option("重新选择文件夹… · " + volume) { self.addNAS() }
                continue
            }
            let state = settings.state(volume, in: mounts)
            let status: String
            switch state {
            case .online: status = "已连接"
            case .absent: status = share.scheme == "smb" ? "离线" : "请在访达连接"
            case .conflict: status = "挂载位置冲突 · 保留原曲库"
            case .unknown: status = "暂不可用"
            }
            let roots = library.roots.filter { settings.volume(for: $0) == volume }
            menu.option(share.label + " · " + status).toolTip = roots.joined(separator: "\n")
            if !library.reconnecting && ((state == .absent && share.scheme == "smb")
                || (state == .online && !library.offline.isDisjoint(with: roots))) {
                menu.option(state == .online ? "重新扫描曲库" : "立即重试连接") { [weak self] in
                    self?.library.retryNAS(volume) { [weak self] note in self?.message(note, seconds: 6) }
                }
            }
        }
        if library.reconnecting { menu.option("正在重连…") }
        menu.sep()
        let reconnect = menu.option("空闲时自动重连 SMB 共享", settings.reconnect) {
            self.library.setAutoReconnect(!settings.reconnect)
            self.message(self.library.network.reconnect ? "静默重连已开启，卸载后等待 10 分钟。" : "已关闭自动重连。")
        }
        reconnect.isEnabled = !settings.reconnectable.isEmpty
        reconnect.toolTip = "仅尝试已添加的 SMB 共享，不弹出登录窗口，也不会自动播放。"
        menu.sep()
        menu.option("定时刷新所有音乐来源")
        let titles = [0: "仅手动刷新", 15: "每 15 分钟", 60: "每小时", 240: "每 4 小时"]
        for minutes in NASOptions.intervals {
            let item = menu.option(titles[minutes] ?? "", settings.minutes == minutes) {
                self.library.setScanMinutes(minutes)
                self.message(minutes == 0 ? "定时刷新已关闭。" : "将在空闲时检查新歌，播放中暂缓扫描。")
            }
            item.isEnabled = !library.roots.isEmpty
        }
        return menu
    }
}
