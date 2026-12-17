import AppKit

extension Player {
    func portrait(_ person: ArtistCard, in r: R) {
        let radius = r.width / 2
        if let key = prefs.artistRules?.photos[person.id], let image = overrideArt(key) {
            pic(image, r, radius, shadow: 3)
        } else if let first = person.tracks.first, let cover = art(first.albumCoverTrack) {
            pic(cover, r, radius, shadow: 3)
        } else {
            grad(r, dark ? [rgb(0x42454C), rgb(0x303136)] : [rgb(0xEDF1F6), rgb(0xDCE3EB)], 60, radius)
            let initials = String(person.name.prefix(1)).uppercased()
            label(initials, r, r.width * 0.32, dark ? rgb(0xCBD4DE) : rgb(0x62748A), .medium, .center)
        }
    }

    func artistWall(_ c: Surface) {
        let cols = peopleColumns, size = portraitSize
        let step = c.bounds.width / CGFloat(cols), dy = portraitStride
        for line in rows(c, 6, dy, (catalog.people.count + cols - 1) / cols) {
            for col in 0..<cols {
                let i = line * cols + col
                guard catalog.people.indices.contains(i) else { continue }
                let card = catalog.people[i]
                let x = CGFloat(col) * step, y = 6 + CGFloat(line) * dy
                let r = R(x: round(x + (step - size) / 2), y: y, width: size, height: size)
                portrait(card, in: r)
                let menu = { self.artistMenu(card) }
                if c.hover == c.hits.count { box(r, size / 2, rgb(0, 0.08)) }
                c.tap(R(x: x + 5, y: y, width: step - 10, height: size + 74), card.name, menu: menu) {
                    self.visitArtist(card)
                }
                let maxName = step - 50
                let titleWidth = min(maxName, width(card.name, 16, .semibold) + 5)
                label(card.name, R(x: r.midX - titleWidth / 2, y: r.maxY + 9, width: titleWidth, height: 24),
                      16, ink, .semibold, .center)
                c.button("ellipsis", R(x: r.midX + titleWidth / 2, y: r.maxY + 9, width: 24, height: 24),
                         12, pale, L("artistView.manage", card.name), menu)
                let sub = card.subtitle
                let count = songCountText(card.tracks.count)
                let line = R(x: x + 8, y: r.maxY + 34, width: step - 16, height: 20)
                label(sub.isEmpty ? count : sub, line, 13, pale, .regular, .center)
                if !sub.isEmpty { label(count, line.offsetBy(dx: 0, dy: 20), 12, pale, .regular, .center) }
            }
        }
    }

    func artistHeader(_ c: Surface, _ card: ArtistCard) {
        let w = c.bounds.width
        let menu = { self.artistMenu(card) }
        if c.visibleRect.minY < 155 {
            let r = R(x: 6, y: 5, width: 144, height: 144)
            portrait(card, in: r)
            if c.hover == c.hits.count {
                box(r, 72, rgb(0, 0.22))
                icon("camera.fill", r, 25, .white)
            }
            c.tap(r, L("artistView.chooseArtistPhoto"), menu: menu) { self.pickArtistPhoto(card) }
            let x: CGFloat = 178
            label(card.name, R(x: x, y: 4, width: w - x, height: 40), 30, ink, .bold)
            let sub = card.subtitle
            if !sub.isEmpty {
                label(sub, R(x: x + 1, y: 46, width: w - x - 4, height: 23), 15, pale, .medium)
            }
            let info = L("artist.albumAndSongCount", catalog.albums.count.formatted(), card.tracks.count.formatted())
            label(info, R(x: x + 1, y: sub.isEmpty ? 52 : 70, width: w - x, height: 24), 14, pale)
            let list = selected
            let none = list.isEmpty
            let title = catalog.artistTab == .popular && !none ? L("artistView.playTopSongs")
                : (catalog.artistTab == .collaborations && !none ? L("artistView.playCollabs") : L("artistEdit.playAll"))
            if none {
                c.pill(L("artistView.viewAllSongs"), "music.note.list", R(x: x, y: 107, width: 142, height: 35)) {
                    self.switchArtistTab(.songs)
                }
            } else {
                c.pill(title, "play.fill", R(x: x, y: 107, width: 150, height: 35), primary: true) { self.play(list, 0) }
                c.pill(L("booklets.addToQueue"), "text.badge.plus", R(x: x + 162, y: 107, width: 135, height: 35)) { self.enqueue(list) }
                c.button("ellipsis", R(x: x + 308, y: 107, width: 34, height: 35), 15, ink, L("artistView.artistOptions"), menu)
            }
        }
        if c.visibleRect.minY < profileTop {
            var x: CGFloat = 4
            let y: CGFloat = 164
            box(R(x: 0, y: y + 36, width: w, height: 0.8), 0, edge)
            for tab in ArtistTab.allCases {
                let active = catalog.artistTab == tab
                let span = width(tab.title, 15, .semibold) + 2
                let r = R(x: x, y: y, width: span, height: 32)
                if active { box(R(x: x, y: y + 34.5, width: span, height: 2.5), 1.25, linkBlue) }
                label(tab.title, r, 15, active ? linkBlue : pale, active ? .semibold : .medium, .center)
                c.tap(r.insetBy(dx: -7, dy: -4), tab.title) { self.switchArtistTab(tab) }
                x += span + 32
            }
            switch catalog.artistTab {
            case .records:
                let text = newestFirst ? L("artistView.newestFirst") : L("artistView.oldestFirst")
                let r = R(x: w - 128, y: y + 1, width: 126, height: 30)
                if c.hover == c.hits.count { box(r, 8, soft) }
                icon("arrow.up.arrow.down", R(x: r.minX + 7, y: r.minY, width: 25, height: 30), 12, pale)
                label(text, R(x: r.minX + 34, y: r.minY, width: 92, height: 30), 13, pale)
                c.tap(r, L("artistView.reverseYearOrder")) { self.newestFirst.toggle(); self.recompute(top: true) }
            case .songs:
                c.pill(quality.short, "line.3.horizontal.decrease.circle",
                       R(x: w - 181, y: y - 1, width: 99, height: 30), primary: quality != .any) {
                    self.qualityMenu(allowSmart: false).show()
                }
                label(trackCountText(selected.count), R(x: w - 80, y: y, width: 72, height: 30), 12, pale, .medium, .right)
            default:
                label(trackCountText(selected.count), R(x: w - 150, y: y, width: 142, height: 30), 13, pale, .medium, .right)
            }
        }
    }

    func artistPage(_ c: Surface, _ card: ArtistCard) {
        artistHeader(c, card)
        if catalog.artistTab == .records { albumTiles(c, top: profileTop + 5); return }
        guard selected.isEmpty else { songRows(c); return }
        let text: String, symbol: String
        switch catalog.artistTab {
        case .popular:
            symbol = "chart.bar"
            text = L("artistView.songsRankByPlayCountAfter")
        case .collaborations:
            symbol = "person.2"
            text = L("artistView.noCollaborationsWithMultipleCreditedArtists")
        default:
            symbol = "waveform"
            text = L("artistView.noSongsMatchTheCurrentQuality")
        }
        let y = profileTop + max(32, min(125, (c.bounds.height - profileTop - 85) / 2))
        icon(symbol, R(x: 0, y: y, width: c.bounds.width, height: 42), 28, pale)
        label(text, R(x: 0, y: y + 47, width: c.bounds.width, height: 30), 14, pale, .regular, .center)
    }
}
