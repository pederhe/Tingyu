#if DEBUG
    import AppKit

    extension Player {
        func checkArtistRules() {
            let data = ["谭咏麟", "譚詠麟", "Alan Tam", "Alan Tam & 王菲", "王菲", "Alan Tame"].enumerated().map { i, name in
                Track(path: "/fixture/\(i).wav", title: "测试歌曲 \(i)", artist: name, album: "测试专辑 \(i)",
                      format: i == 1 ? "FLAC" : "WAV", rate: 96000, bits: 24, duration: 180, year: i == 5 ? 0 : 1990 + i)
            }
            var test = Catalog()
            test.byID = TrackLookup(data, 0)
            let index = test.byID.artists
            let cards = ArtistCard.directory(test.byID)
            let lead = cards.first { $0.name == "谭咏麟" }!
            let guest = cards.first { $0.name == "王菲" }!
            let other = cards.first { $0.name == "Alan Tame" }!
            precondition(cards.count == 3 && lead.tracks.count == 4 && guest.tracks.count == 2 && other.tracks.count == 1)
            precondition(lead.credits(in: index).count == 3)
            let original = data.map(\.artist)
            var state = Settings()
            state.playCounts = [data[1].id: 4, data[3].id: 10, data[2].id: 0]
            for tab in ArtistTab.allCases {
                test.organizeArtists(data, search: false, focus: lead.id, tab: tab, state: state, quality: .flac,
                                     newest: true, reuse: cards)
                switch tab {
                case .records: precondition(test.albums.map(\.first.year) == [1993,1992,1991,1990])
                case .popular: precondition(test.display.map(\.id) == [data[3].id,data[1].id])
                case .collaborations: precondition(test.display.map(\.id) == [data[3].id])
                case .songs: precondition(test.display.map(\.id) == [data[1].id])
                }
            }
            var rules = ArtistRules()
            rules.separate(lead, credit: "Alan Tam", to: "split:1", name: "分开显示")
            let separated = TrackLookup(data, 1, artists: rules)
            let apart = ArtistCard.directory(separated)
            let detached = apart.first { $0.name == "分开显示" }!
            precondition(apart.count == 4 && detached.tracks.count == 2)
            rules.merge(detached, into: apart.first { $0.id == lead.id }!, using: separated.artists)
            let merged = TrackLookup(data, 2, artists: rules)
            precondition(ArtistCard.directory(merged).count == 3 && merged.matching(data, "Alan Tam", path: false, all: true).count == 4)
            rules = ArtistRules()
            rules.separate(lead, album: data[3].albumID, to: "split:2", name: "另一位", using: index)
            let exception = TrackLookup(data, 3, artists: rules)
            let namesakes = ArtistCard.directory(exception)
            precondition(namesakes.count == 4 && namesakes.first { $0.id == guest.id }!.tracks.count == 2)
            let isolated = namesakes.first { $0.id == "split:2" }!
            precondition(isolated.tracks.map(\.id) == [data[3].id])
            rules.merge(isolated, into: other, using: exception.artists)
            let last = TrackLookup(data, 4, artists: rules)
            precondition(last.artists.ids("Alan Tam", albumID: data[2].albumID) == [lead.id])
            precondition(last.artists.ids("Alan Tam", albumID: data[3].albumID) == [other.id])
            precondition(data.map(\.artist) == original && rules.valid)
            let coded = try! JSONEncoder().encode(rules)
            let roundTrip = try! JSONDecoder().decode(ArtistRules.self, from: coded)
            precondition(roundTrip == rules)
            print("Passed artist cards, collaboration, year order, playback ranking, quality, aliases, same-name exceptions and round trip")
        }
    }
#endif
