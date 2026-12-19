import Foundation
import CryptoKit

struct CurationRules: Codable, Equatable {
    // Stored as stable tokens so a language switch doesn't change the policy.
    var artistStyle = "asCredited"
    var yearStyle = "original"
    var stripFormat = true
    var protectManual = true
    var allowReferences = false
    var instruction = ""
    var locked = Set<String>()
    var protected = Set<String>()

    private static let suffix = try! NSRegularExpression(
        pattern: #"(?i)\s*(?:\[\s*(?:flac|wav|ape|alac|aiff|mp3|dsf|dff|24\s*bit\s*/\s*(?:44\.1|48|88\.2|96|176\.4|192)\s*khz)\s*\]|\(\s*(?:flac|wav|ape|alac|aiff|mp3|dsf|dff)\s*\))\s*$"#)
    func cleanAlbum(_ value: String) -> String {
        var name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripFormat && (name.last == "]" || name.last == ")") {
            name = Self.suffix.stringByReplacingMatches(in: name, range: NSRange(name.startIndex..., in: name),
                                                        withTemplate: "")
        }
        return name.isEmpty ? value : name
    }
}

enum MetadataIssue: String, Codable, CaseIterable {
    case format, inconsistent, year, genre, numbering, missingArtist, possibleDisc
    var label: String {
        switch self {
        case .format: return L("curation.format")
        case .inconsistent: return L("curation.inconsistent")
        case .year: return L("curation.year")
        case .genre: return L("curation.genre")
        case .numbering: return L("curation.numbering")
        case .missingArtist: return L("curation.missingArtist")
        case .possibleDisc: return L("curation.possibleDisc")
        }
    }
}

struct AuditMemo: Codable, Equatable {
    var digest: Data
    var issues: [MetadataIssue]
}

struct CurationEdition {
    let key: String
    let family: String
    let rows: [Int]
    let issues: [MetadataIssue]
    let changed: Bool
}

// Built only for a curation request. Offsets borrow the existing TrackLookup.
// No second set of Tracks, artwork decoding, stat() calls or volume probes.
struct CurationAudit {
    let index: TrackLookup
    let albums: AlbumRules
    let artists: ArtistRules
    let releases: [CurationEdition]
    let families: [String: [Int]]
    let persons: [ArtistIdentity]
    let personNumbers: [String: Int]
    let issueCounts: [MetadataIssue: Int]
    let changedCount: Int
    var affectedCount: Int { affected.count }
    let affected: [Int]
    let changedIssues: [Int]
    let token = String(UUID().uuidString.prefix(12))

    static func build(_ index: TrackLookup, rules: AlbumRules, artists: ArtistRules, state: CurationRules,
                      previous: [String: AuditMemo], wall: [Album] = []) -> (Self, [String: AuditMemo]) {
        var items = [CurationEdition](), byFamily = [String: [Int]]()
        var counts = [MetadataIssue: Int](), changed = 0, issuesAt = [Int](), changedIssues = [Int]()
        var memo = [String: AuditMemo]()
        let grouped = wall.isEmpty ? Album.organize(index.entries, rules: rules) : wall
        items.reserveCapacity(grouped.count)
        byFamily.reserveCapacity(grouped.count)
        memo.reserveCapacity(grouped.count)
        // One reusable buffer. Appending each tag to Foundation Data separately
        // caused nearly a million small Data mutations on a 50k-track check.
        var bytes = [UInt8]()
        bytes.reserveCapacity(4096)
        func integer(_ n: Int) {
            withUnsafeBytes(of: Int64(n).littleEndian) { bytes.append(contentsOf: $0) }
        }
        func string(_ s: String) {
            integer(s.utf8.count)
            bytes.append(contentsOf: s.utf8)
        }
        for album in grouped {
            for edition in album.versions {
                let rows = edition.songs.compactMap { index.locations[$0.id] }
                guard !rows.isEmpty, rows.count == edition.songs.count else { continue }
                // Persist only fingerprints and issue codes. The input order
                // includes CUE and disc order, and local edits invalidate it.
                bytes.removeAll(keepingCapacity: true)
                bytes.append(2)
                bytes.append(state.stripFormat ? 1 : 0)
                for t in edition.songs {
                    string(t.id)
                    string(t.stamp ?? "")
                    string(t.title)
                    string(t.album)
                    string(t.albumArtist)
                    string(t.artist)
                    integer(t.year)
                    integer(t.editionYear ?? 0)
                    integer(t.disc)
                    integer(t.number)
                    if let fields = t.fields {
                        for key in fields.keys.sorted() where MetadataProtocol.fields.contains(key) {
                            string(key)
                            string(fields[key]!)
                        }
                    }
                    integer(0)
                }
                let key = Data(SHA256.hash(data: Data(edition.id.utf8))).base64EncodedString()
                let digest = Data(SHA256.hash(data: bytes))
                let fresh = previous[key]?.digest != digest
                let issues: [MetadataIssue]
                if !fresh, let cached = previous[key] { issues = cached.issues }
                else {
                    changed += 1
                    issues = diagnose(edition.songs, state)
                }
                memo[key] = AuditMemo(digest: digest, issues: issues)
                if !issues.isEmpty {
                    issuesAt.append(items.count)
                    if fresh { changedIssues.append(items.count) }
                }
                for issue in issues { counts[issue, default: 0] += 1 }
                byFamily[album.familyID, default: []].append(items.count)
                items.append(CurationEdition(key: edition.id, family: album.familyID, rows: rows,
                                             issues: issues, changed: fresh))
            }
        }
        let people = Array(index.artists.people.values)
        var numbers = [String: Int]()
        for (n, person) in people.enumerated() { numbers[person.id] = n }
        let snapshot = Self(index: index, albums: rules, artists: artists, releases: items, families: byFamily,
                            persons: people, personNumbers: numbers, issueCounts: counts, changedCount: changed,
                            affected: issuesAt, changedIssues: changedIssues)
        return (snapshot, memo)
    }

    private static let discTag = try! NSRegularExpression(pattern: #"(?i)\b(?:CD|disc|disk)\s*0*[1-9]\d*\b"#)
    private static func diagnose(_ tracks: [Track], _ rules: CurationRules) -> [MetadataIssue] {
        let first = tracks[0]
        var issues = Set<MetadataIssue>(), numbers = [Int: Set<Int>]()
        if rules.cleanAlbum(first.album) != first.album { issues.insert(.format) }
        if discTag.firstMatch(in: first.album, range: NSRange(first.album.startIndex..., in: first.album)) != nil {
            issues.insert(.possibleDisc)
        }
        for t in tracks {
            if t.album != first.album || t.albumArtist != first.albumArtist ||
                (t.year > 0 && first.year > 0 && t.year != first.year) { issues.insert(.inconsistent) }
            if t.year <= 0 { issues.insert(.year) }
            if t.field("genre").isEmpty { issues.insert(.genre) }
            if t.artist.isEmpty || t.artist == "未知艺人" || t.albumArtist.isEmpty { issues.insert(.missingArtist) }
            if t.disc < 1 || t.number < 1 || !numbers[t.disc, default: []].insert(t.number).inserted {
                issues.insert(.numbering)
            }
        }
        return MetadataIssue.allCases.filter(issues.contains)
    }

    func reference(_ kind: String, _ n: Int) -> String { "\(token).\(kind)\(n)" }
    func resolve(_ ref: String, _ kind: String) -> Int? {
        let prefix = token + "." + kind
        guard ref.hasPrefix(prefix), let n = Int(ref.dropFirst(prefix.count)), n >= 0,
              reference(kind, n) == ref else { return nil }
        switch kind {
        case "e": return releases.indices.contains(n) ? n : nil
        case "t": return index.entries.indices.contains(n) ? n : nil
        case "p": return persons.indices.contains(n) ? n : nil
        default: return nil
        }
    }
    func first(_ release: Int) -> Track { index.entries[releases[release].rows[0]] }
    func label(_ release: Int) -> String {
        let song = first(release)
        let name = albums.labels[releases[release].key] ?? song.field("edition")
        return [song.album, song.displayAlbumArtist, name, song.format].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    func rows(_ ref: String) -> [Int]? {
        if let n = resolve(ref, "t") { return [n] }
        if let n = resolve(ref, "e") { return releases[n].rows }
        return nil
    }
    func lockKey(_ ref: String, field: String) -> String? {
        if let n = resolve(ref, "e") { return "e:" + releases[n].key + "\u{1d}" + field }
        if let n = resolve(ref, "t") { return "t:" + index.entries[n].id + "\u{1d}" + field }
        return nil
    }
    func isProtected(_ ref: String, field: String, rules: CurationRules) -> Bool {
        if rules.locked.contains(field) { return true }
        guard !rules.protected.isEmpty, let key = lockKey(ref, field: field) else { return false }
        return rules.protected.contains(key)
    }
}
