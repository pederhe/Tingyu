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
        let result = search.respond(MusicRPC.Request(Data(#"{"name":"search_library","arguments":{"query":"no-match-123"}}"#.utf8))!)!
        let page = try! JSONSerialization.jsonObject(with: result) as! MusicRPC.Object
        precondition(page["nextOffset"] as? Int == 1024)
    }

    @MainActor func verifyMusicSharing() async {
        precondition(musicBridge == nil && MusicBridge.current(in: homeDir) == nil)
        let enabled = MCPAccess.Selection(enabled: true, permissions: .init(music: true))
        precondition(saveSharing(enabled))
        guard let session = musicBridge?.session else { fatalError("Could not register local music bridge") }
        let request = Data(#"{"name":"search_library","arguments":{}}"#.utf8)
        let reply = await Task.detached { MusicBridge.query(session, request) }.value
        guard let reply, let data = try? JSONSerialization.jsonObject(with: reply) as? MusicRPC.Object,
              let tracks = data["tracks"] as? [MusicRPC.Object], tracks.count == 3,
              let id = tracks.first?["id"] as? String else { fatalError("Music query failed") }
        precondition(!String(decoding: reply, as: UTF8.self).contains(homeDir.path))
        let query = MusicQuery(index: catalog.byID, measured: [:], taste: nil)
        let features = try! JSONSerialization.data(withJSONObject: ["name": "get_audio_features", "arguments": ["id": id]])
        precondition(query.respond(MusicRPC.Request(features)!) != nil)
        precondition(query.respond(MusicRPC.Request(Data(#"{"name":"get_audio_features","arguments":{"id":"0.-1"}}"#.utf8))!) == nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(mcp.copyConfiguration(to: board))
        let config = board.string(forType: .string)!
        let exported = try! JSONSerialization.jsonObject(with: Data(config.utf8)) as! MusicRPC.Object
        let services = exported["mcpServers"] as! [String: MusicRPC.Object]
        let entry = services["phonocove"]!
        precondition(services.count == 1 && Set(entry.keys) == ["command", "args"])
        precondition(entry["args"] as? [String] == ["--music-mcp"])
        let url = homeDir.appendingPathComponent("MCPSharing.json")
        let file = try! Data(contentsOf: url)
        let record = try! JSONSerialization.jsonObject(with: file) as! MusicRPC.Object
        precondition(Set(record.keys) == ["selection"])
        let reloaded = MCPAccess(directory: homeDir)
        reloaded.load()
        precondition(!reloaded.unavailable && reloaded.selection == enabled)
        let path = MusicBridge.sessionFile(in: homeDir).path
        let attributes = try! FileManager.default.attributesOfItem(atPath: path)
        precondition(attributes[.posixPermissions] as? Int == 0o600 && MusicBridge.current(in: homeDir) == session)

        // Keep a single stdio process open across quit, relaunch and permission changes.
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: entry["command"] as! String)
        process.arguments = entry["args"] as? [String]
        process.environment = ["PHONOCOVE_HOME": homeDir.path]
        process.standardInput = input
        process.standardOutput = output
        try! process.run()
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search_library","arguments":{}}}"#
        func checkClient(_ available: Bool) async {
            let result = await Task.detached { () -> String in
                input.fileHandleForWriting.write(Data((body + "\n").utf8))
                var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                precondition(poll(&descriptor, 1, 8000) > 0)
                return String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            }.value
            precondition(result.contains("tracks") == available && !result.contains(homeDir.path))
            precondition(result.contains(#""isError":true"#) != available)
        }
        await checkClient(true)
        musicBridge?.stop()
        musicBridge = nil
        precondition(!FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        restoreSharing()
        let next = musicBridge!.session
        precondition(next != session && mcp.copyConfiguration(to: board))
        precondition(board.string(forType: .string) == config)
        await checkClient(true)
        let expired = await Task.detached { MusicBridge.query(session, request) }.value
        precondition(expired == nil)

        var disabled = enabled
        disabled.enabled = false
        precondition(saveSharing(disabled))
        restoreSharing()
        precondition(mcp.selection == disabled && musicBridge == nil && !mcp.copyConfiguration(to: board))
        precondition(!FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        precondition(saveSharing(enabled) && musicBridge!.session != next)
        await checkClient(true)
        precondition(saveSharing(.init(enabled: true, permissions: .init(metadata: true))))
        await checkClient(false)
        precondition(saveSharing(.init(enabled: true)))
        precondition(musicBridge == nil && !FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        precondition(saveSharing(enabled) && mcp.copyConfiguration(to: board))
        precondition(board.string(forType: .string) == config)
        await checkClient(true)

        // Refuse an unsafe session file. A damaged selection must fail closed.
        try! FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        await checkClient(false)
        try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        try! Data("invalid".utf8).write(to: url)
        restoreSharing()
        precondition(mcp.unavailable && musicBridge == nil && !mcp.copyConfiguration(to: board))
        await checkClient(false)
        precondition(saveSharing(.init()) && !mcp.unavailable)
        precondition(MusicBridge.current(in: homeDir) == nil && mcp.selection == .init())
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        print("MCP fixed command, live reconnect, private session, pause, revocation and corrupt settings passed")
    }
}
#endif
