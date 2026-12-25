import Foundation
import Darwin

/// One explicitly approved child process per connector. The desktop host owns
/// the approval UI. No persisted command is launched by constructing this type.
final class ForgeMCP: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [String: MCPSession] = [:]
    private let timeout: TimeInterval

    init(timeout: TimeInterval = 60) {
        self.timeout = max(0.25, min(timeout, 300))
    }

    deinit { disconnectAll() }

    var connectedIDs: [String] {
        lock.withLock { sessions.compactMap { $0.value.ready ? $0.key : nil }.sorted() }
    }

    func connect(id: String, executable: String, args: [String]) async throws -> [String: Any] {
        try Task.checkCancellation()
        guard id.range(of: #"\A[A-Za-z0-9_.:-]{1,128}\z"#, options: .regularExpression) != nil else {
            throw MCPFailure.invalid("Choose a short identifier with letters, digits, dot, colon, dash or underscore.")
        }
        let session = MCPSession(timeout: timeout)
        try lock.withLock {
            sessions = sessions.filter { !$0.value.closed }
            guard sessions[id] == nil else { throw MCPFailure.invalid("Disconnect this server before reconnecting.") }
            guard sessions.count < 16 else { throw MCPFailure.invalid("Disconnect a server before adding another.") }
            sessions[id] = session
        }
        do {
            return try await session.run {
                try session.open(id: id, executable: executable, args: args)
            }
        } catch {
            session.close()
            lock.withLock { if sessions[id] === session { sessions[id] = nil } }
            throw error
        }
    }

    func tools(id: String) async throws -> [[String: Any]] {
        let server = try lookup(id)
        return try await server.run { try server.discoverTools() }
    }

    func call(serverID: String, tool: String, args: [String: Any]) async throws -> [String: Any] {
        let server = try lookup(serverID)
        return try await server.run { try server.invoke(tool, args) }
    }

    func disconnect(id: String) {
        let server = lock.withLock { sessions.removeValue(forKey: id) }
        server?.close()
    }

    func disconnectAll() {
        let all = lock.withLock { () -> [MCPSession] in
            defer { sessions.removeAll() }
            return Array(sessions.values)
        }
        for server in all { server.close() }
    }

    // Stop interrupts in-flight requests only. Other connected servers stay up.
    func cancel() {
        let all = lock.withLock { Array(sessions.values) }
        for server in all { server.cancelActive() }
    }

    private func lookup(_ id: String) throws -> MCPSession {
        guard let session = lock.withLock({ sessions[id] }), session.ready else {
            throw MCPFailure.invalid("Connect this MCP server first.")
        }
        return session
    }
}

private enum MCPFailure: LocalizedError {
    case invalid(String), wire(String), rpc(Int), timeout
    var errorDescription: String? {
        switch self {
        case .invalid(let message), .wire(let message): return message
        case .timeout: return "MCP request timed out. The connection closed. Check the server before retrying."
        case .rpc(let code):
            // Never forward unreviewed server error data or stderr to the model.
            return "MCP server returned JSON-RPC error \(code). Check the server and its tool arguments."
        }
    }
}

private typealias MCPObject = [String: Any]

/// The process, descriptors, parser, tool table and protocol state live on
/// one serial queue. Only the readiness and cancellation flags cross queues.
private final class MCPSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.reflect.forge.mcp", qos: .userInitiated)
    private let lock = NSLock()
    private var stopped = false
    private var opened = false
    private var pending: UUID?
    private let timeout: TimeInterval
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var idleReader: DispatchSourceRead?
    private var bytes = Data()
    private var catalog: Set<String> = []
    private var outdated = false
    private var revision = 0
    private var supported = false
    private var modern = true
    private var lateProbe: String?
    private static let version = "2026-07-28"
    private static let legacy = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let client = ["name": "reflect-forge", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"]

    init(timeout: TimeInterval) { self.timeout = timeout }

    var ready: Bool { lock.withLock { opened && !stopped } }
    var closed: Bool { lock.withLock { stopped } }

    func run<T>(_ operation: @escaping () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let ticket = UUID()
        try lock.withLock {
            guard !stopped else { throw MCPFailure.invalid("This MCP connection closed.") }
            guard pending == nil else { throw MCPFailure.invalid("Wait for the active MCP request on this server.") }
            pending = ticket
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    var result = Result<T, Error> {
                        if self.closed { throw CancellationError() }
                        return try operation()
                    }
                    let cancelled = self.lock.withLock { self.pending = nil; return self.stopped }
                    if cancelled { result = .failure(CancellationError()) }
                    if case .failure(let error) = result {
                        switch error {
                        case MCPFailure.invalid, MCPFailure.rpc: break
                        default: self.close()
                        }
                    }
                    continuation.resume(with: result)
                }
            }
        } onCancel: { self.close(ticket) }
    }

    func cancelActive() {
        if let ticket = lock.withLock({ pending }) { close(ticket) }
    }

    func close(_ ticket: UUID? = nil) {
        let shutdown = lock.withLock { () -> Bool in
            guard !stopped, ticket == nil || pending == ticket else { return false }
            stopped = true
            return true
        }
        if shutdown { queue.async { self.tearDown() } }
    }

    private func tearDown() {
        try? input.fileHandleForWriting.close()
        if let idleReader {
            idleReader.cancel()
            self.idleReader = nil
        } else {
            try? output.fileHandleForReading.close()
        }
        // Closing stdin is the normal stdio shutdown signal. Escalate only
        // for this exact child process if it ignores EOF and termination.
        guard process.isRunning else { return }
        queue.asyncAfter(deadline: .now() + .milliseconds(300)) { [process, queue] in
            guard process.isRunning else { return }
            process.terminate()
            queue.asyncAfter(deadline: .now() + .milliseconds(500)) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }

    func open(id: String, executable: String, args: [String]) throws -> MCPObject {
        var info = stat()
        let hidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"))
        guard executable.hasPrefix("/"), executable.rangeOfCharacter(from: hidden) == nil,
              stat(executable, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              FileManager.default.isExecutableFile(atPath: executable) else {
            throw MCPFailure.invalid("Choose a trusted executable using its full path.")
        }
        guard args.count <= 64, args.allSatisfy({ $0.rangeOfCharacter(from: hidden) == nil }),
              args.reduce(0, { $0 + $1.utf8.count }) <= 16384 else {
            throw MCPFailure.invalid("Use at most 64 short, single-line MCP arguments.")
        }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting.fileDescriptor
        for fd in [writer, output.fileHandleForReading.fileDescriptor] {
            guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else {
                throw MCPFailure.wire("Could not prepare MCP pipes.")
            }
        }
        guard fcntl(writer, F_SETNOSIGPIPE, 1) == 0 else { throw MCPFailure.wire("Could not prepare MCP input.") }
        if closed { throw CancellationError() }
        do { try process.run() } catch { throw MCPFailure.wire("Could not launch the selected MCP executable.") }

        // Probe before sending any method with potential side effects. Older
        // servers can return any pre-initialize error or stay silent.
        let hello: MCPObject
        let version: String
        let identity: MCPObject
        var discovered: MCPObject?
        do {
            discovered = try request("server/discover", [:], deadline: now + min(timeout, 3))
        } catch MCPFailure.rpc(let code) {
            if code == -32022 || code == -32021 {
                throw MCPFailure.wire("The server requires an unsupported modern MCP version or client capability.")
            }
        } catch MCPFailure.timeout {
            guard lateProbe != nil else { throw MCPFailure.timeout }
        }
        if let discovered {
            guard let versions = discovered["supportedVersions"] as? [String], versions.contains(Self.version) else {
                throw MCPFailure.wire("No mutually supported modern MCP version.")
            }
            hello = discovered
            version = Self.version
            let metadata = hello["_meta"] as? MCPObject
            identity = metadata?["io.modelcontextprotocol/serverInfo"] as? MCPObject ?? [:]
        } else {
            modern = false
            hello = try request("initialize", ["protocolVersion": Self.legacy[0], "capabilities": MCPObject(),
                                                "clientInfo": Self.client], deadline: now + min(20, timeout))
            guard let v = hello["protocolVersion"] as? String, Self.legacy.contains(v) else {
                throw MCPFailure.wire("Unsupported MCP initialization version.")
            }
            version = v
            identity = hello["serverInfo"] as? MCPObject ?? [:]
            try send(["jsonrpc":"2.0", "method":"notifications/initialized"], deadline: now + 2)
        }
        guard let caps = hello["capabilities"] as? MCPObject else {
            throw MCPFailure.wire("MCP discovery did not return server capabilities.")
        }
        supported = caps["tools"] is MCPObject
        let tools = try discoverTools()
        let source = DispatchSource.makeReadSource(fileDescriptor: output.fileHandleForReading.fileDescriptor, queue: queue)
        source.setCancelHandler { [reader = output.fileHandleForReading] in try? reader.close() }
        source.setEventHandler { [weak self] in self?.readIdle() }
        idleReader = source
        source.resume()
        lock.withLock { opened = true }
        let name = MCPFilter.label(identity["name"] as? String ?? id, limit: 128)
        let release = MCPFilter.label(identity["version"] as? String ?? "", limit: 80)
        return ["id": id, "protocolVersion": version, "serverInfo": ["name": name, "version": release],
                "tools": tools, "capabilities": ["tools": supported]]
    }

    func discoverTools() throws -> [MCPObject] {
        guard supported else { return [] }
        outdated = true
        let initial = revision
        let deadline = now + timeout
        var tools: [MCPObject] = [], names = Set<String>(), cursors = Set<String>()
        var params: MCPObject = [:], size = 0
        for _ in 0..<16 {
            let page = try request("tools/list", params, deadline: deadline)
            guard let entries = page["tools"] as? [MCPObject] else { throw MCPFailure.wire("Malformed MCP tool list.") }
            for entry in entries {
                guard let name = entry["name"] as? String,
                      name.range(of: #"\A[A-Za-z0-9_.-]{1,128}\z"#, options: .regularExpression) != nil,
                      names.insert(name).inserted,
                      let schema = entry["inputSchema"] as? MCPObject, schema["type"] as? String == "object" else {
                    throw MCPFailure.wire("A tool is missing its name or object schema, or has a duplicate name.")
                }
                let description = MCPFilter.label(entry["description"] as? String ?? "", limit: 2000)
                let tool: MCPObject = ["name": name, "description": description,
                                       "inputSchema": try MCPFilter.clean(schema, schema: true)]
                size += try JSONSerialization.data(withJSONObject: tool).count
                guard size <= 512 * 1024, tools.count < 256 else {
                    throw MCPFailure.wire("MCP discovery exceeded 256 tools or 512 KiB.")
                }
                tools.append(tool)
            }
            guard let cursor = page["nextCursor"] as? String, !cursor.isEmpty else {
                catalog = names
                outdated = initial != revision
                return tools
            }
            guard cursor.utf8.count <= 4096, cursors.insert(cursor).inserted else {
                throw MCPFailure.wire("Invalid MCP pagination cursor.")
            }
            params["cursor"] = cursor
        }
        throw MCPFailure.wire("MCP discovery exceeded its page limit.")
    }

    func invoke(_ name: String, _ args: MCPObject) throws -> MCPObject {
        // A list_changed notification can share the preceding response's
        // pipe read or arrive just before this queued operation.
        try readMore(wait: false)
        try consumeNotifications()
        guard !outdated else { throw MCPFailure.invalid("The MCP tool list changed. Refresh the connection first.") }
        guard catalog.contains(name) else { throw MCPFailure.invalid("This server did not advertise that tool.") }
        guard JSONSerialization.isValidJSONObject(args),
              let encoded = try? JSONSerialization.data(withJSONObject: args), encoded.count <= 65536 else {
            throw MCPFailure.invalid("Use a JSON object of at most 64 KiB for MCP arguments.")
        }
        let result = try request("tools/call", ["name": name, "arguments": args], deadline: now + timeout)
        return try MCPFilter.result(result)
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func request(_ method: String, _ params: MCPObject, deadline: TimeInterval) throws -> MCPObject {
        let id = UUID().uuidString
        var payload = params
        if modern {
            payload["_meta"] = ["io.modelcontextprotocol/protocolVersion": Self.version,
                                "io.modelcontextprotocol/clientInfo": Self.client,
                                "io.modelcontextprotocol/clientCapabilities": MCPObject()] as MCPObject
        }
        try send(["jsonrpc":"2.0", "id":id, "method":method, "params":payload], deadline:deadline)
        do {
            while true {
                if closed { throw CancellationError() }
                guard now < deadline else { throw MCPFailure.timeout }
                if let message = try nextMessage() {
                    if try handleAuxiliary(message) { continue }
                    guard message["id"] as? String == id else { throw MCPFailure.wire("MCP response ID mismatch.") }
                    if let error = message["error"] as? MCPObject, let code = error["code"] as? Int, message["result"] == nil {
                        throw MCPFailure.rpc(code)
                    }
                    guard let result = message["result"] as? MCPObject, message["error"] == nil else {
                        throw MCPFailure.wire("Invalid MCP response.")
                    }
                    if let kind = result["resultType"] as? String, kind != "complete" {
                        throw MCPFailure.invalid("This MCP result needs an unsupported interaction. No tool was retried.")
                    }
                    try consumeNotifications()
                    return result
                }
                try readMore(wait: true)
            }
        } catch {
            if error is CancellationError || (error as? MCPFailure)?.timedOut == true {
                if method == "server/discover" { lateProbe = id }
                // Cancellation is best effort. A disconnect cannot undo earlier
                // side effects. Never replay an interrupted tool automatically.
                if method != "initialize" && method != "server/discover" {
                    try? send(["jsonrpc":"2.0", "method":"notifications/cancelled", "params":["requestId": id]],
                              deadline:now + 0.1, duringClose:true)
                }
            }
            throw error
        }
    }

    private func handleAuxiliary(_ message: MCPObject) throws -> Bool {
        if let lateProbe, lateProbe == message["id"] as? String, message["method"] == nil {
            self.lateProbe = nil
            return true
        }
        guard let method = message["method"] as? String else { return false }
        guard message["result"] == nil, message["error"] == nil else { throw MCPFailure.wire("Malformed MCP message.") }
        if let id = message["id"] {
            guard !modern, id is String || id is Int else {
                throw MCPFailure.wire("Unexpected request from MCP server.")
            }
            var response: MCPObject = ["jsonrpc": "2.0", "id": id]
            if method == "ping" { response["result"] = MCPObject() }
            else { response["error"] = ["code": -32601, "message": "Method not supported"] as MCPObject }
            try send(response, deadline: now + 1)
        } else if method == "notifications/tools/list_changed" {
            revision &+= 1
            outdated = true
        }
        return true
    }

    private func send(_ object: MCPObject, deadline: TimeInterval, duringClose: Bool = false) throws {
        guard var data = try? JSONSerialization.data(withJSONObject: object), data.count <= 131072 else {
            throw MCPFailure.wire("MCP request exceeded 128 KiB.")
        }
        data.append(10)
        let fd = input.fileHandleForWriting.fileDescriptor
        var sent = 0
        while sent < data.count {
            if !duringClose && closed { throw CancellationError() }
            guard now < deadline else { throw MCPFailure.timeout }
            let n = data.withUnsafeBytes { ptr in
                Darwin.write(fd, ptr.baseAddress!.advanced(by:sent), ptr.count-sent)
            }
            if n > 0 { sent += n }
            else if n < 0 && (errno == EAGAIN || errno == EINTR) { usleep(8_000) }
            else { throw MCPFailure.wire("MCP server closed its input.") }
        }
    }

    // Also answer legacy pings and consume notifications between model calls.
    private func readIdle() {
        guard !closed else { return }
        do {
            try readMore(wait:false)
            try consumeNotifications()
        } catch { close() }
    }

    private func consumeNotifications() throws {
        while let message = try nextMessage() {
            if closed { throw CancellationError() }
            guard try handleAuxiliary(message) else { throw MCPFailure.wire("Unsolicited MCP response.") }
        }
    }

    private func readMore(wait: Bool) throws {
        let fd = output.fileHandleForReading.fileDescriptor
        if wait {
            var state = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let rc = poll(&state, 1, 40)
            if rc == 0 || (rc < 0 && errno == EINTR) { return }
            guard rc > 0 else { throw MCPFailure.wire("Could not poll MCP output.") }
        }
        var chunk = [UInt8](repeating: 0, count: 16384)
        let n = Darwin.read(fd, &chunk, chunk.count)
        if n > 0 { bytes.append(contentsOf: chunk.prefix(n)) }
        else if n == 0 { throw MCPFailure.wire("MCP server closed its output. Check the server configuration.") }
        else if errno != EAGAIN && errno != EINTR { throw MCPFailure.wire("Could not read MCP output.") }
    }

    private func nextMessage() throws -> MCPObject? {
        let newline = bytes.firstIndex(of: 10)
        let size = bytes.distance(from: bytes.startIndex, to: newline ?? bytes.endIndex)
        guard size <= 1_048_576 else { throw MCPFailure.wire("MCP frame exceeded 1 MiB.") }
        guard let newline else { return nil }
        let line = Data(bytes[..<newline])
        bytes.removeFirst(size + 1)
        guard String(data:line,encoding:.utf8) != nil,
              let object = (try? JSONSerialization.jsonObject(with:line)) as? MCPObject,
              object["jsonrpc"] as? String == "2.0" else {
            throw MCPFailure.wire("Expected newline-delimited MCP JSON on stdout. Send server logs to stderr.")
        }
        return object
    }
}

private extension MCPFailure {
    var timedOut: Bool {
        if case .timeout = self { return true }
        return false
    }
}

// Best-effort reduction of accidental credential exposure. This cannot prove
// arbitrary server text is secret-free. No server instructions are adopted.
private enum MCPFilter {
    private static let secrets = try! NSRegularExpression(
        pattern: #"(?i)(?:bearer\s+|(?:api[_-]?key|(?:access[_-]?|refresh[_-]?)?token|password|secret|cookie|authorization)\s*["']?\s*[:=]\s*["']?(?:basic\s+|bearer\s+)?)[^\s"',;}&]+|(?:sk-|ghp_|github_pat_|xox[bpars]-)[A-Za-z0-9_-]{10,}|-----BEGIN [^-]*PRIVATE KEY-----[\s\S]*?(?:-----END [^-]*PRIVATE KEY-----|\z)"#)
    private static let fields = try! NSRegularExpression(
        pattern: #"(?i)(?:api[_-]?key|access[_-]?token|refresh[_-]?token|authorization|cookie|password|secret|private[_-]?key|^token$)"#)
    static func text(_ source: String) -> String {
        secrets.stringByReplacingMatches(in:source, range:NSRange(source.startIndex...,in:source), withTemplate:"[redacted]")
    }

    static func label(_ value: String, limit: Int) -> String {
        let clean = text(value).unicodeScalars.prefix(limit).map { scalar -> String in
            let category = scalar.properties.generalCategory
            return category == .control || category == .format ? " " : String(scalar)
        }
        return clean.joined()
    }

    static func clean(_ value: Any, schema: Bool = false, depth: Int = 0) throws -> Any {
        guard depth < 32 else { throw MCPFailure.wire("MCP data exceeded its nesting limit.") }
        if let string = value as? String { return text(string) }
        if let array = value as? [Any] {
            return try array.map { try clean($0, schema:schema, depth:depth + 1) }
        }
        if let object = value as? MCPObject {
            var result = MCPObject()
            for (key, item) in object {
                if !schema && fields.firstMatch(in:key, range:NSRange(key.startIndex...,in:key)) != nil {
                    result[key] = "[redacted]"
                } else {
                    result[key] = try clean(item, schema:schema, depth:depth + 1)
                }
            }
            return result
        }
        return value
    }

    static func result(_ result: MCPObject) throws -> MCPObject {
        guard let blocks = result["content"] as? [MCPObject] else { throw MCPFailure.wire("Invalid MCP tool result.") }
        if let flag = result["isError"], CFGetTypeID(flag as CFTypeRef) != CFBooleanGetTypeID() {
            throw MCPFailure.wire("Invalid MCP tool status.")
        }
        var content = [[String:String]](), remaining = 48 * 1024, truncated = false
        for block in blocks {
            guard content.count < 64, remaining > 0 else { truncated = true; break }
            guard block["type"] as? String == "text", let raw = block["text"] as? String else {
                truncated = true
                continue
            }
            let safe = text(raw)
            if safe.utf8.count > remaining { truncated = true }
            var prefix = Data(safe.utf8.prefix(remaining))
            while String(data:prefix, encoding:.utf8) == nil { prefix.removeLast() }
            content.append(["type":"text", "text":String(decoding:prefix,as:UTF8.self)])
            remaining -= prefix.count
        }
        var payload: MCPObject = ["content":content, "isError":result["isError"] as? Bool ?? false]
        if let structured = result["structuredContent"] {
            if let size = try? JSONSerialization.data(withJSONObject:structured,options:.fragmentsAllowed).count, size <= 16 * 1024 {
                payload["structuredContent"] = try clean(structured)
            } else { truncated = true }
        }
        payload["truncated"] = truncated
        // Escaping control characters can expand a small text result several
        // times when serialized for the UI. Bound the final envelope as well.
        if try JSONSerialization.data(withJSONObject:payload).count > 96 * 1024 {
            payload["truncated"] = true
            payload["content"] = content.map { block in
                ["type": "text", "text": String(decoding:(block["text"] ?? "").utf8.prefix(12288 / max(1, content.count)), as: UTF8.self)]
            }
        }
        return payload
    }
}
