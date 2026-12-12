import AppKit
import Darwin
import NetFS

enum NAS {
    private static let share = "music"
    private static let music = URL(string: "smb://storage.example/\(share)")!
    private static var requests = [(finder: Bool, done: (String?) -> Void)]()

    private static func text<T>(_ field: inout T) -> String {
        withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    enum State { case online, absent, conflict, unknown }

    // No credentials are retained. "music" on an unrelated server, a local disk
    // with the same label, and storage/home/music must all fail the identity check.
    struct Mounts {
        var readable = true
        var verified = Set<String>()
        var occupied = Set<String>()
        var primary: String? {
            if verified.contains("/Volumes/music") { return "/Volumes/music" }
            return verified.min()
        }
        func state(_ root: String) -> State {
            guard readable else { return .unknown }
            if verified.contains(root) { return .online }
            if !verified.isEmpty || occupied.contains(where: { $0.caseInsensitiveCompare(root) == .orderedSame }) {
                return .conflict
            }
            return .absent
        }
        mutating func record(_ path: String, type: String, source: String, owned: Bool) {
            guard path.hasPrefix("/Volumes/"), path.split(separator: "/").count == 2 else { return }
            occupied.insert(path)
            guard owned, type == "smbfs", source.hasPrefix("//") else { return }
            let parts = source.dropFirst(2).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let server = parts[0].split(separator: "@", omittingEmptySubsequences: false).last else {
                return
            }
            let host = server.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let folder = parts[1].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard ["storage.example", "storage._smb._tcp.local", "storage"].contains(host), folder == share else { return }
            verified.insert(path)
        }
    }
    #if NAS_OFFLINE_TEST
        static var mock = Mounts()
        static var attempts = 0
    #endif
    /// Read the kernel's cached mount table only, never stat a network directory.
    static var mounts: Mounts {
        #if NAS_OFFLINE_TEST
            return mock
        #else
            var buffer: UnsafeMutablePointer<statfs>?
            let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
            guard count > 0, let entries = buffer else { return Mounts(readable: false) }
            defer { free(entries) }
            var table = Mounts()
            for i in 0..<Int(count) {
                var entry = entries[i]
                let path = text(&entry.f_mntonname)
                guard path.hasPrefix("/Volumes/") else { continue }
                table.record(path, type: text(&entry.f_fstypename), source: text(&entry.f_mntfromname),
                             owned: entry.f_owner == getuid())
            }
            return table
        #endif
    }
    static var mounted: String? { mounts.primary }

    /// Only an explicit Add NAS action can fall back to Finder. Background
    /// retries use NetFS NoUI, guest disabled, and the same fixed SMB URL.
    static func connect(allowFinder: Bool = true, _ done: @escaping (String?) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { connect(allowFinder: allowFinder, done) }
            return
        }
        let table = mounts
        guard table.readable else { done(nil); return }
        if let path = table.primary {
            DispatchQueue.main.async { done(path) }
            return
        }
        #if NAS_OFFLINE_TEST
            precondition(!allowFinder)
            attempts += 1
            DispatchQueue.main.async { done(mock.primary) }
        #else
            requests.append((allowFinder, done))
            guard requests.count == 1 else { return }
            let options = NSMutableDictionary(dictionary: [kNAUIOptionKey: kNAUIOptionNoUI, kNetFSUseGuestKey: false])
            let mount = NSMutableDictionary()
            var request: AsyncRequestID?
            let complete: (Int32) -> Void = { status in
                guard !requests.isEmpty else { return }
                let callbacks = requests
                requests.removeAll()
                let path = mounted
                if path == nil && status != 0 && callbacks.contains(where: { $0.finder }) { NSWorkspace.shared.open(music) }
                callbacks.forEach { $0.done(path) }
            }
            let result = NetFSMountURLAsync(
                music as CFURL, nil, nil, nil, options, mount, &request,
                DispatchQueue.main
            ) { status, _, _ in complete(status) }
            if result != 0 { DispatchQueue.main.async { complete(result) } }
        #endif
    }
}

// Stored locally alongside the chosen roots. A path alone never authorizes
// mounting: a pre-1.5 music path is provisional until verified on this Mac.
struct NASOptions: Codable, Equatable {
    static let intervals = [0, 15, 60, 240]
    var bound = Set<String>()
    var pending = Set<String>()
    var reconnect = false
    var minutes = 0
    var protected: Set<String> { bound.union(pending) }
    var active: Bool { (reconnect && !bound.isEmpty) || minutes != 0 }
    mutating func reconcile(_ roots: [String], _ table: NAS.Mounts, migration: Bool = false,
                            selection: Set<String> = []) {
        func volume(_ path: String) -> String {
            if path.hasPrefix("/Volumes/"), let name = path.split(separator: "/").dropFirst().first {
                return "/Volumes/" + name
            }
            return path
        }
        let selected = Set(roots.map(volume))
        bound.formIntersection(selected)
        pending.formIntersection(selected)
        if migration {
            for path in selected where path.range(of: #"^/Volumes/music(?:-[0-9]+)?$"#, options: .regularExpression) != nil {
                pending.insert(path)
            }
        }
        if table.readable {
            let eligible = migration ? selected : pending.union(selection.map(volume)).intersection(selected)
            bound.formUnion(table.verified.intersection(eligible))
            pending.subtract(bound)
        }
        if bound.isEmpty { reconnect = false }
        if !Self.intervals.contains(minutes) || roots.isEmpty { minutes = 0 }
    }
}

// An intentionally small scheduler: at most one background action at a time,
// back off after failures, let a user-initiated eject stand for ten minutes.
struct NASMaintenance {
    enum Action: Equatable { case none, refresh, connect }
    var dueRefresh = Date.distantFuture
    var dueConnect = Date.distantPast
    var delay = 60.0
    var waitingForIdle = false
    mutating func schedule(_ minutes: Int, now: Date = Date()) {
        dueRefresh = minutes > 0 ? now.addingTimeInterval(Double(minutes * 60)) : .distantFuture
    }
    mutating func disconnected(now: Date = Date()) {
        dueConnect = now.addingTimeInterval(600)
        delay = 60
    }
    mutating func attempted(now: Date = Date()) {
        dueConnect = now.addingTimeInterval(delay)
        delay = min(delay * 2, 900)
    }
    mutating func connected() {
        delay = 60
        waitingForIdle = true
    }
    func action(now: Date = Date(), options: NASOptions, mounts: NAS.Mounts, busy: Bool) -> Action {
        guard !busy else { return .none }
        if waitingForIdle { return .refresh }
        if options.reconnect, now >= dueConnect, mounts.verified.isEmpty,
            !options.bound.isEmpty, options.bound.allSatisfy({ mounts.state($0) == .absent }) { return .connect }
        if options.minutes > 0 && now >= dueRefresh { return .refresh }
        return .none
    }
}
