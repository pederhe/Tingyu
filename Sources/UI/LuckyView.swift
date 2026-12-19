import AppKit

extension LuckyMode {
    var hint: String {
        switch self {
        case .albums: return L("lucky.albumHint")
        case .forgotten: return L("lucky.forgottenHint")
        case .unopened: return L("lucky.unopenedHint")
        case .songs: return L("lucky.songHint")
        }
    }
}

extension LuckyHistory {
    var caption: String {
        guard let last else { return played ? L("lucky.played") : L("lucky.first") }
        let calendar = Calendar.current
        let then = calendar.startOfDay(for: Date(timeIntervalSince1970: last))
        let today = calendar.startOfDay(for: Date())
        let days = calendar.dateComponents([.day], from: then, to: today).day ?? 0
        if days <= 0 { return L("lucky.today") }
        if days == 1 { return L("lucky.yesterday") }
        return L("lucky.days", days.formatted())
    }
}

extension Player {
    var luckyScope: LuckyScope {
        var parts = [shelfRequest.category?.name ?? L("browse.allMusic")]
        if let artist = shelfRequest.artist { parts.append(artist.name) }
        if quality != .any { parts.append(quality.short) }
        if !query.isEmpty { parts.append(query) }
        return LuckyScope(name: parts.joined(separator: " · "), request: shelfRequest, folders: section == 4,
                          recursive: prefs.browsing.recursive, query: query, quality: quality)
    }

    var luckyExit: String {
        lucky.original?.ids.isEmpty == false ? L("lucky.restore") : L("lucky.end")
    }

    func luckyMenu(scope: LuckyScope? = nil) -> NSMenu {
        let menu = NSMenu()
        for mode in LuckyMode.allCases {
            let item = menu.option(mode.label, mode == luckyMode) {
                if scope != nil || self.lucky.original == nil {
                    self.startLucky(mode, scope: scope)
                } else {
                    self.showLucky()
                    self.rollLucky(mode)
                }
            }
            item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)
            item.toolTip = mode.hint
        }
        if scope == nil && (chosenProvider != nil || music.loaded) {
            menu.sep()
            menu.sub(L("music.title"), musicMenu())
        }
        if lucky.original != nil {
            menu.sep()
            if lucky.source != nil { menu.option(L("lucky.wholeLibrary")) { self.startLucky() } }
            menu.option(luckyExit) { self.restoreLucky() }
        }
        return menu
    }

    func luckyHeader(_ c: Surface) {
        var end = c.bounds.width - 36
        let span = width(luckyExit, 13, .medium) + 55
        end -= span
        c.pill(luckyExit, "arrow.uturn.backward", R(x: end, y: 42, width: span, height: 35)) {
            self.restoreLucky()
        }
        if lucky.source != nil {
            let all = L("lucky.wholeLibrary")
            let w = width(all, 13, .medium) + 48
            end -= w + 10
            c.pill(all, "globe", R(x: end, y: 42, width: w, height: 35)) { self.startLucky() }
        }
        label(L("lucky.title"), R(x: left, y: 26, width: end - left - 10, height: 40), 28, ink, .bold)
        let source = lucky.source?.name ?? L("browse.allMusic")
        let count = lucky.pool.map { "  ·  " + albumCountText($0.albums.count) } ?? ""
        label(source + count, R(x: left + 1, y: 65, width: end - left - 10, height: 21), 12.5, pale)
    }

    private func luckyModes(_ c: Surface, at y: CGFloat) {
        let modes = LuckyMode.allCases
        let w = min(c.bounds.width - 20, 576.0)
        let strip = R(x: floor((c.bounds.width - w) / 2), y: y, width: w, height: 40)
        box(strip, 20, soft, ink.withAlphaComponent(0.06))
        let step = (strip.width - 8) / CGFloat(modes.count)
        for (i, mode) in modes.enumerated() {
            let r = R(x: strip.minX + 4 + CGFloat(i) * step, y: y + 4, width: step, height: 32)
            let selected = mode == luckyMode && lucky.recommendations == nil
            if selected { box(r, 16, dark ? rgb(0x505055) : .white, shadow: 3) }
            else if c.hover == c.hits.count { box(r, 16, soft) }
            let text = mode.label, size = width(text, 13, .medium)
            let x = r.midX - (size + 25) / 2
            icon(mode.symbol, R(x: x, y: r.minY, width: 19, height: r.height), 13, selected ? linkBlue : pale)
            label(text, R(x: x + 25, y: r.minY, width: size + 2, height: r.height), 13, selected ? linkBlue : ink, .medium)
            c.tap(r, mode.hint) { self.rollLucky(mode) }
        }
        let hint = lucky.recommendations?.choices[lucky.recommendationIndex].reason ?? luckyMode.hint
        label(hint, R(x: 10, y: y + 47, width: c.bounds.width - 20, height: 24), 12.5, pale, .regular, .center)
    }

    func luckyPage(_ c: Surface) {
        let w = c.bounds.width, h = c.bounds.height
        let modeY = h - min(114, h * 0.21)
        luckyModes(c, at: modeY)
        guard let pick = lucky.pick else {
            let waiting = lucky.pending != nil
            let center = modeY / 2
            icon("dice", R(x: 0, y: center - 76, width: w, height: 54), 40, linkBlue, .regular)
            label(waiting ? L("lucky.picking") : lucky.problem ?? L("lucky.title"),
                  R(x: 0, y: center - 13, width: w, height: 34), 16, ink, .medium, .center)
            if !waiting {
                let empty = catalog.byID.entries.isEmpty
                let text = empty ? L("browse.addMusic") : L("lucky.tryAgain")
                c.pill(text, empty ? "plus" : "dice", R(x: w / 2 - 76, y: center + 38, width: 152, height: 36), primary: true) {
                    if empty { self.addFiles() } else { self.rollLucky() }
                }
            }
            return
        }
        let album = pick.album
        let item = pick.song ?? album.first
        let size = floor(min(412, w * 0.365, modeY - 66))
        let left = max(14, floor((w - size * 1.25 - min(420, w * 0.44) - 50) / 2))
        let center = floor(modeY / 2) - 4
        let art = R(x: left, y: center - size / 2, width: size, height: size)
        let x = floor(art.maxX + size * 0.23 + min(58, w * 0.058))
        let space = w - x - 12
        drawVinyl(art)
        cover(pick.song ?? album.coverTrack, art, 9, 18)
        c.tap(art, L("menu.nowPlaying"), menu: {
            if let song = pick.song { self.songMenu(song) } else { self.albumMenu(album) }
        }) { self.toggleFull() }

        let compact = modeY < 390
        let title = pick.song?.title ?? album.title
        let artist = pick.song?.displayArtist ?? item.displayAlbumArtist
        let fontSize = min(34, max(23, space / 12))
        let textFont = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let lines = width(title, fontSize, .bold) > space ? 2.0 : 1.0
        let line = ceil(textFont.ascender - textFont.descender + textFont.leading)
        let titleHeight = lines * line + 5
        let gap: CGFloat = compact ? 13 : 21
        var y = center - floor((titleHeight + gap * 3 + 145) / 2)
        icon("sparkles", R(x: x, y: y, width: 19, height: 22), 14, linkBlue)
        let heading = lucky.recommendations == nil ? L("lucky.todayPick") : L("music.title")
        label(heading, R(x: x + 24, y: y, width: space - 24, height: 22), 13, linkBlue, .semibold)
        y += 19 + gap
        let titleRect = R(x: x, y: y, width: space, height: titleHeight)
        (title as NSString).draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                 attributes: [.font: textFont, .foregroundColor: ink])
        c.tap(titleRect, title, menu: {
            if let song = pick.song { self.songMenu(song) } else { self.albumMenu(album) }
        }) { self.toggleFull() }
        y += titleHeight
        label(artist, R(x: x, y: y, width: space, height: 28), compact ? 16 : 18, ink, .medium)
        var details = [String]()
        if pick.song != nil { details.append(album.title) }
        if item.year > 0 { details.append(String(item.year)) }
        if !item.field("genre").isEmpty { details.append(item.field("genre")) }
        if pick.song == nil { details.append(songCountText(album.songs.count)) }
        details.append(clock(pick.songs.reduce(0) { $0 + $1.duration }))
        label(details.joined(separator: "  ·  "), R(x: x, y: y + 30, width: space, height: 23), 13, pale)
        y += 53 + gap
        icon(pick.history.played ? "clock.arrow.circlepath" : "gift", R(x: x, y: y, width: 17, height: 23), 13, pale)
        label(pick.history.caption, R(x: x + 23, y: y, width: space - 23, height: 23), 13, pale)
        y += 27 + gap
        let next = lucky.pending != nil ? L("lucky.picking") : pick.song == nil ? L("lucky.reroll") : L("lucky.nextSong")
        let buttonWidth = min(space - 56, max(126, width(next, 13, .medium) + 54))
        c.pill(next, "dice", R(x: x, y: y, width: buttonWidth, height: 40), primary: true) { self.rollLucky() }
        let liked = pick.song == nil ? prefs.shelf.favorites.contains(item.albumID) : prefs.liked.contains(item.id)
        let heart = R(x: x + buttonWidth + 12, y: y, width: 40, height: 40)
        box(heart, 20, soft, edge)
        icon(liked ? "heart.fill" : "heart", heart, 16, liked ? linkBlue : ink)
        let tip = pick.song == nil
            ? (liked ? L("booklets.removeAlbumFromFavorites") : L("booklets.addAlbumToFavorites"))
            : (liked ? L("browse.removeFromFavorites") : L("browse.addToFavorites"))
        c.tap(heart, tip) {
            if let song = pick.song { self.like(song) }
            else { self.toggleAlbumFavorite(item.albumID) }
        }
        if let problem = lucky.problem {
            label(problem, R(x: 0, y: modeY - 29, width: w, height: 22), 13, linkBlue, .medium, .center)
        }
    }
}

// Only the exposed edge is visible. Draw the grooves at display resolution.
private func drawVinyl(_ sleeve: R) {
    let side = floor(sleeve.width * 0.96)
    let disc = R(x: sleeve.minX + sleeve.width * 0.27, y: sleeve.midY - side / 2, width: side, height: side)
    box(disc, side / 2, rgb(0x17181B), shadow: 9)
    let colors = [0x0F1012, 0x34363C, 0x101116, 0x1D1D22, 0x4A4D52, 0x14161A].map { rgb($0) }
    grad(disc.insetBy(dx: 2, dy: 2), colors, 71, side / 2)
    for inset in stride(from: 4.0, to: side * 0.26, by: 2.5) {
        let ring = NSBezierPath(ovalIn: disc.insetBy(dx: inset, dy: inset))
        ring.lineWidth = 0.6
        rgb(0xFFFFFF, 0.16).setStroke()
        ring.stroke()
    }
}
