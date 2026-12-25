import Foundation

@main struct ModelTests {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ error: String) { errorDescription = error }
    }

    static func check(_ success: Bool, _ failure: String = "Unexpected result", line: Int = #line) throws {
        guard success else { throw Failure("line \(line): \(failure)") }
    }

    static func rejects(_ fragment: String, _ work: () async throws -> Void, line: Int = #line) async throws {
        do { try await work() }
        catch {
            try check(error.localizedDescription.contains(fragment), "Expected \(fragment), got \(error.localizedDescription)", line: line)
            return
        }
        throw Failure("line \(line): expected failure")
    }

    static let backend = Models()
    static let messages = [["role": "user", "content": "hello"]]
    static func chat(_ config: [String: String]) async throws -> String {
        var received = ""
        let result = try await backend.chat(config, messages: messages) { received += $0 }
        try check(received == result, "Stream disagrees with final reply")
        return result
    }

    static func cancellation(_ config: [String: String]) async throws {
        let start = Date()
        let active = Task { try await chat(config) }
        try await Task.sleep(nanoseconds: 300_000_000)
        backend.cancel()
        do { _ = try await active.value; throw Failure("Expected cancelled request") }
        catch is CancellationError {}
        try check(Date().timeIntervalSince(start) < 3, "Cancellation took too long")
    }

    static func test() async throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let fixture = here.appendingPathComponent("model_fixture.py")
        let demo = here.deletingLastPathComponent().appendingPathComponent("Examples/reflect-demo.py")
        func cli(_ model: String) -> [String: String] {
            ["kind": "cli", "model": model, "endpoint": fixture.path, "key": "not-sent"]
        }
        try check(try await backend.list(cli("")) == ["model_fixture.py"])
        try check(try await chat(cli("bridge")) == "hello ☀")
        try await rejects("fixture error") { _ = try await chat(cli("broken")) }
        try await rejects("UTF-8") { _ = try await chat(cli("bad-utf8")) }
        try await cancellation(cli("slow"))
        let answer = try await chat(["kind": "cli", "endpoint": demo.path])
        try check(answer.contains("\"list\""))
        for invalid in ["file:///tmp", "https://example.com", "http://127.0.0.1@test.invalid",
                        "http://localhost:11434?bad", "http://127.0.0.1.evil:80", "http://0.0.0.0:80",
                        "http://127.0.0.1:65536", "http://local%68ost", "http://[::2]"] {
            try await rejects("local HTTP") {
                _ = try await backend.list(["kind": "openai", "endpoint": invalid])
            }
        }
        print("PASS  CLI bridge, cancellation, UTF-8, local endpoint validation")
        if CommandLine.arguments.contains("--cli-only") { return }

        let server = Process(), pipe = Pipe()
        server.executableURL = fixture
        server.arguments = ["--server"]
        server.standardOutput = pipe
        try server.run()
        defer { if server.isRunning { server.terminate() } }
        let port = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try check(Int(port) != nil, "Local fixture could not bind")
        func http(_ model: String, _ kind: String = "openai", path: String = "", key: String = "local-secret") -> [String: String] {
            ["kind": kind, "model": model, "endpoint": "http://localhost:\(port)\(path)", "key": key]
        }
        try check(try await backend.list(http("alpha", path: "/v1/")) == ["alpha", "beta"])
        try check(try await backend.list(http("alpha", "ollama")) == ["gamma", "omega"])
        try await rejects("redirected") { _ = try await backend.list(http("none", path: "/redirect")) }
        try await rejects("Key not set") { _ = try await chat(http("bad", key: "")) }
        try await rejects("Unexpected model") { _ = try await chat(http("bad")) }
        try await rejects("No model loaded") { _ = try await chat(http("broken")) }
        try await rejects("token limit") { _ = try await chat(http("truncate")) }
        for model in ["stream-eof", "stream-incomplete", "bare-delta"] {
            try await rejects("stream ended before completion") { _ = try await chat(http(model)) }
        }
        for model in ["ndjson-eof", "done-false"] {
            try await rejects("stream ended before completion") { _ = try await chat(http(model, "ollama")) }
        }
        try await rejects("token limit") { _ = try await chat(http("ollama-length", "ollama")) }
        try await rejects("no visible answer") { _ = try await chat(http("thinking-only")) }
        try await rejects("unsupported finish reason") { _ = try await chat(http("stream-filtered")) }
        try check(try await chat(http("stream-stop")) == "done")
        print("PASS  Stream completion checks, interruption, token limits and reasoning-only replies")
        try check(try await chat(http("alpha", path: "/v1")) == "hello ☀ < 4")
        try check(try await chat(http("one")) == "one!")
        try check(try await chat(http("code")) == #"{"content":"<analysis>keep</analysis>"}"#)
        try check(try await chat(http("retry")) == "one!")
        try check(try await chat(http("omega", "ollama")) == "hello")
        try check(try await chat(http("one", "ollama", path: "/api")) == "one!")
        try await cancellation(http("slow"))
        try check(try await chat(http("one")) == "one!")
        print("PASS  OpenAI and Ollama listing, streaming, reasoning filter, fallback, errors, redirects and cancellation")
    }

    static func main() async {
        do { try await test() }
        catch {
            print("FAIL  \(error.localizedDescription)")
            exit(1)
        }
    }
}
