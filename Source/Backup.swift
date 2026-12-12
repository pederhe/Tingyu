import Cocoa
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// The manifest carries track IDs and local paths, never device IDs, gain,
// output preferences or playback state. Source paths are informational only.
private struct LibrarySnapshot: Codable {
    let created: Date
    let roots: [String]
    let hidden: Set<String>
    let liked: Set<String>
    let lists: [ListInfo]
    let history: [String]
    var organization: AlbumRules

    init(_ prefs: Settings, roots: [String], hidden: Set<String>) {
        created = Date()
        self.roots = roots
        self.hidden = hidden
        liked = prefs.liked
        lists = prefs.lists
        history = prefs.history
        organization = prefs.organization ?? AlbumRules()
    }

    func validate() throws {
        func safe(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 16384 && !text.utf8.contains(0)
        }
        guard (Date.distantPast...Date.distantFuture).contains(created), lists.count <= 10000, history.count <= 10000,
              roots.count <= 4096, roots.allSatisfy({ safe($0) && $0.hasPrefix("/") }),
              lists.allSatisfy({ safe($0.name) && $0.ids.allSatisfy(safe) && ($0.rule == nil || ($0.rule?.valid == true && $0.ids.isEmpty)) }),
              hidden.allSatisfy(safe), liked.allSatisfy(safe), history.allSatisfy(safe),
              organization.split.allSatisfy(safe),
              [organization.covers, organization.labels, organization.preferred, organization.families]
                .allSatisfy({ $0.allSatisfy { safe($0.key) && safe($0.value) } }),
              organization.covers.values.allSatisfy({ UUID(uuidString: $0) != nil })
        else { throw BackupError.invalid }
        // Duplicated or overlapping joins can duplicate an album repeatedly.
        var members = Set<String>()
        for (head, ids) in organization.joined {
            guard ids.first == head, ids.allSatisfy({ safe($0) && members.insert($0).inserted })
            else { throw BackupError.invalid }
        }
    }

    func missingCount(in tracks: [Track]) -> Int {
        var refs = liked.union(hidden).union(history)
        for list in lists { refs.formUnion(list.ids) }
        for t in tracks where !refs.isEmpty { refs.remove(t.id) }
        return refs.count
    }

    func applying(to prefs: Settings) -> Settings {
        var result = prefs
        result.liked = liked
        result.history = history
        result.lists = lists
        result.organization = organization
        return result
    }
}

private enum BackupError: LocalizedError {
    case invalid, size, cover, busy, unavailable, rollback
    var errorDescription: String? {
        switch self {
        case .invalid: return "备份格式不兼容、内容损坏或校验失败。"
        case .size: return "备份超过上限。单份最多 128 MB，曲库资料最多 32 MB，单张封面最多 4 MB。"
        case .cover: return "本地自选封面缺失或图片无效，请检查封面后重试。"
        case .busy: return "请等曲库刷新完成，并在暂停播放后还原。"
        case .rollback: return "未能完整写回原设置。请检查磁盘空间或权限，再使用还原前的回滚副本。"
        case .unavailable: return "无法读取文件，请选择可用的本地备份文件。"
        }
    }
}

// v1: magic, length-prefixed JSON, then one length-prefixed JPEG per sorted
// cover ID, followed by SHA-256 over all preceding bytes. No archive paths.
private struct LibraryBackup {
    static let suffix = "tingyubackup"
    static let type = UTType(filenameExtension: suffix, conformingTo: .data) ?? .data
    private static let magic = Data("TingyuLibrary/1\n".utf8)
    private static let limit = 128 << 20, textLimit = 32 << 20, imageLimit = 4 << 20
    let snapshot: LibrarySnapshot
    let images: [String: Data]

    private static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw BackupError.unavailable }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw BackupError.unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0
        else { throw BackupError.unavailable }
        guard info.st_size <= limit else { throw BackupError.size }
        guard let bytes = try file.read(upToCount: Int(info.st_size)), bytes.count == info.st_size
        else { throw BackupError.invalid }
        return bytes
    }

    private static func checkImage(_ data: Data) throws {
        try autoreleasepool {
            guard data.starts(with: [0xff, 0xd8]), data.suffix(2) == Data([0xff, 0xd9]),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(src) as String? == "public.jpeg",
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, (1...1024).contains(w),
                  let h = props[kCGImagePropertyPixelHeight] as? Int, (1...1024).contains(h),
                  CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete
            else { throw BackupError.cover }
        }
    }

    // A missing local override must not prevent recovery from a good copy.
    // Only the pre-restore snapshot may omit these, after an explicit warning.
    static func unavailableArtwork(_ keys: Set<String>) -> Set<String> {
        Set(keys.filter { key in
            guard let url = LocalCover.file(key), let data = try? read(url, limit: imageLimit) else { return true }
            do { try checkImage(data); return false } catch { return true }
        })
    }

    static func write(_ state: LibrarySnapshot, to url: URL) throws {
        try state.validate()
        guard url.isFileURL, url.pathExtension.lowercased() == suffix else { throw BackupError.invalid }
        var bytes = magic
        func append(_ data: Data) throws {
            guard bytes.count + 4 + data.count + 32 <= limit else { throw BackupError.size }
            var n = UInt32(data.count).bigEndian
            withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
            bytes.append(data)
        }
        let metadata = try JSONEncoder().encode(state)
        guard metadata.count <= textLimit else { throw BackupError.size }
        try append(metadata)
        for key in Set(state.organization.covers.values).sorted() {
            guard let local = LocalCover.file(key),
                  let data = try? read(local, limit: imageLimit) else { throw BackupError.cover }
            try checkImage(data)
            try append(data)
        }
        let hash = SHA256.hash(data: bytes)
        bytes.append(contentsOf: hash)
        try bytes.write(to: url, options: .atomic)
    }

    init(_ url: URL) throws {
        let bytes = try Self.read(url, limit: Self.limit)
        let end = bytes.count - 32
        guard bytes.starts(with: Self.magic), end > Self.magic.count,
              SHA256.hash(data: bytes.prefix(end)).elementsEqual(bytes.suffix(32)) else { throw BackupError.invalid }
        var pos = Self.magic.count
        func next(limit: Int) throws -> Data {
            guard pos + 4 <= end else { throw BackupError.invalid }
            let length = Int(bytes[pos..<(pos + 4)].reduce(0 as UInt32) { ($0 << 8) | UInt32($1) })
            pos += 4
            guard length > 0, length <= limit, length <= end - pos else { throw BackupError.invalid }
            defer { pos += length }
            return bytes.subdata(in: pos..<(pos + length))
        }
        guard let state = try? JSONDecoder().decode(LibrarySnapshot.self, from: next(limit: Self.textLimit))
        else { throw BackupError.invalid }
        try state.validate()
        var pictures = [String: Data]()
        for key in Set(state.organization.covers.values).sorted() {
            let data = try next(limit: Self.imageLimit)
            try Self.checkImage(data)
            pictures[key] = data
        }
        guard pos == end else { throw BackupError.invalid }
        snapshot = state
        images = pictures
    }

    // Only the fresh, locally generated keys become file names. A restore
    // never overwrites current art, even if an incoming UUID matches.
    func stage() throws -> (LibrarySnapshot, [URL]) {
        if images.isEmpty { return (snapshot, []) }
        try FileManager.default.createDirectory(at: LocalCover.directory, withIntermediateDirectories: true)
        var result = snapshot
        var remap = [String: String](), staged = [URL]()
        do {
            for (key, data) in images {
                let fresh = UUID().uuidString
                guard let file = LocalCover.file(fresh) else { throw BackupError.cover }
                try data.write(to: file, options: .withoutOverwriting)
                staged.append(file)
                remap[key] = fresh
            }
            result.organization.covers = try result.organization.covers.mapValues {
                guard let key = remap[$0] else { throw BackupError.invalid }
                return key
            }
            return (result, staged)
        } catch {
            for file in staged { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}

extension Player {
    private var backupSnapshot: LibrarySnapshot {
        LibrarySnapshot(prefs, roots: library.roots, hidden: library.hiddenIDs)
    }

    private func backupFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "曲库操作未完成"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    // Keep serialization, checksum verification and image I/O off the UI
    // thread. A sheet prevents concurrent library edits while staging.
    private func backupTask<T>(_ title: String, run: @escaping () throws -> T, done: @escaping (T) -> Void) {
        let sheet = NSPanel(contentRect: R(x: 0, y: 0, width: 300, height: 72), styleMask: [.titled],
                            backing: .buffered, defer: false)
        let spinner = NSProgressIndicator(frame: R(x: 22, y: 25, width: 22, height: 22))
        spinner.style = .spinning
        let text = NSTextField(labelWithString: title)
        text.frame = R(x: 58, y: 25, width: 218, height: 21)
        sheet.contentView?.addSubview(text)
        sheet.contentView?.addSubview(spinner)
        spinner.startAnimation(nil)
        window.beginSheet(sheet)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try run() }
            DispatchQueue.main.async {
                self.window.endSheet(sheet)
                do { done(try result.get()) } catch { self.backupFailure(error) }
            }
        }
    }

    func exportLibraryBackup() {
        guard window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [LibraryBackup.type]
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "听屿曲库-\(stamp.string(from: Date())).\(LibraryBackup.suffix)"
        panel.message = "保存歌单、收藏、历史、隐藏项、专辑整理和自选封面。备份包含歌曲与来源路径，请妥善保管。不含音乐、设备或音频设置。"
        panel.prompt = "备份"
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard let self, choice == .OK, let url = panel.url else { return }
            let snapshot = self.backupSnapshot
            self.backupTask("正在备份曲库…") {
                try LibraryBackup.write(snapshot, to: url)
            } done: {
                self.message("曲库备份已保存 · \(snapshot.lists.count) 个歌单 · \(snapshot.liked.count) 首喜欢")
            }
        }
    }

    func restoreLibraryBackup() {
        guard window.attachedSheet == nil else { return }
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [LibraryBackup.type]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "检查备份"
        panel.message = "选择听屿曲库备份。核对内容并确认后才会还原。"
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard let self, choice == .OK, let url = panel.url else { return }
            let tracks = self.library.indexedTracks
            let covers = Set(self.albumRules.covers.values)
            self.backupTask("正在校验备份与封面…") {
                let backup = try LibraryBackup(url)
                return (backup, backup.snapshot.missingCount(in: tracks), LibraryBackup.unavailableArtwork(covers))
            } done: { backup, unresolved, unavailable in
                self.confirmRestore(backup, unresolved, unavailable)
            }
        }
    }

    private func confirmRestore(_ backup: LibraryBackup, _ missingCount: Int, _ unavailable: Set<String>) {
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        let incoming = backup.snapshot
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "还原 \(incoming.created.formatted(date: .numeric, time: .shortened)) 的曲库？"
        alert.informativeText = """
            备份含 \(incoming.lists.count) 个歌单、\(incoming.liked.count) 首喜欢、\(incoming.hidden.count) 首隐藏曲目和 \(backup.images.count) 张自选封面。

            将先保留本机回滚副本，再替换歌单、喜欢、历史、隐藏项及专辑整理。保留本机音乐来源和输出设置，不会连接备份中的路径。

            \(missingCount > 0 ? "\(missingCount) 首曲目待匹配。保留关联，按 ⌘O 重新添加原路径即可。" : "歌曲引用均已匹配本机索引。")
            """
        if !unavailable.isEmpty {
            alert.informativeText += "\n\n当前有 \(unavailable.count) 张自选封面缺失或损坏。继续还原时，回滚副本将略过这些封面。"
        }
        if !incoming.roots.isEmpty {
            let scroll = NSScrollView(frame: R(x: 0, y: 0, width: 344, height: 82))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let paths = NSTextView(frame: R(x: 0, y: 0, width: 335, height: 78))
            paths.isEditable = false
            paths.isRichText = false
            paths.isVerticallyResizable = true
            paths.isAutomaticLinkDetectionEnabled = false
            paths.font = .systemFont(ofSize: 11.5)
            paths.string = "备份中的来源（仅供参考）\n" + incoming.roots.joined(separator: "\n")
            scroll.documentView = paths
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        alert.addButton(withTitle: "备份当前资料并还原").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        var previous = backupSnapshot
        previous.organization.covers = previous.organization.covers.filter { !unavailable.contains($0.value) }
        let folder = homeDir.appendingPathComponent("Backups", isDirectory: true)
        let rollback = folder.appendingPathComponent("还原前-\(UUID().uuidString).\(LibraryBackup.suffix)")
        backupTask("正在保存回滚副本和自选封面…") {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try LibraryBackup.write(previous, to: rollback)
            return try backup.stage()
        } done: { snapshot, staged in
            do {
                try self.commitBackup(snapshot)
            } catch {
                for url in staged { try? FileManager.default.removeItem(at: url) }
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = "还原未完成"
                failure.informativeText = error.localizedDescription + "\n\n原有曲库资料已备份到听屿的 Backups 文件夹。"
                failure.addButton(withTitle: "关闭")
                failure.addButton(withTitle: "在访达中显示副本")
                if failure.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([rollback])
                }
                return
            }
            let receipt = NSAlert()
            receipt.messageText = "已还原曲库"
            receipt.informativeText = (missingCount > 0 ? "\(missingCount) 首曲目暂未匹配。请按 ⌘O 添加原音乐目录。\n\n" : "")
                + "还原前的副本保存在本机听屿的 Backups 文件夹，可通过「还原曲库」重新载入。"
            receipt.addButton(withTitle: "完成")
            receipt.addButton(withTitle: "在访达中显示副本")
            if receipt.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([rollback])
            }
        }
    }

    // Persist both stores before publishing the restored settings. The local
    // preference snapshot and authorized roots survive a failure in either.
    private func commitBackup(_ snapshot: LibrarySnapshot) throws {
        guard !playing, !library.scanning else { throw BackupError.busy }
        let merged = snapshot.applying(to: prefs)
        saveJob?.cancel()
        let original = try JSONEncoder().encode(prefs)
        do {
            try writer.sync { try JSONEncoder().encode(merged).write(to: settingsURL, options: .atomic) }
        } catch {
            save()
            throw error
        }
        do {
            try library.replaceHiddenForRestore(snapshot.hidden)
        } catch {
            do { try writer.sync { try original.write(to: settingsURL, options: .atomic) } }
            catch { throw BackupError.rollback }
            throw error
        }
        prefs = merged
        customArt.removeAllObjects()
        gradientKey = ""
        missing.removeAll()
        if mini { toggleMini() }
        revision += 1
        navigate(1)
        previous = 1
    }
}

#if DEBUG
extension Player {
    // Only for the isolated TINGYU_HOME fixture. No output, transport, or NAS access.
    func checkBackup() {
        let env = ProcessInfo.processInfo.environment
        precondition(env["TINGYU_TEST"] != nil && env["TINGYU_HOME"] != nil && library.roots.isEmpty && !playing)
        precondition(LibraryBackup.type.preferredFilenameExtension == LibraryBackup.suffix)
        let original = prefs
        let root = "/unmounted-test/Album"
        let one = root + "/01.wav", two = root + "/02.dsf"
        let custom = UUID().uuidString
        precondition(LocalCover.store(Bundle.main.url(forResource: "Amber", withExtension: "jpg")!, custom) != nil)
        let missing = UUID().uuidString
        precondition(LibraryBackup.unavailableArtwork([custom, missing]) == [missing])
        var from = Settings()
        from.uid = "SECRET-UID"
        from.dop = true
        from.queue = ["SECRET-QUEUE"]
        from.gain = 0.99
        from.history = [two]
        from.liked = [one]
        let smart = SmartRule(quality: .dsd, text: "潮声", liked: true, days: 30)
        from.lists = [ListInfo(name: "常听", ids: [two, one]), ListInfo(name: "智能", rule: smart)]
        var org = AlbumRules()
        org.covers = ["album": custom]
        org.labels["album"] = "测试版"
        org.joined["a"] = ["a", "b"]
        from.organization = org
        let snapshot = LibrarySnapshot(from, roots: [root], hidden: [two])
        let url = homeDir.appendingPathComponent("test.\(LibraryBackup.suffix)")
        let rollback = homeDir.appendingPathComponent("before.\(LibraryBackup.suffix)")
        do {
            try LibraryBackup.write(backupSnapshot, to: rollback)
            try LibraryBackup.write(snapshot, to: url)
            let incoming = try LibraryBackup(url)
            precondition(incoming.snapshot.missingCount(in: []) == 2 && incoming.images.count == 1)
            let fixture = Track(path: one, title: "测试", artist: "听屿", album: "测试", format: "WAV",
                                rate: 44100, bits: 16, duration: 11)
            precondition(incoming.snapshot.missingCount(in: [fixture]) == 1)
            let (staged, urls) = try incoming.stage()
            precondition(urls.count == 1 && staged.organization.covers["album"] != custom)
            precondition(LocalCover.read(urls[0]) != nil)
            try commitBackup(staged)
            precondition(library.hiddenIDs == [two] && library.roots.isEmpty && !playing)
            precondition(prefs.gain == original.gain && prefs.uid == original.uid && prefs.dop == original.dop)
            precondition(prefs.lists.first?.ids == [two, one] && prefs.liked == [one] && prefs.history == [two])
            precondition(prefs.lists.last?.rule == smart)
            precondition(albumRules.labels == org.labels && albumRules.joined == org.joined)
            try commitBackup(LibraryBackup(rollback).snapshot)
            precondition(library.hiddenIDs.isEmpty && prefs.lists.isEmpty)
            var bytes = try Data(contentsOf: url)
            precondition(bytes.range(of: Data("SECRET".utf8)) == nil)
            bytes[27] ^= 1
            try bytes.write(to: url, options: .atomic)
            precondition((try? LibraryBackup(url)) == nil)
            try bytes.prefix(13).write(to: url)
            precondition((try? LibraryBackup(url)) == nil)
            let huge = try FileHandle(forWritingTo: url)
            try huge.truncate(atOffset: 129 << 20)
            try huge.close()
            precondition((try? LibraryBackup(url)) == nil)
            try FileManager.default.removeItem(at: url)
            var broken = snapshot
            broken.organization.covers["album"] = "../outside"
            precondition((try? broken.validate()) == nil)
            broken.organization.covers.removeAll()
            broken.organization.joined["b"] = ["b", "c"]
            precondition((try? broken.validate()) == nil)
            print("Backup tests passed: round trip, local artwork, rollback, missing IDs, privacy, corruption and limits")
        } catch { fatalError(error.localizedDescription) }
    }
}
#endif
