import Cocoa
import ImageIO

// The file index remains authoritative. Organizing albums never changes track
// identifiers, audio tags or the underlying discs. Overrides contain only IDs.
struct AlbumRules: Codable {
    var split = Set<String>()
    var joined = [String: [String]]()
    var families = [String: String]()
    var preferred = [String: String]()
    var covers = [String: String]()
    var labels = [String: String]()
}
struct DiscSection {
    let number: Int
    let range: Range<Int>
}
struct Edition {
    let id: String
    let name: String
    let songs: [Track]
    let discs: [DiscSection]
    var first: Track { songs[0] }
    var subtitle: String {
        let folder = leaf(first.albumID.components(separatedBy: "\u{1f}")[0])
        let year = (first.editionYear ?? 0) > 0 ? first.editionYear! : first.year
        let label = year > 0 ? "\(year) · " : ""
        return label + first.pretty + " · " + folder
    }
}
extension Album {
    var edition: Edition? { versions.first { $0.id == choice } }
    var discs: [DiscSection] { edition?.discs ?? [] }
    var coverTrack: Track {
        discs.count > 1 ? first.albumCoverTrack : first
    }
    var discCaption: String { discs.count > 1 ? " · \(discs.count) CD" : "" }
    var versionCaption: String { versions.count > 1 ? " · \(versions.count) 个版本" : "" }
    mutating func choose(_ id: String) {
        guard let e = versions.first(where: { $0.id == id }) else { return }
        choice = id
        first = e.first
        songs = e.songs
        title = e.name
    }
    static func sourceKey(_ t: Track, _ rules: AlbumRules) -> String {
        rules.split.contains(t.albumID) ? t.albumID + "\u{1e}disc\(t.disc)" : t.albumID
    }
    private static let qualifier = try! NSRegularExpression(
        pattern:
            #"(?i)\s*[\[【（(](?:master|remaster(?:ed)?|sacd|dsd\d*|hi[- ]?res|wav|flac|cd|高清版?|重制版|母带版|日本版|日版|港版|欧版|美版|台版|复刻版|纪念版|豪华版|24bit[^\]】）)]*)[\]】）)]\s*$"#
    )
    static func family(_ e: Edition, _ rules: AlbumRules) -> String {
        if let manual = rules.families[e.id] { return manual }
        if e.discs.count == 1 && rules.split.contains(e.first.albumID) { return e.id }
        let artist = e.first.albumArtist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if artist.isEmpty || artist == "未知艺人" { return e.id }
        var title = e.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = title.last, "]】）)".contains(last) {
            title = qualifier.stringByReplacingMatches(
                in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
        }
        guard !title.isEmpty else { return e.id }
        return "release\u{1f}" + artist + "\u{1f}" + title.lowercased()
    }
    static func organize(_ list: [Track], rules: AlbumRules) -> [Album] {
        var groups = [String: [Track]]()
        var keys = [String]()
        for t in list {
            let id = sourceKey(t, rules)
            if groups[id] == nil { keys.append(id) }
            groups[id, default: []].append(t)
        }
        var combined = [String: String]()
        for (head, parts) in rules.joined { for id in parts { combined[id] = head } }
        var seen = Set<String>()
        var byFamily = [String: Int]()
        var albums = [Album]()
        for key in keys {
            let id = combined[key] ?? key
            guard seen.insert(id).inserted else { continue }
            let sources = rules.joined[id] ?? [key]
            var ordered = [Track]()
            var discs = [DiscSection]()
            for source in sources {
                guard let songs = groups[source] else { continue }
                let sorted = songs.sorted(by: trackOrder)
                var start = 0
                while start < sorted.count {
                    var end = start + 1
                    while end < sorted.count && sorted[end].disc == sorted[start].disc { end += 1 }
                    let first = ordered.count
                    ordered.append(contentsOf: sorted[start..<end])
                    let n = sources.count > 1 ? discs.count + 1 : max(1, sorted[start].disc)
                    discs.append(DiscSection(number: n, range: first..<ordered.count))
                    start = end
                }
            }
            guard let t = ordered.first else { continue }
            let name = t.album + (sources.count == 1 && rules.split.contains(t.albumID) ? " CD\(t.disc)" : "")
            let e = Edition(id: id, name: name, songs: ordered, discs: discs)
            let familyID = family(e, rules)
            if let index = byFamily[familyID] {
                albums[index].versions.append(e)
                if rules.preferred[familyID] == id { albums[index].choose(id) }
            } else {
                byFamily[familyID] = albums.count
                albums.append(Album(first: t, songs: ordered, title: name, versions: [e], choice: id, familyID: familyID))
            }
        }
        return albums
    }
}

extension Player {
    var albumRules: AlbumRules {
        get { prefs.organization ?? AlbumRules() }
        set { prefs.organization = newValue }
    }
    func updateOrganization(_ change: (inout AlbumRules) -> Void) {
        change(&albumRules)
        gradientKey = ""
        save()
        detail = nil
        recompute()
    }
    func changeEdition(_ album: Album, _ id: String, remember: Bool) {
        guard album.versions.contains(where: { $0.id == id }) else { return }
        var a = album
        a.choose(id)
        if remember {
            albumRules.preferred[a.familyID] = id
            save()
            recompute()
            message("已设为专辑墙的默认版本")
        }
        if detail == nil { albumScroll = scroll.contentView.bounds.origin }
        detail = a
        scroll.contentView.scroll(to: .zero)
        layout()
    }
    func versionsMenu(_ a: Album) -> NSMenu {
        let menu = NSMenu()
        let preferred = albumRules.preferred[a.familyID]
        let defaultKey = a.versions.first { $0.id == preferred }?.id ?? a.versions.first?.id
        for (i, e) in a.versions.enumerated() {
            let title = albumRules.labels[e.id] ?? e.subtitle
            let item = menu.option(
                "\(i + 1)   " + String(title.prefix(60)) + (e.id == defaultKey ? "   ·   默认" : ""), e.id == a.choice
            ) {
                self.changeEdition(a, e.id, remember: false)
            }
            item.toolTip = e.name + " · " + e.subtitle + "\n" + parent(e.first.path)
        }
        menu.sep()
        menu.option("分析与版本对比…") { self.measurements(a.versions.flatMap(\.songs)) }
        if defaultKey != a.choice {
            menu.option("将当前版本设为默认") { self.changeEdition(a, a.choice, remember: true) }
        }
        menu.option("单独显示当前版本") {
            self.updateOrganization { $0.families[a.choice] = "single:" + a.choice }
        }
        return menu
    }
    private func pair(_ a: Album, asDiscs: Bool) {
        // The two editions continue to refer to their own tracks.
        let rules = albumRules
        let candidates = catalog.albums.flatMap(\.versions).filter {
            $0.id != a.choice && (asDiscs || Album.family($0, rules) != a.familyID)
        }.sorted {
            let same = $0.first.albumArtist == a.first.albumArtist
            if same != ($1.first.albumArtist == a.first.albumArtist) { return same }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !candidates.isEmpty else {
            message("当前视图没有其他可选专辑")
            return
        }
        let alert = NSAlert()
        alert.messageText = asDiscs ? "与「\(a.title)」合并为多碟专辑" : "为「\(a.title)」添加另一版本"
        alert.informativeText = asDiscs ? "当前专辑排在前面，所选专辑排在后面。仅影响听屿的展示。" : "两个版本保留各自的封面和曲目，可随时分开。"
        let picker = NSComboBox(frame: R(x: 0, y: 0, width: 410, height: 26))
        let labels = candidates.enumerated().map { i, e in "\(e.name) · \(e.first.albumArtist) · \(e.subtitle)  (\(i+1))" }
        picker.addItems(withObjectValues: labels)
        picker.completes = true
        picker.selectItem(at: 0)
        picker.numberOfVisibleItems = 12
        alert.accessoryView = picker
        alert.addButton(withTitle: asDiscs ? "合并" : "归为同一专辑")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let i = labels.firstIndex(of: picker.stringValue) else {
            message("请选择列表中的专辑")
            return
        }
        let other = candidates[i]
        updateOrganization { rules in
            if asDiscs {
                let l = rules.joined[a.choice] ?? [a.choice]
                let r = rules.joined[other.id] ?? [other.id]
                rules.joined[other.id] = nil
                rules.joined[a.choice] = l + r
            } else {
                rules.families[other.id] = a.familyID
                rules.preferred[a.familyID] = a.choice
            }
        }
    }
    func organizationMenu(_ a: Album, _ menu: NSMenu) {
        guard section < 2, a.edition != nil else { return }
        menu.sep()
        if a.versions.count > 1 { menu.sub("切换版本", versionsMenu(a)) }
        menu.option("编辑版本名称…") {
            let alert = NSAlert()
            alert.messageText = "版本名称"
            alert.informativeText = "例如「日版首发」或「重制版」。留空可恢复自动命名。"
            let field = NSTextField(frame: R(x: 0, y: 0, width: 280, height: 24))
            field.stringValue = self.albumRules.labels[a.choice] ?? ""
            alert.accessoryView = field
            alert.addButton(withTitle: "保存")
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let value = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            self.albumRules.labels[a.choice] = value.isEmpty ? nil : value
            self.save()
            self.redraw()
        }
        if query.isEmpty && quality == .any {
            let grouping = NSMenu()
            grouping.option("与其他专辑合并为多碟…") { self.pair(a, asDiscs: true) }
            grouping.option("添加另一版本…") { self.pair(a, asDiscs: false) }
            if albumRules.joined[a.choice] != nil {
                grouping.option("撤销多碟合并") { self.updateOrganization { $0.joined[a.choice] = nil } }
            } else if a.discs.count > 1 {
                grouping.option("按碟拆开显示") { self.updateOrganization { $0.split.insert(a.first.albumID) } }
            } else if albumRules.split.contains(a.first.albumID) {
                grouping.option("重新合为多碟专辑") { self.updateOrganization { $0.split.remove(a.first.albumID) } }
            }
            if albumRules.families[a.choice] != nil {
                grouping.option("恢复自动版本分组") { self.updateOrganization { $0.families[a.choice] = nil } }
            }
            menu.sub("整理专辑", grouping)
        }
        menu.option("选取本地封面…") { self.pickArtwork(a) }
        let sourceKey = Album.sourceKey(a.first, albumRules)
        if albumRules.covers[sourceKey] != nil {
            menu.option("恢复原封面") {
                self.albumRules.covers[sourceKey] = nil
                self.gradientKey = ""
                self.save()
                self.redraw()
            }
        }
    }
}

enum LocalCover {
    static var directory: URL { homeDir.appendingPathComponent("CustomArtwork", isDirectory: true) }
    static func file(_ key: String) -> URL? {
        guard UUID(uuidString: key) != nil else { return nil }
        return directory.appendingPathComponent(key + ".jpg")
    }
    static func read(_ url: URL) -> CGImage? {
        let options =
            [
                kCGImageSourceThumbnailMaxPixelSize: 720,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
            ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
    static func store(_ url: URL, _ key: String) -> CGImage? {
        guard let path = file(key), let image = read(url) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let output = CGImageDestinationCreateWithURL(path as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        return CGImageDestinationFinalize(output) ? image : nil
    }
}
extension Player {
    func pickArtwork(_ a: Album) {
        let sourceKey = Album.sourceKey(a.first, albumRules)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "使用封面"
        panel.message = "只在听屿中更换「\(a.title)」的封面，原文件保持不变。"
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard choice == .OK, let url = panel.url else { return }
            let key = UUID().uuidString
            DispatchQueue.global(qos: .userInitiated).async {
                let image = LocalCover.store(url, key)
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard let image else {
                        self.message("无法读取或保存这张封面")
                        return
                    }
                    self.albumRules.covers[sourceKey] = key
                    self.cacheOverride(image, key)
                    self.save()
                }
            }
        }
    }
    func cacheOverride(_ image: CGImage, _ key: String) {
        customArt.setObject(
            NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
            forKey: key as NSString, cost: image.bytesPerRow * image.height)
        gradientKey = ""
        redraw()
    }
    func overrideArt(_ key: String) -> NSImage? {
        if let cached = customArt.object(forKey: key as NSString) { return cached }
        if !missing.contains(key), let file = LocalCover.file(key), thumbnails.insert(key).inserted {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let img = LocalCover.read(file)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.thumbnails.remove(key)
                    if let img { self.cacheOverride(img, key) } else { self.missing.insert(key) }
                }
            }
        }
        return nil
    }
}

extension Track {
    // Some WAV rips have copied the numbered file stem into the title tag.
    var displayTitle: String {
        let digits = title.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, Int(digits) == number else { return title }
        let rest = title.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix("． ") else { return title }
        let cleaned = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? title : cleaned
    }
}
