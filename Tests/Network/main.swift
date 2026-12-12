
#if NAS_OFFLINE_TEST
private func identityChecks() {
    let path = "/Volumes/music"
    let mockUser = "storage"
    var table = NAS.Mounts()
    precondition(table.state(path) == .absent)
    for source in ["//other/music", "//storage/home/music", "//storage.other/music", "//storage/music/extra",
                   "//storage.example/home", "//\(mockUser)@other.local/music", "//storage.example@/music"] {
        table.record(path, type: "smbfs", source: source, owned: true)
    }
    table.record(path, type: "smbfs", source: "//storage/music", owned: false)
    table.record(path, type: "apfs", source: "//storage/music", owned: true)
    precondition(table.primary == nil && table.state(path) == .conflict)
    table.record(path + "-1", type: "smbfs", source: "//user@storage._smb._tcp.local./music", owned: true)
    precondition(table.primary == path + "-1" && table.state(path) == .conflict)
    table.record(path, type: "smbfs", source: "//storage.example/Music", owned: true)
    precondition(table.primary == path && table.state(path) == .online)
    var options = NASOptions()
    options.reconcile([path], NAS.Mounts(), migration: true)
    precondition(options.bound.isEmpty && options.pending == [path] && options.minutes == 0 && !options.reconnect)
    options.reconcile([path], table)
    precondition(options.bound == [path] && options.pending.isEmpty)
    options.reconnect = true
    options.reconcile([], table)
    precondition(options.bound.isEmpty && !options.reconnect)
    options.reconcile([path], table)
    precondition(options.bound.isEmpty) // A path alone cannot grant reconnect permission.
    options.reconcile([path], table, selection: [path])
    precondition(options.bound == [path])
    options.reconcile([path + "/A/CD1"], table)
    precondition(options.bound == [path])
    var legacy = NASOptions()
    legacy.reconcile([path + "/B/track.wav"], NAS.Mounts(), migration: true)
    precondition(legacy.pending == [path])
    legacy.reconcile([path + "/B/track.wav"], table)
    precondition(legacy.bound == [path] && legacy.pending.isEmpty)
}

private func schedulerChecks() {
    var plan = NASMaintenance()
    let root = "/Volumes/music"
    var options = NASOptions()
    let now = Date(timeIntervalSince1970: 1_000)
    func action(_ seconds: Double, _ mounts: NAS.Mounts = NAS.Mounts(), _ busy: Bool = false) -> NASMaintenance.Action {
        plan.action(now: now.addingTimeInterval(seconds), options: options, mounts: mounts, busy: busy)
    }
    options.bound = [root]
    precondition(action(0) == .none)
    options.reconnect = true
    precondition(action(0) == .connect)
    precondition(action(0, NAS.Mounts(), true) == .none)
    precondition(action(0, NAS.Mounts(readable: false)) == .none)
    precondition(action(0, NAS.Mounts(occupied: [root])) == .none)
    precondition(action(0, NAS.Mounts(verified: [root + "-1"])) == .none)
    plan.attempted(now: now)
    precondition(action(59) == .none && action(60) == .connect)
    plan.attempted(now: now.addingTimeInterval(60))
    precondition(action(179) == .none && action(180) == .connect)
    plan.disconnected(now: now)
    precondition(action(599) == .none && action(600) == .connect)
    options.reconnect = false
    options.minutes = 15
    plan.schedule(15, now: now)
    precondition(action(899) == .none && action(900) == .refresh)
    precondition(action(900, NAS.Mounts(), true) == .none)
    plan.connected()
    precondition(action(3) == .refresh)
}

private extension Library {
    func exerciseNetwork(_ volume: URL) throws {
        let path = volume.path
        let online = NAS.Mounts(verified: [path], occupied: [path])
        let song = volume.appendingPathComponent("one.wav")
        func pump(_ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(condition())
        }
        NAS.mock = online
        add([volume])
        pump { !scanning }
        precondition(tracks.count == 1 && !network.reconnect && network.bound == [path])
        precondition(maintenanceTimer == nil && canAccess(song.path))
        setAutoReconnect(true)
        setScanMinutes(15)
        precondition(maintenanceTimer != nil)
        NAS.mock = NAS.Mounts(occupied: [path])
        volumeChanged(path, mounted: false)
        // Simulate a conflicting empty disk with the same label.
        try FileManager.default.removeItem(at: song)
        refresh()
        pump { !scanning }
        precondition(offline == [path] && !canAccess(song.path) && tracks.count == 1)
        retryNAS()
        precondition(NAS.attempts == 0)
        NAS.mock = NAS.Mounts()
        checkMaintenance()
        precondition(NAS.attempts == 0)
        maintenance.dueConnect = .distantPast
        playing = true
        checkMaintenance()
        precondition(NAS.attempts == 0)
        playing = false
        checkMaintenance()
        precondition(NAS.attempts == 1 && reconnecting)
        pump { !reconnecting }
        checkMaintenance()
        precondition(NAS.attempts == 1 && tracks.count == 1)
        // A different mountpoint must not be appended to selected roots.
        retryNAS()
        NAS.mock = NAS.Mounts(verified: [path + "-1"])
        pump { !reconnecting }
        precondition(roots == [path] && !canAccess(song.path) && tracks.count == 1)
        try fixture().write(to: song)
        NAS.mock = online
        playing = true
        volumeChanged(path, mounted: true)
        precondition(!scanning && maintenance.waitingForIdle)
        playing = false
        checkMaintenance()
        precondition(scanning && automaticScan)
        playing = true
        pump { !scanning }
        precondition(maintenance.waitingForIdle && tracks.count == 1)
        playing = false
        checkMaintenance()
        pump { !scanning }
        precondition(offline.isEmpty && tracks.count == 1 && canAccess(song.path))
        maintenance.dueRefresh = .distantPast
        checkMaintenance()
        precondition(scanning && automaticScan)
        cancel()
        pump { !scanning }
        precondition(!maintenance.waitingForIdle && tracks.count == 1)
        remove(path)
        pump { !scanning }
        precondition(!network.reconnect && network.bound.isEmpty && maintenanceTimer == nil)
    }
}
private func fixture() -> Data {
    // One short stereo PCM header and a few zero samples for metadata parsing.
    var file = Data("RIFF".utf8) + Data([100,0,0,0]) + Data("WAVEfmt ".utf8)
    file += Data([16,0,0,0,1,0,2,0,68,172,0,0,16,177,2,0,4,0,16,0])
    file += Data("data".utf8) + Data([64,0,0,0]) + Data(repeating: 0, count: 64)
    return file
}
identityChecks()
schedulerChecks()
let test = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
precondition(test.lastPathComponent.hasPrefix("tingyu-network."))
let volume = test.appendingPathComponent("music", isDirectory: true)
try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: false)
try fixture().write(to: volume.appendingPathComponent("one.wav"))
let library = Library(directory: test.appendingPathComponent("state"))
try library.exerciseNetwork(volume)
print("NAS tests passed: identity, provisional migration, path conflicts, backoff, idle refresh, interrupt, offline cache, opt-in and removal. No real mounts.")
#endif
