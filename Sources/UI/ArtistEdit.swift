import AppKit

extension ArtistCard {
    func credits(in index: ArtistIndex, album: String? = nil) -> [String] {
        var values = Set<String>()
        for t in tracks where album == nil || album == t.albumID {
            for name in index.parts(t.artist) where index.ids(name, albumID: t.albumID).first == id {
                values.insert(name)
            }
        }
        return values.sorted()
    }
    var releases: [Track] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.albumID).inserted }.sorted {
            if $0.year != $1.year { return $0.year > $1.year }
            return $0.album.localizedStandardCompare($1.album) == .orderedAscending
        }
    }
}

extension ArtistRules {
    mutating func merge(_ other: ArtistCard, into kept: ArtistCard, using index: ArtistIndex) {
        guard other.id != kept.id else { return }
        // Keep per-release exceptions isolated. A merge of one namesake does
        // not redirect the same spelling on the rest of the library.
        for (name, owner) in overrides where owner == other.id { overrides[name] = kept.id }
        for name in other.person.originals where index.ids(name).first == other.id {
            overrides[name] = kept.id
        }
        for (album, mapping) in separated {
            for (name, owner) in mapping where owner == other.id { separated[album]?[name] = kept.id }
        }
        names[kept.id] = kept.name
        if photos[kept.id] == nil { photos[kept.id] = photos[other.id] }
    }

    mutating func separate(_ artist: ArtistCard, credit: String, to id: String, name: String) {
        overrides[credit] = id
        for (album, map) in separated where map[credit] == artist.id { separated[album]?[credit] = id }
        names[id] = name
    }

    mutating func separate(_ artist: ArtistCard, album: String, to id: String, name: String, using index: ArtistIndex) {
        let sources = artist.credits(in: index, album: album)
        guard !sources.isEmpty else { return }
        for credit in sources { separated[album, default: [:]][credit] = id }
        names[id] = name
    }
    mutating func resetGroup(_ id: String) {
        overrides = overrides.filter { $0.value != id }
        names[id] = nil
        for (album, map) in separated {
            let left = map.filter { $0.value != id }
            separated[album] = left.isEmpty ? nil : left
        }
    }
}

extension Player {
    func changeArtists(_ next: ArtistRules, undo: Bool = false) {
        guard next.valid, next != artistRules else { return }
        lastArtistEdit = undo ? nil : (artistRules, next)
        prefs.artistRules = next
        save()
        // Artist changes affect search and smart playlists, never playback IDs.
        recompute(index: true)
    }

    func artistMenu(_ card: ArtistCard) {
        let m = NSMenu()
        if onPeople { m.option("查看艺人") { self.visitArtist(card) } }
        m.option("播放全部") { self.play(card.tracks, 0) }
        m.option("添加到播放队列") { self.enqueue(card.tracks) }
        m.sub("添加到歌单", playlistMenu(card.tracks))
        m.sep()
        m.option("选取艺人照片…") { self.pickArtistPhoto(card) }
        if artistRules.photos[card.id] != nil {
            m.option("恢复默认照片") {
                var rules = self.artistRules
                rules.photos[card.id] = nil
                self.changeArtists(rules)
            }
        }
        m.option("更改显示名称…") { self.renameArtist(card) }
        m.sep()
        if catalog.directory.count > 1 {
            m.option("合并其他艺人…") { self.mergeArtist(card) }
        }
        let index = catalog.byID.artists
        let credits = card.credits(in: index)
        if credits.count > 1 {
            m.option("按署名拆分…") { self.splitArtist(card, byAlbum: false) }
        }
        if card.releases.count > 1 {
            m.option("按专辑拆分…") { self.splitArtist(card, byAlbum: true) }
        }
        if artistRules.names[card.id] != nil || artistRules.overrides.values.contains(card.id)
            || artistRules.separated.values.contains(where: { $0.values.contains(card.id) }) {
            m.option("恢复自动归类与名称…") {
                let alert = NSAlert()
                alert.messageText = "恢复「\(card.name)」的自动归类？"
                alert.informativeText = "将移除归到此艺人的手动分组和显示名称，重新按歌曲署名整理。音乐文件不会改变。"
                alert.addButton(withTitle: "恢复自动归类")
                alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
                if alert.runModal() == .alertFirstButtonReturn {
                    var rules = self.artistRules
                    rules.resetGroup(card.id)
                    self.changeArtists(rules)
                }
            }
        }
        if let last = lastArtistEdit, last.after == artistRules {
            m.sep()
            m.option("撤销上一次艺人编辑") {
                if self.artistRules == last.after { self.changeArtists(last.before, undo: true) }
            }
        }
        m.show()
    }

    private func askArtistName(title: String, note: String, current: String, excluding id: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = note
        let input = NSTextField(frame: R(x: 0, y: 0, width: 328, height: 26))
        input.stringValue = current
        input.placeholderString = "艺人显示名称"
        alert.accessoryView = input
        alert.addButton(withTitle: id == nil ? "拆分" : "保存")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = input
        while alert.runModal() == .alertFirstButtonReturn {
            let value = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value.count > 80 || value.rangeOfCharacter(from: .controlCharacters) != nil {
                alert.informativeText = "请填写 1 到 80 个字的名称。"
            } else if catalog.directory.contains(where: {
                $0.id != id && $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                alert.informativeText = "名称已存在。重名艺人可加上地区或年代来区分。"
            } else { return value }
        }
        return nil
    }

    private func renameArtist(_ card: ArtistCard) {
        guard let name = askArtistName(title: "更改艺人名称", note: "只更改听屿内的显示名称，原署名仍可搜索。",
                                       current: card.name, excluding: card.id),
              name != card.name else { return }
        var rules = artistRules
        rules.names[card.id] = name
        changeArtists(rules)
    }

    private func selectCredit(_ title: String, _ note: String, _ labels: [String], action: String) -> Int? {
        guard !labels.isEmpty else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = note
        let list = NSComboBox(frame: R(x: 0, y: 0, width: 384, height: 26))
        list.completes = true
        list.addItems(withObjectValues: labels)
        list.selectItem(at: 0)
        list.numberOfVisibleItems = 12
        alert.accessoryView = list
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = list
        while alert.runModal() == .alertFirstButtonReturn {
            if let idx = labels.firstIndex(of: list.stringValue) { return idx }
            alert.informativeText = "请从下拉列表中选择一项。"
        }
        return nil
    }

    private func mergeArtist(_ kept: ArtistCard) {
        let candidates = catalog.directory.filter { $0.id != kept.id }
        let labels = candidates.enumerated().map { "\($1.name)  ·  \($1.tracks.count) 首    (\($0 + 1))" }
        guard let i = selectCredit("合并到「\(kept.name)」", "请选择同一位艺人的其他署名。合并会保留歌曲、原署名和播放次数。",
                                   labels, action: "合并") else { return }
        let other = candidates[i]
        var rules = artistRules
        rules.merge(other, into: kept, using: catalog.byID.artists)
        changeArtists(rules)
        message("已将「\(other.name)」合并到「\(kept.name)」")
    }

    private func splitArtist(_ card: ArtistCard, byAlbum: Bool) {
        let index = catalog.byID.artists
        let records = card.releases
        let credits = card.credits(in: index)
        let labels: [String]
        if byAlbum {
            labels = records.enumerated().map { i, t in
                let year = t.year > 0 ? String(t.year) : "年份未知"
                return "\(t.album)  ·  \(year)  ·  \(t.format)    (\(i + 1))"
            }
        } else {
            labels = credits
        }
        let note = byAlbum ? "仅将这张专辑中「\(card.name)」的歌曲归到另一位艺人，其他合唱者不变。" : "选出需要单独显示的原始署名。"
        guard let i = selectCredit("从「\(card.name)」拆分", note, labels, action: "继续") else { return }
        let suggestion = byAlbum ? card.name + "（另一位）" : (credits[i] == card.name ? card.name + "（另一位）" : credits[i])
        guard let name = askArtistName(title: "为拆出的艺人命名", note: labels[i], current: suggestion, excluding: nil) else { return }
        var rules = artistRules
        let id = "split:" + UUID().uuidString
        if byAlbum {
            rules.separate(card, album: records[i].albumID, to: id, name: name, using: index)
        } else {
            rules.separate(card, credit: credits[i], to: id, name: name)
        }
        changeArtists(rules)
        message("已将「\(name)」单独显示")
    }

    func pickArtistPhoto(_ card: ArtistCard) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "选取「\(card.name)」的照片。听屿会在本机保存缩略图。"
        panel.prompt = "使用照片"
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard choice == .OK, let url = panel.url else { return }
            let key = UUID().uuidString
            DispatchQueue.global(qos: .userInitiated).async {
                let image = LocalCover.store(url, key)
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard let image else { self.message("无法读取或保存照片"); return }
                    var rules = self.artistRules
                    rules.photos[card.id] = key
                    self.changeArtists(rules)
                    self.cacheOverride(image, key)
                }
            }
        }
    }
}
