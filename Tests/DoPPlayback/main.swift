import Foundation

// Real playback engine and DSD reader, minimal library type. There is no
// hardware, NAS, media service or real output device in this test program.
struct Track {
    var path: String
    var id: String
    var rate: Double
    var duration: Double
    var start: Double = 0
    var format = "DSD"
    var bits = 1
}

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let frameCount = 87319
func makeTrack(_ carrier: Int) throws -> Track {
    let file = scratch.appendingPathComponent("test-\(carrier).dsf")
    let blocks = (frameCount + 2047) / 2048
    func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    var data = Data("DSD ".utf8) + le(UInt64(28)) + le(UInt64(92 + blocks * 8192)) + le(UInt64(0))
    data += Data("fmt ".utf8) + le(UInt64(52))
    for value: UInt32 in [1, 0, 2, 2, UInt32(carrier * 16), 8] { data += le(value) }
    data += le(UInt64(frameCount * 16)) + le(UInt32(4096)) + le(UInt32(0))
    data += Data("data".utf8) + le(UInt64(12 + blocks * 8192))
    for block in 0..<blocks {
        for right in [false, true] {
            for i in 0..<2048 {
                let j = block * 2048 + i
                let sample = (right ? 0xAC83 + 61 * j : 0x1234 + 37 * j)
                data.append(UInt8(truncatingIfNeeded: sample >> 8))
                data.append(UInt8(truncatingIfNeeded: sample))
            }
        }
    }
    try data.write(to: file)
    return Track(path: file.path, id: file.path, rate: Double(carrier * 16), duration: Double(frameCount) / Double(carrier))
}

func waitUntil(_ name: String, _ condition: () -> Bool) {
    let limit = ProcessInfo.processInfo.systemUptime + 3
    while !condition() {
        if ProcessInfo.processInfo.systemUptime > limit { fatalError("Timed out waiting for " + name) }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
    }
}
let engine = AudioEngine()
func finish() -> Stats {
    engine.shutdown()
    waitUntil("session release") { fakeStats().created == 1 && fakeStats().destroyed == 1 }
    let stats = fakeStats()
    precondition(stats.closed == 1 && stats.rejectedSamples == 0)
    return stats
}
func assertNoPCM(_ s: Stats) {
    precondition(s.pcmConfigs == 0 && s.pcmReaders == 0 && s.pcmWrites == 0)
}

let devices = AudioEngine.devices()
precondition(devices.count == 3 && devices[0].dopFormats == [.dsd64, .dsd128, .dsd256])
precondition(devices[1].rates.contains(176400) && !devices[1].hasDoPCarrier)
let ru7 = devices[2]
precondition(ru7.uid == "ru7" && ru7.dopFormats == [.dsd64, .dsd128] && ru7.rates.max() == 384000)
let normal = try makeTrack(176400)
let pcm = Track(path: "fake.wav", id: "p", rate: 44100, duration: 512 / 44100.0, format: "WAV", bits: 16)
engine.onTransition = { _ in fatalError("DoP must not share a PCM session") }
engine.nextTrack = { pcm }

func checkDirect(_ track: Track, offset: Int, expected: Int, device: OutputDevice = devices[0]) {
    let carrier = track.rate / 16
    let skip = Int((track.start * carrier).rounded()) + offset
    fakeReset(UInt64(skip), 0, 0, false, false)
    var events = [String]()
    engine.play(track, from: Double(offset) / carrier, uid: device.uid, exclusive: true, match: false, dop: true,
        onStart: { name, rate, exclusive in
            precondition(Thread.isMainThread && name == device.name && rate == carrier && exclusive)
            events.append("start")
        }, onEnd: { error in
            precondition(Thread.isMainThread && error == nil)
            events.append("end")
        })
    waitUntil("direct completion") { events.last == "end" }
    precondition(events == ["start", "end"])
    precondition(abs(engine.position - Double(offset + expected) / carrier) < 1e-8)
    let stats = finish()
    assertNoPCM(stats)
    precondition(stats.rate == carrier && stats.opened == 1 && stats.started == 1)
    precondition(stats.frames == expected && stats.played == expected && stats.gains == 0)
}
checkDirect(normal, offset: 0, expected: frameCount)
checkDirect(try makeTrack(352800), offset: 2051, expected: frameCount - 2051)
checkDirect(try makeTrack(705600), offset: frameCount - 1, expected: 1)
checkDirect(normal, offset: 0, expected: frameCount, device: ru7)
checkDirect(try makeTrack(352800), offset: 107, expected: frameCount - 107, device: ru7)
var cue = normal
cue.start = 3721 / 176400.0
cue.id = cue.path + "#cue:2"
cue.duration = 33982 / 176400.0
checkDirect(cue, offset: 111, expected: 33982 - 111)

func checkFailure(_ track: Track, uid: String = "fake-usb", exclusive: Bool = true,
                  offset: Double = 0, open: Int32 = 0, begin: Int32 = 0, failWrite: Bool = false,
                  beforeRoute: Bool = false, expectedMessage: String? = nil) {
    fakeReset(0, open, begin, false, failWrite)
    var reason: String?
    engine.play(track, from: offset, uid: uid, exclusive: exclusive, match: true, dop: true,
        onStart: { _, _, _ in fatalError("Failed route unexpectedly started") },
        onEnd: { error in
            precondition(reason == nil && error?.isEmpty == false)
            reason = error
        })
    waitUntil("failure callback") { reason != nil }
    let s = finish()
    assertNoPCM(s)
    if let expectedMessage { precondition(reason?.contains(expectedMessage) == true) }
    if beforeRoute { precondition(s.opened == 0) }
    precondition(s.started == (begin == 0 ? 0 : 1))
    if begin == 0 { precondition(s.frames == 0) }
}
checkFailure(normal, uid: "", beforeRoute: true)
checkFailure(normal, uid: "missing", beforeRoute: true)
checkFailure(normal, uid: "other")
checkFailure(try makeTrack(705600), uid: ru7.uid, expectedMessage: "705.6 kHz")
checkFailure(normal, uid: ru7.uid, exclusive: false, beforeRoute: true)
checkFailure(normal, exclusive: false, beforeRoute: true)
checkFailure(normal, offset: normal.duration, beforeRoute: true)
var stale = normal
stale.rate *= 2
checkFailure(stale, beforeRoute: true)
var missing = normal
missing.path += ".missing.dsf"
checkFailure(missing, beforeRoute: true)
try Data("bad DSD header".utf8).write(to: URL(fileURLWithPath: missing.path))
checkFailure(missing, beforeRoute: true)
checkFailure(try makeTrack(1411200), beforeRoute: true)
for code: Int32 in [1, 2, 3, 4, 5, 6] { checkFailure(normal, open: code) }
checkFailure(normal, begin: 4)
checkFailure(normal, failWrite: true)

func checkStall(detach: Bool) {
    fakeReset(103, 0, 0, true, false)
    var started = false, ended = false
    engine.play(normal, from: 103 / 176400.0, uid: "fake-usb", exclusive: true, match: true, dop: true,
        onStart: { _, _, _ in started = true },
        onEnd: { error in
            precondition(detach && error?.isEmpty == false)
            ended = true
        })
    waitUntil("held output") { started }
    precondition(engine.live?.mode == .dop && engine.live?.output == nil)
    var refreshed = false
    engine.refreshOutput {
        precondition(Thread.isMainThread && engine.live?.output?.carrierVerified == true)
        refreshed = true
    }
    waitUntil("host readback") { refreshed }
    fakeAdvance(149)
    precondition(abs(engine.position - 252 / 176400.0) < 1e-8)
    engine.volume = 0.8
    if detach {
        fakeDisconnect()
        waitUntil("lost route") { ended }
    } else {
        refreshed = false
        engine.refreshOutput {
            precondition(engine.live == nil)
            refreshed = true
        }
        engine.stop()
        waitUntil("discard stale readback") { refreshed }
    }
    let stats = finish()
    assertNoPCM(stats)
    precondition(stats.cancelled > 0 && stats.gains == 0 && stats.played == 149 && stats.frames < frameCount)
    precondition(ended == detach)
}
checkStall(detach: false)
checkStall(detach: true)
checkDirect(normal, offset: 252, expected: frameCount - 252)

// Same nominal metadata rate deliberately forces the PCM queue's media-type
// guard to do the work. It must not decode a DSD track as the next PCM item.
var next = normal
next.rate = pcm.rate
engine.nextTrack = { next }
fakeReset(0, 0, 0, false, false)
var started = false, ended = false
engine.play(pcm, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
    onStart: { _, rate, _ in precondition(rate == pcm.rate); started = true },
    onEnd: { message in precondition(message == nil); ended = true })
waitUntil("PCM boundary") { ended }
let stats = finish()
precondition(started && stats.opened == 0 && stats.pcmConfigs == 1 && stats.pcmReaders == 1 && stats.pcmWrites == 1)
precondition(stats.frames == 512 && stats.gains > 0)
print("Simulated playback passed: exact stereo words, DSD64/128/256 via DoP, seeks, CUE, rejection without fallback, cancellation, disconnect, PCM/DSD boundaries. No hardware used.")

// Back-to-back files: per-file DSD bytes restart after an odd number of
// frames. A single session must own exactly one start and one route setup.
func pair(_ a: Track, _ b: Track, firstFrames: Int, nextFrames: Int, offset: Int = 0) {
    let direct = a.isDSD
    let rate = direct ? a.rate / 16 : a.rate
    fakeReset(UInt64(offset), 0, 0, false, false)
    fakePeriod(UInt64(frameCount))
    var upcoming: Track? = b
    var events = [String]()
    engine.nextTrack = { upcoming }
    engine.onTransition = { item in
        precondition(Thread.isMainThread && item.id == b.id && upcoming != nil)
        precondition(fakeStats().played > firstFrames)
        upcoming = nil
        events.append("transition")
    }
    engine.play(a, from: Double(offset) / rate, uid: "fake-usb", exclusive: true, match: true, dop: direct,
        onStart: { _, actual, _ in precondition(actual == rate); events.append("start") },
        onEnd: { message in precondition(message == nil); events.append("end") })
    waitUntil("pair") { events.last == "end" }
    precondition(events == ["start", "transition", "end"])
    precondition(abs(engine.position - Double(nextFrames) / rate) < 1e-8)
    let stats = finish()
    precondition(stats.started == 1 && stats.frames == firstFrames + nextFrames && stats.frames == stats.played)
    if direct {
        assertNoPCM(stats)
        precondition(stats.opened == 1 && stats.gains == 0)
    } else {
        precondition(stats.opened == 0 && stats.pcmConfigs == 1 && stats.pcmReaders == 2 && stats.gains == 1)
    }
}
for rate in [176400, 352800, 705600] {
    let a = try makeTrack(rate)
    var b = a
    b.path += ".second.dsf"
    b.id = b.path
    try FileManager.default.copyItem(atPath: a.path, toPath: b.path)
    pair(a, b, firstFrames: frameCount - 29, nextFrames: frameCount, offset: 29)
}
var firstIndex = normal
firstIndex.id = normal.path + "#cue:1"
firstIndex.duration = 3721 / 176400.0
pair(firstIndex, cue, firstFrames: 3721, nextFrames: 33982)
var flac = pcm
flac.path = "second.flac"; flac.id = flac.path
pair(pcm, flac, firstFrames: 512, nextFrames: 512)
flac.id = flac.path + "#cue:2"
flac.start = 301 / 44100.0; flac.duration = 159 / 44100.0
pair(pcm, flac, firstFrames: 512, nextFrames: 159)

// Revoke before and after speculative data has reached the ring. The tail
// of the current song must survive, but no stale item gets a transition.
func changeQueue(_ afterCommit: Bool, direct: Bool) {
    let a = direct ? firstIndex : pcm
    let b = direct ? cue : flac
    let end: UInt64 = direct ? 3721 : 512
    fakeReset(0, 0, 0, true, false)
    var reads = 0
    var done = false
    var upcoming: Track? = b
    engine.nextTrack = {
        reads += 1
        if !afterCommit && reads == 2 { upcoming = nil }
        return upcoming
    }
    engine.onTransition = { _ in fatalError("Removed queue item played") }
    engine.play(a, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: direct,
        onStart: { _, _, _ in }, onEnd: { message in precondition(message == nil); done = true })
    waitUntil("staged audio while previous is still playing") {
        reads >= 2 && (!afterCommit || fakeStats().frames > end)
    }
    if afterCommit {
        upcoming = nil
        engine.queueChanged()
    }
    precondition(engine.position == 0)
    fakeAdvance(fakeStats().frames)
    waitUntil("edited end") { done }
    let stats = finish()
    precondition(stats.played == end && stats.started == 1)
    if !afterCommit { precondition(stats.frames == end) }
}
for direct in [false, true] {
    changeQueue(false, direct: direct)
    changeQueue(true, direct: direct)
}

engine.onTransition = { _ in fatalError("Incompatible or malformed file was joined") }
var changed = try makeTrack(352800)
changed.rate = normal.rate
for candidate in [missing, stale, changed, try makeTrack(352800)] {
    engine.nextTrack = { candidate }
    checkDirect(normal, offset: 0, expected: frameCount)
}
// Changes to the physical route between primary and speculative reads
// must be caught even when the entire song fits inside one buffer.
var disconnected = false
fakeReset(0, 0, 0, false, false)
engine.nextTrack = { fakeDisconnect(); return cue }
engine.play(firstIndex, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
    onStart: { _, _, _ in }, onEnd: { message in precondition(message != nil); disconnected = true })
waitUntil("disconnect before handoff") { disconnected }
let lost = finish()
assertNoPCM(lost)
precondition(lost.frames == 3721 && lost.started == 1)
// A virtual SMB file with 716 ms still queued: the second decoder is open
// early but none of its PCM has yet been published. No real volume is touched.
var longPCM = pcm
longPCM.path = "/Volumes/Mock/long.wav"; longPCM.id = longPCM.path
longPCM.duration = 31600 / 44100.0
fakeReset(0, 0, 0, true, false)
var offer: Track? = pcm
var notified = false
var completed = false
engine.nextTrack = { offer }
engine.onTransition = { track in
    precondition(track.id == pcm.id && !notified)
    notified = true
    offer = nil
}
engine.play(longPCM, from: 0, uid: "fake-usb", exclusive: true, match: true,
    onStart: { _, _, _ in }, onEnd: { message in precondition(message == nil); completed = true })
waitUntil("early network prefetch") { fakeStats().pcmReaders == 2 }
precondition(!notified && fakeStats().frames == 31600 && fakeStats().played == 0)
fakeAdvance(30000)
waitUntil("committed prefix") { fakeStats().frames == 31600 + 512 }
precondition(!notified)
fakeAdvance(1600 + 512)
waitUntil("network handoff") { completed }
precondition(notified)
let network = finish()
precondition(network.pcmConfigs == 1 && network.started == 1 && network.played == 32112)
print("Gapless mock passed: single-session PCM, three DoP rates, CUE, queue edits before/after commit, stale files and route changes.")

// Buffer pressure follows time in audio frames rather than file size.
var plan = BufferPlan(rate: 44100, capacity: 524288)
precondition(plan.seconds == 3.5)
precondition(plan.sample(delay: 0.2, frames: 4096, depleted: false) && plan.seconds == 5.0)
precondition(plan.sample(delay: 0, frames: 4096, depleted: true) && plan.seconds == 6.5)
precondition(plan.sample(delay: 3, frames: 4096, depleted: false) && plan.seconds == 8.0)
for _ in 0..<200 { _ = plan.sample(delay: 0.001, frames: 44100, depleted: false) }
precondition(plan.seconds == 2.5)
var large = BufferPlan(rate: 705600, capacity: 4194304)
_ = large.sample(delay: 3, frames: 4096, depleted: false)
precondition(large.seconds > 5.9 && large.seconds < 6)

enum Interruption { case resume, pause, replace, prolonged, disconnect, starve }
func networkRead(_ behavior: Interruption) {
    // The C fake returns short reads plus a transient failure mid-song.
    // Every stereo sample is checked against an absolute source frame.
    var t = longPCM
    t.path = "/Volumes/Mock/retry.wav"; t.id = t.path; t.duration = 53200 / 44100.0
    engine.nextTrack = { nil }
    engine.onTransition = { _ in fatalError("Unexpected transition") }
    fakeReset(333, 0, 0, false, false)
    fakeNetwork(0, behavior == .prolonged ? 10 : 1, behavior == .replace)
    var starts = 0, stopped = false
    var problem: String?
    engine.play(t, from: 333 / 44100.0, uid: "fake-usb", exclusive: true, match: true, dop: false,
        onStart: { _, _, _ in starts += 1 },
        onEnd: { reason in stopped = true; problem = reason })
    waitUntil("retry state") { engine.bufferStatus?.retrying == true && starts > 0 }
    let before = fakeStats().played
    precondition(before > 0 && before < 53200)
    switch behavior {
    case .pause: engine.stop()
    case .disconnect: fakeDisconnect()
    case .starve: fakeStarve()
    default: break
    }
    if behavior != .pause { waitUntil("recovery or safe stop") { stopped } }
    let final = finish()
    precondition(starts == 1 && final.started == 1 && final.network == 1 && final.pcmConfigs == 1)
    precondition(final.pcmReaders <= 4 && engine.bufferStatus == nil)
    if behavior == .resume {
        precondition(problem == nil && final.played == 53200 - 333 && final.pcmReaders == 2)
    } else {
        precondition(final.played == before)
        if behavior == .pause { precondition(!stopped) }
        else { precondition(problem != nil) }
        if behavior == .replace { precondition(final.pcmReaders == 1 && problem!.contains(L("audio.sourceReplaced"))) }
        if behavior == .prolonged { precondition(final.pcmReaders == 4) }
    }
}
for action: Interruption in [.resume, .replace, .prolonged, .pause, .disconnect, .starve] { networkRead(action) }

// The synthetic DSF is a local test file classified as remote by FakeBackend.
// A transient preflight problem cannot acquire the device before validation.
var simulated = normal
simulated.path += ".net.dsf"; simulated.id = simulated.path
try FileManager.default.copyItem(atPath: normal.path, toPath: simulated.path)
for pause in [true, false] {
    fakeReset(0, 0, 0, false, false)
    fakeNetwork(1, 0, false)
    var ended = false
    engine.play(simulated, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
        onStart: { _, _, _ in precondition(!pause) },
        onEnd: { reason in precondition(reason == nil); ended = true })
    waitUntil("DSD interrupted preflight") { engine.bufferStatus?.retrying == true }
    precondition(fakeStats().opened == 0)
    if pause { engine.stop() } else { waitUntil("DSD preflight completion") { ended } }
    let outcome = finish()
    assertNoPCM(outcome)
    precondition(outcome.opened == (pause ? 0 : 1) && outcome.played == (pause ? 0 : frameCount))
}
print("Network mock passed: adaptive target, exact resume after partial reads, bounded retries, stamp mismatch, disconnect, pause and latched underrun.")

for rejection in [0,4,6] {
    fakeReset(0,Int32(rejection),0,false,false)
    var second = pcm
    second.id = "second"
    var offer: Track? = second
    var joined = false, done = false
    engine.nextTrack = { offer }
    engine.onTransition = { t in
        precondition(t.id == second.id)
        joined = true
        offer = nil
    }
    let config = RenderOptions(integer: true, seconds:30, memory:128, scale:{ _ in fatalError("Integer ReplayGain") })
    engine.play(pcm, from:0, uid:"fake-usb",exclusive:true,match:true,options:config,
        onStart:{ _,rate,hog in
            precondition(rate==44100 && hog && rejection==0)
            engine.volume = 0.05
        },onEnd:{ error in precondition((error != nil) == (rejection != 0)); done = true })
    waitUntil("integer carrier") { done }
    let report = finish()
    assertNoPCM(report)
    precondition(report.opened==1 && report.gains==0 && report.frames == (rejection == 0 ? 1024 : 0))
    precondition(joined == (rejection == 0))
}
print("Integer session passed: exact frames, no volume or ReplayGain, no fallback, gapless transition.")
