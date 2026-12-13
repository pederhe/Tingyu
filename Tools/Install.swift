import AppKit

// build.sh supplies a verified, signed universal bundle. Use an adjacent
// staging directory so an interrupted update cannot leave a half-copied app.
let files = FileManager.default

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func version(_ url: URL) throws -> (release: String, build: Int) {
    let info = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
    guard let data = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          data["CFBundleIdentifier"] as? String == "app.tingyu.privateplayer",
          data["CFBundleExecutable"] as? String == "Tingyu",
          let release = data["CFBundleShortVersionString"] as? String, !release.isEmpty,
          let n = data["CFBundleVersion"] as? String, let build = Int(n),
          files.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/Tingyu").path)
    else { stop("无法确认听屿正式版身份，已停止安装。") }
    return (release, build)
}

func install(_ source: URL, in directory: URL) throws {
    let destination = directory.appendingPathComponent("听屿.app", isDirectory: true)
    let new = try version(source)
    let exists = files.fileExists(atPath: destination.path)
    if exists {
        guard try destination.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            stop("目标是符号链接，已保留原文件。")
        }
        let old = try version(destination)
        guard new.build >= old.build, new.release.compare(old.release, options: .numeric) != .orderedAscending else {
            stop("已安装的听屿版本更高，已保留 \(old.release)（\(old.build)）。")
        }
        if files.contentsEqual(atPath: source.path + "/Contents", andPath: destination.path + "/Contents") {
            print("听屿 \(new.release)（\(new.build)）已是当前构建。")
            return
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "app.tingyu.privateplayer")
            .contains(where: { $0.bundleURL?.standardizedFileURL.path == destination.standardizedFileURL.path }) else {
            stop("听屿正在运行，请退出后再更新。")
        }
    }
    let staged = directory.appendingPathComponent(".Tingyu-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: staged, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staged) }
    try files.copyItem(at: source.appendingPathComponent("Contents"), to: staged.appendingPathComponent("Contents"))
    guard files.contentsEqual(atPath: staged.path, andPath: source.path) else {
        throw CocoaError(.fileWriteUnknown)
    }
    if exists {
        _ = try files.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
    } else {
        try files.moveItem(at: staged, to: destination)
    }
    print("已安装听屿 \(new.release)（\(new.build)）到 \(destination.path)")
}

guard CommandLine.arguments.count == 3 else { stop("请运行 ./build.sh install") }
do {
    try install(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true),
                in: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
} catch {
    stop("无法安装听屿。\(error.localizedDescription)")
}
