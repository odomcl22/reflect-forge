import Foundation
import Darwin

/// One optional, explicitly chosen Soup CLI. A run consumes a private snapshot
/// of the validated rows. No generated command or file path passes through a shell.
final class Training: @unchecked Sendable {
    private let lock = NSLock()
    private var active: TrainingRun?

    func inspect(_ config: [String: Any]) throws -> [String: Any] {
        try TrainingPlan(config).summary
    }

    func export(_ config: [String: Any]) throws -> [String: Any] {
        try TrainingPlan(config).write(config)
    }

    func run(_ config: [String: Any], onLog: @escaping (String) -> Void) async throws -> [String: Any] {
        let job = TrainingRun()
        try lock.withLock {
            guard active == nil else { throw TrainingFailure("A training job is already running.") }
            active = job
        }
        defer { lock.withLock { active = nil } }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try job.execute(config, onLog: onLog) })
                }
            }
        } onCancel: { job.cancel() }
    }

    func cancel() { lock.withLock { active }?.cancel() }
}

private struct TrainingFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct TrainingPlan {
    let model: URL
    let rank: Int
    let rows: Data
    let yaml: String
    let count: Int
    let preview: String

    var summary: [String: Any] {
        ["count": count, "preview": preview, "yaml": yaml, "format": "chatml"]
    }

    static func path(_ config: [String: Any], _ key: String) throws -> URL {
        guard let value = config[key] as? String, value.hasPrefix("/"), !value.contains("//"),
              value.rangeOfCharacter(from: .controlCharacters) == nil,
              !value.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw TrainingFailure("Choose an absolute local path for \(key).")
        }
        return URL(fileURLWithPath: value)
    }

    private static func parameter(_ config: [String: Any], _ key: String, _ fallback: Double,
                                  _ range: ClosedRange<Double>, whole: Bool = false) throws -> Double {
        guard let raw = config[key] else { return fallback }
        let n: Double?
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { n = number.doubleValue }
        else { n = (raw as? String).flatMap(Double.init) }
        guard let n, n.isFinite, range.contains(n), !whole || n.rounded() == n else {
            throw TrainingFailure("Choose \(key) from \(range.lowerBound) to \(range.upperBound)\(whole ? " in whole numbers" : "").")
        }
        return n
    }

    static func size(_ url: URL) -> Int64? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return info.st_size
    }

    static func metadata(_ url: URL) throws -> [String: Any] {
        guard let size = size(url), (2...4_194_304).contains(size),
              let dict = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw TrainingFailure("Missing or invalid \(url.lastPathComponent) in \(url.deletingLastPathComponent().path).")
        }
        return dict
    }

    // Inspect the bounded header only. Loading every base tensor here would
    // needlessly duplicate the largest allocation of the entire training run.
    static func checkWeights(_ url: URL, adapter: Bool = false) throws {
        let error = TrainingFailure("Incomplete or invalid \(url.lastPathComponent). Check the safetensors file.")
        guard let total = size(url), total > 10 else { throw error }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let prefix = try handle.read(upToCount: 8), prefix.count == 8 else { throw error }
        let length = prefix.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard (2...16_777_216).contains(length), length + 8 < UInt64(total),
              let data = try handle.read(upToCount: Int(length)), data.count == Int(length),
              let header = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw error }
        let payload = Int(total) - 8 - Int(length)
        var end = 0, hasA = false, hasB = false
        for (key, value) in header where key != "__metadata__" {
            guard let tensor = value as? [String: Any],
                  let offsets = tensor["data_offsets"] as? [Int], offsets.count == 2,
                  offsets[0] >= 0, offsets[0] <= offsets[1], offsets[1] <= payload else { throw error }
            end = max(end, offsets[1])
            if offsets[1] > offsets[0] {
                if key.lowercased().hasSuffix(".lora_a") { hasA = true }
                if key.lowercased().hasSuffix(".lora_b") { hasB = true }
            }
        }
        guard end == payload, !adapter || (hasA && hasB) else { throw error }
    }

    init(_ config: [String: Any], check: () throws -> Void = {}) throws {
        let epochs = Int(try Self.parameter(config, "epochs", 1, 1...20, whole: true))
        let rate = try Self.parameter(config, "rate", 0.0001, 0.000001...0.01)
        rank = Int(try Self.parameter(config, "rank", 8, 1...64, whole: true))
        let base = try Self.path(config, "model")
        model = base
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else {
            throw TrainingFailure("Choose a local MLX model folder containing config.json and model weights.")
        }
        let metadata = try Self.metadata(base.appendingPathComponent("config.json"))
        guard let type = metadata["model_type"] as? String, !type.isEmpty, metadata["model_file"] == nil else {
            throw TrainingFailure("Select a text model with a built-in MLX architecture and a model_type in config.json.")
        }
        guard ["tokenizer.json", "tokenizer.model", "spiece.model"].contains(where: {
            (Self.size(base.appendingPathComponent($0)) ?? 0) > 0
        }) else { throw TrainingFailure("The selected model needs its local tokenizer files.") }
        let weights = names.filter { $0.hasPrefix("model") && $0.hasSuffix(".safetensors") }
        guard !weights.isEmpty else { throw TrainingFailure("Select an MLX base with model*.safetensors weights. GGUF files are for inference.") }
        for file in weights {
            try check()
            try Self.checkWeights(base.appendingPathComponent(file))
        }
        if names.contains("model.safetensors.index.json") {
            let index = try Self.metadata(base.appendingPathComponent("model.safetensors.index.json"))
            guard let map = index["weight_map"] as? [String: String], !map.isEmpty,
                  Set(map.values).isSubset(of: Set(weights)) else {
                throw TrainingFailure("A model shard is missing or the safetensors index is invalid.")
            }
        }
        let quant = (metadata["quantization"] ?? metadata["quantization_config"]) as? [String: Any]
        let quantization: String
        if let quant {
            guard let bits = quant["bits"] as? Int, [4, 8].contains(bits), quant["quant_method"] == nil else {
                throw TrainingFailure("Choose a dense or MLX-prequantized 4-bit or 8-bit model.")
            }
            quantization = "\(bits)bit"
        } else { quantization = "none" }
        let maxLength = min(512, metadata["max_position_embeddings"] as? Int ?? 512)
        guard maxLength >= 64 else { throw TrainingFailure("Soup requires a context length of at least 64 tokens.") }
        let file = try Self.path(config, "data")
        guard file.pathExtension.lowercased() == "jsonl", let size = Self.size(file), (1...67_108_864).contains(size) else {
            throw TrainingFailure("Choose a nonempty local .jsonl file up to 64 MiB.")
        }
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        guard let input = try source.read(upToCount: Int(size) + 1), input.count == size else {
            throw TrainingFailure("The dataset size changed during import. Try again after saving it.")
        }
        var encoded = Data(), first = "", n = 0
        // Walk one line at a time to avoid an unbounded array of empty slices.
        var cursor = input.startIndex, lineNumber = 0
        while cursor < input.endIndex {
            if lineNumber.isMultiple(of: 512) { try check() }
            let end = input[cursor...].firstIndex(of: 10) ?? input.endIndex
            let line = input[cursor..<end]
            cursor = end + 1
            lineNumber += 1
            if line.allSatisfy({ $0 == 13 || $0 == 32 || $0 == 9 }) { continue }
            let failure = TrainingFailure("Line \(lineNumber) needs a valid text chat ending in an assistant answer, an instruction/output pair, or a prompt/completion pair.")
            guard line.count <= 1_048_576 else { throw TrainingFailure("Line \(lineNumber) exceeds 1 MiB.") }
            guard n < 100_000 else { throw TrainingFailure("Use a smaller dataset of up to 100,000 examples.") }
            guard let raw = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let messages = Self.chat(raw) else { throw failure }
            var expected = "user"
            for (i, item) in messages.enumerated() {
                guard let role = item["role"], let content = item["content"],
                      !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw failure }
                if i == 0 && role == "system" { continue }
                guard role == expected else { throw failure }
                expected = role == "user" ? "assistant" : "user"
            }
            guard messages.last?["role"] == "assistant" else { throw failure }
            if n == 0 {
                first = String(messages.map { ($0["role"] ?? "") + " › " + ($0["content"] ?? "") }
                    .joined(separator: "\n").prefix(1600))
            }
            let data = try JSONSerialization.data(withJSONObject: ["messages": messages], options: [.sortedKeys, .withoutEscapingSlashes])
            encoded.append(data)
            encoded.append(10)
            n += 1
        }
        guard n > 0 else { throw TrainingFailure("Add at least one complete training example.") }
        rows = encoded
        count = n
        preview = first
        // JSON strings are also safely quoted YAML scalars. Avoid interpolating
        // unquoted paths or locale-formatted decimals into a user-visible recipe.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let quoted = String(decoding: try encoder.encode(base.path), as: UTF8.self)
        yaml = """
        base: \(quoted)
        backend: mlx
        task: sft
        data:
          train: ./train.jsonl
          format: chatml
          val_split: 0
          max_length: \(maxLength)
          train_on_responses_only: true
        training:
          epochs: \(epochs)
          lr: \(rate)
          batch_size: 1
          gradient_accumulation_steps: 1
          logging_steps: 1
          quantization: \(quantization)
          lora:
            r: \(rank)
            alpha: \(2 * rank)
        output: ./output

        """
    }

    private static func chat(_ row: [String: Any]) -> [[String: String]]? {
        if let turns = row["messages"] as? [[String: Any]] {
            var out = [[String: String]]()
            for turn in turns {
                guard let role = turn["role"] as? String, let text = turn["content"] as? String else { return nil }
                out.append(["role": role, "content": text])
            }
            return out
        }
        if let instruction = row["instruction"] as? String, let output = row["output"] as? String {
            guard row["input"] == nil || row["input"] is String else { return nil }
            let input = row["input"] as? String ?? ""
            return [["role": "user", "content": instruction + (input.isEmpty ? "" : "\n" + input)],
                    ["role": "assistant", "content": output]]
        }
        if let prompt = row["prompt"] as? String, let reply = row["completion"] as? String {
            return [["role": "user", "content": prompt], ["role": "assistant", "content": reply]]
        }
        return nil
    }

    func write(_ config: [String: Any]) throws -> [String: Any] {
        let root = try Self.path(config, "output").resolvingSymlinksInPath()
        let base = model.resolvingSymlinksInPath().path
        guard root.path != base, !root.path.hasPrefix(base + "/"),
              (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            throw TrainingFailure("Choose an existing output folder outside the base model.")
        }
        let directory = root.appendingPathComponent("Reflect-\(UUID().uuidString.prefix(12))", isDirectory: true)
        let recipe = directory.appendingPathComponent("soup.yaml")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        try rows.write(to: directory.appendingPathComponent("train.jsonl"), options: .withoutOverwriting)
        try Data(yaml.utf8).write(to: recipe, options: .withoutOverwriting)
        return summary.merging(["directory": directory.path, "recipe": recipe.path]) { _, value in value }
    }
}

private final class TrainingRun: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private var cancelled = false

    func cancel() {
        lock.withLock {
            cancelled = true
            guard process.isRunning else { return }
            process.terminate()
            for _ in 0..<40 where process.isRunning { usleep(10_000) }
            if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    func execute(_ config: [String: Any], onLog: @escaping (String) -> Void) throws -> [String: Any] {
        try check()
        let executable = try TrainingPlan.path(config, "executable")
        guard executable.lastPathComponent == "soup", TrainingPlan.size(executable) != nil,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw TrainingFailure("Choose the trusted soup executable from a soup-cli[mlx] environment.")
        }
        let plan = try TrainingPlan(config, check: check)
        try check()
        var result = try plan.write(config)
        guard let directory = result["directory"] as? String else { throw TrainingFailure("Missing run folder.") }
        let job = URL(fileURLWithPath: directory, isDirectory: true)
        let home = job.appendingPathComponent(".home", isDirectory: true)
        let tmp = job.appendingPathComponent(".tmp", isDirectory: true)
        for url in [home, tmp] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let pipe = Pipe()
        let reader = pipe.fileHandleForReading
        let fd = reader.fileDescriptor
        defer { try? reader.close() }
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else {
            throw TrainingFailure("Could not prepare the training log.")
        }
        // Never inherit API keys, Python search paths, or tracker settings.
        // These flags request offline operation. The user must still trust the CLI.
        let env = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path, "TMPDIR": tmp.path,
            "PYTHONNOUSERSITE": "1", "PYTHONUNBUFFERED": "1", "PYTHONDONTWRITEBYTECODE": "1",
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1",
            "SOUP_TELEMETRY": "0", "WANDB_MODE": "disabled", "HF_HUB_DISABLE_TELEMETRY": "1",
            "HF_HUB_OFFLINE": "1", "HF_DATASETS_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
            "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1", "TOKENIZERS_PARALLELISM": "false"
        ]
        onLog("Job folder: \(directory)\n")
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            process.executableURL = executable
            process.arguments = ["train", "--config", "soup.yaml", "--yes"]
            process.currentDirectoryURL = job
            process.environment = env
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
        }
        defer { if process.isRunning { cancel() } }
        let tail = try collect(fd, onLog: onLog)
        process.waitUntilExit()
        try check()
        guard process.terminationStatus == 0, process.terminationReason == .exit else {
            throw TrainingFailure("Soup stopped with status \(process.terminationStatus).\n" + String(tail.suffix(800)))
        }
        let output = job.appendingPathComponent("output")
        let metadata = output.appendingPathComponent("adapter_config.json")
        let weights = output.appendingPathComponent("adapters.safetensors")
        for url in [output, metadata, weights] {
            guard url.resolvingSymlinksInPath().path == url.path else {
                throw TrainingFailure("Soup output must stay inside the new job folder.")
            }
        }
        let adapter = try TrainingPlan.metadata(metadata)
        guard adapter["fine_tune_type"] as? String == "lora",
              let params = adapter["lora_parameters"] as? [String: Any],
              params["rank"] as? Int == plan.rank else {
            throw TrainingFailure("Soup exited without a matching MLX LoRA adapter. Check the log and selected version.")
        }
        try TrainingPlan.checkWeights(weights, adapter: true)
        try check()
        result["adapter"] = output.path
        result["weights"] = weights.path
        return result
    }

    private func collect(_ fd: Int32, onLog: (String) -> Void) throws -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var pending = Data(), tail = Data()
        var budget = 2_097_152
        while true {
            try check()
            let length = read(fd, &buffer, buffer.count)
            if length > 0 {
                tail.append(contentsOf: buffer.prefix(length))
                if tail.count > 4096 { tail.removeFirst(tail.count - 4096) }
                guard budget > 0 else { continue }
                pending.append(contentsOf: buffer.prefix(min(length, budget)))
                budget -= min(length, budget)
                // Keep split UTF-8 scalars for the next pipe read.
                var end = pending.endIndex
                if let last = pending.lastIndex(where: { $0 & 0xc0 != 0x80 }) {
                    let lead = pending[last]
                    let width = lead < 0xc0 ? 1 : lead < 0xe0 ? 2 : lead < 0xf0 ? 3 : 4
                    if pending.endIndex - last < width { end = last }
                }
                if end > pending.startIndex {
                    onLog(String(decoding: pending[..<end], as: UTF8.self))
                    pending.removeSubrange(..<end)
                }
                if budget == 0 { onLog("\nLog shortened at 2 MiB. Training continues.\n") }
            } else {
                if length < 0 && errno == EINTR { continue }
                if length < 0 && errno != EAGAIN {
                    throw TrainingFailure("Could not read the training log.")
                }
                if !process.isRunning { break }
                usleep(30_000)
            }
        }
        if !pending.isEmpty { onLog(String(decoding: pending, as: UTF8.self)) }
        return String(decoding: tail, as: UTF8.self)
    }
}
