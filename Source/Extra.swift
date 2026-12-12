import Darwin
import Foundation

/// A single background reader owns the pipe. The audio control queue can
/// interrupt it even while the child is waiting for data on a mounted volume.
final class ExtraDecoder {
    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var stopped = false
    private var finished = false

    static func accepts(_ path: String) -> Bool {
        ["ape", "dsf", "dff"].contains((path as NSString).pathExtension.lowercased())
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Tingyu.ExtraDecoder", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    init(path: String, offset: Double, duration: Double, rate: Double) throws {
        guard Self.accepts(path), path.hasPrefix("/"), offset.isFinite, offset >= 0,
            duration.isFinite, duration >= 0, rate.isFinite, rate >= 1, rate <= 1_536_000
        else {
            throw Self.failure("无法读取歌曲的时间或采样率。")
        }
        let url =
            Bundle.main.url(forAuxiliaryExecutable: "ffmpeg")
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw Self.failure("缺少 APE 和 DSD 解码组件，请重新安装完整的应用。")
        }

        // Used only in PCM mode. Direct DSD goes through DoPReader instead.
        var args = [
            "-nostdin", "-v", "error", "-xerror", "-threads", "1", "-filter_threads", "1",
            "-protocol_whitelist", "file",
        ]
        if offset > 0 { args += ["-ss", Self.seconds(offset)] }
        args += ["-i", path, "-map", "0:a:0"]
        if duration > 0 { args += ["-t", Self.seconds(duration)] }
        args += ["-ac", "2", "-ar", String(Int(rate.rounded())), "-c:a", "pcm_f32le", "-f", "f32le", "pipe:1"]
        process.executableURL = url
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        do { try process.run() } catch { throw Self.failure("无法启动 APE 和 DSD 解码组件，请检查应用是否完整。") }
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.9f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    /// Samples are interleaved stereo floats. Returns whole frames, zero at EOF.
    func read(_ samples: UnsafeMutablePointer<Float>, frames: Int) throws -> Int {
        guard !finished, frames > 0 else { return 0 }
        let stride = MemoryLayout<Float>.stride * 2
        let bytes = frames * stride
        let out = UnsafeMutableRawPointer(samples)
        var fd = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var filled = 0
        while filled < bytes {
            if cancelled { return 0 }
            let ready = Darwin.poll(&fd, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw Self.failure("无法读取解码器输出。") }
            let count = Darwin.read(fd.fd, out.advanced(by: filled), bytes - filled)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count >= 0 else { throw Self.failure("音频解码中断，请检查文件或网络连接。") }
            if count == 0 {
                finished = true
                if cancelled { return 0 }
                process.waitUntilExit()
                if cancelled { return 0 }
                guard process.terminationStatus == 0, filled % stride == 0 else {
                    throw Self.failure("歌曲解码失败，请检查文件格式和 NAS 连接。")
                }
                break
            }
            filled += count
        }
        return filled / stride
    }

    func close() {
        lock.lock()
        let shouldStop = !stopped
        stopped = true
        lock.unlock()
        // Never close the descriptor underneath poll/read: the kernel may reuse
        // it for the next song. Let Pipe dispose of it when this reader returns.
        if shouldStop && process.isRunning {
            process.terminate()
        }
    }

    deinit { close() }
}
