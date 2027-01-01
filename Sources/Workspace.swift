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
    private let undoDirectory: URL?
    private let undoKey: String?
    private let maxUndoBytes = 8 * 1024 * 1024
    private let maxUndoCount = 32
    var restorableIDs: [String] { undoOrder }
    private let maxFileBytes = 512 * 1024
    #if WORKSPACE_BATCH_TESTS
    var batchDidMove: ((String) -> Void)?
    #endif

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

    private struct Snapshot: Equatable, Codable {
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
        var repairInputs = [String: String]()
    }

    // Only confirmed edits belong here. Proposals, commands, and grants never resume.
    private struct UndoEntry: Codable {
        let id: String
        let path: String
        let before: Snapshot?
        let written: Snapshot
        let added: Int
        let removed: Int
    }
    private struct UndoHistory: Codable {
        let folder: String
        let entries: [UndoEntry]
    }

    init(root: URL, undoDirectory: URL? = nil) throws {
        guard root.isFileURL else { throw Failure("Choose a local project folder.") }
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        self.undoDirectory = undoDirectory
        guard self.root.path != "/" else { throw Failure("Select a specific project folder.") }
        let fd = open(self.root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io(self.root.path) }
        base = Directory(fd)
        var info = stat()
        if undoDirectory != nil, fstat(fd, &info) == 0 {
            let volume = (try? self.root.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
                ?? "device-\(info.st_dev)"
            let birth = info.st_birthtimespec
            let identity = "\(volume):\(info.st_ino):\(birth.tv_sec):\(birth.tv_nsec)"
            let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            undoKey = "v1-\(hash).plist"
            try? loadUndo()
        } else {
            undoKey = nil
        }
    }

    // Identity follows a renamed directory on the same volume and excludes a replacement
    // at the old path. Use a dedicated private profile directory outside the project.
    private func undoLocation(create: Bool) throws -> (Directory, String) {
        let unavailable = Failure("Private edit history is unavailable.")
        guard let url = undoDirectory, url.isFileURL, let undoKey else { throw unavailable }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
        let project = root.path.lowercased()
        guard path != project, !path.hasPrefix(project + "/"), !project.hasPrefix(path + "/") else {
            throw unavailable
        }
        if create {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw unavailable }
        let dir = Directory(fd)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw unavailable }
        return (dir, undoKey)
    }

    private func loadUndo() throws {
        let (dir, key) = try undoLocation(create: false)
        let fd = openat(dir.fd, key, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_size > 0, info.st_size <= maxUndoBytes + 256 * 1024,
              let bytes = try handle.read(upToCount: Int(info.st_size) + 1), bytes.count == info.st_size else { return }
        let history = try PropertyListDecoder().decode(UndoHistory.self, from: bytes)
        guard history.folder == key, history.entries.count <= maxUndoCount else { return }
        var paths = Set<String>()
        for entry in history.entries {
            guard UUID(uuidString: entry.id) != nil, applied[entry.id] == nil,
                  entry.added >= 0, entry.removed >= 0,
                  (try? normalized(entry.path)) == entry.path,
                  (try? snapshot(entry.path)) == entry.written else { continue }
            if let old = entry.before {
                guard old.mode == entry.written.mode, old.data.count <= maxFileBytes, !old.data.contains(0),
                      String(data: old.data, encoding: .utf8) != nil else { continue }
            }
            guard paths.insert(entry.path).inserted else { continue }
            undoOrder.append(entry.id)
            applied[entry.id] = Change(path: entry.path, before: entry.before, content: entry.written.data,
                                       added: entry.added, removed: entry.removed, written: entry.written)
        }
    }

    private func saveUndo() throws {
        let (dir, key) = try undoLocation(create: true)
        var entries = [UndoEntry]()
        var budget = maxUndoBytes
        for id in undoOrder.reversed() {
            guard let edit = applied[id], let written = edit.written else { continue }
            budget -= written.data.count + (edit.before?.data.count ?? 0)
            guard budget >= 0 else { break }
            entries.append(UndoEntry(id: id, path: edit.path, before: edit.before, written: written,
                                     added: edit.added, removed: edit.removed))
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(UndoHistory(folder: key, entries: entries.reversed()))
        let temp = UUID().uuidString
        let fd = openat(dir.fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure.io(key) }
        defer { _ = unlinkat(dir.fd, temp, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard renameat(dir.fd, temp, dir.fd, key) == 0 else { throw Failure.io(key) }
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
            let digest = Data(SHA256.hash(data: file.data)).base64EncodedString()
            if file.data.isEmpty { return ["path": path, "digest": digest, "content": "", "lines": 0, "truncated": false] }
            let lines = splitLines(file.data)
            guard start <= lines.count else { throw Failure("File has \(lines.count) lines.") }
            let from = lines[start - 1].startIndex
            let to = min(start - 1 + count, lines.count)
            let end = to == lines.count ? file.data.endIndex : lines[to].startIndex
            let chunk = file.data[from..<end].prefix(65536)
            return ["path": path, "digest": digest, "content": String(decoding: chunk, as: UTF8.self), "lines": lines.count,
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
        case "apply", "undo":
            if let raw = args["ids"] {
                guard let ids = raw as? [String], args["id"] == nil else { throw Failure("Invalid edit group.") }
                return try commitBatch(ids, undo: name == "undo")
            }
            return try commit(try string("id"), undo: name == "undo")
        case "discard":
            let id = try string("id")
            pending.removeValue(forKey: id)
            return ["id": id]
        case "run":
            let command = try string("command")
            guard command.utf8.count <= 16384 else { throw Failure("Command too long.") }
            let inputs = try repairInputs(args)
            if let request = args["feature"] {
                guard args["candidates"] == nil else { throw Failure("Choose one disposable test mode.") }
                return try checkFeature(request, command: command, inputs: inputs)
            }
            if let request = args["candidates"] {
                return try checkCandidates(request, command: command, inputs: inputs)
            }
            let result = try launch("/bin/zsh", ["-f", "-c", command], seconds: 90, limit: 65536)
            try checkRepairInputs(inputs)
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

    private func directory(_ path: String, create: Bool = false,
                           created: ((Directory, String, Directory) -> Void)? = nil) throws -> Directory? {
        var dir = base
        for part in path.unicodeScalars.split(separator: "/").map(String.init) where part != "." {
            let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
            var fd = openat(dir.fd, part, flags)
            let missing = fd < 0 && errno == ENOENT
            if missing {
                guard create else { return nil }
                guard mkdirat(dir.fd, part, 0o755) == 0 else { throw Failure.io(path) }
                fd = openat(dir.fd, part, flags)
            }
            guard fd >= 0 else { throw Failure.io(path) }
            let child = Directory(fd)
            if missing { created?(dir,part,child) }
            dir = child
        }
        return dir
    }

    private func list(_ path: String, forTrial: Bool = false) throws -> (items: [[String: Any]], more: Bool) {
        guard let dir = try directory(path) else { throw Failure("No such folder – \(path)") }
        let fd = openat(dir.fd, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard fd >= 0 else { throw Failure.io(path) }
        guard let stream = fdopendir(fd) else { close(fd); throw Failure.io(path) }
        defer { closedir(stream) }
        var entries = [[String: Any]]()
        var more = false
        while let item = readdir(stream) {
            if forTrial && stopping { throw Failure("Stopped.") }
            let name = withUnsafePointer(to: &item.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != "..",
                  let full = try? normalized(path == "." ? name : path + "/" + name) else { continue }
            var info = stat()
            guard fstatat(dir.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                if forTrial { throw Failure.io(full) }
                continue
            }
            let type = info.st_mode & S_IFMT
            if forTrial && (type == S_IFLNK || (type == S_IFREG && info.st_nlink != 1)) {
                throw Failure("Disposable tests cannot follow links in \(full).")
            }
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
        return try snapshot(key.lastPathComponent, in:dir)
    }

    private func snapshot(_ path: String, in dir: Directory) throws -> Snapshot? {
        let key = path as NSString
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

    // Only reuse an assertion and its import chain while their bytes match.
    private func repairInputs(_ args: [String: Any]) throws -> [String: String] {
        guard let raw = args["repairInputs"] else { return [:] }
        guard let digests = raw as? [String: String], digests.count <= 24 else {
            throw Failure("Invalid repair file list.")
        }
        try checkRepairInputs(digests)
        return digests
    }

    private func checkRepairInputs(_ digests: [String: String]) throws {
        for (relative, digest) in digests {
            let path = try normalized(relative)
            guard digest.utf8.count == 44, let file = try snapshot(path),
                  Data(SHA256.hash(data: file.data)).base64EncodedString() == digest else {
                throw Failure("A repair input changed since review. Inspect \(path) before continuing.")
            }
        }
    }

    // Derive the entire set of permitted lines from the original bytes. The
    // caller can select a subset, but cannot supply new names, calls or operands.
    private func candidateLines(_ line: String) throws -> Set<Data> {
        guard line.utf8.count <= 512, !line.contains(where: \.isNewline) else { return [] }
        let source = line as NSString
        let atom = #"(?:[a-zA-Z_][a-zA-Z_0-9]*|[0-9]+\.[0-9]*|\.[0-9]+|[0-9]+)"#
        let prefix = #"^[ \t]+(?:return[ \t]+|[a-zA-Z_][a-zA-Z_0-9]*[ \t]*=[ \t]*)"#
        let suffix = #"[ \t]*(?:#.*)?\z"#
        func match(_ body: String) throws -> NSTextCheckingResult? {
            try NSRegularExpression(pattern: prefix + body + suffix)
                .firstMatch(in: line, range: NSRange(location: 0, length: source.length))
        }
        var valid = Set<Data>()
        if let row = try match(#"(\(?)[ \t]*\#(atom)[ \t]*(//|[-+*/%])[ \t]*\#(atom)[ \t]*(\)?)"#),
           row.range(at: 1).length == row.range(at: 3).length {
            for op in ["+", "-", "*", "/", "//", "%"] {
                valid.insert(Data(source.replacingCharacters(in: row.range(at: 2), with: op).utf8))
            }
        } else if let row = try match(#"[a-zA-Z_][a-zA-Z_0-9]*[ \t]*\([ \t]*(\#(atom))[ \t]*,[ \t]*(\#(atom))(?:[ \t]*,[ \t]*(\#(atom)))?[ \t]*\)"#) {
            let orders = row.range(at: 3).location == NSNotFound ? [[2,1]] :
                [[1,3,2], [2,1,3], [2,3,1], [3,1,2], [3,2,1]]
            for order in orders {
                let next = NSMutableString(string: line)
                for i in order.indices.reversed() {
                    next.replaceCharacters(in: row.range(at: i+1), with: source.substring(with: row.range(at: order[i])))
                }
                valid.insert(Data((next as String).utf8))
            }
        }
        valid.remove(Data(line.utf8))
        return valid
    }

    // Read once through the existing no-follow workspace descriptors. Materialize
    // only bounded source and package metadata, never a recursive project copy.
    private func trialFiles(node: Bool = false) throws -> [String: Data] {
        let skip = Set(Self.ignored.map { $0.lowercased() }).union(
            ["vendor", "site-packages", "dist-packages", "deps", "third_party", "env"])
        let privateFiles = ["secrets", "credentials", "local_settings", "private_key"]
        var result = [String: Data](), queue = ["."]
        var bytes = 0, entries = 0
        while let folder = queue.popLast() {
            let page = try list(folder, forTrial: true)
            entries += page.items.count
            guard !page.more, entries <= 3000 else { throw Failure("Too many entries for disposable tests.") }
            for item in page.items {
                if stopping { throw Failure("Stopped.") }
                let name = item["name"] as! String, path = item["path"] as! String
                guard !name.hasPrefix("."), !skip.contains(name.lowercased()) else { continue }
                if item["directory"] as! Bool {
                    guard path.split(separator: "/").count <= 12 else { throw Failure("Project is too deep for disposable tests.") }
                    queue.append(path)
                } else if node ? (name == "package.json" || [".js", ".cjs", ".mjs"].contains(where: name.hasSuffix)) : name.hasSuffix(".py") {
                    if privateFiles.contains((name as NSString).deletingPathExtension.lowercased()) { continue }
                    guard result.count < 256, let file = try snapshot(path), result[path] == nil else {
                        throw Failure("Expected a small stable project with at most 256 source files.")
                    }
                    bytes += file.data.count
                    guard bytes <= 8 * 1024 * 1024 else { throw Failure("Disposable sources exceed 8 MiB.") }
                    result[path] = file.data
                }
            }
        }
        return result
    }

    private static let discovery = ["python3 -B -m unittest discover -v", "python3 -B -m unittest discover -s tests -v"]

    private func checkCandidates(_ raw: Any, command: String, inputs: [String: String]) throws -> [String: Any] {
        guard Self.discovery.contains(command), let request = raw as? [String: Any],
              let path = request["path"] as? String, try normalized(path) == path,
              path.range(of: #"^(?:[A-Za-z_][A-Za-z_0-9]*/){0,7}[A-Za-z_][A-Za-z_0-9]*\.py\z"#, options: .regularExpression) != nil,
              path.range(of: #"(?:^|/)(?:tests?/|test[^/]*\.py$|[^/]*_test\.py$)"#, options: [.regularExpression,.caseInsensitive]) == nil,
              inputs[path] != nil, inputs.keys.contains(where: {
                  let name = ($0 as NSString).lastPathComponent
                  return name.hasPrefix("test") && name.hasSuffix(".py") && (!command.contains("-s tests") || $0.hasPrefix("tests/"))
              }),
              let expected = request["expected"] as? String, let find = request["find"] as? String,
              let lines = request["lines"] as? [String], (1...5).contains(lines.count), Set(lines).count == lines.count else {
            throw Failure("Disposable checks require a reviewed Python source, test and one to five alternatives.")
        }
        let allowed = try candidateLines(find)
        guard lines.allSatisfy({ $0.utf8.count <= 512 && allowed.contains(Data($0.utf8)) }) else {
            throw Failure("Only a single operator change or a reordering of existing arguments can be checked.")
        }
        let files = try trialFiles()
        for (name, digest) in inputs {
            guard let data = files[name], Data(SHA256.hash(data: data)).base64EncodedString() == digest else {
                throw Failure("A required Python file changed or was omitted from the temporary copy.")
            }
        }
        let needle = Data(find.utf8)
        guard let data = files[path], data == Data(expected.utf8), let range = data.range(of: needle),
              range.lowerBound == 0 || data[range.lowerBound-1] == 10,
              range.upperBound == data.count || data[range.upperBound] == 10 ||
                data[range.upperBound...].starts(with: [13,10]),
              data.range(of: needle, in: (range.lowerBound+1)..<data.endIndex) == nil else {
            throw Failure("The source statement is missing, ambiguous or no longer matches.")
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 45
        func check(_ replacement: String?) throws -> [String: Any] {
            var copy = files
            if let replacement { copy[path]!.replaceSubrange(range, with: replacement.utf8) }
            return try runCopy(copy, command: command, inputs: inputs, deadline: deadline, candidates: true)
        }
        let baseline = try check(nil)
        let results = try lines.map { try check($0) }
        guard !stopping, try trialFiles() == files else { throw Failure("Sources changed during disposable tests.") }
        return ["baseline": baseline, "candidates": results, "exitCode": 0, "truncated": false,
                "output": "Checked \(results.count) candidates in disposable copies."]
    }

    // Feature checks execute reviewed code, never a generated shell command.
    // Baseline, red and green are separate checks. Final tests the saved files as-is.
    private func checkFeature(_ raw: Any, command: String, inputs: [String: String]) throws -> [String: Any] {
        let node = command == "node --test"
        let testPattern = node ? #"^forge_[A-Za-z0-9_]{1,100}\.test\.js\z"# :
            (command.contains("-s tests") ? #"^tests/"# : "^") + #"test_forge_[A-Za-z0-9_]{1,100}\.py\z"#
        let sourcePattern = node ? #"^(?:[A-Za-z0-9_-]+/){0,7}[A-Za-z0-9_-][A-Za-z0-9._-]*\.[cm]?js\z"# :
            #"^(?:[A-Za-z_][A-Za-z_0-9]*/){0,7}[A-Za-z_][A-Za-z_0-9]*\.py\z"#
        let tests = #"(?:^|/)(?:tests?/|__tests__/|test[^/]*$|[^/]*[._-](?:test|spec)\.[a-z]+$)"#
        guard node || Self.discovery.contains(command), let request = raw as? [String:String],
              let phase = request["phase"], ["baseline","red","green","final"].contains(phase),
              let source = request["source"], try normalized(source) == source,
              source.range(of: sourcePattern, options:.regularExpression) != nil,
              source.range(of: tests, options:[.regularExpression,.caseInsensitive]) == nil,
              let test = request["test"], try normalized(test) == test,
              test.range(of:testPattern, options:.regularExpression) != nil,
              let addition = request["append"], addition.hasPrefix("\n") || addition.hasPrefix("\r\n"),
              let testText = request["testText"],
              [addition,testText].allSatisfy({ $0.utf8.count <= 16384 && !$0.contains("\0") &&
                  !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }),
              inputs[source] != nil, phase != "final" || inputs[test] != nil else {
            throw Failure("Expected a reviewed feature, source fingerprint, new test and supported discovery command.")
        }
        let original = try trialFiles(node:node)
        // Bind every other file in the test copy, even when a test keeps its
        // original name. The two edited files have their own exact byte checks.
        var manifest = SHA256()
        for key in original.keys.sorted() where key != source && key != test {
            manifest.update(data: Data(key.utf8))
            manifest.update(data: Data([0]))
            manifest.update(data: Data(SHA256.hash(data: original[key]!)))
        }
        let fingerprint = Data(manifest.finalize()).base64EncodedString()
        guard phase == "baseline" || request["projectDigest"] == fingerprint else {
            throw Failure("The test suite or its dependencies changed. Inspect the project before continuing.")
        }
        guard let bytes = original[source], let digest = inputs[source],
              Data(SHA256.hash(data:bytes)).base64EncodedString() == digest else {
            throw Failure("Feature source changed or is outside the disposable copy.")
        }
        var copy = original
        let suffix = Data(addition.utf8), testData = Data(testText.utf8)
        if phase == "final" {
            guard original[test] == testData, bytes.suffix(suffix.count) == suffix else {
                throw Failure("The saved feature and test do not match the reviewed changes.")
            }
        } else {
            guard try snapshot(test) == nil, bytes.count + suffix.count <= maxFileBytes else {
                throw Failure("Feature tests must be new and the updated source must fit in 512 KiB.")
            }
            if phase != "baseline" { copy[test] = testData }
            if phase == "green" { copy[source] = bytes + suffix }
        }
        // A mutation is a temporary replacement for only the proposed suffix.
        // It can never supply the bytes used to create an edit.
        let deadline = ProcessInfo.processInfo.systemUptime + 24
        var variants = [String]()
        if let raw = request["variantCode"] {
            guard phase == "green", raw.utf8.count <= 16384,
                  let samples = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)),
                  (1...3).contains(samples.count), Set(samples).count == samples.count,
                  samples.allSatisfy({ $0.hasPrefix("\n") && $0 != addition && !$0.contains("\0")
                      && $0.utf8.count <= 4096 && bytes.count + $0.utf8.count <= maxFileBytes })
            else { throw Failure("Invalid test alternatives.") }
            variants = samples
        }
        var result = try runCopy(copy, command: command, inputs: inputs, deadline: deadline)
        if phase == "baseline" { result["strengthReady"] = true }
        if result["exitCode"] as? Int == 0 && !variants.isEmpty {
            var alternatives = [[String:Any]]()
            for sample in variants {
                guard !stopping else { throw Failure("Stopped.") }
                var other = copy
                other[source] = bytes + Data(sample.utf8)
                alternatives.append(try runCopy(other,command:command,inputs:inputs,deadline:deadline))
            }
            // Recheck the unmodified candidate after the challenge as well.
            result = try runCopy(copy, command: command, inputs: inputs, deadline: deadline)
            result["variants"] = alternatives
        }
        guard !stopping, try trialFiles(node:node) == original else {
            throw Failure("Project files changed while checking the feature. Review the latest version.")
        }
        return result.merging(["projectDigest": fingerprint]) { _, current in current }
    }

    private func nodeExecutable() throws -> String {
        // Never trust a project-relative binary, an inherited PATH or a path
        // from a model response. Allow normal Homebrew and app-bundle links.
        let locations = [("/opt/homebrew/", "bin/node"), ("/usr/local/", "bin/node"), ("/usr/", "bin/node"),
                         ("/Applications/ChatGPT.app/Contents/Resources/", "node")]
        for (prefix, binary) in locations {
            let url = URL(fileURLWithPath:prefix + binary).resolvingSymlinksInPath()
            if url.path.hasPrefix(prefix), url.lastPathComponent == "node",
               !url.path.hasPrefix(root.path + "/"), FileManager.default.isExecutableFile(atPath:url.path),
               (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true { return url.path }
        }
        throw Failure("Node.js is unavailable for isolated tests. Install Node.js with node --test support in /opt/homebrew/bin or /usr/local/bin.")
    }

    private func runCopy(_ files: [String:Data], command: String, inputs: [String:String],
                         deadline: TimeInterval, candidates: Bool = false) throws -> [String:Any] {
        try checkRepairInputs(inputs)
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath()
        // Sandbox path filters use the kernel's physical path. Foundation
        // shortens /private/var to /var even after resolving symbolic links.
        func physical(_ directory: Directory) throws -> String {
            var buffer = [CChar](repeating:0, count:Int(MAXPATHLEN))
            guard fcntl(directory.fd, F_GETPATH, &buffer) == 0,
                  let name = String(validatingUTF8:buffer) else { throw Failure("Cannot verify the test path.") }
            return name
        }
        let project = try physical(base)
        guard let resolved = realpath(temp.path,nil) else { throw Failure.io(temp.path) }
        let tempPath = String(cString:resolved)
        free(resolved)
        guard tempPath.lowercased() != project.lowercased(),
              !tempPath.lowercased().hasPrefix(project.lowercased() + "/") else {
            throw Failure("Disposable test folders must be outside the selected project.")
        }
        let policy = #"(version 1)(allow default)(deny network*)(deny file-write*)(allow file-write* (literal "/dev/null"))(deny file-read* (subpath (param "SOURCE")))"#
        let runner = command == "node --test" ? try nodeExecutable() : "/usr/bin/python3"
        let args = ["-D", "SOURCE=" + project, "-p", policy, runner] + command.split(separator:" ").dropFirst().map(String.init)
        let destination = temp.appendingPathComponent("ForgeCheck-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: destination) }
        for (relative, data) in files {
            if stopping { throw Failure("Stopped.") }
            let copy = destination.appendingPathComponent(relative)
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: copy, options: .withoutOverwriting)
        }
        let fd = open(destination.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io(destination.path) }
        let dir = Directory(fd)
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw Failure("Disposable tests timed out.") }
        let run = try launch("/usr/bin/sandbox-exec", args, seconds:min(10,remaining), limit:65536,
                             trial:dir, candidates:candidates)
        try checkRepairInputs(inputs)
        guard !run.truncated, [0,1].contains(run.code) else { throw Failure("Incomplete disposable test result.") }
        let output = run.text.replacingOccurrences(of:try physical(dir) + "/", with:"")
        return ["output":output.replacingOccurrences(of: destination.path + "/", with: ""),
                "exitCode": run.code, "truncated":false]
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
        pending[id] = Change(path: path, before: old, content: content, added: added, removed: removed,
                             repairInputs: try repairInputs(args))
        return ["id": id, "path": path, "diff": diff, "added": added, "removed": removed]
    }

    private struct Staged {
        let id: String
        let change: Change
        let dir: Directory
        let temp: String
        let start: Snapshot?
        let end: Snapshot?
        var name: String { (change.path as NSString).lastPathComponent }

        // Swapping leaves the displaced original on the same volume, with its
        // inode and metadata intact. Creation and removal never replace a file.
        func exchange(reverse: Bool = false) throws {
            let from = reverse ? end : start, to = reverse ? start : end
            let result: Int32
            if from != nil && to != nil {
                result = renameatx_np(dir.fd, temp, dir.fd, name, UInt32(RENAME_SWAP))
            } else if from == nil {
                result = renameatx_np(dir.fd, temp, dir.fd, name, UInt32(RENAME_EXCL))
            } else {
                result = renameatx_np(dir.fd, name, dir.fd, temp, UInt32(RENAME_EXCL))
            }
            guard result == 0 else { throw Failure.io(change.path) }
        }
    }

    private func stage(_ id: String, _ change: Change, in dir: Directory, undo: Bool) throws -> Staged {
        let temp = ".reflect-" + UUID().uuidString
        var end: Snapshot?
        if let data = undo ? change.before?.data : change.content {
            let fd = openat(dir.fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw Failure.io(change.path) }
            let handle = FileHandle(fileDescriptor:fd, closeOnDealloc:true)
            do {
                try handle.write(contentsOf:data)
                var info = stat()
                guard fchmod(fd, change.before?.mode ?? 0o644) == 0, fstat(fd,&info) == 0 else {
                    throw Failure.io(change.path)
                }
                try handle.close()
                end = Snapshot(data:data,mode:info.st_mode & 0o777,inode:info.st_ino)
            } catch {
                _ = unlinkat(dir.fd,temp,0)
                throw error
            }
        }
        return Staged(id:id,change:change,dir:dir,temp:temp,start:undo ? change.written : change.before,end:end)
    }

    private func sameDirectory(_ dir: Directory, at fd: Int32, _ path: String) -> Bool {
        var opened = stat(), current = stat()
        return fstat(dir.fd,&opened) == 0 && fstatat(fd,path,&current,AT_SYMLINK_NOFOLLOW) == 0 &&
            opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }

    private func commitBatch(_ ids: [String], undo: Bool) throws -> [String:Any] {
        guard (2...8).contains(ids.count), Set(ids).count == ids.count else {
            throw Failure("Choose two to eight distinct edits.")
        }
        let drift = Failure("A file changed since review. Check the whole edit group again.")
        let stopped = Failure("Stopped before completing the edit group.")
        var paths = Set<String>(), dependencies = [String:String]()
        guard sameDirectory(base, at:AT_FDCWD, root.path) else { throw drift }
        // Validate every proposal, including dependencies on the same source,
        // before making directories, staging files or changing history.
        let plan = try ids.map { id -> Change in
            guard let edit = undo ? applied[id] : pending[id], !undo || edit.written != nil else {
                throw Failure("An edit in this group is no longer available.")
            }
            let key = edit.path.lowercased()
            guard !paths.contains(where: { key == $0 || key.hasPrefix($0 + "/") || $0.hasPrefix(key + "/") }) else {
                throw Failure("Edits in one group must use separate files.")
            }
            paths.insert(key)
            guard try snapshot(edit.path) == (undo ? edit.written : edit.before) else { throw drift }
            if !undo {
                try checkRepairInputs(edit.repairInputs)
                for (path,digest) in edit.repairInputs {
                    let normalizedPath = try normalized(path)
                    if let prior = dependencies[normalizedPath], prior != digest { throw drift }
                    dependencies[normalizedPath] = digest
                }
            }
            return edit
        }
        guard !stopping else { throw stopped }

        var stages = [Staged](), folders = [(Directory, String, Directory)]()
        var installed = Set<String>(), finished = false
        defer {
            for item in stages {
                // An unresolved conflict must keep the displaced original.
                if !finished && installed.contains(item.id) { continue }
                if let held = finished ? item.start : item.end,
                   (try? snapshot(item.temp,in:item.dir)) == held {
                    _ = unlinkat(item.dir.fd,item.temp,0)
                }
            }
            if !finished {
                for (parent, name, child) in folders.reversed() where sameDirectory(child,at:parent.fd,name) {
                    _ = unlinkat(parent.fd,name,AT_REMOVEDIR)
                }
            }
        }
        for (id,edit) in zip(ids,plan) {
            guard !stopping else { throw stopped }
            let parent = (edit.path as NSString).deletingLastPathComponent
            guard let dir = try directory(parent, create:!undo, created:{ folders.append(($0,$1,$2)) }) else { throw drift }
            stages.append(try stage(id,edit,in:dir,undo:undo))
        }

        func checkFolder(_ item: Staged) throws {
            let parent = (item.change.path as NSString).deletingLastPathComponent
            guard sameDirectory(base,at:AT_FDCWD,root.path), let current = try directory(parent),
                  sameDirectory(item.dir,at:current.fd,".") else { throw drift }
        }
        func checkPair(_ item: Staged, moved: Bool) throws {
            try checkFolder(item)
            guard try snapshot(item.name,in:item.dir) == (moved ? item.end : item.start),
                  try snapshot(item.temp,in:item.dir) == (moved ? item.start : item.end) else { throw drift }
        }
        func checkGroup() throws {
            if stopping { throw stopped }
            var remaining = dependencies
            for item in stages {
                let moved = installed.contains(item.id)
                try checkPair(item,moved:moved)
                // A dependency on an earlier edit is now guarded by the exact
                // read-back above, including its new inode and permissions.
                if moved { remaining.removeValue(forKey:item.change.path) }
            }
            try checkRepairInputs(remaining)
            if stopping { throw stopped }
        }

        let order = undo ? Array(stages.reversed()) : stages
        do {
            try checkGroup()
            for item in order {
                try checkPair(item,moved:false)
                if stopping { throw stopped }
                try item.exchange()
                installed.insert(item.id)
                #if WORKSPACE_BATCH_TESTS
                batchDidMove?(item.change.path)
                #endif
                try checkGroup()
            }
        } catch {
            var conflicts = [String]()
            for item in order.reversed() where installed.contains(item.id) {
                do {
                    // Neither side of the exchange may have been changed by
                    // another writer. Never restore an unverified backup.
                    try checkPair(item,moved:true)
                    try item.exchange(reverse:true)
                    installed.remove(item.id)
                    guard try snapshot(item.name,in:item.dir) == item.start else { throw drift }
                } catch {
                    let temp = ((item.change.path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(item.temp)
                    conflicts.append(item.change.path + (item.start == nil ? "" : " (check " + temp + ")"))
                }
            }
            if !conflicts.isEmpty {
                throw Failure("Rollback incomplete. Inspect " + conflicts.joined(separator:", ") + " before retrying.")
            }
            throw error
        }
        finished = true
        let results = stages.map { item -> [String:Any] in
            var change = item.change
            if !undo { change.written = item.end }
            updateHistory(item.id,change,undo:undo)
            let digest = item.end.map { Data(SHA256.hash(data:$0.data)).base64EncodedString() } ?? ""
            return ["id":item.id,"path":change.path,"digest":digest,"applied":!undo,"verified":true,
                    "added":undo ? change.removed : change.added,"removed":undo ? change.added : change.removed]
        }
        var result: [String:Any] = ["results":results,"verified":true]
        if undoDirectory != nil {
            do { try saveUndo() }
            catch { result["undoWarning"] = undo ? "Undone. Could not update saved edit history." :
                        "Edited. Undo is only available in this session." }
        }
        return result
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
            if !undo { try checkRepairInputs(change.repairInputs) }
            let flags = expected == nil ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(parent.fd, temp, parent.fd, name, flags) == 0 else { throw Failure.io(path) }
        } else {
            guard try snapshot(path) == expected else { throw stale }
            guard unlinkat(parent.fd, name, 0) == 0 else { throw Failure.io(path) }
        }
        updateHistory(id,change,undo:undo)
        // Compare actual bytes after the rename, including long files. If another
        // writer intervened, report the uncertainty without automatically retrying.
        let verified = !undo && (try? snapshot(path)) == change.written
        var result: [String: Any] = ["id": id, "path": path, "applied": !undo, "verified": verified,
                "digest": verified ? Data(SHA256.hash(data:change.content)).base64EncodedString() : "",
                "added": undo ? change.removed : change.added,
                "removed": undo ? change.added : change.removed]
        if undoDirectory != nil {
            do { try saveUndo() }
            catch {
                // Never report a successful file operation as failed or encourage a second write.
                result["undoWarning"] = undo ? "Undone. Could not update saved edit history."
                                             : "Edited. Undo is only available in this session."
            }
        }
        return result
    }

    private func updateHistory(_ id: String, _ change: Change, undo: Bool) {
        if undo {
            applied.removeValue(forKey: id)
            undoOrder.removeAll { $0 == id }
        } else {
            pending.removeValue(forKey: id)
            applied = applied.filter { $0.value.path != change.path }
            undoOrder.removeAll { applied[$0] == nil }
            if undoOrder.count >= maxUndoCount { applied.removeValue(forKey: undoOrder.removeFirst()) }
            undoOrder.append(id)
            applied[id] = change
        }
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
    private func launch(_ tool: String, _ args: [String], seconds: Double, limit: Int,
                        trial: Directory? = nil, candidates: Bool = false) throws -> Result {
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
        try check(posix_spawn_file_actions_addfchdir_np(&actions, trial?.fd ?? base.fd))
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
        if trial != nil {
            env = ["PATH=/usr/bin:/bin", "LANG=en_US.UTF-8", "PYTHONNOUSERSITE=1"]
            #if REAL_QA
            if candidates { env.append("PYTHONPATH=" + FileManager.default.currentDirectoryPath + "/build/0919/deps") }
            #endif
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
