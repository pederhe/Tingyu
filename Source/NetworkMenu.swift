import AppKit

extension Player {
    func networkMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = library.network
        let mounts = NAS.mounts
        let roots = settings.bound
        if roots.isEmpty {
            menu.option(settings.pending.isEmpty ? "请先添加NAS music" : "请在访达连接 storage 的 music 共享")
        } else {
            let online = roots.contains { mounts.state($0) == .online }
            let conflict = !online && roots.contains { mounts.state($0) == .conflict }
            menu.option(online ? "storage · music 已连接" : (conflict ? "挂载位置冲突 · 保留原曲库" : "storage · music 离线"))
            if library.reconnecting {
                menu.option("正在重连…")
            } else if !online || !roots.isDisjoint(with: library.offline) {
                menu.option("立即重试连接") { [weak self] in
                    self?.library.retryNAS { [weak self] note in self?.message(note, seconds: 6) }
                }
            }
        }
        let reconnect = menu.option("空闲时自动重连 NAS", settings.reconnect) {
            self.library.setAutoReconnect(!settings.reconnect)
            self.message(self.library.network.reconnect ? "静默重连已开启，卸载后等待 10 分钟。" : "已关闭自动重连。")
        }
        reconnect.isEnabled = !roots.isEmpty
        reconnect.toolTip = "仅尝试已添加的 storage/music，不弹出登录窗口，也不会自动播放。"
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
