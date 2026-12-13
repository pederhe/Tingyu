import Foundation

struct Track {
    var fields: [String:String]?
    let path, id, title, artist, album, albumArtist, albumID: String
    init(_ artist: String, _ title: String, _ album: String, _ index: Int, _ aa: String? = nil) {
        self.artist = artist
        self.albumArtist = aa ?? artist
        self.title = title
        self.album = album
        self.albumID = album
        self.path = "/共享/舊唱片/\(artist)/\(album)/\(title) \(index).flac"
        self.id = self.path
    }
}

let tracks = [
    Track("譚詠麟", "爱在深秋", "銀河歲月", 1),
    Track("ALAN TAM", "水中花", "银河岁月", 2),
    Track("王菲", "棋子", "天空", 3),
    Track("Faye Wong", "天空", "天空", 4),
    Track("王菲菲", "标题", "另一张专辑", 5),
    Track("Alan Tame", "歌名", "唱片", 6),
    Track("新手", "谭咏麟", "歌曲", 7),
    Track("彭羚", "合唱", "年华", 8, "谭咏麟"),
]
let lookup = TrackLookup(tracks, 12)
func check(_ keyword: String, _ indices: [Int], path: Bool = false, list: [Track] = tracks, all: Bool = true) {
    let matched = lookup.matching(list, keyword, path: path, all: all).map(\.id)
    precondition(matched == indices.map { tracks[$0 - 1].id }, "\(keyword) → \(matched)")
}
precondition(lookup.revision == 12 && lookup[tracks[1].id]?.title == "水中花")
check("tyl", [1,2,7,8])
check("譚詠麟", [1,2,7,8])
check("tanyonglin", [1,2,7,8])
check("  王菲   天空 ", [3,4])
check("WF 天空", [3,4])
check("wangfei 棋子", [3])
check("faye wong", [3,4])
check("alan tam", [1,2,8])
check("tyl 水中花", [2])
check("水中花 谭咏麟 銀河", [2])
check("銀河歲月", [1,2])
check("舊唱片", [])
check("旧唱片 譚詠麟", [1,2,7,8], path: true)
check("  ", [1,2,3,4,5,6,7,8])
check("tyl", [2,1], list: [tracks[1], tracks[2], tracks[0]], all: false)
check("tyl", [2], list: [tracks[1]], all: true)
check("tyl", [2,2], list: [tracks[1], tracks[1]], all: false)
check("tylwf", [])
check("yyzzxyz", [])
check("fxkph", [])
check("tyl 天空", [])
check("qztkwf", [])
check("wf 音乐", [])
print("Passed simplified/traditional, pinyin, initials, aliases, paths, multiword and subset tests")
// Identity is independent of scan order and never inferred from the title.
let alan = "artist:谭咏麟", faye = "artist:王菲"
let directory = lookup.artists
precondition(directory.ids("譚詠麟") == [alan] && directory.ids("ALAN TAM") == [alan])
precondition(directory.ids("Alan Tame") != [alan] && directory.ids("王菲菲") != [faye])
precondition(directory.people[alan]?.name == "谭咏麟")
precondition(directory.people[alan]?.aliases == ["Alan Tam", "譚詠麟"])
precondition(Set(directory.people[alan]!.originals) == ["ALAN TAM", "譚詠麟", "谭咏麟"])
let duet = "  譚詠麟 feat. Faye Wong、ALAN TAM  "
let acts = [
    Track(duet, "第一首", "合唱", 1),
    Track(" 王 菲 ", "第二首", "另一个人", 2),
    Track("王菲", "第三首", "另一个人", 3),
    Track("王菲", "第四首", "个人专辑", 4),
    Track("王菲 & 朋友", "第五首", "另一个人", 5),
    Track("  Alan   Tam  ", "第六首", "个人专辑", 6),
    Track("远方樂團", "第七首", "现场", 7),
    Track("遠方乐团", "第八首", "现场", 8),
    Track("AC/DC", "第九首", "现场", 9),
    Track("Simon & Garfunkel feat. AC/DC", "第十首", "现场", 10),
    Track("AlanTam", "第十一首", "现场", 11),
    Track("王菲（feat. 谭咏麟）", "第十二首", "合唱", 12),
    Track("王菲/谭咏麟", "第十三首", "合唱", 13),
    Track("王菲＆譚詠麟", "第十四首", "合唱", 14),
    Track("Faye Wong / Alan Tam", "第十五首", "合唱", 15),
]
let auto = TrackLookup(acts)
let artists = auto.artists
precondition(artists.parts(duet) == ["譚詠麟", "Faye Wong", "ALAN TAM"])
precondition(artists.ids(duet) == [alan, faye])
precondition(artists.ids(" 王 菲 ") == [faye])
precondition(artists.ids("  Alan   Tam  ") == [alan])
precondition(artists.ids("AlanTam") == [alan])
precondition(artists.ids("远方樂團") == ["artist:远方乐团"] && artists.ids("遠方乐团") == artists.ids("远方樂團"))
precondition(artists.ids("AC/DC") == ["artist:ac/dc"])
precondition(artists.ids(acts[9].artist) == ["artist:simon & garfunkel", "artist:ac/dc"])
for t in acts.suffix(4) { precondition(artists.ids(t.artist) == [faye, alan], t.artist) }
let reversed = TrackLookup(acts.reversed()).artists
for (id, p) in artists.people {
    let other = reversed.people[id]!
    precondition(other.name == p.name && other.originals == p.originals && other.aliases == p.aliases)
}
func find(_ q: String, _ index: TrackLookup) -> [Int] {
    index.matching(acts, q, path: false, all: true).map { song in
        acts.firstIndex { $0.id == song.id }! + 1
    }
}
precondition(find("Alan Tam 王菲", auto) == [1, 12, 13, 14, 15])
precondition(find("Faye Wong", auto) == [1, 2, 3, 4, 5, 12, 13, 14, 15])
let second = "split:" + UUID().uuidString
let rules = ArtistRules(overrides: ["朋友": faye, "王菲": faye], names: [faye: "新艺名", second: "独立艺人"],
                        photos: [faye: UUID().uuidString], separated: ["另一个人": ["王菲": second]])
precondition(rules.valid)
let decoded = try JSONDecoder().decode(ArtistRules.self, from: JSONEncoder().encode(rules))
precondition(decoded == rules)
let custom = TrackLookup(acts, 2, artists: decoded)
let manual = custom.artists
precondition(manual.ids("王菲", albumID: "另一个人") == [second])
precondition(manual.ids("王菲", albumID: "个人专辑") == [faye])
precondition(manual.ids("王菲 & 朋友", albumID: "另一个人") == [second, faye])
precondition(manual.parts("王菲 & 朋友").flatMap { manual.ids($0, albumID: "另一个人") } == [second, faye])
precondition(manual.people[second]?.originals == ["王菲"])
precondition(manual.people[faye]?.aliases.contains("朋友") == true)
precondition(find("朋友", custom) == [1, 2, 4, 5, 12, 13, 14, 15])
precondition(find("独立艺人", custom) == [3, 5])
precondition(find("新艺名", custom) == [1, 2, 4, 5, 12, 13, 14, 15])
precondition(find("Faye Wong", custom) == [1, 2, 4, 5, 12, 13, 14, 15])
let unique = TrackLookup([acts[2]], artists: rules).artists
precondition(Set(unique.people.keys) == [second])
let detached = ArtistRules(overrides: ["ALAN TAM": second], names: [second: "同名音乐人"])
let apart = TrackLookup(tracks, artists: detached)
precondition(apart.artists.people[alan]?.aliases.contains("Alan Tam") == false)
precondition(apart.matching(tracks, "Alan Tam", path: false, all: true).map(\.id) == [tracks[1].id])
let merged = ArtistRules(overrides: ["譚詠麟": faye, "ALAN TAM": faye, "谭咏麟": faye])
let joined = TrackLookup(tracks, artists: merged)
precondition(joined.artists.people[faye]?.name == "王菲")
precondition(joined.matching(tracks, "Alan Tam", path: false, all: true).map(\.id) == [0, 1, 2, 3, 7].map { tracks[$0].id })
var bad = rules
bad.photos[faye] = "../unsafe"
precondition(!bad.valid)
bad = rules
bad.names[faye] = "  "
precondition(!bad.valid)
bad.names[faye] = "line\nbreak"
precondition(!bad.valid)
bad = rules
bad.separated[""] = ["王菲": second]
precondition(!bad.valid)
bad = rules
bad.separated["专辑"] = ["王菲": "x\u{0}y"]
precondition(!bad.valid)
print("Passed stable artist identities, guest credits, groups, manual aliases, per-album splits and validation")
let songs = ["晨曦", "雨夜", "湖边", "深秋", "夜莺", "晚钟", "长街", "重逢", "青山", "归帆"]
let albums = ["远岸", "晚风", "旧事", "夜色", "晨雾", "孤城", "星空", "长歌", "森林", "公路"]
let sample = (0..<50000).map { i in
    Track("艺人 \(i/10 % 771)", "\(songs[i%10]) \(i % 10)", "\(albums[i/10%10]) \(i/10)", i)
}
func timed<T>(_ caption: String, _ run: () -> T) -> T {
    let start = CFAbsoluteTimeGetCurrent()
    let v = run()
    print(caption, Int((CFAbsoluteTimeGetCurrent() - start) * 1000), "ms")
    return v
}
let bench = timed("index 50k") { TrackLookup(sample, 1) }
for k in ["远岸", "遠岸", "ya", "yuanan", "艺人 远岸", "ysdfssd", "艺人 晨曦"] {
    print(timed(k) { bench.matching(sample, k, path: false, all: true) }.count)
}
print(timed("filtered") { bench.matching(sample, "远岸", path: false, all: false) }.count)
print(timed("paths") { bench.matching(sample, "旧唱片", path: true, all: false) }.count)
let hetero = (0..<50000).map { i -> Track in
    let seq = (0..<6).map { j in String(Unicode.Scalar(0x4E00 + (i * 17 + j * (i + 13)) % 2900)!) }.joined()
    return Track("艺人 \(i/10 % 771)", "\(seq)\(i)", "\(albums[i/10 % 10]) \(i/10)", i)
}
let h = timed("2900 unique index 50k") { TrackLookup(hetero, 2) }
print(timed("paths 2900") { h.matching(hetero, "tyl", path: true, all: false) }.count)

let mergedArtists = Dictionary(uniqueKeysWithValues: (0..<771).map { ("艺人 \($0)", "combined") })
let largeGroup = timed("merge 771 credits on 50k tracks") {
    TrackLookup(sample, 3, artists: ArtistRules(overrides: mergedArtists, names: ["combined": "合并艺人"]))
}
let allFound = timed("merged credit lookup") { largeGroup.matching(sample, "770", path: false, all: true) }
precondition(allFound.count == sample.count)
