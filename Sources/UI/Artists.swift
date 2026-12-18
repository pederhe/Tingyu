import AppKit

enum ArtistTab: CaseIterable {
    case records, popular, songs, collaborations
    var title: String {
        switch self {
        case .records: return L("library.albums")
        case .popular: return L("artists.topSongs")
        case .songs: return L("artists.allSongs")
        case .collaborations: return L("artists.collaborations")
        }
    }
}

struct ArtistCard {
    let person: ArtistIdentity
    let tracks: [Track]
    var id: String { person.id }
    var name: String { tracks.first?.displayCredit(person.name) ?? artistDisplayName(person.name) }
    var subtitle: String { person.aliases.joined(separator: "  ·  ") }

    // Each recording stays a single library item, even when credited to several people.
    // Keep full membership while searching so opening a card always shows all its music.
    static func directory(_ lookup: TrackLookup, within selection: [Track]? = nil) -> [ArtistCard] {
        let artists = lookup.artists
        var sets = [String: [Track]]()
        for t in selection ?? lookup.entries {
            for id in artists.ids(t.artist, albumID: t.albumID) {
                sets[id, default: []].append(t)
            }
        }
        var result = [ArtistCard]()
        for (id, tracks) in sets {
            guard let person = artists.people[id] else { continue }
            result.append(ArtistCard(person: person, tracks: tracks))
        }
        return result.sorted {
            if $0.name == $1.name { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

extension Catalog {
    mutating func organizeArtists(_ found: [Track], search: Bool, focus: String?, tab: ArtistTab,
                                  state: Settings, quality: Fidelity, newest: Bool, reuse: [ArtistCard]) {
        directory = reuse.isEmpty ? ArtistCard.directory(byID) : reuse
        let names = byID.artists
        guard let focus, let card = directory.first(where: { $0.id == focus }) else {
            if search {
                var visible = Set<String>()
                for t in found { visible.formUnion(names.ids(t.artist, albumID: t.albumID)) }
                people = directory.filter { visible.contains($0.id) }
            } else {
                people = directory
            }
            display = found
            return
        }
        profile = card
        artistTab = tab
        albums = Album.organize(card.tracks, rules: state.organization ?? AlbumRules())
        albums.sort {
            let a = $0.first.year, b = $1.first.year
            if a != b {
                if a == 0 || b == 0 { return a != 0 }
                return newest ? a > b : a < b
            }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        let ordered = albums.flatMap { $0.versions.flatMap(\.songs) }
        switch tab {
        case .records: display = ordered
        case .songs: display = quality == .any ? ordered : ordered.filter(quality.matches)
        case .collaborations:
            display = ordered.filter { names.ids($0.artist, albumID: $0.albumID).count > 1 }
        case .popular:
            let plays = state.playCounts ?? [:]
            display = ordered.filter { (plays[$0.id] ?? 0) > 0 }.sorted {
                (plays[$0.id] ?? 0) > (plays[$1.id] ?? 0)
            }
        }
    }
}

extension Player {
    var artistRules: ArtistRules { prefs.artistRules ?? ArtistRules() }
    var onPeople: Bool {
        detail == nil && ((section == 2 && catalog.profile == nil) ||
            (inShelf && !showingCards && shelfRequest.view == .artists))
    }
    var onProfile: Bool { section == 2 && detail == nil && catalog.profile != nil }
    var onPopular: Bool { onProfile && catalog.artistTab == .popular }
    var profileTop: CGFloat { 211 }
    var peopleColumns: Int { max(2, Int((page.bounds.width + gap) / 193)) }
    var portraitSize: CGFloat { min(190, floor(page.bounds.width / CGFloat(peopleColumns)) - 32) }
    var portraitStride: CGFloat { portraitSize + 101 }
    var peopleHeight: CGFloat {
        CGFloat((catalog.people.count + peopleColumns - 1) / peopleColumns) * portraitStride + 10
    }
    func visitArtist(_ artist: ArtistCard) {
        if inShelf {
            shelfArtistY = scroll.contentView.bounds.minY
            shelfRequest.artist = artist.person
            setShelfView(.albums)
            return
        }
        artistReturn = scroll.contentView.bounds.origin
        restorePeopleScroll = false
        artistID = artist.id
        detail = nil
        switchArtistTab(.records)
    }
    func switchArtistTab(_ tab: ArtistTab) {
        artistTab = tab
        quality = .any
        recompute(top: true)
    }
    func returnToPeople() {
        artistID = nil
        quality = .any
        restorePeopleScroll = true
        recompute(top: true)
    }
    func playCountDidChange() {
        if let id = prefs.playProgress?.trackID {
            let now = Date().timeIntervalSince1970
            var events = prefs.shelf.events[id] ?? []
            events.removeAll { $0 < now - 30 * 86400 }
            events.append(now)
            prefs.shelf.events[id] = events
        }
        if onPopular || smartIndex != nil || inCustomShelf { recompute() }
    }
}
