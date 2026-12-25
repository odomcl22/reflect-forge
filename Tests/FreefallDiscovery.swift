import Foundation

// Explicit opt-in integration test. Discovery only. Never requests a tool call.
@main struct FreefallDiscovery {
    static func main() async {
        let client = ForgeMCP(timeout:120)
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let preferred = root.appendingPathComponent("build/freefall/.venv/bin/freefall")
        let binary = FileManager.default.isExecutableFile(atPath:preferred.path) ? preferred :
            root.deletingLastPathComponent().appendingPathComponent("Reflect Forge Next/build/freefall/.venv/bin/freefall")
        do {
            let result = try await client.connect(id:"freefall", executable:binary.path, args:["mcp"])
            defer { client.disconnectAll() }
            let tools = result["tools"] as? [[String:Any]] ?? []
            let names = tools.compactMap { $0["name"] as? String }.sorted()
            let expected = ["observe","act","point","decide","run_task","task_status","tasks","stop","set_mode"].map{"freefall_"+$0}.sorted()
            print(names.joined(separator:"\n"))
            guard names == expected else { throw NSError(domain:"Unexpected Freefall v0.3.0 tool list",code:1) }
            print("PASS Freefall v0.3.0 MCP discovery. 9 tools. No tool calls.")
        } catch {
            print("FAIL",error.localizedDescription)
            client.disconnectAll()
            exit(1)
        }
    }
}
