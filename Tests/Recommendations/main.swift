import Foundation

let provider = MusicProvider.agy
let sample = "アーティスト\n测试"
let wire = try provider.input(sample)
let sent = try JSONSerialization.jsonObject(with: wire) as! [String:Any]
precondition((sent["message"] as! [String:String])["content"] == sample)
let event = #"{"event":"result","result":{"status":"SUCCESS","response":"{}"}}"#
let answer = try provider.response(Data(("{\"event\":\"init\"}\n" + event + "\n").utf8))
precondition(answer == Data("{}".utf8))
for provider in MusicProvider.allCases {
    let arguments = provider.arguments.joined(separator: " ")
    precondition(!arguments.contains("dangerously") && !arguments.contains(sample))
}
func checkRunner() throws {
    let cli = MusicCLI()
    let data = try cli.run(URL(fileURLWithPath: "/bin/cat"), arguments: [], input: wire, timeout: 3)
    precondition(data == wire)
    let sleep = URL(fileURLWithPath: "/bin/sleep")
    let started = ProcessInfo.processInfo.systemUptime
    do { _ = try cli.run(sleep, arguments: ["10"], input: Data(), timeout: 0.2); fatalError() }
    catch MusicCLI.Failure.timeout {}
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { cli.cancel() }
    do { _ = try cli.run(sleep, arguments: ["10"], input: Data(), timeout: 5); fatalError() }
    catch MusicCLI.Failure.cancelled {}
    precondition(ProcessInfo.processInfo.systemUptime - started < 3)
    do { _ = try MusicCLI().run(URL(fileURLWithPath: "/usr/bin/yes"), arguments: [], input: Data(), timeout: 5); fatalError() }
    catch MusicCLI.Failure.invalid {}
    print("Recommendation CLI: stdin, streaming envelope, output limit, timeout and cancellation passed")
}
try checkRunner()

let fixture = #"{"picks":[{"id":0,"reason":"bad"},{"id":2,"reason":"test"},{"id":2,"reason":"dup"},{"id":7,"reason":"missing"}]}"#
let picked = try MusicPlan.validated(Data(fixture.utf8), keys: [["A"], ["B"]])
precondition(picked.choices.count == 1 && picked.choices.first?.keys == ["B"])
for text in ["", "[]", "crash", #"{"picks":[{"id":-1,"reason":"bad"}]}"#] {
    precondition((try? MusicPlan.validated(Data(text.utf8), keys: [["A"]])) == nil)
}
precondition(MusicCandidate.label("/library/record/album").isEmpty)
let cacheFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: cacheFile) }
var cache = MusicCache(daily: picked)
precondition(cache.autoDue)
cache.lastAttempt = Date()
try cache.write(cacheFile)
let loaded = MusicCache.read(cacheFile)
precondition(!loaded.autoDue && loaded.daily?.choices.first?.reason == "test")
print("Recommendation cache: bad IDs, duplicate picks, path redaction, daily budget and round trip passed")
var taste = MusicTaste(note: "trio")
let label = MusicCandidate(id: 1, album: "River", artist: "A", genre: "Jazz", year: 1999, favorite: false,
                           stars: 0, priorPlays: 0, recent: false, songs: 1, minutes: 2)
let suggestion = MusicPlan(choices: [], taste: "Jazz", seeds: [1, 999])
taste.learn(suggestion, from: [label], evidence: [])
precondition(taste.hypothesis.isEmpty)
taste.learn(suggestion, from: [label], evidence: ["A"])
precondition(taste.matches(label) && taste.artists == ["A"] && taste.note == "trio")
print("Music memory: evidence checks, candidate-only rules and personal note passed")
let station = MusicStation(request: "Jazz", plan: suggestion, labels: [label])
precondition(station.artists == ["A"] && station.genres == ["Jazz"])
precondition(cache.saveStation(station) && cache.saveStation(station) && cache.stations?.count == 1)
try cache.write(cacheFile)
precondition(MusicCache.read(cacheFile).stations?.first?.id == station.id)
for i in 1...8 {
    var another = station
    another.request = String(i)
    precondition(cache.saveStation(another) == (i < 8))
}
print("Stations: local rules, cache, replacement and storage limit passed")

func rpc(_ method: String, _ params: MusicRPC.Object = [:]) throws -> MusicRPC.Object {
    let obj: MusicRPC.Object = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
    let wire = try JSONSerialization.data(withJSONObject: obj)
    let data = MusicRPC.reply(wire) { data in
        precondition(!String(decoding: data, as: UTF8.self).contains("privateNote"))
        return Data("{}".utf8)
    }
    return try JSONSerialization.jsonObject(with: data!) as! MusicRPC.Object
}
let handshake = try rpc("initialize", ["protocolVersion": "2025-11-25"])
precondition((handshake["result"] as? MusicRPC.Object)?["protocolVersion"] as? String == "2025-11-25")
let identity = (handshake["result"] as? MusicRPC.Object)?["serverInfo"] as? MusicRPC.Object
precondition(identity?["name"] as? String == "phonocove")
precondition(MusicBridge.variable == "PHONOCOVE_MUSIC_SESSION" && MetadataProtocol.modeKey == "PHONOCOVE_MCP_MODE")
let discovery = try rpc("server/discover")
precondition((discovery["result"] as? MusicRPC.Object)?["resultType"] as? String == "complete")
let listed = try rpc("tools/list")
precondition(((listed["result"] as? MusicRPC.Object)?["tools"] as? [MusicRPC.Object])?.count == 3)
let mutation = try rpc("tools/call", ["name": "play"])
precondition(mutation["error"] != nil)
let valid = try rpc("tools/call", ["name": "search_library", "arguments": ["query":"jazz"], "privateNote": "skip"])
precondition((valid["result"] as? MusicRPC.Object)?["isError"] as? Bool == false)
print("Music MCP: discovery, initialization, read-only tools, minimal payload passed")
let catalogTools = MetadataProtocol.tools(proposals: false)
let proposalTools = MetadataProtocol.tools(proposals: true)
let catalogNames = Set(catalogTools.compactMap { $0["name"] as? String })
let proposalNames = Set(proposalTools.compactMap { $0["name"] as? String })
precondition(catalogNames == MetadataProtocol.reads && catalogNames.isDisjoint(with: MetadataProtocol.submission))
precondition(proposalNames == MetadataProtocol.reads.union(MetadataProtocol.review).union(MetadataProtocol.submission))
precondition(!proposalNames.contains("apply_changes") && JSONSerialization.isValidJSONObject(proposalTools))
let escaped = Data(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"propose_album_group","arguments":{}}}"#.utf8)
let denied = MusicRPC.reply(escaped, published: catalogTools) { _ in fatalError("read session forwarded proposal") }
precondition(String(decoding: denied!, as: UTF8.self).contains("-32602"))
precondition(MusicCandidate.label("AC/DC") == "AC/DC" && MusicCandidate.label(" ~/Music").isEmpty)
print("Metadata MCP: separate catalogs, denied writes, legal slashes and path protection passed")
