#if DEBUG
    import AppKit
    extension Player {
        // Offscreen regression fixtures. No audio session is created.
        func checkAlbums() {
            func song(_ root: String, _ album: String, _ disc: Int, _ n: Int) -> Track {
                Track(
                    path: "/fixture/\(root)/CD\(disc)/\(n).wav", title: "唱片 \(n)", artist: "示例",
                    album: album, format: "WAV", rate: 96000, bits: 24, duration: 180, number: n,
                    albumID: root + "\u{1f}" + album, disc: disc)
            }
            let raw = [song("A", "远岸", 2, 2), song("B", "远岸 [MASTER]", 1, 1), song("A", "远岸", 1, 2), song("A", "远岸", 1, 1)]
            var rules = AlbumRules()
            let a = Album.organize(raw, rules: rules)
            precondition(a.count == 1 && a[0].versions.count == 2 && a[0].songs.count == 3)
            precondition(a[0].discs.map(\.number) == [1, 2] && a[0].songs[0].id == raw.last!.id)
            rules.preferred[a[0].familyID] = raw[1].albumID
            precondition(Album.organize(raw, rules: rules)[0].first.path == raw[1].path)
            rules.split.insert(raw[0].albumID)
            precondition(Album.organize(raw, rules: rules).count == 3)
            rules = AlbumRules()
            rules.joined[raw[1].albumID] = [raw[1].albumID, raw[0].albumID]
            let b = Album.organize(raw, rules: rules)
            precondition(b.count == 1 && b[0].songs.count == 4 && b[0].discs.map(\.number) == [1, 2, 3])
            let original = prefs
            prefs.organization = rules
            section = 0
            grid = false
            section = 1
            grid = true
            let stored = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
            precondition(stored.organization?.joined == rules.joined && stored.grid && stored.recentGrid == false)
            prefs = original
            print("Album grouping, disc boundaries, preferred editions, manual joins/splits and independent layouts passed")
        }
    }
#endif
