import Foundation
import Darwin
import CryptoKit

/// A single selected project. Call perform serially on a worker queue. Only cancel is concurrent.
/// The host must confirm run, apply and undo with the user. Shell commands are NOT sandboxed.
final class Workspace: @unchecked Sendable {
    let root: URL
    private let base: Directory
    private let lock = NSLock()
    private var cancelled = false
    private var activeGroup: pid_t?
    private var pending: [String: Change] = [:]
    private var applied: [String: Change] = [:]
    private var undoOrder: [String] = []
    private let maxFileBytes = 512 * 1024

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
        static func io(_ path: String, _ code: Int32 = errno) -> Failure {
            Failure("\(path) — \(String(cString: strerror(code)))")
        }
    }

    private final class Directory {
        let fd: Int32
        init(_ fd: Int32) { self.fd = fd }
        deinit { close(fd) }
    }

    private struct Snapshot: Equatable {
        let data: Data
        let mode: mode_t
        let inode: ino_t
    }

    private struct Change {
        let path: String
        let before: Snapshot?
        let content: Data
        let added: Int
        let removed: Int
        var written: Snapshot?
    }

    init(root: URL) throws {
        guard root.isFileURL else { throw Failure("Choose a local project folder.") }
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        guard self.root.path != "/" else { throw Failure("Select a specific project folder.") }
        let fd = open(self.root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io(self.root.path) }
        base = Directory(fd)
    }

    func cancel() {
        lock.lock()
        cancelled = true
        // Send the signal here too. During Quit the worker may not get another turn.
        if let activeGroup { kill(-activeGroup, SIGKILL) }
        lock.unlock()
    }

    private var stopping: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func perform(_ name: String, _ args: [String: Any]) throws -> [String: Any] {
        lock.lock()
        cancelled = false
        lock.unlock()
        func string(_ key: String) throws -> String {
            guard let value = args[key] as? String, !value.isEmpty, !value.contains("\0")
            else { throw Failure("Missing or invalid \(key).") }
            return value
        }
        switch name {
        case "list":
            let path = try normalized(args["path"] as? String ?? ".", folder: true)
            let result = try list(path)
            return ["entries": Array(result.items.prefix(500)), "truncated": result.more || result.items.count > 500]
        case "read":
            let path = try normalized(string("path"))
            guard let file = try snapshot(path) else { throw Failure("File not found – \(path)") }
            let start = (args["start"] as? Int) ?? 1
            let count = min((args["count"] as? Int) ?? 400, 2000)
            guard start > 0, count > 0 else { throw Failure("Line numbers and count must be positive.") }
            if file.data.isEmpty { return ["content": "", "lines": 0, "truncated": false] }
            let lines = splitLines(file.data)
            guard start <= lines.count else { throw Failure("File has \(lines.count) lines.") }
            let from = lines[start - 1].startIndex
            let to = min(start - 1 + count, lines.count)
            let end = to == lines.count ? file.data.endIndex : lines[to].startIndex
            let chunk = file.data[from..<end].prefix(65536)
            return ["content": String(decoding: chunk, as: UTF8.self), "lines": lines.count,
                    "truncated": start > 1 || to < lines.count || chunk.count < end - from]
        case "search":
            let path = try normalized(args["path"] as? String ?? ".", folder: true)
            return try search(string("query"), path: path)
        case "git": return try git()
        case "verifyEdit":
            guard let file = try snapshot(try normalized(string("path"))) else { return ["matches":false] }
            let digest = Data(SHA256.hash(data:file.data)).base64EncodedString()
            return ["matches": digest == (try string("digest"))]
        case "propose": return try propose(try normalized(string("path")), args)
        case "apply", "undo": return try commit(try string("id"), undo: name == "undo")
        case "discard":
            let id = try string("id")
            pending.removeValue(forKey: id)
            return ["id": id]
        case "run":
            let command = try string("command")
            guard command.utf8.count <= 16384 else { throw Failure("Command too long.") }
            let result = try launch("/bin/zsh", ["-f", "-c", command], seconds: 90, limit: 65536)
            return ["output": result.text, "exitCode": result.code, "truncated": result.truncated]
        default: throw Failure("Unknown workspace tool.")
        }
    }

    // Resolve each component through a directory descriptor. Never follow a link, including parent folders.
    private static let protected: Set<String> = [
        ".git", ".hg", ".svn", ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".config",
        ".npmrc", ".pypirc", ".netrc", ".git-credentials", ".gitconfig", ".envrc", ".zsh_history",
        ".bash_history", ".secrets", "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "credentials.json",
        "secrets.json", "auth.json", "keychains", ".ds_store"
    ]
    private static let ignored: Set<String> = [
        ".build", "node_modules", ".next", ".cache", ".venv", "venv", "__pycache__", "dist", "target",
        "build", "DerivedData", "Pods", ".swiftpm", ".gradle"
    ]

    private func normalized(_ path: String, folder: Bool = false) throws -> String {
        // macOS paths use byte separators. A combining mark can join a "/" into one Swift Character.
        guard path.utf8.count <= 2048, path.utf8.first != 47, !path.hasPrefix("~"), !path.contains("\\"),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure("Use a project-relative path.") }
        let parts = path.unicodeScalars.split(separator: "/").map(String.init).filter { $0 != "." }
        guard parts.count <= 64 else { throw Failure("Path too deep.") }
        for part in parts {
            let key = part.lowercased()
            if key == ".." || Self.protected.contains(key) || key == ".env" || key.hasPrefix(".env.") ||
                key.hasSuffix(".env") || [".pem", ".key", ".p12", ".pfx", ".keychain-db"].contains(where: key.hasSuffix) {
                throw Failure("Protected or invalid project path.")
            }
        }
        if parts.isEmpty {
            guard folder else { throw Failure("Specify a file path.") }
            return "."
        }
        return parts.joined(separator: "/")
    }

    private func directory(_ path: String, create: Bool = false) throws -> Directory? {
        var dir = base
        for part in path.unicodeScalars.split(separator: "/").map(String.init) where part != "." {
            let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
            var fd = openat(dir.fd, part, flags)
            if fd < 0 && errno == ENOENT {
                guard create else { return nil }
                guard mkdirat(dir.fd, part, 0o755) == 0 else { throw Failure.io(path) }
                fd = openat(dir.fd, part, flags)
            }
            guard fd >= 0 else { throw Failure.io(path) }
            dir = Directory(fd)
        }
        return dir
    }

    private func list(_ path: String) throws -> (items: [[String: Any]], more: Bool) {
        guard let dir = try directory(path) else { throw Failure("No such folder – \(path)") }
        let fd = openat(dir.fd, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard fd >= 0 else { throw Failure.io(path) }
        guard let stream = fdopendir(fd) else { close(fd); throw Failure.io(path) }
        defer { closedir(stream) }
        var entries = [[String: Any]]()
        var more = false
        while let item = readdir(stream) {
            let name = withUnsafePointer(to: &item.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != "..",
                  let full = try? normalized(path == "." ? name : path + "/" + name) else { continue }
            var info = stat()
            guard fstatat(dir.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let type = info.st_mode & S_IFMT
            guard type == S_IFDIR || (type == S_IFREG && info.st_nlink == 1) else { continue }
            guard entries.count < 2000 else { more = true; break }
            entries.append(["name": name, "path": full, "directory": type == S_IFDIR])
        }
        entries.sort {
            let left = $0["directory"] as! Bool
            let right = $1["directory"] as! Bool
            if left != right { return left }
            return ($0["name"] as! String).localizedStandardCompare($1["name"] as! String) == .orderedAscending
        }
        return (entries, more)
    }

    private func snapshot(_ path: String) throws -> Snapshot? {
        let key = path as NSString
        guard let dir = try directory(key.deletingLastPathComponent) else { return nil }
        var target = stat()
        guard fstatat(dir.fd, key.lastPathComponent, &target, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.io(path)
        }
        guard target.st_mode & S_IFMT == S_IFREG, target.st_nlink == 1
        else { throw Failure("Only regular text files without links can be opened.") }
        let fd = openat(dir.fd, key.lastPathComponent, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io(path) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_ino == target.st_ino
        else { throw Failure("File changed while opening it.") }
        guard info.st_size <= maxFileBytes else { throw Failure("File exceeds 512 KiB.") }
        let data = try handle.read(upToCount: maxFileBytes + 1) ?? Data()
        guard data.count == info.st_size, !data.contains(0), String(data: data, encoding: .utf8) != nil
        else { throw Failure("Expected a stable UTF-8 text file.") }
        return Snapshot(data: data, mode: info.st_mode & 0o777, inode: info.st_ino)
    }

    private func splitLines(_ data: Data) -> [Data.SubSequence] {
        var lines = data.split(separator: UInt8(10), omittingEmptySubsequences: false)
        if data.last == 10 { lines.removeLast() }
        return lines
    }

    private func search(_ query: String, path: String) throws -> [String: Any] {
        guard query.utf8.count <= 512 else { throw Failure("Use a shorter literal search query.") }
        var matches = [[String: Any]]()
        var more = false
        var files = 0
        var bytes = 0
        var directories = [path]
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        outer: while let dir = directories.popLast() {
            let page: (items: [[String: Any]], more: Bool)
            do { page = try list(dir) }
            catch {
                if dir == path { throw error }
                more = true
                continue
            }
            more = more || page.more
            for item in page.items {
                if stopping { throw Failure("Search stopped.") }
                if files >= 3000 || bytes >= 24 * 1024 * 1024 || ProcessInfo.processInfo.systemUptime > deadline {
                    more = true; break outer
                }
                let full = item["path"] as! String
                if item["directory"] as! Bool {
                    if !Self.ignored.contains(item["name"] as! String) { directories.append(full) }
                    continue
                }
                files += 1
                guard let file = try? snapshot(full) else { continue }
                bytes += file.data.count
                guard String(decoding: file.data, as: UTF8.self).range(of: query, options: .caseInsensitive) != nil else { continue }
                for (index, line) in splitLines(file.data).enumerated() {
                    let text = String(decoding: line, as: UTF8.self)
                    guard let match = text.range(of: query, options: .caseInsensitive) else { continue }
                    let start = text.index(match.lowerBound, offsetBy: -100, limitedBy: text.startIndex) ?? text.startIndex
                    let slice = text[start...].prefix(360).utf8.prefix(1440)
                    let snippet = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .newlines)
                    matches.append(["path": full, "line": index + 1, "text": snippet])
                    if matches.count >= 100 { more = true; break outer }
                }
            }
        }
        return ["matches": matches, "truncated": more]
    }

    private func propose(_ path: String, _ args: [String: Any]) throws -> [String: Any] {
        let old = try snapshot(path)
        if args["createOnly"] as? Bool == true, old != nil {
            throw Failure("The file already exists. Read it and propose an exact replacement.")
        }
        if let expected = args["expected"] as? String, old?.data != Data(expected.utf8) {
            throw Failure("File changed since you opened it. Close the editor and reload the file.")
        }
        let content: Data
        if let find = args["find"] as? String, !find.isEmpty, let replace = args["replace"] as? String {
            guard let original = old?.data else { throw Failure("Read an existing file before replacing text.") }
            let needle = Data(find.utf8)
            guard let range = original.range(of: needle) else { throw Failure("Exact text not found. Read the file again.") }
            guard original.range(of: needle, in: (range.lowerBound + 1)..<original.endIndex) == nil
            else { throw Failure("Multiple matches. Include more context.") }
            var data = original
            data.replaceSubrange(range, with: replace.utf8)
            content = data
        } else if let text = args["content"] as? String {
            content = Data(text.utf8)
        } else { throw Failure("Provide content or an exact find and replace pair.") }
        guard !content.contains(0), content.count <= maxFileBytes else { throw Failure("Provide text up to 512 KiB.") }
        guard content != old?.data else { throw Failure("No change to \(path).") }
        let id = UUID().uuidString
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let a = temp.appendingPathComponent("before")
        let b = temp.appendingPathComponent("after")
        try (old?.data ?? Data()).write(to: a)
        try content.write(to: b)
        let result = try launch("/usr/bin/diff", ["-u", "-L", old == nil ? "/dev/null" : "a/" + path,
                                                "-L", "b/" + path, a.path, b.path], seconds: 10, limit: 512 * 1024)
        guard result.code == 0 || result.code == 1, !result.truncated else { throw Failure("Unable to preview this edit. Try a smaller change.") }
        let diff = result.text.isEmpty ? "Create empty file \(path)" : result.text
        let lines = diff.utf8.split(separator: 10).dropFirst(2)
        let added = lines.filter { $0.first == 43 }.count
        let removed = lines.filter { $0.first == 45 }.count
        guard pending.count < 20 else { throw Failure("Review pending edits before proposing more.") }
        pending[id] = Change(path: path, before: old, content: content, added: added, removed: removed)
        return ["id": id, "path": path, "diff": diff, "added": added, "removed": removed]
    }

    private func commit(_ id: String, undo: Bool) throws -> [String: Any] {
        guard var change = undo ? applied[id] : pending[id] else { throw Failure("Edit is no longer available.") }
        let path = change.path
        let key = path as NSString
        let expected = undo ? change.written : change.before
        let next = undo ? change.before?.data : change.content
        let stale = Failure("File changed since review. Read \(path) again.")
        guard try snapshot(path) == expected else { throw stale }
        guard let parent = try directory(key.deletingLastPathComponent, create: !undo) else { throw stale }
        let name = key.lastPathComponent
        if let bytes = next {
            let temp = ".reflect-" + UUID().uuidString
            let fd = openat(parent.fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw Failure.io(path) }
            defer { _ = unlinkat(parent.fd, temp, 0) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: bytes)
            var info = stat()
            guard fchmod(fd, change.before?.mode ?? 0o644) == 0, fstat(fd, &info) == 0 else { throw Failure.io(path) }
            change.written = Snapshot(data: bytes, mode: info.st_mode & 0o777, inode: info.st_ino)
            try handle.close()
            guard try snapshot(path) == expected else { throw stale }
            let flags = expected == nil ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(parent.fd, temp, parent.fd, name, flags) == 0 else { throw Failure.io(path) }
        } else {
            guard unlinkat(parent.fd, name, 0) == 0 else { throw Failure.io(path) }
        }
        if undo {
            applied.removeValue(forKey: id)
            undoOrder.removeAll { $0 == id }
        } else {
            pending.removeValue(forKey: id)
            applied = applied.filter { $0.value.path != path }
            undoOrder.removeAll { applied[$0] == nil }
            if undoOrder.count >= 32 { applied.removeValue(forKey: undoOrder.removeFirst()) }
            undoOrder.append(id)
            applied[id] = change
        }
        // Compare actual bytes after the rename, including long files. If another
        // writer intervened, report the uncertainty without automatically retrying.
        let verified = !undo && (try? snapshot(path)) == change.written
        return ["id": id, "path": path, "applied": !undo, "verified": verified,
                "digest": verified ? Data(SHA256.hash(data:change.content)).base64EncodedString() : "",
                "added": undo ? change.removed : change.added,
                "removed": undo ? change.added : change.removed]
    }

    /// Only inspect a repository rooted at the chosen folder. Never follow a gitfile into another project.
    private func git() throws -> [String: Any] {
        var info = stat()
        guard fstatat(base.fd, ".git", &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR
        else { return ["branch": "", "status": "", "diff": ""] }
        func invoke(_ args: [String], limit: Int = 65536) throws -> Result {
            try launch("/usr/bin/git", ["--no-pager", "--git-dir=.git", "--work-tree=.",
                                      "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                                      "-c", "core.untrackedCache=false", "-c", "core.quotePath=false",
                                      "-c", "core.preloadIndex=false", "-c", "diff.renames=false",
                                      "-c", "color.ui=false"] + args, seconds: 8, limit: limit)
        }
        // Git status may execute clean filters, even when diff --no-ext-diff is used.
        let config = try invoke(["config", "--local", "--no-includes", "--name-only", "--list", "-z"])
        let executableConfig = config.text.lowercased().split(separator: "\0").contains { option in
            ["filter.", "include.", "includeif.", "extensions.worktreeconfig", "extensions.partialclone",
             "core.alternaterefscommand", "diff.external"].contains { option.hasPrefix($0) } || option.hasSuffix(".promisor")
        }
        guard config.code == 0, !config.truncated, !executableConfig else {
            throw Failure("Automatic Git inspection is unavailable for this repository configuration.")
        }
        let branchResult = try invoke(["symbolic-ref", "--quiet", "--short", "HEAD"])
        let branch = branchResult.code == 0 ? branchResult.text.trimmingCharacters(in: .newlines) : "Detached HEAD"
        let result = try invoke(["status", "--porcelain=v1", "-z", "--no-renames", "--ignore-submodules=all"])
        guard result.code == 0 else { throw Failure("Unable to read Git status.") }
        var rows = [String]()
        var tracked = [String]()
        var fields = result.text.split(separator: "\0")
        if result.truncated, !fields.isEmpty { fields.removeLast() }
        for row in fields where row.count > 3 {
            let path = String(row.dropFirst(3))
            guard (try? normalized(path)) != nil else { continue }
            rows.append(String(row))
            if !row.hasPrefix("??") { tracked.append(path) }
        }
        var diff = ""
        var truncated = result.truncated
        if !tracked.isEmpty {
            let head = try invoke(["rev-parse", "--verify", "--quiet", "HEAD"])
            let args = ["diff", "--no-textconv", "--no-ext-diff", "--ignore-submodules=all", "--no-renames",
                        "--no-color", head.code == 0 ? "HEAD" : "--cached", "--"]
            let patch = try invoke(args + Array(tracked.prefix(100)))
            guard patch.code == 0 else { throw Failure("Unable to read Git diff.") }
            diff = patch.text
            truncated = truncated || patch.truncated || tracked.count > 100
        }
        return ["branch": branch, "status": rows.joined(separator: "\n"), "diff": diff, "truncated": truncated]
    }

    private struct Result {
        let code: Int
        let text: String
        let truncated: Bool
    }

    // Spawn a separate process group so Stop and timeouts can also reach a foreground pipeline.
    // Keep draining after the display limit so a verbose child never blocks on a full pipe.
    private func launch(_ tool: String, _ args: [String], seconds: Double, limit: Int) throws -> Result {
        guard !stopping else { throw Failure("Stopped.") }
        let pipe = Pipe()
        let readFD = pipe.fileHandleForReading.fileDescriptor
        let writeFD = pipe.fileHandleForWriting.fileDescriptor
        guard fcntl(readFD, F_SETFL, O_NONBLOCK) >= 0 else { throw Failure.io(tool) }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        func check(_ code: Int32) throws { if code != 0 { throw Failure.io(tool, code) } }
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        try check(posix_spawn_file_actions_addfchdir_np(&actions, base.fd))
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_adddup2(&actions, writeFD, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, writeFD, STDERR_FILENO))
        let shell = tool == "/bin/zsh"
        let path = (shell ? "/opt/homebrew/bin:/usr/local/bin:" : "") + "/usr/bin:/bin:/usr/sbin:/sbin"
        var env = ["PATH=" + path, "HOME=" + NSHomeDirectory(), "TMPDIR=" + NSTemporaryDirectory(),
                   "LANG=en_US.UTF-8", "TERM=dumb", "NO_COLOR=1"]
        if !shell {
            env += ["GIT_OPTIONAL_LOCKS=0", "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null",
                    "GIT_ALLOW_PROTOCOL=", "GIT_TERMINAL_PROMPT=0", "GIT_LITERAL_PATHSPECS=1"]
        }
        var argv = ([tool] + args).map { strdup($0) } + [nil]
        var envp = env.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        try lock.withLock {
            guard !cancelled else { throw Failure("Stopped.") }
            try check(posix_spawn(&pid, tool, &actions, &attributes, &argv, &envp))
            activeGroup = pid
        }
        pipe.fileHandleForWriting.closeFile()
        defer { pipe.fileHandleForReading.closeFile() }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        var output = Data()
        var truncated = false
        var buffer = [UInt8](repeating: 0, count: 16384)
        var status: Int32 = 0
        func drain() -> Bool {
            for _ in 0..<16 {
                let n = Darwin.read(readFD, &buffer, buffer.count)
                if n <= 0 { return n == 0 }
                if output.count + n > limit { truncated = true }
                output.append(contentsOf: buffer.prefix(min(n, limit - output.count)))
            }
            return false
        }
        while true {
            let eof = drain()
            let state = try lock.withLock { () -> pid_t in
                let state = waitpid(pid, &status, WNOHANG)
                if state == pid { activeGroup = nil }
                if state < 0 && errno != EINTR {
                    activeGroup = nil
                    throw Failure.io(tool)
                }
                return state
            }
            if state == pid { _ = drain(); break }
            if stopping || ProcessInfo.processInfo.systemUptime >= deadline {
                lock.withLock {
                    kill(-pid, SIGKILL)
                    activeGroup = nil
                }
                while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
                throw Failure(stopping ? "Stopped." : "Timed out after \(Int(seconds)) seconds.")
            }
            if eof {
                usleep(10000)
            } else {
                var event = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
                _ = poll(&event, 1, 30)
            }
        }
        guard !stopping else { throw Failure("Stopped.") }
        let signal = status & 0x7f
        let code = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        return Result(code: Int(code), text: String(decoding: output, as: UTF8.self), truncated: truncated)
    }
}
