import AppKit

// An immutable snapshot borrowed for a single bounded read. The existing
// index, audio analysis and catalogue remain the only sources of data.
struct MusicQuery {
    let index: TrackLookup
    let measured: [String: Measurement]
    let taste: MusicTaste?

    func respond(_ data: Data) -> Data? {
        typealias Object = MusicRPC.Object
        guard let query = (try? JSONSerialization.jsonObject(with: data)) as? Object,
              let args = query["arguments"] as? Object else { return nil }
        var result = Object()
        switch query["name"] as? String {
        case "search_library":
            guard Set(args.keys).isSubset(of: ["query", "offset"]),
                  let text = (args["query"] ?? "") as? String, text.utf8.count <= 400,
                  let offset = (args["offset"] ?? 0) as? Int, (0...index.entries.count).contains(offset) else { return nil }
            var rows = [Object]()
            var cursor = offset
            let end = min(offset + 1024, index.entries.count)
            let lower = text.lowercased()
            while cursor < end && rows.count < 20 {
                defer { cursor += 1 }
                let t = index.entries[cursor]
                let label = MusicCandidate.label(t.title), artist = MusicCandidate.label(t.artist)
                let album = MusicCandidate.label(t.album), genre = MusicCandidate.label(t.field("genre"))
                if !lower.isEmpty && ![label, album, artist, genre].contains(where: { $0.lowercased().contains(lower) }) { continue }
                rows.append(["id": "\(index.revision).\(cursor)", "album": album, "title": label, "artist": artist,
                             "year": t.year, "genre": genre, "measured": measured[t.id] != nil])
            }
            result["tracks"] = rows
            if cursor < index.entries.count { result["nextOffset"] = cursor }
        case "get_audio_features":
            guard args.count == 1, let id = args["id"] as? String else { return nil }
            let parts = id.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, Int(parts[0]) == index.revision, let row = Int(parts[1]),
                  index.entries.indices.contains(row) else { return nil }
            let t = index.entries[row]
            result = ["sampleRate": t.rate, "bits": t.bits, "durationSeconds": t.duration]
            if let m = measured[t.id], m.stamp == t.stamp {
                result["lufs"] = m.lufs
                result["peak"] = m.peak
                result["crest"] = m.crest
            }
        case "get_music_profile":
            guard args.isEmpty else { return nil }
            result = ["artists": taste?.artists ?? [], "genres": taste?.genres ?? []]
        default: return nil
        }
        return try? JSONSerialization.data(withJSONObject: result)
    }
}

extension Player {
    func openMusicBridge() -> MusicBridge? {
        MusicBridge { [weak self] data in
            let snapshot = DispatchQueue.main.sync { () -> MusicQuery? in
                guard let self, self.musicBridge != nil else { return nil }
                return MusicQuery(index: self.catalog.byID, measured: self.prefs.shelf.measurements, taste: self.music.cache.taste)
            }
            return snapshot?.respond(data)
        }
    }

    func toggleMusicSharing() {
        if let bridge = musicBridge {
            bridge.stop()
            musicBridge = nil
            message(L("music.revoked"))
            return
        }
        let alert = NSAlert()
        alert.messageText = L("music.share")
        alert.informativeText = L("music.shareHelp")
        alert.addButton(withTitle: L("action.cancel"))
        alert.addButton(withTitle: L("music.shareConfirm"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard let path = Bundle.main.executableURL?.path, let bridge = openMusicBridge() else {
            message(L("music.bridgeError"))
            return
        }
        let config: [String: Any] = ["command": path, "args": ["--music-mcp"],
                                     "env": [MusicBridge.variable: bridge.session.uuidString]]
        guard let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["phonocove": config]],
            options: [.prettyPrinted, .withoutEscapingSlashes]), let text = String(data: data, encoding: .utf8) else { return }
        musicBridge = bridge
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message(L("music.shared"))
    }
}
