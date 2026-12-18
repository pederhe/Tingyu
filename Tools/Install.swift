import AppKit

// build.sh supplies a verified, signed universal bundle. Use an adjacent
// staging directory so an interrupted update cannot leave a half-copied app.
let files = FileManager.default
let bundleID = "app.tingyu.privateplayer"

// This command line tool runs without the app's bundle or its preferences.
private let preferred = Locale.Language(identifier: Locale.preferredLanguages.first ?? "en")
private func message(_ english: String, _ chinese: String) -> String {
    preferred.languageCode?.identifier == "zh" && preferred.script?.identifier == "Hans" ? chinese : english
}

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func version(_ url: URL) throws -> (release: String, build: Int) {
    let info = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
    guard let data = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          data["CFBundleIdentifier"] as? String == bundleID,
          data["CFBundleExecutable"] as? String == "Tingyu",
          let release = data["CFBundleShortVersionString"] as? String, !release.isEmpty,
          let n = data["CFBundleVersion"] as? String, let build = Int(n),
          files.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/Tingyu").path)
    else { stop(message("Couldn’t verify the Tingyu release. Installation stopped.", "无法确认听屿正式版身份，已停止安装。")) }
    return (release, build)
}

// fileExists follows symlinks and misses dangling links. Neither name is safe
// to install over unless it is absent or a real application directory.
func hasBundle(_ url: URL) throws -> Bool {
    do {
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            stop(message("Expected an app directory at \(url.path). No files were changed.",
                         "\(url.path) 不是应用目录或是符号链接，已保留原文件。"))
        }
        return true
    } catch CocoaError.fileReadNoSuchFile {
        return false
    }
}

func install(_ source: URL, in directory: URL) throws {
    let destination = directory.appendingPathComponent("Tingyu.app", isDirectory: true)
    let legacy = directory.appendingPathComponent("听屿.app", isDirectory: true)
    let new = try version(source)
    let existing = try [destination, legacy].filter(hasBundle)
    guard existing.count < 2 else {
        stop(message("Found both Tingyu.app and 听屿.app. Check their versions and move one aside before installing.",
                     "同时存在 Tingyu.app 和 听屿.app。请核对版本，将其中一份移出安装目录后再安装。"))
    }
    if let current = existing.first {
        let old = try version(current)
        guard new.build >= old.build, new.release.compare(old.release, options: .numeric) != .orderedAscending else {
            stop(message("Kept the newer installed version of Tingyu \(old.release) (\(old.build)).",
                         "已安装的听屿版本更高，已保留 \(old.release)（\(old.build)）。"))
        }
        if current == destination && files.contentsEqual(atPath: source.path + "/Contents", andPath: current.path + "/Contents") {
            print(message("Tingyu \(new.release) (\(new.build)) is already installed.",
                          "听屿 \(new.release)（\(new.build)）已是当前构建。"))
            return
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.bundleURL?.resolvingSymlinksInPath().path == current.resolvingSymlinksInPath().path }) else {
            stop(message("Quit Tingyu before updating.", "听屿正在运行，请退出后再更新。"))
        }
    }
    let staged = directory.appendingPathComponent(".Tingyu-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: staged, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staged) }
    try files.copyItem(at: source.appendingPathComponent("Contents"), to: staged.appendingPathComponent("Contents"))
    guard files.contentsEqual(atPath: staged.path, andPath: source.path) else {
        throw CocoaError(.fileWriteUnknown)
    }
    if let current = existing.first {
        // Rename only after the replacement is ready. Both steps stay on the
        // same volume, so even an interruption leaves a complete app.
        if current == legacy { try files.moveItem(at: legacy, to: destination) }
        do {
            _ = try files.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
        } catch {
            if current == legacy { try files.moveItem(at: destination, to: legacy) }
            throw error
        }
    } else {
        try files.moveItem(at: staged, to: destination)
    }
    print(message("Installed Tingyu \(new.release) (\(new.build)) in \(destination.path)",
                  "已安装听屿 \(new.release)（\(new.build)）到 \(destination.path)"))
}

guard CommandLine.arguments.count == 3 else { stop(message("Run ./build.sh install", "请运行 ./build.sh install")) }
do {
    try install(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true),
                in: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
} catch {
    stop(message("Couldn’t install Tingyu. ", "无法安装听屿。") + error.localizedDescription)
}
