import Foundation
import Darwin

@main struct MCPTests {
    private struct Failure: Error { let reason: String }
    private static func check(_ ok: Bool, _ reason: String, line: Int = #line) throws {
        if !ok { throw Failure(reason: "L\(line) \(reason)") }
    }
    private static func rejects(_ fragment: String, _ operation: () async throws -> Void) async throws {
        do { try await operation() }
        catch {
            try check(error.localizedDescription.contains(fragment), "Unexpected error \(error.localizedDescription)")
            try check(!error.localizedDescription.contains("never-forward") && !error.localizedDescription.contains("private server"), "Raw error data leaked")
            return
        }
        throw Failure(reason: "Expected rejection for \(fragment)")
    }
    private static func value(_ result: [String: Any]) -> String? {
        (result["content"] as? [[String: String]])?.first?["text"]
    }
    private static let literal = "a b ' $HOME ; | * & # $(echo changed)"
    private static let fixture = FileManager.default.currentDirectoryPath + "/Tests/mcp_fixture.py"
    private static func attach(_ manager: ForgeMCP, _ mode: String, _ id: String = "local") async throws -> [String: Any] {
        try await manager.connect(id: id, executable: "/usr/bin/python3", args: ["-I", "-B", fixture, mode, literal])
    }
    private static func exercise() async throws {
        setenv("FORGE_TEST_SECRET", "never-forward", 1)
        let m = ForgeMCP(timeout: 15)
        defer { m.disconnectAll() }
        try check(m.connectedIDs.isEmpty, "auto-connect")
        try await rejects("full path") { _ = try await m.connect(id:"local", executable:"python3", args:[]) }
        try await rejects("single-line") { _ = try await m.connect(id:"local", executable:"/usr/bin/python3", args:["bad\narg"]) }
        try await rejects("identifier") { _ = try await attach(m, "modern", "../") }
        let demo = try await m.connect(id:"demo", executable:fixture, args:[])
        try check(demo["protocolVersion"] as? String == "2026-07-28", "executable demo")
        let count = try await m.call(serverID:"demo", tool:"word_count", args:["text":"once upon a time"])
        try check(value(count) == "4", "demo count")
        m.disconnect(id: "demo")
        let modern = try await attach(m, "modern")
        let old = try await attach(m, "old", "legacy")
        try check(m.connectedIDs == ["legacy", "local"], "separate active connections")
        try check(modern["protocolVersion"] as? String == "2026-07-28", "modern metadata")
        try check(old["protocolVersion"] as? String == "2025-06-18", "legacy handshake")
        try check(modern["instructions"] == nil, "received server instructions")
        let tools = try await m.tools(id:"legacy")
        try check(tools.compactMap { $0["name"] as? String } == ["echo", "word_count"], "pagination")
        try check((tools[0]["inputSchema"] as? [String:Any])?["type"] as? String == "object", "input schema")
        try await rejects("Disconnect") { _ = try await attach(m, "modern") }
        try await rejects("advertise") { _ = try await m.call(serverID:"local",tool:"unknown",args:[:]) }
        try await rejects("64 KiB") { _ = try await m.call(serverID:"local",tool:"echo",args:["text":String(repeating:"x",count:65537)]) }
        let badArgs = try await m.call(serverID:"legacy",tool:"echo",args:[:])
        try check(badArgs["isError"] as? Bool == true, "tool error")
        let arg = try await m.call(serverID:"local",tool:"echo",args:["text":"argv"])
        try check(value(arg) == literal, "argv interpolation")
        let sample = "Hello, 🌸\n🧑🏽‍💻"
        let echoed = try await m.call(serverID:"local",tool:"echo",args:["text":sample])
        try check(value(echoed) == sample, "split UTF-8 response")
        print("PASS  MCP 2026 discovery, legacy initialization and ping, literal argv, pagination, two servers and UTF-8")
        let sensitive = try await m.call(serverID:"local",tool:"echo",args:["text":"sensitive"])
        let data = try JSONSerialization.data(withJSONObject:sensitive)
        try check(!String(decoding:data,as:UTF8.self).contains("never-forward"), "sensitive fields")
        try check((sensitive["structuredContent"] as? [String:Any])?["answer"] as? Int == 42, "structured result")
        let large = try await m.call(serverID:"local",tool:"echo",args:["text":"large"])
        try check(value(large)?.utf8.count == 49152 && large["truncated"] as? Bool == true, "large reply")
        try await rejects("-32602") { _ = try await m.call(serverID:"local",tool:"echo",args:["text":"rpc-error"]) }
        try await rejects("unsupported interaction") { _ = try await m.call(serverID:"local",tool:"echo",args:["text":"reask"]) }
        _ = try await m.call(serverID:"local",tool:"echo",args:["text":"changed"])
        try await rejects("changed") { _ = try await m.call(serverID:"local",tool:"echo",args:["text":"before-refresh"]) }
        _ = try await m.tools(id:"local")
        _ = try await m.call(serverID:"local",tool:"echo",args:["text":"changed-after"])
        try await rejects("changed") { _ = try await m.call(serverID:"local",tool:"echo",args:["text":"before-refresh"]) }
        _ = try await m.tools(id:"local")
        let escaped = try await m.call(serverID:"local",tool:"echo",args:["text":"escaped"])
        let encoded = try JSONSerialization.data(withJSONObject:escaped)
        try check(encoded.count <= 96*1024 && escaped["truncated"] as? Bool == true, "escaped JSON")
        print("PASS  MCP redaction, bounded output, stale catalog, unadvertised tools, rejected callbacks and no replay")
        let busy = Task { try await m.call(serverID:"local",tool:"echo",args:["text":"wait"]) }
        try await Task.sleep(for:.milliseconds(200))
        try await rejects("active MCP request") { _ = try await m.tools(id:"local") }
        m.cancel()
        do { _ = try await busy.value; throw Failure(reason:"missing manager cancellation") } catch is CancellationError {}
        try check(m.connectedIDs == ["legacy"], "idle server cancelled")
        let hung = Task { try await m.call(serverID:"legacy",tool:"echo",args:["text":"late"]) }
        try await Task.sleep(for:.milliseconds(150))
        hung.cancel()
        do { _ = try await hung.value; throw Failure(reason:"missing task cancellation") } catch is CancellationError {}
        try check(m.connectedIDs.isEmpty, "session remained open")
        let short = ForgeMCP(timeout: 1.5)
        _ = try await attach(short, "silent")
        try await rejects("timed out") { _ = try await short.call(serverID:"local",tool:"echo",args:["text":"wait"]) }
        try check(short.connectedIDs.isEmpty, "timeout connection open")
        print("PASS  MCP silent discovery fallback, concurrency gate, timeout, manager and task cancellation")
        for (mode, reason) in [("loop","cursor"),("bad-tools","duplicate"),("unsupported","unsupported modern"),("unsupported-old","Unsupported MCP initialization")] {
            try await rejects(reason) { _ = try await attach(m,mode) }
            try check(m.connectedIDs.isEmpty, "failed session retained")
        }
        for (message,reason) in [("malformed","newline-delimited"),("oversize","1 MiB"),("bad-id","ID mismatch")] {
            _ = try await attach(m,"modern")
            try await rejects(reason) { _ = try await m.call(serverID:"local",tool:"echo",args:["text":message]) }
            try check(m.connectedIDs.isEmpty,"faulty server active")
        }
        _ = try await attach(m,"modern")
        m.disconnectAll()
        try check(m.connectedIDs.isEmpty,"shutdown")
        try await rejects("Connect") { _ = try await m.tools(id:"local") }
        print("PASS  MCP malformed frames, version errors, duplicate tools, pagination loop, response IDs and disconnect")
    }
    static func main() async {
        do { try await exercise() } catch { print("FAIL",error); exit(1) }
    }
}
