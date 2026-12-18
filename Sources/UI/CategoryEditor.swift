import AppKit

// An invisible row keeps its selection while searching another source.
final class CategoryFolderPicker: NSObject, NSSearchFieldDelegate {
    let list: ReviewTable
    let paths: [String]
    private let search = NSSearchField()
    private var hidden = Set<Int>()
    var selection: [String] { hidden.union(list.selection).sorted().map { paths[$0] } }

    init(_ paths: [String]) {
        self.paths = paths
        list = ReviewTable([(L("library.folders"), 722)], count: paths.count) { n, _ in paths[n] }
        super.init()
        search.delegate = self
        search.placeholderString = L("category.searchFolders")
        search.setAccessibilityLabel(L("category.searchFolders"))
    }
    func controlTextDidChange(_ obj: Notification) {
        filter(search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    func filter(_ query: String) {
        let chosen = hidden.union(list.selection)
        list.order = paths.indices.filter { query.isEmpty || paths[$0].localizedCaseInsensitiveContains(query) }
        hidden = chosen.subtracting(list.order)
        list.table.reloadData()
        let rows = IndexSet(list.order.indices.filter { chosen.contains(list.order[$0]) })
        list.table.selectRowIndexes(rows, byExtendingSelection: false)
        if !list.order.isEmpty { list.table.scrollRowToVisible(rows.first ?? 0) }
    }
    func choose(_ current: Set<String>) -> [String]? {
        let initial = IndexSet(paths.indices.filter { current.contains(paths[$0]) })
        switch list.show(L("category.choose"), L("category.chooseHint"),
                         [L("action.save"), L("browse.allSources")], initial: initial, search: search) {
        case 0: return selection
        case 1: return []
        default: return nil
        }
    }
}

// The picker is populated from the same snapshot as the album wall. In
// particular, editing an offline folder does not open a network connection.
final class CategoryEditor: NSObject {
    let view = NSView(frame: R(x: 0, y: 0, width: 642, height: 372))
    let name = NSTextField()
    private let location = NSTextField(labelWithString: "")
    private let quality = NSPopUpButton(), match = NSPopUpButton(), gaps = NSPopUpButton()
    private let text = NSTextField(), tag = NSTextField(), genre = NSTextField(), language = NSTextField()
    private let region = NSTextField(), composer = NSTextField(), from = NSTextField(), to = NSTextField()
    private let liked = NSButton(checkboxWithTitle: L("smart.favoritesOnly"), target: nil, action: nil)
    private let favorite = NSButton(checkboxWithTitle: L("smart.tracksFromFavoriteAlbums"), target: nil, action: nil)
    private var item: SavedCategory
    private let paths: () -> [String]

    init(_ item: SavedCategory, paths: @escaping () -> [String]) {
        self.item = item
        self.paths = paths
        super.init()
        let rule = item.rule, filters = rule.filters ?? SmartFilters()
        func row(_ title: String, _ control: NSControl, _ column: Int, _ n: Int) {
            let x = CGFloat(column * 327), y = CGFloat(339 - 37 * n)
            if !title.isEmpty {
                let caption = NSTextField(labelWithString: title)
                caption.frame = R(x: x, y: y + 2, width: 101, height: 22)
                caption.textColor = .secondaryLabelColor
                control.setAccessibilityLabel(title)
                view.addSubview(caption)
            }
            control.frame = R(x: x + (title.isEmpty ? 0 : 102), y: y, width: title.isEmpty ? 314 : 212, height: 26)
            view.addSubview(control)
        }
        name.stringValue = item.name
        row(L("smart.name"), name, 0, 0)
        name.frame.size.width = 537
        let choose = NSButton(title: L("category.choose"), target: self, action: #selector(pick))
        row(L("library.folders"), location, 0, 1)
        location.frame.size.width = 380
        location.lineBreakMode = .byTruncatingMiddle
        updateLocation()
        choose.frame = R(x: 483, y: 301, width: 160, height: 30)
        view.addSubview(choose)
        match.addItems(withTitles: [L("smart.allRules"), L("smart.anyRule")])
        match.selectItem(at: filters.any ? 1 : 0)
        row(L("smart.match"), match, 0, 2)
        quality.addItems(withTitles: Fidelity.allCases.map(\.label))
        quality.selectItem(at: Fidelity.allCases.firstIndex(of: rule.quality) ?? 0)
        row(L("smart.quality"), quality, 1, 2)
        text.stringValue = rule.text
        text.placeholderString = L("smart.songAlbumOrArtist")
        row(L("smart.keywords"), text, 0, 3)
        tag.stringValue = filters.tag
        row(L("collection.tags"), tag, 1, 3)
        genre.stringValue = filters.genre
        row(L("collection.genre"), genre, 0, 4)
        composer.stringValue = item.composer
        row(L("collection.composer"), composer, 1, 4)
        region.stringValue = item.region
        row(L("collection.region"), region, 0, 5)
        language.stringValue = filters.language
        row(L("collection.language"), language, 1, 5)
        from.stringValue = filters.since == 0 ? "" : String(filters.since)
        to.stringValue = filters.until == 0 ? "" : String(filters.until)
        row(L("smart.fromYear"), from, 0, 6)
        row(L("smart.toYear"), to, 1, 6)
        gaps.addItems(withTitles: SavedCategory.Gaps.allCases.map(\.label))
        gaps.selectItem(at: SavedCategory.Gaps.allCases.firstIndex(of: item.gaps) ?? 0)
        row(L("category.missing"), gaps, 0, 7)
        liked.state = rule.liked ? .on : .off
        favorite.state = filters.favoriteAlbum ? .on : .off
        row("", liked, 1, 7)
        row("", favorite, 1, 8)
        let hint = NSTextField(wrappingLabelWithString: L("category.coverHint"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = R(x: 0, y: 2, width: 318, height: 51)
        view.addSubview(hint)
    }

    private func updateLocation() {
        location.stringValue = item.folders.isEmpty ? L("browse.allSources") :
            (item.folders.count == 1 ? item.folders[0] : L("category.folderCount", item.folders.count))
        location.toolTip = item.folders.joined(separator: "\n")
    }

    @objc private func pick() {
        let picker = CategoryFolderPicker(paths())
        guard let selection = picker.choose(Set(item.folders)) else { return }
        item.folders = selection
        updateLocation()
    }

    func result() -> SavedCategory {
        func trim(_ field: NSTextField) -> String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        func year(_ field: NSTextField) -> Int { trim(field).isEmpty ? 0 : Int(trim(field)) ?? -1 }
        var result = item
        result.name = trim(name)
        result.region = trim(region)
        result.composer = trim(composer)
        result.gaps = SavedCategory.Gaps.allCases[gaps.indexOfSelectedItem]
        var filters = result.rule.filters ?? SmartFilters()
        filters.any = match.indexOfSelectedItem == 1
        filters.genre = trim(genre)
        filters.language = trim(language)
        filters.tag = trim(tag)
        filters.since = year(from)
        filters.until = year(to)
        filters.favoriteAlbum = favorite.state == .on
        result.rule.text = trim(text)
        result.rule.liked = liked.state == .on
        result.rule.quality = Fidelity.allCases[quality.indexOfSelectedItem]
        result.rule.filters = filters == SmartFilters() ? nil : filters
        return result
    }
}

extension Player {
    func categoryDirectories(including paths: [String]) -> [String] {
        let roots = Set(library.roots)
        var all: Set<String>
        if let tree = catalog.folderTree, tree.roots == roots { all = tree.paths }
        else { all = FolderTree.directories(catalog.byID.entries, roots: roots) }
        all.formUnion(paths)
        return all.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func editCategory(_ initial: SavedCategory = SavedCategory(name: "")) {
        guard window.attachedSheet == nil else { return }
        let existing = prefs.browsing.saved.first { $0.id == initial.id }
        let editor = CategoryEditor(initial) { self.categoryDirectories(including: initial.folders) }
        let alert = NSAlert()
        alert.messageText = existing == nil ? L("category.create") : L("category.edit")
        alert.informativeText = L("category.rulesHint")
        alert.accessoryView = editor.view
        alert.addButton(withTitle: L("action.save"))
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = editor.name
        while alert.runModal() == .alertFirstButtonReturn {
            let item = editor.result()
            guard item.valid else { alert.informativeText = L("category.invalid"); continue }
            if prefs.browsing.saved.contains(where: {
                $0.id != item.id && $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame
            }) {
                alert.informativeText = L("category.duplicate")
                continue
            }
            guard existing == prefs.browsing.saved.first(where: { $0.id == item.id }) else { return }
            saveCategory(item)
            return
        }
    }

    func pinCategory(_ path: String) {
        guard !path.isEmpty else { return }
        if let existing = prefs.browsing.saved.first(where: {
            $0.folders == [path] && $0.rule == SmartRule() && $0.gaps == .none && $0.region.isEmpty && $0.composer.isEmpty
        }) {
            navigate(categorySection, category: .custom(existing))
            return
        }
        let base = String(leaf(path).prefix(70))
        var name = base, n = 2
        while prefs.browsing.saved.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(base) (\(n))"
            n += 1
        }
        saveCategory(SavedCategory(name: name, folders: [path]))
    }

    func saveCategory(_ item: SavedCategory) {
        guard item.valid else { return }
        if let i = prefs.browsing.saved.firstIndex(where: { $0.id == item.id }) { prefs.browsing.saved[i] = item }
        else { prefs.browsing.saved.append(item) }
        let scope = CategoryScope.custom(item)
        if shelfRequest.category?.key == scope.key { shelfReady = false }
        prefs.browsing.positions[scope.key] = nil
        save()
        navigate(categorySection, category: scope)
    }

    func removeCategory(_ item: SavedCategory) {
        guard confirm(L("category.confirm", item.name), L("category.keepFiles"), L("category.remove")),
              let i = prefs.browsing.saved.firstIndex(of: item) else { return }
        let scope = CategoryScope.custom(item)
        prefs.browsing.saved.remove(at: i)
        prefs.browsing.positions[scope.key] = nil
        save()
        if inShelf && shelfRequest.category == scope {
            shelfReady = false
            navigate(categorySection)
        } else { recompute(); layout() }
    }
}
