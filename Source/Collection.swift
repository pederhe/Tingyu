import Cocoa

// Physical IDs still address the scanner, CUE boundaries and pre-1.8 playlists.
// Each recording keeps its UUID when the physical key changes. No file tags are written.
struct Anchor: Codable {
    var uuid = UUID()
    var registered: Double?, missingSince: Double?
    var album: String
    var title: String
    var artist: String
    var seconds: Double
    var stamp: String?
    init(_ t: Track) {
        album = t.albumID
        title = t.title
        artist = t.artist
        seconds = t.duration
        stamp = t.stamp
    }
}

struct Measurement: Codable {
    var fileHash: String, audioHash: String, stamp: String
    var lufs: Double, peak: Double, crest: Double
    var clipped: Int, usedBits: Int, highBand: Double
    var energy: [Int: Double]
    var exact: Bool
}

struct RecordShelf: Codable {
    var known = [String: Anchor]()
    var edits = [String: [String: String]]()
    var ratings = [String: Int]()
    var albumRatings = [String: Int]()
    var favorites = Set<String>()
    var events = [String: [Double]]()
    var measurements = [String: Measurement]()
    var booklets = [String: [String]]()

    mutating func capture(_ tracks: [Track]) -> Bool {
        var changed = false
        let now = Date().timeIntervalSince1970
        let active = Set(tracks.map(\.id))
        for id in known.keys.filter({ !active.contains($0) && known[$0]?.missingSince == nil }) {
            known[id]?.missingSince = now
            changed = true
        }
        for t in tracks {
            if let a = known[t.id], a.stamp == t.stamp, a.album == t.albumID,
               a.seconds == t.duration, a.title == t.title, a.artist == t.artist {
                if a.missingSince != nil { known[t.id]?.missingSince = nil; changed = true }
                continue
            }
            var entry = Anchor(t)
            entry.registered = now
            if let old = known[t.id] {
                entry.uuid = old.uuid
                entry.registered = old.registered
                measurements.removeValue(forKey: t.id)
            }
            known[t.id] = entry
            changed = true
        }
        return changed
    }

    func apply(_ t: Track) -> Track {
        guard let patch = edits[t.id] else { return t }
        var song = t
        for (key, value) in patch {
            switch key {
            case "title": song.title = value
            case "artist": song.artist = value
            case "album": song.album = value
            case "albumartist": song.albumArtist = value
            case "year": song.year = Int(value) ?? 0
            case "edition": song.editionYear = Int(value) ?? 0
            case "disc": song.disc = Int(value) ?? t.disc
            case "number": song.number = Int(value) ?? 0
            default:
                if song.fields == nil { song.fields = [:] }
                song.fields?[key] = value
            }
        }
        return song
    }
}

extension Settings {
    var shelf: RecordShelf {
        get { collection ?? RecordShelf() }
        set { collection = newValue }
        _modify {
            if collection == nil { collection = RecordShelf() }
            yield &collection!
        }
    }
}

extension Track {
    func field(_ key: String) -> String {
        switch key {
        case "title": return title
        case "artist": return artist
        case "album": return album
        case "albumartist": return albumArtist
        case "year": return year > 0 ? "\(year)" : ""
        case "edition": return (editionYear ?? 0) > 0 ? "\(editionYear!)" : ""
        case "disc": return "\(disc)"
        case "number": return number > 0 ? "\(number)" : ""
        default: return fields?[key] ?? ""
        }
    }
}

typealias Corrections = [String: [String: String]]
extension Player {
    func correct(_ changes: Corrections, reset: Bool = false) {
        guard !changes.isEmpty else { return }
        let before = prefs.shelf.edits
        var edits = before
        for (id, patch) in changes {
            if reset { edits.removeValue(forKey: id) }
            else { edits[id, default: [:]].merge(patch) { _, new in new } }
        }
        guard before != edits else { return }
        previousEdits = before
        prefs.shelf.edits = edits
        save()
        recompute(index: true)
        message("已更新 \(changes.count) 首的本地资料 · 可在曲库工具中撤销")
    }

    func correctYears(_ items: [Track]) {
        var changes = Corrections()
        for song in items {
            if let y = song.suggestedYear, y != song.year {
                changes[song.id] = ["year": String(y)]
                if song.year > 0, (song.editionYear ?? 0) == 0 { changes[song.id]?["edition"] = String(song.year) }
            }
        }
        if !changes.isEmpty && confirm("采用 \(changes.count) 首的文件夹年份？",
            "用所选目录中的年份作为原发行年，保留版本年份。可在曲库工具中撤销。", "采用年份") { correct(changes) }
    }

    func editTags(_ items: [Track]) {
        guard let first = items.first else { return }
        let fields = [
            ("title", "歌曲"), ("artist", "艺人"), ("album", "专辑"), ("albumartist", "专辑艺人"),
            ("year", "原发行年"), ("edition", "版本年份"), ("disc", "碟号"), ("number", "曲号"),
            ("genre", "流派"), ("language", "语言"), ("country", "地区"), ("label", "厂牌"),
            ("catalognumber", "唱片编号"), ("media", "介质"), ("master", "母带版本"), ("recording", "录音年份"),
            ("composer", "作曲"), ("lyricist", "作词"), ("arranger", "编曲"), ("producer", "制作人"),
            ("tags", "个人标签"), ("comment", "笔记"), ("intro", "专辑介绍")]
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? first.title : "批量编辑 · \(items.count) 首"
        alert.informativeText = "仅修改听屿资料。混合值留空保持原样，个人标签用逗号分隔。" +
            (first.suggestedYear.map { "\n首曲目录年份建议  \($0)" } ?? "")
        let view = NSView(frame: R(x: 0, y: 0, width: 550, height: 390))
        var inputs = [(String, NSTextField, String)]()
        for (i, entry) in fields.enumerated() {
            let (key, name) = entry
            let x = CGFloat(i % 2 * 278), y = CGFloat(360 - i / 2 * 32)
            let label = NSTextField(labelWithString: name)
            label.frame = R(x: x, y: y + 2, width: 65, height: 20)
            label.textColor = .secondaryLabelColor
            let field = NSTextField(frame: R(x: x + 67, y: y, width: i == fields.count - 1 ? 482 : 202, height: 24))
            field.setAccessibilityLabel(name)
            let value = first.field(key)
            if items.dropFirst().allSatisfy({ $0.field(key) == value }) { field.stringValue = value }
            else { field.placeholderString = "多个值" }
            view.addSubview(label)
            view.addSubview(field)
            inputs.append((key, field, field.stringValue))
        }
        alert.accessoryView = view
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "恢复文件资料")
        while true {
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn {
                if confirm("恢复 \(items.count) 首的文件资料？", "将清除此选择的本地标签修正和笔记。", "恢复") {
                    correct(Dictionary(items.map { ($0.id, [:]) }, uniquingKeysWith: { a, _ in a }), reset: true)
                }
                return
            }
            guard answer == .alertFirstButtonReturn else { return }
            var patch = [String: String]()
            var invalid = false
            for (key, field, old) in inputs where field.stringValue != old {
                let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.utf8.count > 8192 || (["title","album","artist","albumartist","disc"].contains(key) && value.isEmpty)
                    || (!value.isEmpty && ["disc","number","year","edition","recording"].contains(key)
                        && !(1...9999).contains(Int(value) ?? 0)) {
                    invalid = true
                    alert.informativeText = "请检查必填项、文字长度或年份和曲号（1–9999）。"
                    alert.window.makeFirstResponder(field)
                    break
                }
                patch[key] = value
            }
            if invalid { continue }
            if !patch.isEmpty { correct(Dictionary(items.map { ($0.id, patch) }, uniquingKeysWith: { a, _ in a })) }
            return
        }
    }
}

extension RecordShelf {
    var valid: Bool {
        func key(_ s: String) -> Bool { !s.isEmpty && s.utf8.count <= 16384 && !s.utf8.contains(0) }
        guard known.count <= 500000, Set(known.values.map(\.uuid)).count == known.count,
              known.allSatisfy({ key($0.key) && key($0.value.album) && $0.value.seconds > 0 && $0.value.seconds < 1e9 }),
              [ratings,albumRatings].allSatisfy({ $0.allSatisfy { key($0.key) && (1...5).contains($0.value) } }),
              favorites.allSatisfy(key),
              events.allSatisfy({ key($0.key) && $0.value.allSatisfy { $0 >= 0 && $0 < 1e12 } }),
              booklets.allSatisfy({ key($0.key) && $0.value.allSatisfy { Booklet.url($0) != nil } }),
              edits.allSatisfy({ key($0.key) && $0.value.allSatisfy { key($0.key) && $0.value.utf8.count <= 8192 && !$0.value.utf8.contains(0) } })
        else { return false }
        for (id,m) in measurements {
            guard key(id), m.fileHash.count == 64, m.audioHash.count == 64,
                  (m.audioHash + m.fileHash).allSatisfy(\.isHexDigit), (-120...100).contains(m.peak),
                  (-120...100).contains(m.lufs), (0...32).contains(m.usedBits), m.clipped >= 0,
                  m.energy.allSatisfy({ (-700...200).contains($0.key) && (0...1e12).contains($0.value) }) else { return false }
        }
        return true
    }
}
