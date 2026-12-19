import Foundation
import Darwin

enum MusicProvider: String, CaseIterable, Codable {
    case codex, agy, claude
    var title: String {
        switch self {
        case .codex: return "Codex"
        case .agy: return "Antigravity (agy)"
        case .claude: return "Claude Code"
        }
    }

    // Resolve only known installation directories, never the current directory,
    // a path in a library backup or a shell command from preferences.
    func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"] {
            let path = dir + "/" + rawValue
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    var arguments: [String] {
        switch self {
        case .codex:
            return ["exec", "--skip-git-repo-check", "--sandbox", "read-only", "--ephemeral",
                    "--ignore-user-config", "--disable", "shell_tool", "--disable", "unified_exec",
                    "--disable", "hooks", "--disable", "plugins", "--disable", "apps", "-c", "web_search=\"disabled\"", "-"]
        case .agy:
            let restrictions = #"{"permissions":{"deny":["command(*)","read_file(*)","write_file(*)","mcp(*)","read_url(*)","search_web(*)"]}}"#
            return ["--input-format", "stream-json", "--output-format", "stream-json", "--no-server",
                    "--sandbox", "--disable-slash-commands", "--settings", restrictions]
        case .claude:
            return ["-p", "--safe-mode", "--no-session-persistence", "--strict-mcp-config",
                    "--permission-mode", "dontAsk", "--tools", "", "--output-format", "text"]
        }
    }

    func input(_ prompt: String) throws -> Data {
        if self != .agy { return Data(prompt.utf8) }
        var json = try JSONSerialization.data(withJSONObject: ["event": "user", "message": ["content": prompt]])
        json.append(10)
        return json
    }

    func response(_ output: Data) throws -> Data {
        if self != .agy { return output }
        for line in output.split(separator: 10).reversed() {
            if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
               object["event"] as? String == "result",
               let result = object["result"] as? [String: Any],
               result["status"] as? String == "SUCCESS",
               let response = result["response"] as? String {
                return Data(response.utf8)
            }
        }
        throw MusicCLI.Failure.invalid
    }
}

// No shell, login tokens, inherited API keys, or music data on the command
// line. poll is only active during a user-authorized job on the worker queue.
final class MusicCLI {
    enum Failure: Error { case missing, timeout, cancelled, invalid, failed }
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func invoke(_ provider: MusicProvider, prompt: String) throws -> Data {
        guard let url = provider.locate() else { throw Failure.missing }
        let input = try provider.input(prompt)
        let bytes = try run(url, arguments: provider.arguments, input: input, timeout: 90)
        return try provider.response(bytes)
    }

    func run(_ executable: URL, arguments: [String], input: Data, timeout: Double) throws -> Data {
        guard input.count <= 65_536 else { throw Failure.invalid }
        if isCancelled { throw Failure.cancelled }
        let fm = FileManager.default
        let cwd = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: cwd, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: cwd) }
        let task = Process(), stdin = Pipe(), stdout = Pipe()
        task.executableURL = executable
        task.arguments = arguments
        task.currentDirectoryURL = cwd
        task.qualityOfService = .utility
        let path = executable.deletingLastPathComponent().path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        task.environment = ["HOME": fm.homeDirectoryForCurrentUser.path, "PATH": path, "LANG": "en_US.UTF-8",
                            "USER": NSUserName(), "TMPDIR": cwd.path]
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice
        try task.run()
        let reader = stdout.fileHandleForReading, writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global(qos: .utility).async {
            try? writer.write(contentsOf: input)
            try? writer.close()
        }
        defer {
            if task.isRunning {
                task.terminate()
                for _ in 0..<10 where task.isRunning { usleep(20_000) }
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            }
            try? reader.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var pollFD = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var ended = false
        while true {
            if isCancelled { throw Failure.cancelled }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw Failure.timeout }
            if ended {
                if !task.isRunning { break }
                usleep(25_000)
                continue
            }
            let ready = poll(&pollFD, 1, 150)
            if ready < 0 && errno != EINTR { throw Failure.failed }
            if ready <= 0 { continue }
            let count = read(reader.fileDescriptor, &buffer, 8192)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw Failure.failed }
            if count == 0 { ended = true; continue }
            guard output.count + count <= 256 * 1024 else { throw Failure.invalid }
            output.append(contentsOf: buffer.prefix(count))
        }
        guard task.terminationStatus == 0 else { throw Failure.failed }
        return output
    }
}
