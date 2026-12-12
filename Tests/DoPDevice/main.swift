import CoreAudio
import Foundation
import Darwin

// Read-only unless --isolated-silence is explicitly passed after physically
// disconnecting headphones/speakers and powering down the headphone amp.
func property<T>(_ object: UInt32, _ key: UInt32, _ initial: T, scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
    var value = initial
    var n = UInt32(MemoryLayout<T>.size)
    let result = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &n, $0)
    }
    return result == noErr && n == MemoryLayout<T>.size ? value : nil
}
func le<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.littleEndian) { Data($0) } }
func be<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.bigEndian) { Data($0) } }
func tag(_ value: String) -> Data { Data(value.utf8) }
func chunk(_ id: String, _ data: Data) -> Data { tag(id) + be(UInt64(data.count)) + data }

// All generated audio, including the DSF padding, is the repeating DSD idle
// byte 0x69 (0x96 when stored least-significant-bit first). No outside inputs.
func fixture(_ multiplier: Int, dff: Bool, folder: String) throws -> Track {
    let frequency = 44100 * multiplier
    let samples = frequency * 2
    var data = Data()
    if dff {
        var properties = tag("SND ") + chunk("FS  ", be(UInt32(frequency)))
        properties += chunk("CHNL", be(UInt16(2)) + tag("SLFTSRGT"))
        properties += chunk("CMPR", tag("DSD ") + Data([1, 68]))
        var body = tag("DSD ") + chunk("FVER", be(UInt32(0x01050000)))
        body += chunk("PROP", properties)
        body += chunk("DSD ", Data(repeating: 0x69, count: samples / 4))
        data = chunk("FRM8", body)
    } else {
        let length = ((samples + 32767) / 32768) * 8192
        data = tag("DSD ") + le(UInt64(28)) + le(UInt64(92 + length)) + le(UInt64(0))
        data += tag("fmt ") + le(UInt64(52))
        for key: UInt32 in [1, 0, 2, 2, UInt32(frequency), 1] { data += le(key) }
        data += le(UInt64(samples)) + le(UInt32(4096)) + le(UInt32(0))
        data += tag("data") + le(UInt64(12 + length)) + Data(repeating: 0x96, count: length)
    }
    let url = URL(fileURLWithPath:folder).appendingPathComponent("silence-\(multiplier)." + (dff ? "dff" : "dsf"))
    try data.write(to:url,options:.atomic)
    let reader = try DoPReader(path:url.path, offset:0)
    precondition(reader.totalFrames == UInt64(samples / 16))
    var words = [UInt16](repeating: 0, count: 8192)
    while reader.remainingFrames > 0 {
        let n = try reader.read(&words,frames:4096)
        precondition(n > 0 && words.prefix(n * 2).allSatisfy { $0 == 0x6969 })
    }
    return Track(path:url.path,title:"DSD idle",artist:"",album:"",format:"DSD\(multiplier)",
                 rate:Double(frequency),bits:1,duration:2)
}
let args = CommandLine.arguments
guard args.count == 2 || (args.count == 3 && args[2] == "--isolated-silence") else {exit(2)}
var ids = [UInt32](repeating:0,count:128)
let count = tyDevices(&ids,128)
let candidates = ids.prefix(Int(count)).filter { tyCanDoP($0,176400) }
guard candidates.count == 1, let id = candidates.first else { print("No unique supported USB DX5 II"); exit(3) }
var uidBuffer = [CChar](repeating:0,count:2048)
var name = uidBuffer
guard tyIdentity(id,&uidBuffer,&name,2048), String(cString:name) == "DX5 II",
      let stream = property(id,kAudioDevicePropertyStreams,UInt32(0),scope:kAudioObjectPropertyScopeOutput)
else {exit(4)}
let uid = String(cString:uidBuffer)
let initialRate = tyRate(id)
let initialDefault = tyDefault()
func owner() -> Int32? { property(id,kAudioDevicePropertyHogMode,Int32(-2)) }
func idle() -> Bool {
    owner() == -1 && property(id,kAudioDevicePropertyDeviceIsRunningSomewhere,UInt32(1)) == 0
}
func format(_ selector: UInt32) -> [Int] {
    guard let f = property(stream,selector,AudioStreamBasicDescription()) else { return [] }
    return [Int(f.mSampleRate), Int(f.mFormatFlags), Int(f.mBitsPerChannel), Int(f.mChannelsPerFrame), Int(f.mBytesPerFrame)]
}
let physical = kAudioStreamPropertyPhysicalFormat, virtual = kAudioStreamPropertyVirtualFormat
let oldPhysical = format(physical), oldVirtual = format(virtual)
print("DX5 II idle",idle(),"initial",initialRate,"physical",oldPhysical,"virtual",oldVirtual,"system default",id == initialDefault)
let songs = try [64,128,256].map { try fixture($0,dff:$0 == 128,folder:args[1]) }
for t in songs { print(t.format,t.rate/16,tyCanDoP(id,t.rate/16),"validated silence") }
guard args.count == 3 else {exit(0)}
guard !oldPhysical.isEmpty && !oldVirtual.isEmpty && initialDefault != id else {print("Device not isolated"); exit(5)}
let engine = AudioEngine()
for t in songs {
    guard idle() && tyRate(id) == initialRate && initialDefault == tyDefault() &&
        tyCanDoP(id,t.rate/16) && oldPhysical == format(physical) && oldVirtual == format(virtual)
    else { print("DX5 II busy or changed — skipped"); exit(6) }
    let rate = t.rate/16
    var began = false, ended = false, ok = true
    print("Starting", t.format, rate); fflush(stdout)
    engine.play(t,from:0,uid:uid,exclusive:true,match:false,dop:true) { name, actual, exclusive in
        began = true
        let p = format(physical), v = format(virtual)
        print("IO started",name,actual,"physical",p,"virtual",v,"exclusive",owner()==getpid())
        ok = exclusive && actual == rate && name == "DX5 II" && owner() == getpid() && tyRate(id) == rate
             && initialDefault == tyDefault() && !p.isEmpty && p == v && (p[1] & 68) == 68
        if !ok { engine.stop(); ended = true }
    } onEnd: { error in
        ended = true
        print("End",t.format,error ?? "ok","position",engine.position)
        ok = ok && error == nil && abs(engine.position - 2) < 0.00001
    }
    let deadline = Date().addingTimeInterval(7)
    while !ended && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.04)) }
    engine.shutdown()
    RunLoop.main.run(until:Date().addingTimeInterval(0.35))
    let restored = idle() && tyRate(id) == initialRate && tyDefault() == initialDefault
        && oldPhysical == format(physical) && oldVirtual == format(virtual)
    print("Restored",restored,"current",tyRate(id),"idle",idle(),"physical",format(physical),"virtual",format(virtual))
    if !ok || !began || !ended || !restored { exit(7) }
}
