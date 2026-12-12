import AppKit
import Darwin
import NetFS

enum NAS {
    private static let share = "music"
    private static let music = URL(string: "smb://storage.example/\(share)")!
    private static var requests = [(String?) -> Void]()

    private static func text<T>(_ field: inout T) -> String {
        withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Consult the kernel's cached mount table. No stat(), disk or network
    /// request is needed, even when Wi-Fi is down and SMB is still reconnecting.
    static var mounted: String? {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
        guard count > 0, let entries = buffer else { return nil }
        defer { free(entries) }
        var alternate: String?
        for i in 0..<Int(count) {
            var entry = entries[i]
            guard text(&entry.f_fstypename) == "smbfs", entry.f_owner == getuid() else { continue }
            let source = text(&entry.f_mntfromname)
            guard source.hasPrefix("//") else { continue }
            // Discard the account before comparison. Accept Bonjour aliases but
            // never infer the server or share from the local volume name.
            let parts = source.dropFirst(2).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, let server = parts[0].split(separator: "@").last else { continue }
            let host = server.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let folder = parts[1].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard ["storage.example", "storage._smb._tcp.local", "storage"].contains(host), folder == share
            else { continue }
            let path = text(&entry.f_mntonname)
            guard path.hasPrefix("/Volumes/") else { continue }
            if path == "/Volumes/\(share)" { return path }
            alternate = path
        }
        return alternate
    }

    /// Called only by an explicit user action. NetAuth handles credentials.
    /// Leave any interactive authentication to Finder if a silent mount fails.
    static func connect(_ done: @escaping (String?) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { connect(done) }
            return
        }
        if let path = mounted {
            DispatchQueue.main.async { done(path) }
            return
        }
        requests.append(done)
        guard requests.count == 1 else { return }
        let options = NSMutableDictionary(dictionary: [kNAUIOptionKey: kNAUIOptionNoUI, kNetFSUseGuestKey: false])
        let mount = NSMutableDictionary()
        var request: AsyncRequestID?
        let complete: (Int32) -> Void = { status in
            guard !requests.isEmpty else { return }
            let callbacks = requests
            requests.removeAll()
            let path = mounted
            if path == nil && status != 0 { NSWorkspace.shared.open(music) }
            callbacks.forEach { $0(path) }
        }
        let result = NetFSMountURLAsync(
            music as CFURL, nil, nil, nil, options, mount, &request,
            DispatchQueue.main
        ) { status, _, _ in complete(status) }
        if result != 0 { DispatchQueue.main.async { complete(result) } }
    }
}
