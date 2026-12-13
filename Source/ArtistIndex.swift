import Foundation

struct ArtistRules: Codable, Equatable {
    // Overrides use the original, trimmed credit, before case or script folding.
    var overrides = [String: String]()
    var names = [String: String]()
    var photos = [String: String]()
    var separated = [String: [String: String]]()

    var valid: Bool {
        func key(_ s: String) -> Bool {
            !s.isEmpty && s.utf8.count <= 16384 && !s.utf8.contains(0) && s.contains { !$0.isWhitespace }
        }
        func validMap(_ map: [String: String]) -> Bool {
            map.allSatisfy { key($0.key) && key($0.value) }
        }
        guard overrides.count <= 100000, names.count <= 100000, photos.count <= 100000,
              separated.count <= 100000, validMap(overrides),
              names.allSatisfy({ key($0.key) && key($0.value) && $0.value.count <= 200
                  && $0.value.rangeOfCharacter(from: .controlCharacters) == nil }),
              photos.allSatisfy({ key($0.key) && $0.value.utf8.count == 36 && UUID(uuidString: $0.value) != nil })
        else { return false }
        var total = 0
        for (album, map) in separated {
            total += map.count
            guard total <= 100000, key(album), validMap(map) else { return false }
        }
        return true
    }
}

struct ArtistIdentity {
    let id: String
    let name: String
    let aliases: [String]
    let originals: [String]
}

// An alias must match a complete individual credit. Never infer identity from
// a title, a partial name, phonetic resemblance or a generic first name.
enum ArtistNames {
    static let groups = [
        ["谭咏麟", "Alan Tam", "譚詠麟"], ["王菲", "Faye Wong"], ["张学友", "Jacky Cheung", "張學友"],
        ["张国荣", "Leslie Cheung", "張國榮"], ["刘德华", "Andy Lau", "劉德華"], ["陈奕迅", "Eason Chan", "陳奕迅"],
        ["郭富城", "Aaron Kwok"], ["梅艳芳", "Anita Mui", "梅艷芳"], ["邓丽君", "Teresa Teng", "鄧麗君"],
        ["周杰伦", "Jay Chou", "周杰倫"], ["林俊杰", "JJ Lin", "林俊傑"], ["孙燕姿", "Stefanie Sun", "孫燕姿"],
        ["林忆莲", "Sandy Lam", "林憶蓮"], ["张惠妹", "A-Mei", "張惠妹"], ["蔡依林", "Jolin Tsai"],
        ["陈百强", "Danny Chan", "陳百強"], ["李克勤", "Hacken Lee"], ["莫文蔚", "Karen Mok"],
        ["黎明", "Leon Lai"], ["张信哲", "Jeff Chang", "張信哲"], ["彭羚", "Cass Phang"],
        ["陈慧娴", "Priscilla Chan", "陳慧嫻"], ["陈慧琳", "Kelly Chen", "陳慧琳"], ["周华健", "Wakin Chau", "周華健"],
        ["叶倩文", "Sally Yeh", "葉蒨文", "葉倩文", "叶蒨文"], ["林子祥", "George Lam"], ["许冠杰", "Sam Hui", "許冠傑"],
        ["郑秀文", "Sammi Cheng", "鄭秀文"], ["梁静茹", "Fish Leong", "梁靜茹"], ["张韶涵", "Angela Chang", "張韶涵"],
        ["王力宏", "Leehom Wang"], ["蔡琴", "Tsai Chin"], ["黄家驹", "Wong Ka Kui", "黃家駒"],
    ]
    static let known: [String: [String]] = {
        var map = [String: [String]]()
        for group in groups {
            for name in group {
                let key = name.lowercased()
                map[key] = group
                if key.contains(" ") { map[key.replacingOccurrences(of: " ", with: "")] = group }
            }
        }
        return map
    }()
    static let phrases = Set(known.keys.filter { $0.contains(" ") })

    static func clean(_ name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return words.first.map(String.init) ?? "" }
        let han = words.allSatisfy { $0.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) } }
        return words.joined(separator: han ? "" : " ")
    }

    static func simplified(_ name: String, table: HanIndex.Table) -> String {
        var text = ""
        for c in name.unicodeScalars { text.unicodeScalars.append(table[c]?.han ?? c) }
        return text
    }

    static func id(_ simplified: String) -> String {
        let key = simplified.lowercased()
        return "artist:" + (known[key]?.first ?? key)
    }

    // A slash inside AC/DC is part of the name. Spaced slashes or slashes
    // between two Han names mark collaborations. Split guest credits first to preserve band names.
    private static let guest = try! NSRegularExpression(
        pattern: #"(?i)[(（](?:featuring\s+|(?:feat|ft)(?:\.|\s+))([^()（）]+)[)）]$"#)
    private static let separator = try! NSRegularExpression(
        pattern: #"(?i)[、;；]|(?<=\p{Han})/(?=\p{Han})|(?<!\s)\s+(?:/\s+|featuring\s+|(?:feat|ft)(?:\.|\s+))"#)
    private static let bands: Set<String> = [
        "simon&garfunkel", "hall&oates", "darylhall&johnoates", "earth,wind&fire",
        "belle&sebastian", "mumford&sons", "florence&themachine", "kool&thegang",
        "thejesus&marychain", "brooks&dunn", "tegan&sara", "ofmonsters&men",
        "emerson,lake&palmer", "nickcave&thebadseeds", "tompetty&theheartbreakers",
    ]
    static func split(_ raw: String) -> [String] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let credit = text.hasSuffix(")") || text.hasSuffix("）")
            ? guest.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\u{1f}$1")
            : text
        let marked = separator.stringByReplacingMatches(in: credit, range: NSRange(credit.startIndex..., in: credit),
                                                        withTemplate: "\u{1f}")
        var result = [String]()
        for piece in marked.components(separatedBy: "\u{1f}") {
            let value = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            // Compact Western duet credits. A short initialism such as AC/DC
            // or a numeric group name stays intact.
            if value.contains("/") {
                let parts = value.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.allSatisfy({ $0.filter(\.isLetter).count >= 3 }),
                   parts.contains(where: { $0.contains(" ") }) {
                    result += parts.flatMap(split)
                    continue
                }
            }
            if value.contains("&") || value.contains("＆") {
                let compact = value.lowercased().filter { !$0.isWhitespace }.replacingOccurrences(of: "＆", with: "&")
                if !bands.contains(compact) {
                    let names = value.split { $0 == "&" || $0 == "＆" }
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if names.count > 1 { result += names; continue }
                }
            }
            result.append(value)
        }
        return result.isEmpty ? [text] : result
    }
}

struct ArtistIndex {
    private(set) var people = [String: ArtistIdentity]()
    private var pieces = [String: [String]]()
    private var credits = [String: [String]]()
    private var primary = [String: String]()
    private let rules: ArtistRules

    init(_ tracks: [Track], rules: ArtistRules, table: HanIndex.Table) {
        self.rules = rules
        var originals = [String: Set<String>]()
        var simple = [String: String]()
        var ordinary = Set<String>()
        func record(_ raw: String, album: String) {
            let specific = rules.separated.isEmpty ? nil : rules.separated[album]
            if specific == nil && !ordinary.insert(raw).inserted { return }
            if pieces[raw] == nil {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = rules.overrides[trimmed] == nil ? ArtistNames.split(trimmed) : [trimmed]
                pieces[raw] = parts
                var ids = [String]()
                for source in parts {
                    if primary[source] == nil {
                        let value = ArtistNames.simplified(ArtistNames.clean(source), table: table)
                        simple[source] = value
                        primary[source] = rules.overrides[source] ?? ArtistNames.id(value)
                    }
                    if let id = primary[source], !ids.contains(id) { ids.append(id) }
                }
                credits[raw] = ids
            }
            for source in pieces[raw] ?? [] {
                if let id = specific?[source] ?? primary[source] { originals[id, default: []].insert(source) }
            }
        }
        for track in tracks {
            record(track.artist, album: track.albumID)
            if track.artist != track.albumArtist { record(track.albumArtist, album: track.albumID) }
        }
        // If a user splits a spelling off, do not silently reintroduce it
        // through a differently capitalized built-in alias.
        var assigned = [String: Set<String>]()
        if !rules.overrides.isEmpty || !rules.separated.isEmpty {
            for (id, sources) in originals {
                for source in sources {
                    let key = ArtistNames.clean(source).lowercased()
                    if ArtistNames.known[key] != nil { assigned[key, default: []].insert(id) }
                }
            }
        }
        for (id, sources) in originals {
            let sorted = sources.sorted()
            var forms = [String]()
            var canonicalName: String?
            var groups = Set<String>()
            for source in sorted {
                guard let value = simple[source], let group = ArtistNames.known[value.lowercased()] else { continue }
                let canonical = ArtistNames.id(value)
                // A manually separated namesake must not inherit the other
                // artist's aliases. A complete merge retains the old names.
                let merged = originals[canonical] == nil && rules.overrides[source] == id && sources.count > 1
                guard canonical == id || merged,
                      groups.insert(canonical).inserted else { continue }
                let labels = group.filter { name in
                    if let owners = assigned[name.lowercased()] { return owners.contains(id) }
                    return (rules.overrides[name] ?? id) == id
                }
                if canonical == id {
                    canonicalName = labels.first
                    forms.insert(contentsOf: labels, at: 0)
                } else { forms += labels }
            }
            let preferred = sorted.first(where: { ArtistNames.id(simple[$0] ?? "") == id }) ?? sorted[0]
            let name = rules.names[id] ?? canonicalName ?? simple[preferred] ?? preferred
            var seen: Set<String> = [ArtistNames.clean(name).lowercased()]
            let aliases = (forms + sorted).filter { seen.insert(ArtistNames.clean($0).lowercased()).inserted }
            people[id] = ArtistIdentity(id: id, name: name, aliases: aliases, originals: sorted)
        }
    }

    func parts(_ raw: String) -> [String] {
        if let found = pieces[raw] { return found }
        if primary[raw] != nil { return [raw] }
        return ArtistNames.split(raw)
    }

    func ids(_ raw: String, albumID: String = "") -> [String] {
        let special = rules.separated.isEmpty ? nil : rules.separated[albumID]
        if special == nil {
            if let ids = credits[raw] { return ids }
            if let id = primary[raw] { return [id] }
        }
        var result = [String]()
        for part in parts(raw) {
            var found = special?[part] ?? primary[part] ?? rules.overrides[part]
            if found == nil {
                // Only queried for a spelling not present in this scan.
                let name = ArtistNames.clean(part)
                let simplified = name.applyingTransform(HanIndex.simplify, reverse: false) ?? name
                let candidate = ArtistNames.id(simplified)
                if people[candidate] != nil { found = candidate }
            }
            if let id = found, !result.contains(id) { result.append(id) }
        }
        return result
    }
}
