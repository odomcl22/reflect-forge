import Foundation
import Darwin

/// Owns one explicitly selected llama.cpp process. Only the chosen paths are
/// suitable for saving. The returned configuration lives for this launch only.
final class GGUF: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Server?

    var isRunning: Bool { lock.withLock { current?.process.isRunning == true } }
    deinit { stop() }

    func stop() {
        lock.withLock {
            current?.stop()
            current = nil
        }
    }

    func start(server: String, file: String) async throws -> [String: Any] {
        try Task.checkCancellation()
        let next = Server()
        lock.withLock {
            current?.stop()
            current = next
        }
        do {
            let binary = try checkedURL(server, executable: true)
            let model = try checkedURL(file, executable: false)
            let alias = model.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "[^A-Za-z0-9_.+-]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
            let name = alias.isEmpty ? "Local-GGUF" : String(alias.prefix(52))
            try lock.withLock {
                guard current === next, !Task.isCancelled else { throw CancellationError() }
                try next.launch(binary: binary, model: model, alias: name)
            }
            let deadline = ContinuousClock.now + .seconds(120)
            while ContinuousClock.now < deadline {
                try Task.checkCancellation()
                try lock.withLock {
                    guard current === next else { throw CancellationError() }
                    guard next.process.isRunning else {
                        throw Failure("llama-server exited during startup. " + next.diagnostic)
                    }
                }
                if let endpoint = next.endpoint {
                    let config: [String: Any] = ["kind": "openai", "endpoint": endpoint,
                                                 "model": name, "key": next.key]
                    // Use the same proxy-free, redirect-free client as real runs.
                    // A startup banner alone doesn't prove the selected model is live.
                    if let models = try? await next.probe.list(config), models.contains(name) {
                        try Task.checkCancellation()
                        guard lock.withLock({ current === next && next.process.isRunning }) else {
                            throw CancellationError()
                        }
                        return config
                    }
                }
                try await Task.sleep(for: .milliseconds(180))
            }
            throw Failure("llama-server did not become ready within two minutes. " + next.diagnostic)
        } catch {
            lock.withLock {
                if current === next {
                    next.stop()
                    current = nil
                }
            }
            throw error
        }
    }

    private func checkedURL(_ path: String, executable: Bool) throws -> URL {
        var info = stat()
        guard path.hasPrefix("/"), !path.contains("//"),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw Failure(executable ? "Choose the full path to llama-server." : "Choose a local GGUF model file.")
        }
        let url = URL(fileURLWithPath: path)
        if executable {
            guard url.lastPathComponent == "llama-server", FileManager.default.isExecutableFile(atPath: path) else {
                throw Failure("Choose the executable named llama-server from a trusted llama.cpp installation.")
            }
        } else {
            guard url.pathExtension.lowercased() == "gguf", let f = try? FileHandle(forReadingFrom: url) else {
                throw Failure("Choose a readable .gguf model file.")
            }
            defer { try? f.close() }
            guard try f.read(upToCount: 4) == Data("GGUF".utf8) else {
                throw Failure("This file has no GGUF header. Choose a complete model download.")
            }
        }
        return url
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private final class Server: @unchecked Sendable {
        let process = Process()
        let key = UUID().uuidString
        let probe = Models()
        private let logLock = NSLock()
        private var tail = Data()

        func launch(binary: URL, model: URL, alias: String) throws {
            process.executableURL = binary
            process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
            process.environment = [
                "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                "LLAMA_API_KEY": key
            ]
            // Let the child bind port 0 atomically. Reserving and releasing a
            // port in Reflect Forge first would allow another process to take it.
            process.arguments = [
                "--host", "127.0.0.1", "--port", "0", "--offline", "--no-webui", "--no-mmproj",
                "--model", model.path, "--alias", alias, "--jinja", "--parallel", "1",
                "--ctx-size", "8192", "--threads", "4", "--threads-http", "2"
            ]
            let logs = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = logs
            process.standardError = logs
            try process.run()
            let reader = logs.fileHandleForReading
            DispatchQueue.global(qos: .utility).async { [weak self] in
                defer { try? reader.close() }
                // Read what's available, even when the entire startup log is
                // shorter than the buffer and the pipe stays open for hours.
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = read(reader.fileDescriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0, let self else { break }
                    self.logLock.withLock {
                        self.tail.append(contentsOf: buffer.prefix(count))
                        if self.tail.count > 8192 { self.tail.removeFirst(self.tail.count - 8192) }
                    }
                }
            }
        }

        var diagnostic: String {
            let text = logLock.withLock { String(decoding: tail, as: UTF8.self) }
            return String(text.replacingOccurrences(of: key, with: "[private]").suffix(800))
        }

        var endpoint: String? {
            let text = logLock.withLock { String(decoding: tail, as: UTF8.self) }
            // Read only a complete line emitted by our child. Never follow a
            // hostname, redirect or path supplied in a server log.
            for line in text.components(separatedBy: "\n").dropLast().reversed() {
                guard let mark = line.range(of: "listening on http://127.0.0.1:"),
                      let port = Int(line[mark.upperBound...].prefix(while: { $0.isNumber })),
                      (1024...65535).contains(port) else { continue }
                return "http://127.0.0.1:\(port)/v1"
            }
            return nil
        }

        func stop() {
            probe.cancel()
            guard process.isRunning else { return }
            process.terminate()
            let deadline = ContinuousClock.now + .milliseconds(600)
            while process.isRunning && ContinuousClock.now < deadline { usleep(10_000) }
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
    }
}
