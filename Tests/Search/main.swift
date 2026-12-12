import Foundation

struct Track {
    let path, id, title, artist, album, albumArtist: String
    init(_ artist: String, _ title: String, _ album: String, _ index: Int, _ aa: String? = nil) {
        self.artist = artist
        self.albumArtist = aa ?? artist
        self.title = title
        self.album = album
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
