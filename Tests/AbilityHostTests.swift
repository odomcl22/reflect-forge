import Foundation

// Link the native gate without the app delegate, dialogs or any active desktop.
enum App {
    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}

@main @MainActor struct AbilityHostTests {
    private typealias Object = [String: Any]
    private enum Denied: Error { case byReviewer }
    private struct Failure: Error { let reason: String }

    private static func check(_ passed: Bool, _ message: String, line: Int = #line) throws {
        guard passed else { throw Failure(reason: "L\(line) \(message)") }
    }
    private static func unexpected(_ title: String, _ text: String, _ button: String) async throws {
        throw Failure(reason: "Unexpected approval request for \(title)")
    }
    private static func connected(_ host: AbilityHost) async throws -> [String] {
        let status = try await host.handle("mcpStatus", [:], approve: unexpected) as? Object
        guard let ids = status?["connected"] as? [String] else { throw Failure(reason: "Missing status") }
        return ids
    }
    private static func expectRefusal(_ operation: () async throws -> Any) async throws {
        do { _ = try await operation() }
        catch Denied.byReviewer { return }
        throw Failure(reason: "An operation ignored the reviewer’s denial")
    }
    private static func expectBlock(_ operation: () async throws -> Any) async throws {
        do { _ = try await operation() }
        catch is App.Problem { return }
        throw Failure(reason: "Expected a host refusal")
    }
    private static func reviewBody(_ message: String) throws -> Object {
        guard let first = message.firstIndex(of: "{"),
              let data = String(message[first...]).data(using: .utf8),
              let json = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw Failure(reason: "Missing reviewed argument object")
        }
        return json
    }

    private static func run() async throws {
        let host = AbilityHost()
        defer { host.close() }
        let fixture = FileManager.default.currentDirectoryPath + "/Tests/mcp_fixture.py"
        let connect: Object = ["server":"demo", "executable":fixture, "args":[String]()]
        let server: Object = ["server":"demo"]
        let words = "Local tools stay useful offline"
        let count: Object = ["server":"demo", "name":"word_count", "arguments":["text":words]]
        try check(try await connected(host) == [], "A new host already has a connection")
        try await expectBlock { try await host.handle("mcpCall", count, approve: unexpected) }
        try await expectBlock { try await host.handle("mcpList", server, approve: unexpected) }
        try await expectRefusal {
            try await host.handle("mcpConnect", connect) { _, body, action in
                try check(body.contains(fixture) && body.contains("[]") && action == "Connect", "Review the exact command")
                try check(try await connected(host) == [], "Connection started before approval")
                throw Denied.byReviewer
            }
        }
        try check(try await connected(host) == [], "Denied connection stayed active")
        try await expectBlock {
            try await host.handle("mcpConnect", connect) { _, _, _ in host.cancel() }
        }
        try check(try await connected(host) == [], "Cancelled connection proceeded")
        print("PASS  Ability host starts disconnected and respects connection denial and cancellation")

        var grants = 0
        let hello = try await host.handle("mcpConnect", connect) { _, body, action in
            try check(body.contains(fixture) && action == "Connect", "Connection review has the wrong executable")
            grants += 1
        } as? Object
        try check(grants == 1 && hello?["id"] as? String == "demo", "Expected one successful connect review")
        try check(try await connected(host) == ["demo"], "Missing fixture connection")
        let catalog = try await host.handle("mcpList", server, approve: unexpected) as? Object
        let names = (catalog?["tools"] as? [Object])?.compactMap { $0["name"] as? String }
        try check(names == ["echo", "word_count"], "Missing paginated fixture tools")
        try await expectRefusal {
            try await host.handle("mcpCall", count) { _, body, action in
                try check(body.contains("demo") && body.contains("word_count") && action == "Run once", "Wrong tool review")
                try check(try reviewBody(body)["text"] as? String == words, "Review lost tool arguments")
                throw Denied.byReviewer
            }
        }
        try await expectBlock {
            try await host.handle("mcpCall", count) { _, _, _ in host.cancel() }
        }
        try check(try await connected(host) == ["demo"], "An idle connection was lost after refusing a tool")
        let reply = try await host.handle("mcpCall", count) { _, body, action in
            try check(action == "Run once" && body.contains("word_count"), "Call omitted its review")
            try check(try reviewBody(body)["text"] as? String == words, "Wrong approved input")
            grants += 1
        } as? Object
        let text = (reply?["content"] as? [Object])?.first?["text"] as? String
        try check(grants == 2 && text == "5" && reply?["isError"] as? Bool == false, "Expected a real result of 5")
        try await expectRefusal {
            try await host.handle("mcpCall", count) { _, _, _ in throw Denied.byReviewer }
        }
        _ = try await host.handle("mcpDisconnect", server, approve: unexpected)
        try check(try await connected(host) == [], "Server survived disconnect")
        try await expectBlock { try await host.handle("mcpCall", count, approve: unexpected) }
        print("PASS  Fresh consent per tool, real offline word_count returned 5, disconnect blocks subsequent calls")

        // Use the same harmless executable, with only the companion entry-point
        // argument. Never launch Freefall. Deny every delegated request at review.
        var companion = connect
        companion["freefall"] = true
        try await expectBlock { try await host.handle("mcpConnect", companion, approve: unexpected) }
        companion["args"] = ["mcp"]
        _ = try await host.handle("mcpConnect", companion) { _, body, action in
            try check(body.contains(fixture) && body.contains("[\"mcp\"]") && action == "Connect", "Wrong test executable")
        }
        for supplied in [nil, 42] as [Int?] {
            var parameters: Object = ["task":"Review the fixture only"]
            parameters["mode"] = supplied
            let delegated: Object = ["server":"demo", "name":"freefall_run_task", "arguments":parameters]
            try await expectRefusal {
                try await host.handle("mcpCall", delegated) { _, body, action in
                    try check(body.contains("Freefall") && body.contains("freefall_run_task") && action == "Run once", "Missing delegation warning")
                    try check(try reviewBody(body)["mode"] as? String == "dry-run", "Dry-run default missing before approval")
                    throw Denied.byReviewer
                }
            }
        }
        host.close()
        try check(try await connected(host) == [], "A server survived close")
        print("PASS  Companion entry-point restriction and dry-run injection before review, using the offline fixture only")
    }

    static func main() async {
        do { try await run() }
        catch { print("FAIL", error); exit(1) }
    }
}
