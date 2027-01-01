import Foundation

/// Local receipt lifecycle only. No GGUF worker, user storage, network, or real weights.
@main struct ModelResumeTests {
    struct Failure: Error { let reason: String }
    static func check(_ value: Bool, _ reason: String) throws {
        guard value else { throw Failure(reason: reason) }
    }
    static func rejects(_ issue: String, _ action: () throws -> Void) throws {
        do { try action() }
        catch is MLX.Failure { return }
        throw Failure(reason: "Unexpected approval for " + issue)
    }

    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("ForgeResume-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let directory = root.appendingPathComponent("state", isDirectory: true)
        let receipt = directory.appendingPathComponent("approved-gguf.json")
        let model = root.appendingPathComponent("Test model.gguf")
        let alternate = root.appendingPathComponent("other/Test model.gguf")
        let bytes = Data("GGUF-test".utf8)
        try files.createDirectory(at: alternate.deletingLastPathComponent(), withIntermediateDirectories: false)
        try bytes.write(to: model)
        try bytes.write(to: alternate)
        let store = ModelResume(directory: directory)
        let config: [String: Any] = ["kind": "gguf", "endpoint": "", "file": model.path,
                                     "model": "Test model", "reopen": true, "cache": true]
        func approve(_ cache: Bool = true) throws -> ModelResume.Identity {
            let id = try ModelResume.Identity(model.path, cache: cache)
            try store.remember(id)
            return id
        }
        func consumed(_ reason: String) throws {
            try check(!files.fileExists(atPath: receipt.path), reason + " left a receipt on disk")
            try rejects(reason + " was replayable") { _ = try store.consume(config) }
        }
        func denied(_ reason: String, _ request: [String: Any]) throws {
            try rejects(reason) { _ = try store.consume(request) }
            try consumed(reason)
        }

        try store.clear()
        try denied("no approval", config)
        let original = try approve()
        // A new store instance simulates the next launch, without the previous memory state.
        try check(try ModelResume(directory: directory).consume(config) == original, "Stored identity changed")
        try consumed("successful restore")
        _ = try approve()
        try store.clear()
        try store.clear()
        try consumed("explicit unload")
        let mismatches: [[String: Any]] = [
            ["kind": "llama"], ["endpoint": "http://127.0.0.1:8080"],
            ["endpoint": "https://example.invalid"], ["model": "Different"],
            ["file": alternate.path], ["reopen": false], ["cache": false]
        ]
        for change in mismatches {
            _ = try approve()
            try denied("changed " + change.keys.first!, config.merging(change) { _, new in new })
        }
        var missing = config
        missing.removeValue(forKey: "reopen")
        _ = try approve()
        try denied("missing opt-in", missing)
        var noCache = config
        noCache["cache"] = false
        let disabled = try approve(false)
        try check(try store.consume(noCache) == disabled, "Disabled cache was not preserved")
        _ = try approve(false)
        try denied("cache enabled without approval", config)
        _ = try approve()
        try Data("{".utf8).write(to: receipt)
        try denied("malformed receipt", config)
        print("PASS local GGUF approval, one-shot consumption, config changes, clear and corrupt receipt")

        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try approve()
        try files.setAttributes([.modificationDate: stamp], ofItemAtPath: model.path)
        try denied("changed modification time", config)
        let stale = try approve()
        try Data("GGUF-test-larger".utf8).write(to: model)
        try files.setAttributes([.modificationDate: stamp], ofItemAtPath: model.path)
        try denied("changed size at original time", config)
        try rejects("file changed during load") { try store.remember(stale) }
        try consumed("stale load")
        try bytes.write(to: model)
        try files.setAttributes([.modificationDate: stamp], ofItemAtPath: model.path)
        let before = try approve()
        // Keep the old inode allocated so the new file cannot reuse it.
        let old = root.appendingPathComponent("original.gguf")
        try files.moveItem(at: model, to: old)
        try Data("GGUF-edit".utf8).write(to: model)
        try files.setAttributes([.modificationDate: stamp], ofItemAtPath: model.path)
        let after = try ModelResume.Identity(model.path, cache: true)
        try check(before.inode != after.inode && before.size == after.size && before.modified == after.modified &&
                  before.nanos == after.nanos, "Expected an equal-size replacement with matching timestamp")
        try denied("replaced file", config)

        _ = try approve()
        let moved = root.appendingPathComponent("moved.gguf")
        try files.moveItem(at: model, to: moved)
        try files.createSymbolicLink(at: model, withDestinationURL: moved)
        try rejects("symlink identity") { _ = try ModelResume.Identity(model.path, cache: true) }
        try denied("symlink to original inode", config)
        try files.removeItem(at: model)
        try files.moveItem(at: moved, to: model)
        _ = try approve()
        try files.removeItem(at: model)
        try denied("missing file", config)
        try files.createDirectory(at: model, withIntermediateDirectories: false)
        let unsupported = root.appendingPathComponent("model.bin")
        try bytes.write(to: unsupported)
        for path in [model.path, "relative.gguf", alternate.path + "\0.gguf", unsupported.path] {
            try rejects("invalid local path") { _ = try ModelResume.Identity(path, cache: true) }
        }
        print("PASS metadata, content and inode changes, changed during load, symlink, missing and invalid files")
    }
}
