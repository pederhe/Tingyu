import Foundation

// Compile the actual extension against an in-memory player and a synthetic
// rendered position. There is no audio framework, device or filesystem input.
struct Track {
    var id: String
    var duration: Double
}
struct Settings: Codable {
    var playCounts: [String: Int]?
    var playProgress: PlayProgress?
}
struct Clock { var position = 0.0 }
final class Player {
    var listeningRun: ListeningRun?
    var prefs = Settings()
    var engine = Clock()
    var playing = false, starting = false
    var now: Track?
    var saves = 0, changes = 0
    func save() { saves += 1 }
    func playCountDidChange() { changes += 1 }
    func start(_ t: Track, at offset: Double = 0, continuing: Bool = false) {
        preparePlayCount(t, continuing: continuing)
        playing = true; starting = false
        engine.position = offset
        now = t
        beginPlayCount(t, from: offset)
    }
    func join(_ t: Track, played: Double) {
        engine.position = played
        joinPlayCount(t)
        now = t
    }
    func progress(_ p: Double) {
        engine.position = p
        samplePlayCount()
    }
    func pause() {
        samplePlayCount()
        playing = false
        engine.position = 0
    }
    func count(_ t: Track) -> Int { prefs.playCounts?[t.id] ?? 0 }
}

let long = Track(id: "album/1.wav", duration: 255)
let brief = Track(id: "mix.wav#cue:2", duration: 10)
let tiny = Track(id: "mix.wav#cue:3", duration: 0.17)
let encoder = JSONEncoder(), decoder = JSONDecoder()
let player = Player()
player.prefs = try decoder.decode(Settings.self, from: Data("{}".utf8))
player.start(long, at: 75, continuing: true) // legacy saved position
player.progress(82)
player.progress(82) // buffering
player.progress(81) // jitter cannot create a second copy of a frame
player.progress(82)
player.start(long, at: 211, continuing: true)
player.progress(223) // heard 19 seconds, not 223
player.start(long, at: 0, continuing: true) // rewind is not a new play
player.progress(10.9)
precondition(player.count(long) == 0 && player.saves == 0)
player.pause()
player.progress(255)
precondition(player.count(long) == 0)
let firstSnapshot = try encoder.encode(player.prefs)
precondition(!String(decoding: firstSnapshot, as: UTF8.self).contains("cursor"))
let resume = Player()
resume.prefs = try decoder.decode(Settings.self, from: firstSnapshot)
resume.start(long, at: 10.9, continuing: true)
resume.progress(11)
resume.progress(12)
precondition(resume.count(long) == 1 && resume.changes == 1 && resume.saves == 1)
resume.pause()
let again = Player()
again.prefs = try decoder.decode(Settings.self, from: encoder.encode(resume.prefs))
again.start(long, at: 12, continuing: true)
again.progress(120)
again.start(long, at: 0, continuing: true)
again.progress(51)
precondition(again.count(long) == 1 && again.changes == 0)

again.start(long) // explicit replay
again.progress(30)
precondition(again.count(long) == 2)
again.join(long, played: 0.05)
again.progress(29.99)
precondition(again.count(long) == 2)
again.progress(30)
precondition(again.count(long) == 3)
again.join(brief, played: 0.001)
again.progress(4.99)
precondition(again.count(brief) == 0)
again.join(tiny, played: 0.03) // remainder of brief crosses threshold
precondition(again.count(brief) == 1)
again.join(tiny, played: 0.02) // entire first tiny track between ticks
precondition(again.count(tiny) == 1)
again.engine.position = 0.11
again.endPlayCount(failed: false)
precondition(again.count(tiny) == 2 && again.prefs.playProgress == nil)

again.start(brief, at: 8)
again.progress(9.9)
again.endPlayCount(failed: false)
precondition(again.count(brief) == 1) // only two seconds rendered
again.start(brief)
again.progress(4.8)
again.engine.position = 10
again.endPlayCount(failed: true)
precondition(again.count(brief) == 1)
again.playing = false
again.start(brief, at: 4.8, continuing: true)
again.progress(5.01)
precondition(again.count(brief) == 2)
again.endPlayCount(failed: true)
again.playing = false
again.start(brief, at: 5.01, continuing: true)
again.progress(10)
precondition(again.count(brief) == 2)
again.start(brief)
again.starting = true
again.progress(10)
again.endPlayCount(failed: true)
precondition(again.count(brief) == 2)
again.playing = false

for n in [0, -10, Int.min, Int(Int32.max) - 1, Int(Int32.max), Int.max] {
    again.prefs.playCounts = [long.id: n]
    again.start(long)
    again.progress(30)
    precondition(again.count(long) == (n < 0 ? 1 : n >= Int(Int32.max) ? Int(Int32.max) : n + 1))
}
let truncated = Player()
truncated.start(long)
truncated.progress(1)
truncated.join(brief, played: 0.05)
precondition(truncated.count(long) == 0)
let invalid = Player()
for duration in [0, -1, Double.nan, Double.infinity] {
    invalid.start(Track(id: "invalid", duration: duration))
    invalid.progress(100)
}
invalid.start(long)
invalid.progress(.nan); invalid.progress(.infinity)
precondition(invalid.prefs.playCounts == nil)
print("Play count tests passed: seek, buffer, pause, relaunch, skipped start, retries, repeats, CUE joins, short-track tail, bounds.")

let measured = Player()
measured.start(long, at: 8)
precondition(measured.listeningRun == nil)
let recording = UUID()
measured.listeningRun = ListeningRun(recording, duration: 255, source: .selected, from: 8)
measured.progress(48)
measured.progress(47)
measured.progress(48)
measured.pause()
measured.start(long, at: 198, continuing: true)
measured.listeningRun?.reopen(at: 198)
measured.progress(221)
precondition(measured.listeningRun!.value.heard == 63 && measured.count(long) == 1)
let priorSaves = measured.saves
let startTime = DispatchTime.now().uptimeNanoseconds
for i in 1...100_000 { measured.progress(221 + Double(i) / 10000) }
let nanos = DispatchTime.now().uptimeNanoseconds - startTime
precondition(measured.saves == priorSaves && abs(measured.listeningRun!.value.heard - 73) < 0.0001)
print("100k journal samples (ns/sample)", nanos / 100_000, "no extra saves")

func checkListening() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ListeningDatabase(url, capacity: 40)
    defer { try? store.clear() }
    let empty = try store.recent(100)
    precondition(empty.isEmpty && !FileManager.default.fileExists(atPath: url.path))
    var entry = measured.listeningRun!.value
    entry.end = .finished
    precondition(entry.engaged)
    try store.append(Array(repeating: entry, count: 32))
    entry.end = .failed
    precondition(!entry.engaged)
    try store.append(Array(repeating: entry, count: 16))
    let restored = try ListeningDatabase(url).recent(90)
    precondition(restored.count == 40 && restored.first?.end == .failed && restored.last?.end == .finished)
    precondition(restored.allSatisfy { $0.recording == recording && abs($0.heard - 73) < 0.0001 })
    let raw = try Data(contentsOf: url)
    precondition(raw.range(of: Data(long.id.utf8)) == nil)
    try store.clear()
    precondition(!FileManager.default.fileExists(atPath: url.path))
    try Data("corrupt".utf8).write(to: url)
    do { try store.append([entry]); fatalError("Corrupt journal accepted") }
    catch ListeningDatabase.Failure.unavailable {}
    try store.clear()
    try store.append([entry])
    print("Listening journal passed: lazy opening, UUID, retention, clear, corruption, recovery.")
}
try checkListening()
