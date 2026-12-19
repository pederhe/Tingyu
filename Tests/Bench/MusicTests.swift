#if DEBUG
import AppKit

extension Player {
    func measureRecommendations() {
        let begin = DispatchTime.now().uptimeNanoseconds
        let sample = try! MusicRequest.prepare(.codex, index: catalog.byID, wall: catalog.albums, state: prefs,
                                              listens: [], offline: [], request: "")
        let plan = sample.localPlan(MusicTaste(), avoiding: [])!
        let preparation = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6
        precondition((1...64).contains(sample.keys.count) && sample.prompt.utf8.count < 50_000)
        precondition(!sample.prompt.contains("BenchmarkMusic") && !sample.prompt.contains("/Volumes"))
        var times = [Double]()
        for n in 0..<1000 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let result = plan.resolve(n % plan.choices.count, in: catalog.byID, offline: [], later: [:], lessOften: [])
            precondition(result?.count == 10)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        times.sort()
        print("50k bounded selection ms", preparation, "input bytes", sample.prompt.utf8.count,
              "cached resolve p95 ms", times[949], "p99 ms", times[989])
        precondition(times[949] < 16 && music.task == nil && journal == nil)
        let search = MusicQuery(index: catalog.byID, measured: [:], taste: nil)
        let result = search.respond(Data(#"{"name":"search_library","arguments":{"query":"no-match-123"}}"#.utf8))!
        let page = try! JSONSerialization.jsonObject(with: result) as! MusicRPC.Object
        precondition(page["nextOffset"] as? Int == 1024)
    }

    @MainActor func verifyMusicSharing() async {
        precondition(musicBridge == nil)
        musicBridge = openMusicBridge()
        guard let session = musicBridge?.session else { fatalError("Could not register local music bridge") }
        let request = Data(#"{"name":"search_library","arguments":{}}"#.utf8)
        let reply = await Task.detached { MusicBridge.query(session, request) }.value
        guard let reply, let data = try? JSONSerialization.jsonObject(with: reply) as? MusicRPC.Object,
              let tracks = data["tracks"] as? [MusicRPC.Object], tracks.count == 3,
              let id = tracks.first?["id"] as? String else { fatalError("Music query failed") }
        precondition(!String(decoding: reply, as: UTF8.self).contains(homeDir.path))
        let query = MusicQuery(index: catalog.byID, measured: [:], taste: nil)
        let features = try! JSONSerialization.data(withJSONObject: ["name": "get_audio_features", "arguments": ["id": id]])
        precondition(query.respond(features) != nil)
        precondition(query.respond(Data(#"{"name":"get_audio_features","arguments":{"id":"0.-1"}}"#.utf8)) == nil)
        let result = await Task.detached { () -> String in
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--music-mcp"]
            process.environment = [MusicBridge.variable: session.uuidString]
            process.standardInput = input
            process.standardOutput = output
            try! process.run()
            let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search_library","arguments":{}}}"#
            input.fileHandleForWriting.write(Data((body + "\n").utf8))
            var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            // A real client waits for the reply without closing its input pipe.
            precondition(poll(&descriptor, 1, 8000) > 0)
            input.fileHandleForWriting.closeFile()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }.value
        precondition(result.contains("tracks") && !result.contains(homeDir.path))
        musicBridge?.stop()
        musicBridge = nil
        let revoked = await Task.detached { MusicBridge.query(session, request) }.value
        precondition(revoked == nil)
        print("MCP live query, child process, redaction, invalid cursor and revocation passed")
    }
}
#endif
