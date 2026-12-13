import Cocoa

// One native table for long review lists. Keep the immutable row keys separate
// from the displayed order so duplicate queue entries can be moved individually.
final class ReviewTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    private var cell: (Int, Int) -> String
    private let dragType = NSPasteboard.PasteboardType("org.tingyu.review.row")
    var order: [Int]
    var selection: [Int] { table.selectedRowIndexes.map { order[$0] } }

    init(_ columns: [(String, Int)], count: Int, reorder: Bool = false, cell: @escaping (Int, Int) -> String) {
        order = Array(0..<count)
        self.cell = cell
        super.init()
        for (n, col) in columns.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(n)"))
            column.title = col.0
            column.width = CGFloat(col.1)
            table.addTableColumn(column)
        }
        table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.delegate = self
        table.dataSource = self
        table.style = .fullWidth
        if reorder {
            table.registerForDraggedTypes([dragType])
            table.setDraggingSourceOperationMask(.move, forLocal: true)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { order.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let key = column?.identifier, let n = Int(key.rawValue), order.indices.contains(row) else { return nil }
        let label = tableView.makeView(withIdentifier: key, owner: nil) as? NSTextField ?? NSTextField(labelWithString: "")
        label.identifier = key
        label.lineBreakMode = .byTruncatingMiddle
        label.stringValue = cell(order[row], n)
        label.toolTip = label.stringValue
        return label
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString("\(row)", forType: dragType)
        return item
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === table else { return [] }
        table.setDropRow(row, dropOperation: .above)
        return .move
    }
    static func move(_ rows: IndexSet, in order: [Int], to end: Int) -> ([Int], IndexSet) {
        let insertion = end - rows.count(in: 0..<end)
        var updated = order.indices.filter { !rows.contains($0) }.map { order[$0] }
        updated.insert(contentsOf: rows.map { order[$0] }, at: insertion)
        return (updated, IndexSet(integersIn: insertion..<(insertion + rows.count)))
    }
    func tableView(_ view: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard info.draggingSource as? NSTableView === table, (0...order.count).contains(row) else { return false }
        let rows = IndexSet((info.draggingPasteboard.pasteboardItems ?? []).compactMap { Int($0.string(forType: dragType) ?? "") })
        guard !rows.isEmpty, rows.last! < order.count else { return false }
        let (updated, selected) = Self.move(rows, in: order, to: row)
        order = updated
        table.reloadData()
        table.selectRowIndexes(selected, byExtendingSelection: false)
        return true
    }
    func show(_ title: String, _ hint: String, _ actions: [String], initial: IndexSet = []) -> Int {
        let alert = NSAlert()
        alert.messageText = "\(title)  ·  \(order.count)"
        alert.informativeText = hint
        let width = min(780, (NSScreen.main?.visibleFrame.width ?? 1100) - 230)
        let scroll = NSScrollView(frame: R(x: 0, y: 0, width: width, height: 338))
        table.frame.size = scroll.contentSize
        table.autoresizingMask = [.width]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.documentView = table
        scroll.borderType = .bezelBorder
        alert.accessoryView = scroll
        for action in actions { alert.addButton(withTitle: action) }
        alert.addButton(withTitle: "关闭").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = table
        table.reloadData()
        if let i = initial.first, initial.last! < order.count {
            table.selectRowIndexes(initial, byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}

extension Player {
    func libraryTools() -> NSMenu {
        let menu = NSMenu()
        menu.option("收藏专辑…") { self.favoriteRecords() }
        menu.option("已评分歌曲…") { self.review("已评分歌曲", self.catalog.byID.entries.filter { self.prefs.shelf.ratings[$0.id] != nil }) }
        menu.sep()
        menu.option("迁移与缺失歌曲…") { self.reviewLinks() }
        let duplicates = NSMenu()
        for (i, label) in ["相同文件与曲段", "不同文件、解码内容相同", "同名歌曲的不同版本"].enumerated() {
            duplicates.option(label) { self.duplicateReport(i) }
        }
        menu.sub("重复与版本", duplicates)
        analysisActions(menu)
        menu.sep()
        menu.option("曲库健康检查…") { self.healthMenu().show() }
        menu.option("已修正的歌曲…") {
            self.review("本地修正", self.catalog.byID.entries.filter { self.prefs.shelf.edits[$0.id] != nil })
        }
        menu.option("撤销上次资料修改") {
            guard let changes = self.previousEdits else { self.message("暂无可撤销的修改"); return }
            self.previousEdits = nil
            self.prefs.shelf.edits = changes
            self.recompute(index: true)
            self.save()
            self.message("已撤销上次资料修改")
        }
        return menu
    }

    func healthMenu() -> NSMenu {
        let menu = NSMenu()
        let items = catalog.byID.entries
        var numbers = [String: Int]()
        func key(_ t: Track) -> String { "\(t.albumID)|\(t.disc)|\(t.number)" }
        for t in items where t.number > 0 { numbers[key(t), default: 0] += 1 }
        func row(_ name: String, _ match: (Track) -> Bool) {
            let filtered = items.filter(match)
            menu.option("\(name)  ·  \(filtered.count)") { self.review(name, filtered) }
        }
        row("缺少原发行年") { $0.year <= 0 }
        row("可补目录年份") { $0.year <= 0 && $0.suggestedYear != nil }
        row("目录与原发行年不同") { $0.year > 0 && $0.suggestedYear != nil && $0.suggestedYear != $0.year }
        row("缺少曲号") { $0.number <= 0 }
        row("同碟曲号重复") { (numbers[key($0)] ?? 0) > 1 }
        row("未知艺人或标题") { $0.artist == "未知艺人" || $0.title.isEmpty || $0.album.isEmpty }
        menu.option("检查专辑封面…") { self.inspectCovers() }
        let bad = library.failures + library.offline.sorted()
        menu.option("未识别、损坏或离线  ·  \(bad.count)") {
            let list = ReviewTable([("状态",120), ("文件或来源",615)], count: bad.count) { i, j in
                j == 1 ? bad[i] : (self.library.offline.contains(bad[i]) ? "离线" : "解析失败")
            }
            if list.show("上次扫描", "离线来源保留原索引。解析失败也可能是格式不支持或文件不可读。", ["刷新曲库"]) == 0 {
                self.library.refresh()
            }
        }
        return menu
    }

    private func inspectCovers() {
        let records = Album.organize(catalog.byID.entries, rules: prefs.organization ?? AlbumRules()).flatMap(\.versions)
        var missing = [Track]()
        func inspect(_ n: Int) {
            guard n < records.count else { review("缺少封面", missing, covers: true); return }
            let t = records[n].first.albumCoverTrack
            if n % 30 == 0 { message("正在检查封面 · \(n) / \(records.count)") }
            if !library.canAccess(t.path) || art(t) != nil {
                DispatchQueue.main.async { inspect(n + 1) }
                return
            }
            library.art(t) { image in
                if image == nil { missing.append(t) }
                inspect(n + 1)
            }
        }
        inspect(0)
    }

    func review(_ title: String, _ songs: [Track], covers: Bool = false) {
        guard !songs.isEmpty else { message("「\(title)」中没有歌曲"); return }
        let items = songs.sorted { $0.albumID == $1.albumID ? trackOrder($0,$1) : $0.albumID < $1.albumID }
        let list = ReviewTable([("歌曲",164),("艺人",100),("专辑",160),("曲号",50),("原版",52),("版本",52),("目录",52),("文件",270)],
                               count: items.count) { i, j in
            let t = items[i]
            return [t.title, t.artist, t.album, t.field("number"), t.field("year"), t.field("edition"),
                    t.suggestedYear.map(String.init) ?? "", t.path][j]
        }
        let action = list.show(title, "按住 ⌘ 或 ⇧ 多选，⌘A 全选。整碟操作以第一首所选歌曲为准。",
                               ["编辑资料", "采用目录年份", covers ? "选择封面" : "整碟排序", "在访达中显示"], initial: [0])
        let picked = list.selection.map { items[$0] }
        guard let t = picked.first else { return }
        switch action {
        case 0: editTags(picked)
        case 1: correctYears(picked)
        case 2:
            if covers { pickArtwork(Album(first: t, songs: [t], title: t.album, choice: t.albumID)) }
            else { orderDisc(t) }
        case 3: revealSong(t)
        default: break
        }
    }

    func orderDisc(_ t: Track) {
        let items = catalog.byID.entries.filter { $0.albumID == t.albumID && $0.disc == t.disc }.sorted(by: trackOrder)
        guard !items.isEmpty else { return }
        let list = orderTable(items)
        guard list.show("\(t.album) · CD \(t.disc)", "拖动一首或多首到正确位置。按当前顺序从 1 开始写入本地曲号。", ["保存曲序"]) == 0 else { return }
        var changes = Corrections()
        for (offset, i) in list.order.enumerated() { changes[items[i].id] = ["number": String(offset + 1)] }
        correct(changes)
    }

    func orderTable(_ items: [Track]) -> ReviewTable {
        ReviewTable([("原序号",60),("歌曲",210),("艺人",150),("专辑",190),("时长",70)], count: items.count, reorder: true) { i,j in
            let t = items[i]
            return ["\(i + 1)", t.title, t.artist, t.album, clock(t.duration)][j]
        }
    }
}
