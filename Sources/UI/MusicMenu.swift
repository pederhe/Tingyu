import AppKit

extension Player {
    func musicMenu() -> NSMenu {
        let menu = NSMenu()
        let providers = NSMenu()
        providers.option(L("music.off"), chosenProvider == nil) {
            self.cancelMusicJob()
            self.prefs.musicProvider = nil
            self.prefs.updateDaily = false
            self.save()
        }
        for provider in MusicProvider.allCases {
            providers.option(provider.title, chosenProvider == provider) {
                self.cancelMusicJob()
                self.prefs.musicProvider = provider.rawValue
                self.prefs.updateDaily = false
                self.loadMusicCache()
                self.save()
                self.message(L("music.chosen", provider.title))
            }
        }
        menu.sub(L("music.provider", chosenProvider?.title ?? L("music.off")), providers)
        menu.option(musicBridge == nil ? L("music.share") : L("music.stopSharing")) { self.toggleMusicSharing() }
        if music.loaded {
            menu.option(L("music.local")) { self.playLocalChoices() }
            menu.option(L("music.memory")) { self.editTaste() }
            menu.sub(L("music.stations"), stationMenu())
            if lucky.recommendations != nil, let current = lucky.pick?.album.first {
                menu.option(L("music.later")) {
                    self.music.later = self.music.later.filter { $0.value > Date() }
                    if self.music.later.count >= 64 { self.music.later.removeAll() }
                    self.music.later[current.albumID] = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
                    self.rollLucky()
                }
                menu.option(L("music.less", current.displayAlbumArtist)) {
                    let name = MusicCandidate.label(current.albumArtist)
                    guard !name.isEmpty else { return }
                    self.cancelMusicJob()
                    let previous = self.music.cache.lessOften ?? []
                    self.music.cache.lessOften = [name] + previous.filter { $0 != name }.prefix(15)
                    self.storeMusicCache()
                    self.rollLucky()
                }
            }
        }
        if let provider = chosenProvider {
            if music.task == nil {
                menu.option(L("music.generate")) { self.requestMusic() }.isEnabled = music.loaded
            } else {
                menu.option(L("music.cancel")) { self.cancelMusicJob(); self.message(L("music.cancelled")) }
            }
            if provider != .claude {
                menu.option(L("music.daily"), prefs.updateDaily == true) {
                    if self.prefs.updateDaily == true {
                        self.prefs.updateDaily = false
                        self.cancelMusicJob()
                    } else {
                        let alert = NSAlert()
                        alert.messageText = L("music.daily")
                        alert.informativeText = L("music.disclosure", provider.title)
                        alert.addButton(withTitle: L("action.cancel"))
                        alert.addButton(withTitle: L("music.enable"))
                        guard alert.runModal() == .alertSecondButtonReturn else { return }
                        self.prefs.updateDaily = true
                        self.offerDailyUpdate()
                    }
                    self.save()
                }
            }
        }
        menu.sep()
        if let plan = music.cache.daily, !plan.choices.isEmpty {
            menu.option(L("music.play", plan.choices.count)) { self.playMusicPlan(plan) }
            for (i, item) in plan.choices.prefix(12).enumerated() {
                guard let key = item.keys.first, let song = catalog.byID[key] else { continue }
                let name = item.keys.count == 1 ? song.title : song.album
                menu.option(String((name + " · " + song.displayArtist).prefix(60))) {
                    self.playMusicPlan(plan, at: i)
                }.toolTip = item.reason
            }
        } else {
            menu.option(L("music.empty"))
            menu.option(L("lucky.title")) { self.showLucky() }
        }
        if music.loaded && prefs.musicCacheSaved == true {
            menu.sep()
            menu.option(L("music.clear")) {
                if self.confirm(L("music.clear"), L("music.clearDetail"), L("music.clear")) { self.resetMusicCache() }
            }
        }
        return menu
    }

    func stationMenu() -> NSMenu {
        let menu = NSMenu()
        let stations = music.cache.stations ?? []
        menu.option(L("music.newStation")) {
            guard stations.count < 8 else { self.message(L("music.stationLimit")); return }
            let alert = NSAlert()
            alert.messageText = L("music.newStation")
            alert.informativeText = L("music.stationHelp")
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 390, height: 26))
            input.placeholderString = L("music.stationExample")
            alert.accessoryView = input
            alert.addButton(withTitle: L("music.review"))
            alert.addButton(withTitle: L("action.cancel"))
            alert.window.initialFirstResponder = input
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let request = String(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            if !request.isEmpty { self.requestMusic(request: request) }
        }.isEnabled = chosenProvider != nil && music.task == nil
        for station in stations.prefix(8) {
            let sub = NSMenu()
            sub.option(L("music.play", station.plan.choices.count)) { self.playMusicPlan(station.plan) }
            if !station.artists.isEmpty || !station.genres.isEmpty {
                sub.option(L("music.moreLocal")) { self.playLocalChoices(station: station) }
            }
            sub.option(L("music.refreshStation")) { self.requestMusic(request: station.request) }
                .isEnabled = chosenProvider != nil && music.task == nil
            sub.sep()
            sub.option(L("music.deleteStation")) {
                guard self.confirm(L("music.deleteStation"), station.request, L("music.deleteStation")) else { return }
                self.cancelMusicJob()
                self.music.cache.stations?.removeAll { $0.id == station.id }
                self.storeMusicCache()
            }
            menu.sub(String(station.request.prefix(48)), sub)
        }
        return menu
    }

    func editTaste() {
        let taste = music.cache.taste ?? MusicTaste()
        let alert = NSAlert()
        alert.messageText = L("music.memory")
        let missing = L("music.noEvidence")
        let less = (music.cache.lessOften ?? []).joined(separator: " · ")
        alert.informativeText = L("music.profile", taste.hypothesis.isEmpty ? missing : taste.hypothesis,
            taste.evidence.isEmpty ? missing : taste.evidence.joined(separator: " · "), less.isEmpty ? "—" : less)
        let note = NSTextField(frame: NSRect(x: 0, y: 0, width: 390, height: 26))
        note.stringValue = taste.note
        note.placeholderString = L("music.note")
        alert.accessoryView = note
        alert.addButton(withTitle: L("music.save"))
        alert.addButton(withTitle: L("action.cancel"))
        alert.addButton(withTitle: L("music.reset"))
        alert.window.initialFirstResponder = note
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn || response == .alertThirdButtonReturn else { return }
            self.cancelMusicJob()
            var value = self.music.cache.taste ?? MusicTaste()
            if response == .alertThirdButtonReturn {
                value = MusicTaste(note: value.note)
                self.music.cache.lessOften = nil
                self.music.later = [:]
            } else { value.note = String(note.stringValue.prefix(300)) }
            self.music.cache.taste = value
            self.storeMusicCache()
        }
    }

    func previewMusic(_ item: MusicRequest, job: MusicCLI) {
        let dialog = NSAlert()
        dialog.messageText = L("music.preview", item.provider.title)
        dialog.informativeText = L("music.disclosure", item.provider.title)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 210))
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.isRichText = false
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.textContainer?.widthTracksTextView = true
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = item.prompt
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        dialog.accessoryView = scroll
        dialog.addButton(withTitle: L("action.cancel"))
        dialog.addButton(withTitle: L("music.send"))
        dialog.beginSheetModal(for: window) { response in
            guard self.music.task === job else { return }
            if response == .alertSecondButtonReturn { self.runMusic(item, job: job) }
            else { self.cancelMusicJob() }
        }
    }
}
