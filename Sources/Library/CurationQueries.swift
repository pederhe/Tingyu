import Foundation

extension CurationContext {
    // Callers pass the capability fixed at creation of the IPC port. The
    // client-side schema and environment are never used to grant access.
    func respond(_ data: Data, proposals: Bool, enqueue: ([CurationSuggestion]) -> Bool) -> Data? {
        guard data.count <= 8192, let body = (try? JSONSerialization.jsonObject(with: data)) as? Object,
              let name = body["name"] as? String, let args = body["arguments"] as? Object else { return nil }
        var result: Object
        do {
            if MetadataProtocol.reads.contains(name) {
                result = try read(name, args)
            } else if proposals && name == "get_change_set" {
                result = try page(args, count: pending.count) { i in
                    let item = pending[i]
                    return ["target": item.target, "field": item.field,
                            "value": MusicCandidate.label(item.value, size: 400), "local": item.local]
                }
            } else if proposals && (name == "validate_changes" || MetadataProtocol.submission.contains(name)) {
                let changes = try validate(name, args)
                let submit = name != "validate_changes"
                if submit && !enqueue(changes) { throw CurationFailure("refresh_required") }
                result = ["validated": changes.count, "queued": submit, "applied": false]
            } else { throw CurationFailure("scope_denied") }
        } catch let error as CurationFailure { result = ["error": error.reason] }
        catch { return nil }
        return try? JSONSerialization.data(withJSONObject: result)
    }

    private func page(_ args: Object, count: Int, item: (Int) -> Object?) throws -> Object {
        guard var offset = (args["offset"] ?? 0) as? Int, (0...count).contains(offset)
        else { throw CurationFailure("invalid_offset") }
        let end = min(count, offset + 1024)
        var rows = [Object]()
        while offset < end && rows.count < 20 {
            if let row = item(offset) { rows.append(row) }
            offset += 1
        }
        var result: Object = ["items": rows]
        if offset < count { result["nextOffset"] = offset }
        return result
    }

    private func edition(_ n: Int) -> Object {
        let e = audit.releases[n], t = audit.first(n)
        return ["id": audit.reference("e", n), "album": MusicCandidate.label(t.album, size: 200),
                "albumartist": MusicCandidate.label(t.albumArtist, size: 200), "year": t.year,
                "edition": t.editionYear ?? 0, "format": MusicCandidate.label(t.format),
                "tracks": e.rows.count, "changed": e.changed, "issues": e.issues.map(\.rawValue)]
    }

    private func readable(_ ref: String, _ rows: [Int], track: Bool) -> Object {
        var tags = Object(), mixed = [String](), protected = [String]()
        for key in MetadataProtocol.fields where MetadataProtocol.trackOnly.contains(key) == track {
            let first = audit.index.entries[rows[0]].field(key)
            tags[key] = MusicCandidate.label(first, size: 400)
            if rows.contains(where: { audit.index.entries[$0].field(key) != first }) { mixed.append(key) }
            if audit.isProtected(ref, field: key, rules: state) ||
                (state.protectManual && rows.contains(where: { edits[audit.index.entries[$0].id]?[key] != nil })) {
                protected.append(key)
            }
        }
        return ["tags": tags, "mixed": mixed, "protected": protected]
    }

    private func people(_ name: String, _ t: Track) -> [String] {
        audit.index.artists.ids(name, albumID: t.albumID).prefix(16).compactMap {
            audit.personNumbers[$0].map { audit.reference("p", $0) }
        }
    }

    private func read(_ name: String, _ args: Object) throws -> Object {
        let error = CurationFailure("invalid_arguments")
        func fold(_ input: String) -> String {
            input.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
        }
        guard let text = (args["query"] ?? "") as? String, text.count <= 120 else { throw error }
        let query = fold(text)
        switch name {
        case "get_library_summary":
            guard args.isEmpty else { throw error }
            return ["tracks": audit.index.entries.count, "editions": audit.releases.count, "albums": audit.families.count,
                    "artists": audit.persons.count, "withIssues": audit.affectedCount, "changed": audit.changedCount,
                    "issues": Dictionary(uniqueKeysWithValues: audit.issueCounts.map { ($0.key.rawValue, $0.value) })]
        case "get_metadata_rules":
            guard args.isEmpty else { throw error }
            return ["artistStyle": state.artistStyle, "yearStyle": state.yearStyle, "stripFormat": state.stripFormat,
                    "protectManual": state.protectManual, "externalReferences": state.allowReferences,
                    "locked": state.locked.sorted(), "instruction": state.instruction,
                    "editionFields": MetadataProtocol.fields.filter { !MetadataProtocol.trackOnly.contains($0) },
                    "trackFields": MetadataProtocol.trackOnly.sorted(), "requiresHumanApproval": true]
        case "list_albums", "find_metadata_issues":
            guard Set(args.keys).isSubset(of: ["query", "offset", "changedOnly"]),
                  let changed = (args["changedOnly"] ?? false) as? Bool else { throw error }
            return try page(args, count: audit.releases.count) { i in
                let release = audit.releases[i]
                if (changed && !release.changed) || (name == "find_metadata_issues" && release.issues.isEmpty) { return nil }
                let result = edition(i)
                if !query.isEmpty && !["album", "albumartist"].contains(where: {
                    fold(result[$0] as? String ?? "").contains(query)
                }) { return nil }
                return result
            }
        case "find_similar_artists":
            guard !query.isEmpty, Set(args.keys).isSubset(of: ["query", "offset"]) else { throw error }
            return try page(args, count: audit.persons.count) { i in
                let person = audit.persons[i], name = MusicCandidate.label(person.name)
                let aliases = person.aliases.prefix(24).map { MusicCandidate.label($0) }.filter { !$0.isEmpty }
                guard ([name] + aliases).contains(where: { fold($0).contains(query) }) else { return nil }
                return ["id": audit.reference("p", i), "name": name, "aliases": aliases]
            }
        default: break
        }
        guard let ref = args["id"] as? String, let n = audit.resolve(ref, "e") else { throw CurationFailure("expired_id") }
        let e = audit.releases[n], t = audit.first(n)
        switch name {
        case "get_album_details":
            guard args.count == 1, e.rows.count <= 2048 else { throw error }
            var result = edition(n)
            result.merge(readable(ref, e.rows, track: false)) { _, new in new }
            result["artists"] = people(t.albumArtist, t)
            return result
        case "get_album_editions":
            guard Set(args.keys).isSubset(of: ["id", "offset"]) else { throw error }
            let family = audit.families[e.family] ?? []
            return try page(args, count: family.count) { edition(family[$0]) }
        case "get_album_tracks":
            guard Set(args.keys).isSubset(of: ["id", "offset"]) else { throw error }
            return try page(args, count: e.rows.count) { i in
                let row = e.rows[i], song = audit.index.entries[row], id = audit.reference("t", row)
                var result = readable(id, [row], track: true)
                result["id"] = id
                result["artists"] = people(song.artist, song)
                result["seconds"] = song.duration.isFinite ? song.duration.rounded() : 0
                return result
            }
        case "match_release":
            guard state.allowReferences else { throw CurationFailure("references_disabled") }
            guard Set(args.keys).isSubset(of: ["id", "album", "artist", "catalog", "seconds"]),
                  let album = args["album"] as? String, !album.isEmpty, album.count <= 200,
                  let artist = args["artist"] as? String, !artist.isEmpty, artist.count <= 200,
                  let catalog = (args["catalog"] ?? "") as? String, catalog.count <= 80,
                  let seconds = args["seconds"] as? [Int], (1...256).contains(seconds.count),
                  seconds.allSatisfy({ (0...86400).contains($0) }) else { throw error }
            let catalogNumber = MusicCandidate.label(t.field("catalognumber"))
            var close = 0, measured = 0
            for (row, duration) in zip(e.rows, seconds) {
                let time = audit.index.entries[row].duration
                if duration > 0 && time.isFinite && time > 0 {
                    measured += 1
                    if abs(time - Double(duration)) <= 2 { close += 1 }
                }
            }
            var result: Object = ["sameAlbum": fold(state.cleanAlbum(MusicCandidate.label(t.album, size: 200))) == fold(album),
                "sameArtist": fold(MusicCandidate.label(t.albumArtist, size: 200)) == fold(artist),
                "sameTrackCount": e.rows.count == seconds.count, "comparableDurations": measured, "withinTwoSeconds": close]
            if !catalogNumber.isEmpty && !catalog.isEmpty { result["sameCatalog"] = fold(catalogNumber) == fold(catalog) }
            return result
        default: throw error
        }
    }
}
