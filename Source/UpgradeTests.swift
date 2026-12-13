#if DEBUG
import Cocoa
extension Player {
    func checkUpgrade(_ path: String) throws {
        precondition(!playing && library.roots.isEmpty)
        let base = URL(fileURLWithPath: path, isDirectory: false).deletingLastPathComponent()
        func sample(_ file: String, title: String) -> Track {
            Track(path: file, title: title, artist: "甲", album: "测试", format: "WAV", rate: 48000,
                  bits: 16, duration: 2, year: 2023)
        }
        let a = sample(path, title: "原版")
        let b = sample(base.appendingPathComponent("副本 2.wav").path,title:"副本")
        let c = sample(base.appendingPathComponent("高解析.wav").path,title:"另一首")
        precondition(a.suggestedYear == 1985)
        precondition(ArtistNames.split("Céline Dion/Barbra Streisand") == ["Céline Dion","Barbra Streisand"])
        precondition(ArtistNames.split("AC/DC") == ["AC/DC"])
        var state = Settings()
        _ = state.shelf.capture([a])
        let uuid = state.shelf.known[a.id]!.uuid
        state.shelf.edits[a.id] = ["year":"1985","edition":"2023","number":"1","genre":"Jazz","tags":"爵士，夜听"]
        let corrected = state.shelf.apply(a)
        precondition(corrected.year == 1985 && corrected.editionYear == 2023 && corrected.number == 1 && a.year == 2023)
        var cue = c
        cue.id += "#cue:2"
        let index = TrackLookup([corrected,b,cue])
        let parsed = M3U.parse(M3U.write([corrected,b,cue]) + "https://example.invalid/no-stream\n副本 2.wav\n",
                               relativeTo: base, lookup: index)
        precondition(parsed.0 == [a.id,b.id,cue.id] && parsed.1 == 1)
        let (order, selected) = ReviewTable.move([1,3], in: Array(0...5), to: 6)
        precondition(order == [0,2,4,5,1,3] && selected == [4,5])
        prefs.shuffle = true
        let entries = [a,b,c,a,b]
        for i in entries.indices {
            prepareQueue(entries,at: i)
            precondition(cursor == 0 && ranks[0] == i && Set(ranks).count == entries.count)
            precondition(queue.map(\.id) == ranks.map { entries[$0].id })
            let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
            precondition(restored.queue == queue.map(\.id) && restored.queueOrder == ranks)
            cursor = 4
            let last = queue.last!.id
            wrapQueue()
            precondition(queue.first?.id != last && cursor == 0)
            let first = ranks[0]
            toggleShuffle()
            precondition(queue.map(\.id) == ([first] + entries.indices.filter { $0 != first }).map { entries[$0].id })
            prefs.shuffle = true
        }
        now = queue[0]
        enqueue([c], next: true)
        precondition(queue[1].id == c.id)
        toggleShuffle()
        precondition(queue[1].id == c.id)
        toggleShuffle()
        precondition(queue[1].id == c.id)
        cursor = 2
        let rank = ranks[2]
        applyOrder([4,2,1,0,3,5])
        precondition(cursor == 1 && ranks[cursor] == rank)
        let job = AnalysisJob()
        let m = try job.analyze(a)
        print("Offline meter",m.lufs,m.peak,m.crest,m.usedBits,m.clipped)
        precondition(abs(m.lufs + 20) < 0.2 && abs(m.peak + 20) < 0.2 && abs(m.crest - 3.01) < 0.2)
        precondition(m.usedBits == 16 && m.clipped == 0 && m.exact)
        let copy = try job.analyze(b)
        precondition(copy.audioHash == m.audioHash && copy.fileHash == m.fileHash)
        state.shelf.measurements[a.id] = m
        state.shelf.ratings[a.id] = 5
        state.shelf.albumRatings[a.albumID] = 4
        state.shelf.favorites.insert(a.albumID)
        state.shelf.events[a.id] = [9_100_000,9_200_000]
        state.shelf.events[b.id] = [9_300_000]
        state.playCounts = [a.id:10,b.id:4]
        state.liked.insert(a.id)
        state.history = [a.id]
        state.lists = [ListInfo(name:"手动",ids:[a.id])]
        state.current = a.id
        state.queue = [a.id,a.id]
        func matches(_ f: SmartFilters) -> [String] {
            SmartRule(filters:f).select(index,liked:state.liked,now:10_000_000,state:state).map(\.id)
        }
        precondition(matches(SmartFilters(tag:"夜听",genre:"jazz",rating:5,albumRating:4,since:1980,until:1989)) == [a.id])
        precondition(matches(SmartFilters(any:true,never:true,exclude:"副本",plays:3)) == [a.id,cue.id])
        precondition(matches(SmartFilters(lastDays:30,limit:1,sort:3)) == [a.id])
        precondition(matches(SmartFilters(never:true)) == [cue.id])
        precondition(!SmartFilters(rating:6).valid)
        let target = sample(base.appendingPathComponent("moved/a.wav").path,title:a.title)
        _ = state.shelf.capture([target])
        precondition(state.shelf.candidates([target],automatic:true).isEmpty)
        precondition(state.shelf.candidates([target],automatic:false).count == 1)
        state.shelf.measurements[target.id] = copy
        let links = state.shelf.candidates([target],automatic:true)
        precondition(links.count == 1 && links[0].verified)
        var ambiguous = state.shelf
        ambiguous.measurements[b.id] = copy
        precondition(ambiguous.candidates([b,target],automatic:true).isEmpty)
        state.migrate(links)
        precondition(state.shelf.known[target.id]?.uuid == uuid && state.shelf.known[a.id] == nil)
        precondition(state.shelf.favorites.contains(target.albumID) && state.shelf.albumRatings[target.albumID] == 4)
        precondition(state.shelf.ratings[target.id] == 5 && state.lists[0].ids == [target.id])
        precondition(state.history == [target.id] && state.liked == [target.id] && state.playCounts?[target.id] == 10)
        precondition(state.current == target.id && state.queue == [target.id,target.id] && state.shelf.valid)
        precondition(state.shelf.apply(target).year == 1985)
        precondition(Measurement.scale(12,1) < 1 && Measurement.scale(12,0) == 1)
        precondition(abs(Measurement.loudness(m.energy) - m.lufs) < 1e-6)
        let storeURL = homeDir.appendingPathComponent("checkpoint.json")
        let store = RecordStore(storeURL)
        try store.write(state, revision: 1)
        let first = try JSONDecoder().decode(Settings.self,from:Data(contentsOf:storeURL))
        precondition(first.registryFile != nil && first.shelf.known.isEmpty)
        state.seconds = 9
        try store.write(state, revision: 1)
        let second = try JSONDecoder().decode(Settings.self,from:Data(contentsOf:storeURL))
        precondition(first.registryFile == second.registryFile)
        let reread = try RecordStore(storeURL).read()
        precondition(reread.shelf.known[target.id]?.uuid == uuid && reread.shelf.measurements[target.id]?.audioHash == m.audioHash)
        precondition(reread.seconds == 9)
        print("Passed metadata, order, queue duplicates, shuffle, M3U8, metering, fingerprints, smart rules and relinking")
        NSApp.terminate(nil)
    }
}
#endif
