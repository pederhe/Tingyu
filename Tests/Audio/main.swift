import CoreAudio
import Darwin
import Foundation

func deviceProperty(_ id: UInt32, _ selector: AudioObjectPropertySelector) -> Int32? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var value: Int32 = 0
    var size = UInt32(MemoryLayout<Int32>.size)
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value
}

func activeDX5() -> (UInt32, String)? {
    var ids = [UInt32](repeating: 0, count: 128)
    let count = Int(tyDevices(&ids, 128))
    var uid = [CChar](repeating: 0, count: 2048)
    var name = uid
    for id in ids.prefix(count) {
        if tyIdentity(id, &uid, &name, 2048), String(cString: name) == "DX5 II" {
            return (id, String(cString: uid))
        }
    }
    return nil
}

guard let (id, uid) = activeDX5() else {
    print("SKIP — no DX5 II")
    exit(0)
}
let originalDefault = tyDefault()
let originalRate = tyRate(id)
let engine = AudioEngine()
engine.volume = 0

func idle() -> Bool {
    deviceProperty(id, kAudioDevicePropertyDeviceIsRunningSomewhere) == 0
        && deviceProperty(id, kAudioDevicePropertyHogMode) == -1
}

func test(rate: Double, joined: Bool, seek: Double) -> Bool {
    guard idle() else {
        print("SKIP — DX5 II in use or unable to verify availability")
        exit(0)
    }
    let directory = CommandLine.arguments[1]
    let path = directory + "/" + String(Int(rate))
    let one = Track(
        path: path + ".wav", title: "first", artist: "", album: "", format: "WAV",
        rate: rate, bits: rate == 96000 ? 24 : 16, duration: 2)
    let two = Track(
        path: path + ".flac", title: "second", artist: "", album: "", format: "FLAC",
        rate: rate, bits: 16, duration: 1, start: 0.5, id: path + ".flac#cue:2")
    var started = false
    var ended = false
    var transitioned = false
    var errors = [String]()
    func checkDevice() {
        if deviceProperty(id, kAudioDevicePropertyHogMode) != getpid() { errors.append("hog owner") }
        if tyRate(id) != rate { errors.append("rate") }
        if tyDefault() != originalDefault { errors.append("default output") }
    }
    engine.nextTrack = { joined && !transitioned ? two : nil }
    engine.onTransition = { item in
        checkDevice()
        if item.id != two.id || engine.position > 0.15 || transitioned { errors.append("transition") }
        transitioned = true
    }
    engine.play(one, from: seek, uid: uid, exclusive: true, match: true) { name, actual, exclusive in
        started = true
        if !exclusive || name != "DX5 II" || actual != rate { errors.append("output") }
        if engine.position < seek || engine.position > seek + 0.15 { errors.append("seek") }
        checkDevice()
    } onEnd: { failure in
        ended = true
        if let failure = failure { errors.append(failure) }
        if abs(engine.position - (joined ? two.duration : one.duration)) > 0.001 { errors.append("duration") }
    }
    let deadline = Date().addingTimeInterval(9)
    while !ended && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
    engine.shutdown()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    if !started || !ended || transitioned != joined { errors.append("callbacks") }
    if tyDefault() != originalDefault || tyRate(id) != originalRate
        || deviceProperty(id, kAudioDevicePropertyHogMode) != -1
    {
        errors.append("restore")
    }
    print(
        errors.isEmpty ? "PASS" : "FAIL", "DX5 II", Int(rate), "Hz, exclusive, seek", seek,
        "s, transition", transitioned, "restored", Int(tyRate(id)), "Hz", errors)
    return errors.isEmpty
}

guard test(rate: 44100, joined: true, seek: 0), test(rate: 96000, joined: false, seek: 0.25)
else { exit(1) }
