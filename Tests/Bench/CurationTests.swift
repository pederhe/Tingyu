#if DEBUG
import AppKit

private typealias MetadataObject = MusicRPC.Object

extension Player {
    func measureCuration() {
        let started = ProcessInfo.processInfo.systemUptime
        let (audit, memo) = CurationAudit.build(catalog.byID, rules: albumRules, artists: artistRules,
            state: CurationRules(), previous: [:], wall: catalog.albums)
        let repeated = ProcessInfo.processInfo.systemUptime
        let (again, refreshed) = CurationAudit.build(catalog.byID, rules: albumRules, artists: artistRules,
            state: CurationRules(), previous: memo, wall: catalog.albums)
        let end = ProcessInfo.processInfo.systemUptime
        precondition(audit.changedCount == 5000 && again.changedCount == 0 && refreshed == memo)
        print("Curation 50k / 5k editions, first ms", (repeated - started) * 1000,
              "repeat ms", (end - repeated) * 1000, "repeat diagnoses", again.changedCount,
              "audit JSON bytes", try! JSONEncoder().encode(memo).count)
    }

    private func checkCurationRules() throws {
        func song(_ i: Int, _ group: String, _ artist: String, _ album: String) -> Track {
            Track(path: "/Archive/\(group)/\(i).flac", title: "Part \(i)", artist: artist, album: album,
                  format: "FLAC", rate: 44100, bits: 16, duration: 100, number: i)
        }
        var tracks = [song(1, "a", "Alice", "Suite [FLAC]"), song(2, "a", "Alice", "Suite [FLAC]"),
                      song(1, "b", "Bruno", "Suite CD 2")]
        tracks[0].fields = ["comment": "private note", "intro": "private note", "catalognumber": "CAT-4"]
        var rules = CurationRules()
        let index = TrackLookup(tracks, 7)
        let (audit, memo) = CurationAudit.build(index, rules: AlbumRules(), artists: ArtistRules(), state: rules, previous: [:])
        precondition(audit.releases.count == 2 && audit.changedCount == 2 && audit.affectedCount == 2)
        precondition(audit.releases[1].issues.contains(.possibleDisc))
        precondition(rules.cleanAlbum("Suite [Remastered]") == "Suite [Remastered]")
        precondition(rules.cleanAlbum("Suite [24bit/96kHz]") == "Suite")
        tracks[1].title = "Revised"
        let (updated, _) = CurationAudit.build(TrackLookup(tracks, 8), rules: AlbumRules(), artists: ArtistRules(),
                                               state: rules, previous: memo)
        precondition(updated.changedCount == 1 && !updated.releases[1].changed)
        let a = audit.reference("e", 0), b = audit.reference("e", 1)
        precondition(updated.resolve(a, "e") == nil)
        let change: MetadataObject = ["target": a, "field": "year", "value": "1980", "reason": "Year of first release"]
        let invalid: MetadataObject = ["target": a, "field": "edition", "value": "-1", "reason": "invalid"]
        let batch: MetadataObject = ["changes": [change]]
        func context(_ edits: Corrections = [:]) -> CurationContext {
            CurationContext(audit: audit, state: rules, edits: edits, pending: [])
        }
        func invoke(_ name: String, _ args: MetadataObject, _ proposals: Bool = true) throws -> MetadataObject {
            let data = try JSONSerialization.data(withJSONObject: ["name": name, "arguments": args])
            let response = context().respond(data, proposals: proposals) { _ in fatalError("Unexpected enqueue") }!
            let text = String(decoding: response, as: UTF8.self)
            precondition(!text.contains("private note") && !text.contains("Archive"))
            return try JSONSerialization.jsonObject(with: response) as! MetadataObject
        }
        let check = try invoke("validate_changes", batch)
        precondition(check["queued"] as? Bool == false)
        let listed = try invoke("list_albums", ["query": "alice", "changedOnly": true], false)
        precondition((listed["items"] as? [MetadataObject])?.count == 1)
        let problems = try invoke("find_metadata_issues", [:], false)
        precondition((problems["items"] as? [MetadataObject])?.count == 2)
        let summary = try invoke("get_library_summary", [:], false)
        precondition(summary["withIssues"] as? Int == 2)
        let policy = try invoke("get_metadata_rules", [:], false)
        precondition(policy["requiresHumanApproval"] as? Bool == true)
        let identities = try invoke("find_similar_artists", ["query": "bruno"], false)
        precondition((identities["items"] as? [MetadataObject])?.count == 1)
        let denied = try invoke("get_change_set", [:], false)
        precondition(denied["error"] as? String == "scope_denied")
        for name in ["get_album_details", "get_album_tracks", "get_album_editions"] {
            let reply = try invoke(name, ["id": a], false)
            precondition(reply["error"] == nil)
        }
        let invalidResult = try invoke("propose_metadata_changes", ["changes": [change, invalid]])
        precondition(invalidResult["error"] as? String == "invalid_number")
        let duplicate = try invoke("validate_changes", ["changes": [change, change]])
        precondition(duplicate["error"] as? String == "conflict")
        let source = "https://example.org/release/4"
        var cited = change
        cited["source"] = source
        let request: MetadataObject = ["id": a, "album": "Suite", "artist": "Alice", "catalog": "CAT-4", "seconds": [100, 102]]
        let blocked = try invoke("match_release", request)
        precondition(blocked["error"] as? String == "references_disabled")
        precondition((try? context().validate("validate_changes", ["changes": [cited]])) == nil)
        rules.allowReferences = true
        let matching = try invoke("match_release", request)
        precondition(matching["withinTwoSeconds"] as? Int == 2 && matching["sameCatalog"] as? Bool == true)
        let citedChanges = try context().validate("validate_changes", ["changes": [cited]])
        let (edits, receipt) = try context().prepare(citedChanges)
        precondition(receipt.sources == [source] && edits.count == 2)
        let restored = try receipt.restore(edits, albums: AlbumRules(), artists: ArtistRules())
        precondition(restored.isEmpty)
        var conflict = edits
        conflict[tracks[0].id]?["year"] = "2024"
        precondition((try? receipt.restore(conflict, albums: AlbumRules(), artists: ArtistRules())) == nil)
        precondition((try? context(conflict).validate("validate_changes", batch)) == nil)
        rules.locked.insert("year")
        precondition((try? context().validate("validate_changes", batch)) == nil)
        rules.protected.insert(audit.lockKey(a, field: "album")!)
        precondition(context().automatic([0, 1]).isEmpty)
        rules.protected.removeAll()
        let local = context().automatic([0, 1])
        precondition(local.count == 1 && local[0].value == "Suite" && local[0].affected == 2 && local[0].local)
        for name in MetadataProtocol.relations {
            let artist = name == "propose_artist_merge"
            let pair: MetadataObject = ["keep": artist ? audit.reference("p", 0) : a,
                                        "other": artist ? audit.reference("p", 1) : b, "reason": "Confirmed by owner"]
            let proposal = try context().validate(name, pair)
            let (_, receipt) = try context().prepare(proposal)
            if artist { precondition(receipt.newArtists?.overrides.isEmpty == false) }
            else if name == "propose_album_group" { precondition(receipt.newAlbums?.families.count == 1) }
            else {
                precondition(receipt.newAlbums?.joined.values.first?.count == 2)
                let renumber = ["target": audit.reference("t", 0), "field": "disc", "value": "2", "reason": "Disc"]
                let view = CurationContext(audit: audit, state: rules, edits: [:], pending: proposal)
                precondition((try? view.validate("validate_changes", ["changes": [renumber]])) == nil)
            }
        }
        print("Curation rules, incremental audit, external comparisons, private tags, mixed batches and undo conflicts passed")
    }

    @MainActor func verifyCuration(_ snap: (String, NSView?) -> Void) async {
        try! checkCurationRules()
        let initial = prefs.shelf.edits
        let session = CurationSession(self)
        curator = session
        let controller = CurationWindow(session)
        curationWindow = controller
        session.refresh()
        @MainActor func ready(_ line: Int = #line) async {
            for _ in 0..<500 {
                if session.context() != nil { return }
                try! await Task.sleep(nanoseconds: 20_000_000)
            }
            fatalError("Incomplete audit at \(line)")
        }
        await ready()
        controller.window.contentView?.layoutSubtreeIfNeeded()
        snap("curation", controller.window.contentView)
        let before = session.audit!, era = revision
        let a = before.reference("e", 0)
        let id = before.first(0).id
        let changes = [["target": a, "field": "genre", "value": "Review fixture", "reason": "Matching edition"],
                       ["target": a, "field": "label", "value": "New label", "reason": "Catalogue"],
                       ["target": a, "field": "country", "value": "JP", "reason": "Other"]]
        let input = try! JSONSerialization.data(withJSONObject: ["name": "propose_metadata_changes",
                                                                  "arguments": ["changes": changes]])
        let read = session.share(proposals: false)!.session
        let denied = await Task.detached { MusicBridge.query(read, input) }.value
        precondition(String(decoding: denied!, as: UTF8.self).contains("scope_denied") && session.pending.isEmpty)
        let write = session.share(proposals: true)!.session
        let revoked = await Task.detached { MusicBridge.query(read, input) }.value
        precondition(revoked == nil)
        let reply = await Task.detached { MusicBridge.query(write, input) }.value
        precondition(String(decoding: reply!, as: UTF8.self).contains("queued") && session.pending.count == 3)
        precondition(prefs.shelf.edits == initial && revision == era)
        controller.showChanges()
        controller.render()
        snap("curationReview", controller.window.contentView)
        session.commit([0, 1])
        await ready()
        precondition(revision == era + 1 && prefs.shelf.edits[id]?["genre"] == "Review fixture")
        precondition(session.pending.count == 1 && session.pending.first?.field == "country")
        precondition(session.pending.first?.target != a && prefs.shelf.edits[id]?["country"] == nil)
        precondition(prefs.curationReceipt != nil && catalog.byID[id]?.field("label") == "New label")
        let stale = await Task.detached { MusicBridge.query(write, input) }.value
        precondition(String(decoding: stale!, as: UTF8.self).contains("invalid_target") && session.pending.count == 1)
        save(true)
        let loaded = try! RecordStore(settingsURL).read()
        precondition(loaded.curationReceipt == prefs.curationReceipt)
        session.commit([], undo: true)
        await ready()
        precondition(revision == era + 2 && prefs.shelf.edits == initial && prefs.curationReceipt == nil)
        session.reject([0], lock: true)
        await ready()
        precondition(session.state.protected.count == 1 && session.pending.isEmpty && session.bridge == nil)
        let closedGrant = await Task.detached { MusicBridge.query(write, input) }.value
        precondition(closedGrant == nil && session.audit?.changedCount == 0)
        let lastSession = session.share(proposals: false)!.session
        controller.window.close()
        let stopped = await Task.detached { MusicBridge.query(lastSession, input) }.value
        precondition(stopped == nil && curator == nil && music.task == nil)
        print("MCP curation scope, revocation, human review, one index rebuild, stale IDs, persistent undo and close passed")
    }
}
#endif
