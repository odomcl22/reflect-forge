import Foundation

@main
struct WorkspaceTests {
    struct Check: LocalizedError { var errorDescription: String? }
    static func main() throws {
        let files = FileManager.default
        let project = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: project, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: project) }
        func file(_ path: String) -> URL { project.appendingPathComponent(path) }
        func write(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: file(path)) }
        let workspace = try Workspace(root: project)
        var checks = 0
        func expect(_ value: Bool, line: UInt = #line) throws {
            guard value else { throw Check(errorDescription: "Failed WorkspaceTests.swift line \(line)") }
            checks += 1
        }
        @discardableResult
        func tool(_ name: String, _ args: [String: Any] = [:]) throws -> [String: Any] {
            let result = try workspace.perform(name, args)
            try expect(JSONSerialization.isValidJSONObject(result))
            return result
        }
        func denied(_ name: String, _ args: [String: Any], line: UInt = #line) throws {
            do { try tool(name, args) }
            catch { checks += 1; return }
            throw Check(errorDescription: "Should have rejected \(name) on line \(line)")
        }

        try write("story.txt", "Hello, 世界!\r\nSecond line\r\n")
        try write("empty.txt", "")
        try write(".env.local", "secret")
        try write("private.key", "secret")
        try files.createSymbolicLink(atPath: file("alias").path, withDestinationPath: "story.txt")
        try files.createSymbolicLink(atPath: file("outside").path, withDestinationPath: "..")
        try files.createDirectory(at: file("Sources"), withIntermediateDirectories: false)
        try write("Sources/a.swift", "let note = \"Second\"")
        let listing = try tool("list")["entries"] as! [[String: Any]]
        try expect(listing.count == 3 && listing.first?["name"] as? String == "Sources")
        try expect(try tool("list", ["path":"Sources"])["truncated"] as? Bool == false)
        try expect(try tool("read", ["path":"story.txt"])["lines"] as? Int == 2)
        let chunk = try tool("read", ["path":"story.txt", "start":2, "count":1])
        try expect(chunk["content"] as? String == "Second line\r\n" && chunk["truncated"] as? Bool == true)
        try expect(try tool("read", ["path":"empty.txt"])["content"] as? String == "")
        try expect(try tool("read", ["path":"empty.txt"])["lines"] as? Int == 0)
        let hits = try tool("search", ["query":"SECOND"])["matches"] as! [[String: Any]]
        try expect(hits.count == 2 && hits.first?["line"] as? Int == 2)
        try expect((try tool("search", ["query":"secret"])["matches"] as! [[String: Any]]).isEmpty)
        for path in ["../file", "Sources/../story.txt", "/tmp/file", ".env.local", ".GIT/config", "alias",
                     "outside/test", "private.key", "a\0b", "../\u{301}file", "/\u{301}file"] {
            try denied("read", ["path":path])
            try denied("propose", ["path":path, "content":"No"])
        }
        try denied("list", ["path":"outside"])
        try write("hardlink.txt", "linked")
        try files.linkItem(at: file("hardlink.txt"), to: file("linked.txt"))
        try denied("read", ["path":"linked.txt"])
        try denied("propose", ["path":"hardlink.txt", "content":"change"])
        try write("binary.dat", "a\0b")
        try denied("read", ["path":"binary.dat"])
        try write("large.txt", String(repeating:"!", count: 512 * 1024 + 1))
        try denied("read", ["path":"large.txt"])
        try denied("read", ["path":"story.txt", "start":0])
        try denied("propose", ["path":"story.txt","find":"l","replace":"x"])
        try files.setAttributes([.posixPermissions:0o755], ofItemAtPath:file("story.txt").path)
        let edit = try tool("propose", ["path":"story.txt","find":"Second","replace":"Third"])
        let editID = edit["id"] as! String
        try expect(edit["added"] as? Int == 1 && edit["removed"] as? Int == 1)
        try expect((edit["diff"] as! String).contains("+Third line"))
        try expect(try String(contentsOf: file("story.txt"), encoding: .utf8).contains("Second"))
        let applied=try tool("apply", ["id":editID])
        try expect(applied["verified"] as? Bool == true)
        let proof = ["path":"story.txt", "digest":applied["digest"] as! String]
        try expect(try tool("verifyEdit", proof)["matches"] as? Bool == true)
        try denied("propose",["path":"story.txt","content":"Wrong file","createOnly":true])
        try denied("apply", ["id":editID])
        try expect(try String(contentsOf: file("story.txt"), encoding: .utf8).contains("Third"))
        try expect(files.isExecutableFile(atPath:file("story.txt").path))
        try tool("undo", ["id":editID])
        try expect(try tool("verifyEdit", proof)["matches"] as? Bool == false)
        try expect(try String(contentsOf: file("story.txt"), encoding: .utf8).contains("Second"))

        let path = "new/subdir/test.txt"
        let proposal = try tool("propose", ["path":path, "content":"new file"])
        let key = ["id":proposal["id"] as! String]
        try expect(!files.fileExists(atPath: file(path).path))
        try tool("apply", key)
        try expect(try String(contentsOf: file(path), encoding: .utf8) == "new file")
        try tool("undo", key)
        try expect(!files.fileExists(atPath: file(path).path))
        let dropped = try tool("propose", ["path":path, "content":"never"])["id"] as! String
        try tool("discard", ["id":dropped])
        try denied("apply", ["id":dropped])
        try denied("propose", ["path":"story.txt", "content":"new", "expected":"outdated"])
        let stale = try tool("propose", ["path":"story.txt", "content":"stale"])["id"] as! String
        try write("story.txt", "user edit")
        try denied("apply", ["id":stale])
        let undo = try tool("propose", ["path":"story.txt", "content":"write"])["id"] as! String
        try tool("apply", ["id":undo])
        try write("story.txt", "more user edits")
        try denied("undo", ["id":undo])
        let swapped = try tool("propose", ["path":"swap/file", "content":"change"])["id"] as! String
        try files.createSymbolicLink(atPath: file("swap").path, withDestinationPath:"Sources")
        try denied("apply", ["id":swapped])
        try expect(!files.fileExists(atPath:file("Sources/file").path))

        let run = try tool("run", ["command":"cat story.txt; echo ' has errors' >&2; exit 7"])
        try expect(run["exitCode"] as? Int == 7 && run["output"] as? String == "more user edits has errors\n")
        let verbose = try tool("run", ["command":"printf '%0100000d' 1"])
        try expect(verbose["truncated"] as? Bool == true && (verbose["output"] as! String).utf8.count == 65536)
        let start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { workspace.cancel() }
        try denied("run", ["command":"sleep 5 | cat"])
        try expect(Date().timeIntervalSince(start) < 3)

        try expect(try tool("git")["branch"] as? String == "")
        let setup = try tool("run", ["command":"""
        export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
        /usr/bin/git init -q -b sample &&
        /usr/bin/git add story.txt .env.local &&
        /usr/bin/git -c user.name=Reflect -c user.email=reflect@example.invalid commit -m Sample -q
        """])
        try expect(setup["exitCode"] as? Int == 0)
        try write("story.txt", "new text\n")
        try write(".env.local", "sensitive")
        let git = try tool("git")
        try expect(git["branch"] as? String == "sample")
        try expect((git["status"] as! String).contains(" M story.txt"))
        try expect((git["diff"] as! String).contains("+new text") && !(git["diff"] as! String).contains("sensitive"))
        try tool("run", ["command":"/usr/bin/git config --local filter.custom.clean cat"])
        try denied("git", [:])
        print("Workspace passed \(checks) checks.")
    }
}
