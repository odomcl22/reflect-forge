import Foundation

/// Fixture-only checks. No actual model, MLX installation, or network required.
@main struct TrainingTests {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ detail: String) { errorDescription = detail }
    }

    static func check(_ condition: Bool, line: Int = #line) throws {
        if !condition { throw Failure("Training assertion at line \(line)") }
    }

    static func rejects(_ part: String, _ action: () async throws -> Void, line: Int = #line) async throws {
        do { try await action() }
        catch {
            if error.localizedDescription.contains(part) { return }
            throw Failure("Line \(line), got \(error.localizedDescription)")
        }
        throw Failure("Expected refusal at line \(line)")
    }

    static func makeWeights(_ keys: [String]) throws -> Data {
        var tensors = [String: Any]()
        for (i, key) in keys.enumerated() {
            tensors[key] = ["dtype": "F32", "shape": [1], "data_offsets": [4*i, 4*(i+1)]]
        }
        var json = try JSONSerialization.data(withJSONObject: tensors)
        while json.count % 8 != 0 { json.append(32) }
        var length = UInt64(json.count).littleEndian
        return withUnsafeBytes(of: &length) { Data($0) } + json + Data(count: 4*keys.count)
    }

    static func test() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Reflect Training " + UUID().uuidString)
        let base = root.appendingPathComponent("model \"one\" #local")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let configFile = base.appendingPathComponent("config.json")
        let weights = base.appendingPathComponent("model.safetensors")
        let data = root.appendingPathComponent("examples.jsonl")
        let executable = root.appendingPathComponent("soup")
        let trainer = Training()
        var cfg: [String: Any] = [
            "model": base.path, "data": data.path, "output": root.path,
            "epochs": 2, "rank": 4, "rate": 0.0001, "executable": executable.path
        ]
        func save(_ string: String, _ url: URL) throws { try Data(string.utf8).write(to: url) }
        func stub(_ body: String) throws {
            try save("#!/bin/sh\nset -eu\n" + body + "\n", executable)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }

        try await rejects("config.json") { _ = try trainer.inspect(cfg) }
        try save(#"{"model_type":"llama","max_position_embeddings":256}"#, configFile)
        try save("{}", base.appendingPathComponent("tokenizer.json"))
        try await rejects("model*.safetensors") { _ = try trainer.inspect(cfg) }
        try save("truncated", weights)
        try await rejects("Incomplete") { _ = try trainer.inspect(cfg) }
        try makeWeights(["layers.0.self_attn.q_proj.weight"]).write(to: weights)

        let original = """
        {"messages":[{"role":"system","content":"Keep it short."},{"role":"user","content":"Hi"},{"role":"assistant","content":"Hello"}]}

        {"prompt":"Colour?","completion":"Indigo"}
        {"instruction":"Say hello","input":"François","output":"Bonjour François"}
        """
        try save(original, data)
        let inspect = try trainer.inspect(cfg)
        try check(inspect["count"] as? Int == 3)
        try check((inspect["preview"] as? String)?.contains("Hello") == true)
        let yaml = inspect["yaml"] as! String
        try check(yaml.contains("max_length: 256") && yaml.contains("quantization: none"))
        try check(yaml.contains(#"model \"one\" #local"#) && yaml.contains("r: 4") && yaml.contains("epochs: 2"))
        try check(!fm.fileExists(atPath: executable.path))
        try save(#"{"model_type":"qwen2","quantization":{"group_size":64,"bits":4}}"#, configFile)
        try check((try trainer.inspect(cfg)["yaml"] as? String)?.contains("quantization: 4bit") == true)
        for (field, value) in [("epochs", 0.0), ("epochs", 1.2), ("rank", 0.0), ("rank", 128.0), ("rate", Double.nan)] {
            var bad = cfg
            bad[field] = value
            try await rejects(field) { _ = try trainer.inspect(bad) }
        }
        var bad = cfg
        bad["data"] = "https://example.invalid/train.jsonl"
        try await rejects("absolute local") { _ = try trainer.inspect(bad) }
        bad["data"] = data.path
        bad["output"] = base.path
        try await rejects("outside") { _ = try trainer.export(bad) }
        for row in ["[]", "{", #"{"messages":[{"role":"assistant","content":"Hi"}]}"#, #"{"prompt":"Hello","completion":""}"#] {
            try save(original + "\n" + row, data)
            try await rejects("Line 5") { _ = try trainer.inspect(cfg) }
        }
        try save(original, data)
        let first = try trainer.export(cfg)
        let second = try trainer.export(cfg)
        try check(first["directory"] as? String != second["directory"] as? String)
        let dir = URL(fileURLWithPath: first["directory"] as! String)
        let copy = try String(contentsOf: dir.appendingPathComponent("train.jsonl"), encoding: .utf8)
        try check(copy.split(separator: "\n").count == 3 && copy.contains("François") && !copy.contains("instruction"))
        try check(try String(contentsOf: data, encoding: .utf8) == original)
        try check(try String(contentsOfFile: first["recipe"] as! String, encoding: .utf8) == first["yaml"] as? String)
        try check((try fm.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) == 0o700)
        print("PASS  Training validation, 4-bit recipe, private independent exports and chat normalization")

        let fake = root.appendingPathComponent("fixture.safetensors")
        try makeWeights(["model.layers.0.q_proj.lora_a", "model.layers.0.q_proj.lora_b"]).write(to: fake)
        try stub("""
        test "$*" = "train --config soup.yaml --yes"
        test -e train.jsonl && test -e soup.yaml
        test "$SOUP_TELEMETRY" = "0"
        test "$HF_HUB_OFFLINE" = "1"
        test -z "${HF_TOKEN:-}"
        test -d "$HOME" && test -d "$TMPDIR"
        echo "Training started"
        echo "Fixture finished" >&2
        mkdir output
        cp ../fixture.safetensors output/adapters.safetensors
        echo '{"fine_tune_type":"lora","lora_parameters":{"rank":4}}' > output/adapter_config.json
        """)
        var log = ""
        let result = try await trainer.run(cfg) { log += $0 }
        try check(log.contains("Training started") && log.contains("Fixture finished"))
        try check(fm.fileExists(atPath: result["weights"] as! String))
        try check((result["adapter"] as? String)?.hasSuffix("/output") == true)
        try stub("exit 0")
        try await rejects("adapter_config.json") { _ = try await trainer.run(cfg) { _ in } }
        try stub("echo 'Model unsupported' >&2\nexit 23")
        try await rejects("Model unsupported") { _ = try await trainer.run(cfg) { _ in } }
        try stub("echo ready\nexec /bin/sleep 20")
        let started = Date()
        do {
            _ = try await trainer.run(cfg) { text in if text.contains("ready") { trainer.cancel() } }
            throw Failure("Expected cancelled training")
        } catch is CancellationError {}
        try check(Date().timeIntervalSince(started) < 3)
        cfg["executable"] = "/bin/sh"
        try await rejects("soup executable") { _ = try await trainer.run(cfg) { _ in } }
        print("PASS  Soup fixture, CLI arguments, logs, cancellation, errors and adapter checks")
    }

    static func main() async {
        do { try await test() }
        catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
    }
}
