import Cocoa

extension Player {
    func sources(at rect: R? = nil) {
        sourceMenu().show(relativeTo: rect, in: root)
    }

    private func sourceMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option("添加音乐…") { self.addFiles() }
        if connecting {
            menu.option("正在连接 NAS…")
        } else {
            menu.option("添加 NAS 文件夹…") { self.addNAS() }
        }
        menu.sub("NAS 与自动刷新", networkMenu())
        menu.option("添加试听曲") { self.demo() }

        if library.scanning || !library.roots.isEmpty {
            menu.sep()
            if library.scanning {
                menu.option("停止扫描") { self.library.cancel() }
            } else {
                menu.option("刷新曲库") { self.library.refresh() }
            }
        }
        if !library.roots.isEmpty {
            let removal = NSMenu()
            for path in library.roots {
                let title = (path as NSString).abbreviatingWithTildeInPath
                let offline = library.offline.contains(path) ? "  ·  离线" : ""
                let item = removal.option(title + offline) {
                    guard self.library.roots.contains(path) else { return }
                    guard
                        self.confirm(
                            "移除音乐来源？",
                            "\(path)\n\n仅从曲库移除此来源。电脑和 NAS 上的文件都会保留。",
                            "移除来源")
                    else { return }
                    if self.folder == path || self.folder.hasPrefix(path + "/") {
                        self.folder = ""
                    }
                    self.library.remove(path)
                }
                item.toolTip = path
            }
            menu.sub("移除音乐来源", removal)
        }
        if library.hiddenCount > 0 {
            menu.sep()
            menu.option("恢复隐藏的歌曲（\(library.hiddenCount)）") {
                self.library.restoreHidden()
                self.message("已恢复隐藏的歌曲")
            }
        }
        return menu
    }

    func settingsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.sub("专业音频", audioMenu())
        menu.option("音频输出…") { self.outputs() }
        menu.sub("曲库与来源", sourceMenu())
        menu.sub("曲库工具", libraryTools())
        menu.sub("NAS 与自动刷新", networkMenu())
        menu.sep()
        menu.option("新建智能歌单…") { self.smartEditor() }
        menu.option("备份曲库…") { self.exportLibraryBackup() }
        menu.option("还原曲库…") { self.restoreLibraryBackup() }
        menu.sep()
        let appearance = NSMenu()
        for (index, name) in ["跟随系统", "浅色", "深色"].enumerated() {
            appearance.option(name, prefs.style == index) {
                self.prefs.style = index
                self.applyAppearance()
                self.save()
            }
        }
        menu.sub("外观", appearance)
        menu.option(mini ? "退出迷你播放器" : "切换到迷你播放器") { self.toggleMini() }
        return menu
    }

    func songMenu(_ t: Track, _ row: Int = -1) {
        let menu = NSMenu()
        let songs = selected
        let fromRow = songs.indices.contains(row) && songs[row].id == t.id
        if fromRow { batchMenu(songs, row, menu) }
        if fromRow {
            menu.option("播放") {
                if self.section == 7 && songs.map(\.id) == self.prefs.queue { self.jumpQueue(row) }
                else { self.play(songs, row) }
            }
        } else if now?.id == t.id {
            menu.option(playing ? "暂停" : "播放") {
                if self.now?.id == t.id { self.toggle() }
            }
        } else {
            menu.option("播放") { self.play([t], 0) }
        }
        menu.option("下一首播放") { self.enqueue([t], next: true) }
        menu.option("添加到播放队列") { self.enqueue([t]) }

        if section == 7, fromRow, queue.indices.contains(row), queue[row].id == t.id, row != cursor {
            menu.sep()
            let original = prefs.queue
            if row > 0 {
                menu.option("上移") { self.changeQueue(row, .move(-1), original) }
            }
            if row + 1 < queue.count {
                menu.option("下移") { self.changeQueue(row, .move(1), original) }
            }
            menu.option("从播放队列移除") { self.changeQueue(row, .remove, original) }
        }
        menu.sep()
        menu.option(prefs.liked.contains(t.id) ? "取消喜欢" : "喜欢") { self.like(t) }
        menu.sub("添加到歌单", playlistMenu([t]))
        let listIndex = section - 8
        if fromRow, prefs.lists.indices.contains(listIndex), prefs.lists[listIndex].rule == nil {
            let name = prefs.lists[listIndex].name
            menu.option("从此歌单移除") {
                guard self.matchesList(listIndex, name) else { return }
                self.prefs.lists[listIndex].ids.removeAll { $0 == t.id }
                self.save()
                self.recompute()
                self.message("已从「\(name)」移除")
            }
        }
        menu.sep()
        menu.sub("歌曲评分", ratingMenu(t.id))
        menu.option("音频分析…") { self.measurements([t]) }
        menu.option("编辑歌曲资料…") { self.editTags([t]) }
        menu.option("校正整碟曲序…") { self.orderDisc(t) }
        if t.isDSD { menu.option("检查 DSD 直通条件…") { self.inspectDoP(t) } }
        menu.option("在访达中显示") { self.revealSong(t) }
        menu.option("在曲库中隐藏") {
            self.library.hide(t)
            self.message("歌曲已隐藏，可在「曲库与来源」中恢复")
        }
        menu.show()
    }

    func albumMenu(_ a: Album) {
        guard !a.songs.isEmpty else { return }
        let songs = section == 2 || !a.versions.isEmpty ? a.songs : a.songs.sorted(by: trackOrder)
        let menu = NSMenu()
        menu.option("播放全部") { self.play(songs, 0) }
        menu.option("接下来播放") { self.enqueue(songs, next: true) }
        menu.option("添加到播放队列") { self.enqueue(songs) }
        menu.sep()
        menu.sub("添加到歌单", playlistMenu(songs))
        menu.option("在访达中显示") { self.revealSong(a.first) }
        if a.edition != nil || songs.allSatisfy({ $0.albumID == a.first.albumID }) { albumCollection(a, menu) }
        menu.option("分析与版本对比…") { self.measurements(a.versions.isEmpty ? songs : a.versions.flatMap(\.songs)) }
        menu.option("编辑整版资料…") { self.editTags(songs) }
        menu.option("校正曲序…") { self.orderDisc(a.first) }
        organizationMenu(a, menu)
        menu.show()
    }

    func revealSong(_ t: Track) {
        if library.offline.contains(where: { $0 == t.path || t.path.hasPrefix($0 + "/") }) {
            message("音乐来源暂不可用，请重新连接后刷新曲库")
            return
        }
        guard library.canAccess(t.path) else { message("请先重新连接原来的 NAS 共享。"); return }
        let url = URL(fileURLWithPath: t.path, isDirectory: false)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private enum QueueEdit {
        case move(Int)
        case remove
    }

    // Duplicates are valid in a queue. Use the exact row and remap playback
    // indices without stopping or restarting the current audio stream.
    private func changeQueue(_ row: Int, _ edit: QueueEdit, _ original: [String]) {
        guard original == prefs.queue, queue.indices.contains(row), row != cursor else {
            message("播放队列已更新，请重新选择歌曲")
            return
        }
        var order = Array(queue.indices)
        switch edit {
        case .move(let offset):
            guard order.indices.contains(row + offset) else { return }
            order.swapAt(row, row + offset)
        case .remove: order.remove(at: row)
        }
        applyOrder(order)
    }

    func playlistMenu(_ songs: [Track]) -> NSMenu {
        let menu = NSMenu()
        menu.option("新建歌单…") { self.newList(songs) }
        if prefs.lists.contains(where: { $0.rule == nil }) { menu.sep() }
        for (index, list) in prefs.lists.enumerated() where list.rule == nil {
            let name = list.name
            if songs.count == 1, list.ids.contains(songs[0].id) {
                menu.option(name, true)
                continue
            }
            menu.option(name) {
                guard self.matchesList(index, name) else { return }
                var seen = Set(self.prefs.lists[index].ids)
                let newIDs = songs.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
                guard !newIDs.isEmpty else {
                    self.message("歌曲已在「\(name)」中")
                    return
                }
                self.prefs.lists[index].ids.append(contentsOf: newIDs)
                self.save()
                if self.section == 8 + index { self.recompute() }
                self.message("已将 \(newIDs.count) 首歌添加到「\(name)」")
            }
        }
        return menu
    }

    func newList(_ songs: [Track] = []) {
        guard let name = listName() else { return }
        var seen = Set<String>()
        let ids = songs.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        prefs.lists.append(ListInfo(name: name, ids: ids))
        save()
        if ids.isEmpty {
            navigate(8 + prefs.lists.count - 1)
        } else {
            layout()
            message("已将 \(ids.count) 首歌添加到新歌单「\(name)」")
        }
    }

    func editList(_ n: Int) {
        guard prefs.lists.indices.contains(n) else { return }
        let name = prefs.lists[n].name
        let menu = NSMenu()
        if prefs.lists[n].rule != nil {
            menu.option("编辑智能歌单…") { self.smartEditor(n) }
        } else {
            menu.option("拖动排序…") { self.reorder(n) }
        }
        menu.option("导出 M3U / M3U8…") {
            let entry = self.prefs.lists[n]
            let items = entry.rule?.select(self.catalog.byID, liked: self.prefs.liked, state: self.prefs)
                ?? entry.ids.compactMap { self.catalog.byID[$0] }
            self.exportM3U(items, name)
        }
        menu.option("重命名…") {
            guard self.matchesList(n, name), let updated = self.listName(n),
                self.matchesList(n, name)
            else { return }
            self.prefs.lists[n].name = updated
            self.save()
            self.layout()
        }
        menu.option("删除歌单…") {
            guard self.matchesList(n, name),
                self.confirm("删除歌单「\(name)」？", "歌曲会保留在曲库和原来的文件夹中。", "删除歌单"),
                self.matchesList(n, name)
            else { return }
            let removed = n + 8
            self.prefs.lists.remove(at: n)
            self.save()
            if self.previous == removed { self.previous = 1 } else if self.previous > removed { self.previous -= 1 }
            if self.section == removed {
                self.navigate(1)
            } else {
                if self.section > removed { self.section -= 1 }
                self.recompute()
                self.layout()
            }
        }
        menu.show()
    }

    private func matchesList(_ index: Int, _ name: String) -> Bool {
        prefs.lists.indices.contains(index) && prefs.lists[index].name == name
    }

    private func listName(_ index: Int? = nil) -> String? {
        var value = index.map { prefs.lists[$0].name } ?? ""
        var hint = "请输入歌单名称。"
        while true {
            let alert = NSAlert()
            alert.messageText = index == nil ? "新建歌单" : "重命名歌单"
            alert.informativeText = hint
            let field = NSTextField(frame: R(x: 0, y: 0, width: 290, height: 24))
            field.stringValue = value
            field.placeholderString = "歌单名称"
            alert.accessoryView = field
            alert.addButton(withTitle: index == nil ? "创建" : "存储")
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                hint = "歌单名称不能为空。"
            } else if prefs.lists.indices.contains(where: {
                $0 != index && prefs.lists[$0].name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                hint = "已有同名歌单，请换个名称。"
            } else {
                return value
            }
        }
    }

    func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        alert.addButton(withTitle: action).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
