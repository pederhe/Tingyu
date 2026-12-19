import Foundation

struct CurationFailure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

struct CurationSuggestion {
    let target: String
    let field: String
    let value: String
    let reason: String
    let source: String?
    let title: String
    let before: [String]
    let after: String
    let affected: Int
    let local: Bool

    var relation: Bool { MetadataProtocol.relations.contains(field) }
    var key: String { target + "." + field }
    var fieldName: String {
        switch field {
        case "propose_artist_merge": return L("curation.alias")
        case "propose_album_group": return L("curation.group")
        case "propose_disc_merge": return L("curation.discs")
        default: return Player.editableFields.first { $0.0 == field }?.1 ?? field
        }
    }
    var original: String { before.map { $0.isEmpty ? "—" : $0 }.joined(separator: " / ") }
}

// Keep the actual before/after patches, not a copy of the library. A later
// manual edit on a touched record makes undo fail closed.
struct CurationReceipt: Codable {
    var before = Corrections()
    var after = Corrections()
    var oldAlbums: AlbumRules?, newAlbums: AlbumRules?
    var oldArtists: ArtistRules?, newArtists: ArtistRules?
    var reasons = [String]()
    var sources = [String]()

    func restore(_ edits: Corrections, albums: AlbumRules, artists: ArtistRules) throws -> Corrections {
        guard newAlbums == nil || newAlbums == albums, newArtists == nil || newArtists == artists,
              after.allSatisfy({ edits[$0.key] == $0.value }) else { throw CurationFailure("conflict") }
        var result = edits
        for id in after.keys { result[id] = before[id] }
        return result
    }
}

struct CurationContext {
    typealias Object = MusicRPC.Object
    static let limit = 500
    let audit: CurationAudit
    let state: CurationRules
    let edits: Corrections
    let pending: [CurationSuggestion]

    static func validSource(_ text: String) -> Bool {
        guard text.count <= 512, let url = URLComponents(string: text), url.scheme == "https",
              let host = url.host, host.contains("."), !host.hasSuffix(".local"), url.user == nil,
              url.password == nil, url.fragment == nil, url.query == nil,
              text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        return url.url != nil
    }

    func check(_ field: String, _ target: String, _ value: String, reason: String, source: String?,
               local: Bool = false) throws -> CurationSuggestion {
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reason.count <= 320,
              reason.rangeOfCharacter(from: .controlCharacters) == nil else { throw CurationFailure("invalid_reason") }
        if let source, !state.allowReferences || !Self.validSource(source) { throw CurationFailure("source_not_allowed") }
        if MetadataProtocol.relations.contains(field) {
            return try relation(field, target, value, reason, source)
        }
        let kind = MetadataProtocol.trackOnly.contains(field) ? "t" : "e"
        guard MetadataProtocol.fields.contains(field), let n = audit.resolve(target, kind),
              let rows = audit.rows(target), rows.count <= 2048 else { throw CurationFailure("invalid_target_or_field") }
        guard !audit.isProtected(target, field: field, rules: state) else { throw CurationFailure("locked") }
        guard !value.isEmpty, value.count <= 400, value.utf8.count <= 1600,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              value.rangeOfCharacter(from: .controlCharacters) == nil else { throw CurationFailure("invalid_value") }
        if ["year", "edition", "disc", "number", "recording"].contains(field) {
            guard let number = Int(value), (1...9999).contains(number), String(number) == value else {
                throw CurationFailure("invalid_number")
            }
        }
        var old = Set<String>(), count = 0
        for row in rows {
            let song = audit.index.entries[row], original = song.field(field)
            old.insert(original)
            if original == value { continue }
            if state.protectManual && edits[song.id]?[field] != nil { throw CurationFailure("manual_edit") }
            if local && (field != "album" || state.cleanAlbum(original) != value) { throw CurationFailure("mixed") }
            count += 1
        }
        guard count > 0 else { throw CurationFailure("unchanged") }
        let title = kind == "t" ? audit.index.entries[n].title + " · " + audit.index.entries[n].album : audit.label(n)
        return CurationSuggestion(target: target, field: field, value: value, reason: reason, source: source,
                                  title: title, before: old.sorted(), after: value, affected: count, local: local)
    }

    private func relation(_ field: String, _ keep: String, _ other: String, _ reason: String,
                          _ source: String?) throws -> CurationSuggestion {
        let artist = field == "propose_artist_merge", kind = artist ? "p" : "e"
        guard keep != other, let a = audit.resolve(keep, kind), let b = audit.resolve(other, kind) else {
            throw CurationFailure("invalid_pair")
        }
        let title: String, original: String
        if artist {
            let rules = audit.artists, ids = [audit.persons[a].id, audit.persons[b].id]
            if state.locked.contains("artist") || state.locked.contains("albumartist") { throw CurationFailure("locked") }
            if state.protectManual && ids.contains(where: { id in
                rules.names[id] != nil || rules.overrides.values.contains(id) ||
                rules.separated.values.contains(where: { $0.values.contains(id) })
            }) { throw CurationFailure("manual_edit") }
            title = audit.persons[a].name
            original = audit.persons[b].name
        } else {
            let x = audit.releases[a], y = audit.releases[b], rules = audit.albums
            guard field != "propose_album_group" || x.family != y.family else { throw CurationFailure("same_family") }
            for (ref, n) in [(keep, a), (other, b)] {
                let e = audit.releases[n]
                if audit.isProtected(ref, field: "album", rules: state) ||
                    (field == "propose_disc_merge" && state.locked.contains("disc")) { throw CurationFailure("locked") }
                if state.protectManual && (rules.joined[e.key] != nil || rules.families[e.key] != nil ||
                    rules.preferred[e.family] != nil || rules.split.contains(audit.first(n).albumID)) {
                    throw CurationFailure("manual_edit")
                }
            }
            title = audit.label(a)
            original = audit.label(b)
        }
        return CurationSuggestion(target: keep, field: field, value: other, reason: reason, source: source,
                                  title: title, before: [original], after: title, affected: 2, local: false)
    }

    func validate(_ name: String, _ args: Object) throws -> [CurationSuggestion] {
        let relation = MetadataProtocol.relations.contains(name)
        let input: [Object]
        if relation { input = [args] }
        else {
            guard args.count == 1, let changes = args["changes"] as? [Object], (1...25).contains(changes.count)
            else { throw CurationFailure("invalid_batch") }
            input = changes
        }
        guard pending.count + input.count <= Self.limit else { throw CurationFailure("queue_full") }
        var additions = [CurationSuggestion]()
        for row in input {
            let allowed: Set<String> = relation ? ["keep", "other", "reason", "source"] :
                ["target", "field", "value", "reason", "source"]
            guard Set(row.keys).isSubset(of: allowed), let reason = row["reason"] as? String,
                  let ref = row[relation ? "keep" : "target"] as? String,
                  let value = row[relation ? "other" : "value"] as? String,
                  row["source"] == nil || row["source"] is String else { throw CurationFailure("invalid_arguments") }
            let field = relation ? name : (row["field"] as? String ?? "")
            guard relation || MetadataProtocol.fields.contains(field) else { throw CurationFailure("invalid_field") }
            let item = try check(field, ref, value, reason: reason, source: row["source"] as? String)
            if (pending + additions).contains(where: { conflict($0, item) }) { throw CurationFailure("conflict") }
            additions.append(item)
        }
        return additions
    }

    private func conflict(_ lhs: CurationSuggestion, _ rhs: CurationSuggestion) -> Bool {
        if lhs.key == rhs.key { return true }
        guard lhs.relation || rhs.relation else { return false }
        let (pair, item) = lhs.relation ? (lhs, rhs) : (rhs, lhs)
        let refs = [pair.target, pair.value]
        if refs.contains(item.target) || (item.relation && refs.contains(item.value)) { return true }
        if pair.field == "propose_artist_merge" && ["artist", "albumartist"].contains(item.field) {
            return true // Changing credits can invalidate the identities behind this pair.
        }
        if pair.field == "propose_disc_merge", ["disc", "number"].contains(item.field),
           let row = audit.resolve(item.target, "t") {
            return refs.contains { audit.rows($0)?.contains(row) == true }
        }
        return false
    }

    func automatic(_ ids: [Int]) -> [CurationSuggestion] {
        var result = [CurationSuggestion]()
        let reason = L("curation.localReason")
        for i in ids where audit.releases[i].issues.contains(.format) {
            if pending.count + result.count >= Self.limit { break }
            let name = state.cleanAlbum(audit.first(i).album)
            guard let change = try? check("album", audit.reference("e", i), name, reason: reason, source: nil, local: true),
                  !pending.contains(where: { conflict($0, change) }) else { continue }
            result.append(change)
        }
        return result
    }

    func prepare(_ selection: [CurationSuggestion]) throws -> (Corrections, CurationReceipt) {
        var result = edits, receipt = CurationReceipt(), albums = audit.albums, artists = audit.artists
        for item in selection {
            let change = try check(item.field, item.target, item.value, reason: item.reason, source: item.source, local: item.local)
            guard change.before == item.before && change.after == item.after else { throw CurationFailure("conflict") }
            receipt.reasons.append(item.reason)
            receipt.sources.append(item.source ?? "")
            if item.field == "propose_artist_merge" {
                guard let a = audit.resolve(item.target, "p"), let b = audit.resolve(item.value, "p") else {
                    throw CurationFailure("invalid_pair")
                }
                artists.merge(ArtistCard(person: audit.persons[b], tracks: []),
                              into: ArtistCard(person: audit.persons[a], tracks: []), using: audit.index.artists)
                guard artists.valid else { throw CurationFailure("invalid_artist") }
            } else if item.relation {
                guard let a = audit.resolve(item.target, "e"), let b = audit.resolve(item.value, "e") else {
                    throw CurationFailure("invalid_pair")
                }
                let keep = audit.releases[a], other = audit.releases[b]
                if item.field == "propose_disc_merge" {
                    let parts = (albums.joined[keep.key] ?? [keep.key]) + (albums.joined[other.key] ?? [other.key])
                    albums.joined[other.key] = nil
                    albums.joined[keep.key] = parts
                } else {
                    albums.families[other.key] = keep.family
                    albums.preferred[keep.family] = keep.key
                }
            } else {
                for row in audit.rows(item.target) ?? [] {
                    let track = audit.index.entries[row]
                    if track.field(item.field) == item.value { continue }
                    receipt.before[track.id] = edits[track.id]
                    result[track.id, default: [:]][item.field] = item.value
                    receipt.after[track.id] = result[track.id]
                }
            }
        }
        if albums != audit.albums { receipt.oldAlbums = audit.albums; receipt.newAlbums = albums }
        if artists != audit.artists { receipt.oldArtists = audit.artists; receipt.newArtists = artists }
        return (result, receipt)
    }
}
