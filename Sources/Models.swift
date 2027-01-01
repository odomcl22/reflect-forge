import Foundation
import Darwin

/// A draft is a single, bounded internal answer. Values are set locally and
/// never taken from a model reply, repository or saved session.
struct DraftBudget: Sendable {
    static let coding = DraftBudget(seconds: 240, scalars: 1600, tokens: 160)
    let seconds: Double
    let scalars: Int
    let tokens: Int

    enum Limit: LocalizedError {
        case time, response
        var errorDescription: String? {
            switch self {
            case .time: return "Reached the draft time limit. Request a shorter answer."
            case .response: return "Reached the draft response limit. Request a smaller step."
            }
        }
    }

    var deadline: ContinuousClock.Instant { .now.advanced(by: .seconds(seconds)) }

    // Leave unstructured and ordinary conversations unchanged.
    func constrain(_ body: inout [String:Any], ollama: Bool) {
        if ollama { body["options"] = ["num_predict":tokens] }
        else { body["max_tokens"] = tokens }
    }
}

/// Local, text-only inference. The harness owns the tool protocol, so even a
/// model without native function calling can take part in an agent run.
final class Models: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [UUID: ModelRun] = [:]

    func cancel() {
        for run in lock.withLock({ Array(active.values) }) { run.cancel() }
    }

    private func perform<T>(draft: DraftBudget? = nil, _ work: (ModelRun) async throws -> T) async throws -> T {
        let id = UUID(), run = ModelRun(draft: draft)
        let alarm = run.arm()
        defer { alarm?.cancel() }
        lock.withLock { active[id] = run }
        defer { lock.withLock { active[id] = nil } }
        return try await withTaskCancellationHandler {
            do {
                try run.check()
                let result = try await work(run)
                try run.check()
                return result
            } catch {
                try run.check()
                if let error = error as? URLError {
                    if error.code == .cancelled { throw CancellationError() }
                    if draft != nil && error.code == .timedOut {throw DraftBudget.Limit.time}
                    throw ModelFailure("Check that your local model server is running and its address is correct. \(error.localizedDescription)")
                }
                throw error
            }
        } onCancel: { run.cancel() }
    }

    func list(_ config: [String: Any]) async throws -> [String] {
        if config["kind"] as? String == "bonsai" {
            let choices=BonsaiInstallation.available(config["endpoint"] as? String ?? "")
            guard !choices.isEmpty else {throw ModelFailure("No complete V17–V22 checkpoint. Select the Bonsai-2.5 folder.")}
            return choices
        }
        let target = try ModelTarget(config)
        if let file = target.executable {
            // Selecting a bridge must never execute it.
            return [target.model.isEmpty ? file.lastPathComponent : target.model]
        }
        return try await perform { run in
            var body = Data()
            try await run.fetch(target.request()) { line in
                body.append(line)
                body.append(10)
                return true
            }
            let json = try parseModelObject(body)
            let items = json[target.ollama ? "models" : "data"] as? [[String: Any]]
            guard let items else { throw ModelFailure("Unexpected model list. Check the server type and base URL.") }
            var seen = Set<String>()
            return items.compactMap { item -> String? in
                let name = (item[target.ollama ? "name" : "id"] ?? item["model"]) as? String
                guard let name, !name.isEmpty, seen.insert(name).inserted else { return nil }
                return name
            }
        }
    }

    @discardableResult
    func chat(_ config: [String: Any], messages: [[String: String]], resuming: (prefix: Data, blocks: Int)? = nil, onToken: @escaping (String) -> Void) async throws -> String {
        try await chat(config, messages:messages, resuming:resuming, onTiming:nil, onToken:onToken)
    }

    // One callback per request, including cancellations and failures. A local
    // collector keeps concurrent requests and different projects independent.
    @discardableResult
    func chat(_ config: [String: Any], messages: [[String: String]], resuming: (prefix: Data, blocks: Int)? = nil,
              draft: DraftBudget? = nil, onTiming: (([String:Int]) -> Void)?, onToken: @escaping (String) -> Void) async throws -> String {
        let timing = onTiming == nil ? nil : ModelTiming()
        var failed = true
        defer { if let timing { onTiming?(timing.report(failed:failed)) } }
        let result = try await generate(config, messages:messages, resuming:resuming, timing:timing, draft:draft) { piece in
            timing?.firstOutput()
            onToken(piece)
        }
        failed = false
        return result
    }

    private func generate(_ config: [String: Any], messages: [[String: String]], resuming: (prefix: Data, blocks: Int)?,
                          timing: ModelTiming?, draft: DraftBudget?, onToken: @escaping (String) -> Void) async throws -> String {
        if config["kind"] as? String == "bonsai" {
            let kit=try BonsaiInstallation(config["endpoint"] as? String ?? "", config["model"] as? String ?? "")
            let prompt=try BonsaiInstallation.prompt(messages)
            let continuationPrefix=resuming?.prefix ?? Data(), done=resuming?.blocks ?? 0
            guard let prefix=String(data:continuationPrefix,encoding:.utf8), !prefix.contains("<|"), !prefix.utf8.contains(0),
                  (0..<8).contains(done),prefix.isEmpty == (done==0),prompt.count+continuationPrefix.count<=65535 else{
                throw ModelFailure("Bonsai input is too large or contains invalid continuation text.")
            }
            return try await perform(draft:draft) { run in
                let reply=ModelReply(onToken, draft:draft)
                if !prefix.isEmpty {try reply.add(prefix);timing?.ignoreRestoredOutput()}
                try await run.cli(kit.file,data:prompt+continuationPrefix,reply:reply,bonsai:kit,done:done,timing:timing)
                return try reply.finish()
            }
        }
        let target = try ModelTarget(config)
        guard !target.model.isEmpty || target.executable != nil else { throw ModelFailure("Choose a model first.") }
        return try await perform(draft:draft) { run in
            let reply = ModelReply(onToken, draft:draft)
            let input: [String: Any] = ["model": target.model, "messages": messages]
            if let file = target.executable {
                let data = try JSONSerialization.data(withJSONObject: input) + Data([10])
                try await run.cli(file, data: data, reply: reply)
            } else {
                let stream = ModelStream(reply: reply, ollama: target.ollama, timing: timing, draft: draft != nil)
                var body = input
                draft?.constrain(&body, ollama:target.ollama)
                body["stream"] = true
                do {
                    try await run.fetch(target.request(body), stream: stream) { try stream.line($0) }
                } catch let error as ModelFailure where error.streamingUnsupported {
                    // Some local bridges accept the chat schema but reject streaming.
                    body["stream"] = false
                    try await run.fetch(target.request(body), stream: stream) { try stream.line($0) }
                }
                try stream.finish()
            }
            return try reply.finish()
        }
    }
}

// Mutated serially by one request. Stream/bridge processing finishes before
// the parent task reads the report. Keep only allowlisted numeric counters.
private final class ModelTiming: @unchecked Sendable {
    private let start = DispatchTime.now().uptimeNanoseconds
    private var first: Int?
    private var blocks = 0, measured = 0
    private var metrics: [String:Int] = [:]

    private var elapsedNS: Int { Int(DispatchTime.now().uptimeNanoseconds - start) }
    private func milliseconds(_ ns: Int) -> Int { (ns + 500_000) / 1_000_000 }
    func firstOutput() { if first == nil { first = milliseconds(elapsedNS) } }
    func ignoreRestoredOutput() { first = nil }
    func bonsaiLaunch() { blocks += 1 }

    func bonsaiReport(_ log: String) {
        // Each instrumented Bonsai client writes one final record per process. A missing record
        // makes the entire split unavailable, never a partial sum.
        let rows = log.split(separator:"\n").filter { $0.hasPrefix("FORGE_TIMING ") }
        guard rows.count == 1 else { return }
        let fields = rows[0].split(separator:" ").dropFirst()
        let values = fields.compactMap { Int($0) }
        guard fields.count == 5, values.count == 5,
              values.prefix(3).allSatisfy({ (0...7_200_000_000).contains($0) }),
              (1...8192).contains(values[3]), (0...512).contains(values[4]) else {return}
        for (key,us) in zip(["loadMS","promptMS","generateMS"],values) {
            metrics[key,default:0] += us * 1000
        }
        metrics["promptTokens",default:0] += values[3]
        metrics["generatedTokens",default:0] += values[4]
        measured += 1
    }

    func ollamaReport(_ json: [String:Any]) {
        // Ollama /api/chat sends durations in nanoseconds on the final
        // object. Never infer a phase from time to first visible output.
        let names = ["load_duration":"loadMS","prompt_eval_duration":"promptMS",
                     "eval_duration":"generateMS","total_duration":"engineMS",
                     "prompt_eval_count":"promptTokens","eval_count":"generatedTokens"]
        for (name,key) in names {
            guard let n = json[name] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let value = n as? Int, value >= 0,
                  value <= (key.hasSuffix("MS") ? 600_000_000_000 : 16_777_216) else {continue}
            metrics[key] = value
        }
    }

    func report(failed: Bool) -> [String:Int] {
        let wall = elapsedNS
        var result = ["wallMS":milliseconds(wall)]
        if failed { result["failed"] = 1 }
        if let first { result["firstTokenMS"] = first }
        if blocks > 0 { result["blocks"] = blocks }
        guard measured == blocks else { return result }
        for (key,value) in metrics {
            if key.hasSuffix("MS") {
                if value <= wall + 100_000_000 { result[key] = milliseconds(value) }
            } else {
                result[key] = value
            }
        }
        return result
    }
}

// The desktop app uses its own version-matched CPU clients. Standalone test
// drivers can use fixture executables. Discovery never runs a client.
struct BonsaiInstallation {
    static let versions = ["V21 Compass","V22 Contour","V20 Balance","V19 Circuit","V18 Lattice","V17 Trellis"]
    let file:URL
    let checkpoint:URL
    let environment:[String:String]
    let name:String
    static func available(_ path:String) -> [String] {
        versions.filter { (try? Self(path,$0)) != nil }
    }
    init(_ path:String,_ choice:String) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0), Self.versions.contains(choice) else {
            throw ModelFailure("Choose a Bonsai-2.5 folder and a supported checkpoint.")
        }
        name=choice
        let version=String(choice.prefix(3)).lowercased()
        let root=URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath()
        let folder=root.appendingPathComponent(version)
        #if RELEASE || QA
        let bundled=Bundle.main.resourceURL?.appendingPathComponent("Bonsai/"+version+"/bin/text")
        guard let bundled else {throw ModelFailure("Missing built-in Bonsai client.")}
        file=bundled
        #elseif REAL_QA
        // The standalone trial must run the exact client shipped in this build.
        file=URL(fileURLWithPath:FileManager.default.currentDirectoryPath,isDirectory:true)
            .appendingPathComponent("build/Reflect Forge.app/Contents/Resources/Bonsai/"+version+"/bin/text")
        #else
        file=folder.appendingPathComponent("bin/text").resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path+"/") else {throw ModelFailure("Bonsai client outside installation.")}
        #endif
        let label="Bonsai-"+choice.replacingOccurrences(of:" ",with:"-")+".b"+version.dropFirst()
        checkpoint=folder.appendingPathComponent("models/"+label).resolvingSymlinksInPath()
        let manifest=folder.appendingPathComponent("reports/build.json").resolvingSymlinksInPath()
        let fm=FileManager.default
        guard [checkpoint,manifest].allSatisfy({$0.path.hasPrefix(root.path+"/")}),
              fm.isExecutableFile(atPath:file.path),fm.isReadableFile(atPath:checkpoint.path),
              let info=try? fm.attributesOfItem(atPath:checkpoint.path), info[.type] as? FileAttributeType == .typeRegular,
              let size=info[.size] as? Int, size==5_450_437_280,
              let meta=try? fm.attributesOfItem(atPath:manifest.path), meta[.type] as? FileAttributeType == .typeRegular,
              (meta[.size] as? Int ?? Int.max)<2_000_000,
              let data=try? Data(contentsOf:manifest),
              let doc=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              doc["file"] as? String==label,doc["name"] as? String=="Bonsai 2.5 "+choice,
              doc["bytes"] as? Int==size,let output=doc["output_offset"] as? Int,
              let blocks=doc["block_offsets"] as? [Int],blocks.count==64,
              output>0,output<size,blocks.allSatisfy({$0>0 && $0<size}),
              zip(blocks,blocks.dropFirst()).allSatisfy({$0 < $1}) else {
            throw ModelFailure("Missing or incomplete Bonsai "+choice+". Choose the Bonsai-2.5 folder containing the weights and build report.")
        }
        environment=["BONSAI_STREAM":"1","BONSAI_STREAM_BLOCKS":blocks.map(String.init).joined(separator:","),
            "BONSAI_STREAM_OUTPUT":String(output),"BONSAI_STREAM_BYTES":String(size),
            "V11_GPU":"0","V10_PLAIN":"1","V13_PROGRESS":"1","V13_LOOP_GUARD":"1","V14_BUDGET":"0"]
    }
    static func prompt(_ messages:[[String:String]]) throws -> Data {
        var s=""
        for item in messages {
            guard let role=item["role"],["system","user","assistant"].contains(role),
                  let content=item["content"],!content.utf8.contains(0),!content.contains("<|") else {
                throw ModelFailure("Invalid message or reserved Bonsai chat delimiter.")
            }
            s += "<|im_start|>"+role+"\n"+content+"<|im_end|>\n"
        }
        guard !s.isEmpty else{throw ModelFailure("Enter a message first.")}
        return Data((s+"<|im_start|>assistant\n<think>\n\n</think>\n\n").utf8)
    }
}

private struct ModelFailure: LocalizedError {
    let errorDescription: String?
    let streamingUnsupported: Bool
    init(_ message: String, streamingUnsupported: Bool = false) {
        self.errorDescription = message
        self.streamingUnsupported = streamingUnsupported
    }
}

private struct ModelTarget {
    let model: String
    let executable: URL?
    let base: URL?
    let ollama: Bool
    private let key: String

    init(_ config: [String: Any]) throws {
        func value(_ key: String) -> String {
            (config[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let kind = value("kind"), address = value("endpoint")
        model = value("model")
        ollama = kind == "ollama"
        if kind == "cli" {
            var directory: ObjCBool = false
            let files = FileManager.default
            guard address.hasPrefix("/"), !address.utf8.contains(0),
                  files.fileExists(atPath: address, isDirectory: &directory),
                  !directory.boolValue, files.isExecutableFile(atPath: address) else {
                throw ModelFailure("Select a trusted, executable local adapter using its full path.")
            }
            executable = URL(fileURLWithPath: address)
            base = nil
            key = ""
            return
        }

        guard kind == "openai" || kind == "llama" || ollama else { throw ModelFailure("Select a supported local provider.") }
        guard var parts = URLComponents(string: address),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host?.lowercased(),
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 80),
              !address.contains("\\"), !address.contains("%"),
              address.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw ModelFailure("Use a local HTTP or HTTPS base URL at 127.0.0.1, localhost or [::1].")
        }
        if host == "localhost" { parts.host = "127.0.0.1" }
        guard var url = parts.url else { throw ModelFailure("Invalid local model address.") }
        if ollama {
            if url.lastPathComponent != "api" { url.appendPathComponent("api") }
        } else if url.path.isEmpty || url.path == "/" {
            url.appendPathComponent("v1")
        }
        base = url
        executable = nil
        key = value("key")
        guard key.rangeOfCharacter(from: .controlCharacters) == nil else { throw ModelFailure("Invalid model key.") }
    }

    func request(_ body: [String: Any]? = nil) throws -> URLRequest {
        guard let base else { throw ModelFailure("Missing server endpoint.") }
        let path = body == nil ? (ollama ? "tags" : "models") : (ollama ? "chat" : "chat/completions")
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: body == nil ? 10 : 180)
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

private final class ModelRun: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var current: URLSessionTask?
    private let draft: DraftBudget?
    private let deadline: ContinuousClock.Instant?

    init(draft: DraftBudget?) {
        self.draft = draft
        self.deadline = draft?.deadline
    }

    // This alarm can only cancel its own HTTP request. Even a delayed
    // callback cannot interrupt another request using the same model.
    func arm() -> Task<Void,Never>? {
        guard let deadline else {return nil}
        return Task.detached { [weak self] in
            do {try await Task.sleep(until:deadline,clock:.continuous)}
            catch {return}
            self?.cancel()
        }
    }

    // Register the task before it sends a request. A concurrent cancel() never
    // invalidates a session that is still being asked to create its task.
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let cancelled = lock.withLock { current = task; return stopped }
        if cancelled { task.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func cancel() {
        let task = lock.withLock { stopped = true; return current }
        task?.cancel()
    }

    func check() throws {
        if let deadline, ContinuousClock.now >= deadline {throw DraftBudget.Limit.time}
        if lock.withLock({ stopped }) { throw CancellationError() }
    }

    // A fresh ephemeral session keeps model keys, cookies and caches isolated.
    func fetch(_ request: URLRequest, stream: ModelStream? = nil, process: (Data) throws -> Bool) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = request.httpBody == nil ? 15 : 600
        config.connectionProxyDictionary = [
            "HTTPEnable": false, "HTTPSEnable": false, "SOCKSEnable": false,
            "ProxyAutoConfigEnable": false, "ProxyAutoDiscoveryEnable": false
        ]
        let client = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer {
            lock.withLock { current = nil }
            client.invalidateAndCancel()
        }
        try check()
        let (bytes, response) = try await client.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ModelFailure("No HTTP response.") }
        let status = http.statusCode
        if (300...399).contains(status) {
            throw ModelFailure("The server redirected this request. Enter its direct loopback address.")
        }
        if !(200...299).contains(status) {
            var body = Data()
            for try await byte in bytes.prefix(4096) { body.append(byte) }
            let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            let detail = modelError(object) ?? String(decoding: body.prefix(320), as: UTF8.self)
            let retry = [400, 422, 501].contains(status) && detail.lowercased().contains("stream")
            throw ModelFailure("Model server returned HTTP \(status). \(detail.prefix(320))", streamingUnsupported: retry)
        }
        stream?.open(http.mimeType)
        var line = Data(), count = 0
        do {
            for try await byte in bytes {
                count += 1
                if count > 16 * 1024 * 1024 { throw ModelFailure("Model response exceeded 16 MB.") }
                if byte == 10 {
                    try check()
                    if !line.isEmpty, try !process(line) { return }
                    line.removeAll(keepingCapacity: true)
                } else {
                    line.append(byte)
                }
            }
        } catch let error as URLError where stream != nil && error.code == .networkConnectionLost {
            throw ModelFailure(ModelStream.interrupted)
        }
        if !line.isEmpty { _ = try process(line) }
    }
}

private func modelError(_ json: [String: Any]?) -> String? {
    let error = json?["error"]
    return (error as? [String: Any])?["message"] as? String ?? error as? String ?? json?["detail"] as? String
}

private func parseModelObject(_ data: Data, streaming: Bool = false) throws -> [String: Any] {
    guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        if streaming { throw ModelFailure(ModelStream.interrupted) }
        throw ModelFailure("Unexpected model response. Check the server type and base URL.")
    }
    if let detail = modelError(json) { throw ModelFailure(String(detail.prefix(320))) }
    return json
}

private final class ModelStream {
    static let interrupted = "The model stream ended before completion. No action was taken."
    let reply: ModelReply
    private let ollama: Bool
    private var prettyJSON = Data()
    private var streaming = false, sawObject = false, complete = false
    private let timing: ModelTiming?
    private let draft: Bool
    init(reply: ModelReply, ollama: Bool, timing: ModelTiming?, draft: Bool) {
        self.draft=draft
        self.reply = reply; self.ollama = ollama; self.timing = timing
    }

    func open(_ mime: String?) {
        streaming = ["text/event-stream", "application/x-ndjson", "application/ndjson", "application/jsonl"].contains(mime ?? "")
    }

    // Accept SSE, newline-delimited JSON, or a single JSON response.
    func line(_ data: Data) throws -> Bool {
        guard let line = String(data: data, encoding: .utf8) else { throw ModelFailure("Model sent invalid UTF-8.") }
        let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || [":", "event:", "id:", "retry:"].contains(where: raw.hasPrefix) { return true }
        let isSSE = raw.hasPrefix("data:")
        if isSSE { streaming = true }
        let text = isSSE ? String(raw.dropFirst(5)).trimmingCharacters(in: .whitespaces) : raw
        if text == "[DONE]" && !ollama { complete = true; return false }
        if text.isEmpty { return true }
        if !prettyJSON.isEmpty || (!isSSE && text.hasPrefix("{") && !text.hasSuffix("}")) {
            prettyJSON.append(data)
            prettyJSON.append(10)
            return true
        }
        return try consume(Data(text.utf8))
    }

    func finish() throws {
        if !prettyJSON.isEmpty { _ = try consume(prettyJSON) }
        // A valid JSON tool envelope in partial output is still provisional.
        // Only single-object, non-stream responses may end at ordinary EOF.
        if streaming && !complete { throw ModelFailure(Self.interrupted) }
    }

    private func consume(_ data: Data) throws -> Bool {
        let json = try parseModelObject(data, streaming: streaming)
        let choice = (json["choices"] as? [[String: Any]])?.first
        if sawObject || choice?["delta"] != nil || json["done"] != nil || json["done_reason"] != nil {
            streaming = true
        }
        sawObject = true
        let reason = (choice?["finish_reason"] as? String ?? json["done_reason"] as? String ?? "").lowercased()
        switch reason {
        case "length", "max_tokens", "max_output_tokens", "max_length":
            if draft {throw DraftBudget.Limit.response}
            throw ModelFailure("The model reached its token limit. Increase the context or ask for a smaller change.")
        case "stop", "end_turn", "eos", "eos_token", "stop_sequence", "stop_token":
            complete = !ollama
        case "": break
        default: throw ModelFailure("The model server reported an unsupported finish reason. No action was taken.")
        }
        if json["done"] as? Bool == true {
            complete = true
            if ollama { timing?.ollamaReport(json) }
        }
        let message = (choice?["delta"] ?? choice?["message"] ?? json["message"]) as? [String: Any]
        // Select only visible assistant content, never reasoning/thinking fields.
        if let content = message?["content"] as? String ?? choice?["text"] as? String ?? json["response"] as? String {
            try reply.add(content)
        } else if let parts = message?["content"] as? [[String: Any]] {
            for part in parts where part["type"] as? String == "text" {
                if let text = part["text"] as? String { try reply.add(text) }
            }
        }
        return !complete
    }
}

// Each reply is consumed serially by one stream or one bridge queue.
final class ModelReply: @unchecked Sendable {
    private let onToken: (String) -> Void
    private var full = "", pending = "", closing: String?
    private var size = 0
    private var answerStarted = false
    private let tags = ["<think>", "<thinking>", "<analysis>", "<reasoning>"]

    private var remaining: Int?
    init(_ onToken: @escaping (String) -> Void, draft: DraftBudget? = nil) {
        self.onToken = onToken
        self.remaining = draft?.scalars
    }

    private func emit(_ chunk: String) {
        if !chunk.isEmpty { full += chunk; onToken(chunk) }
    }

    // Skip leading reasoning blocks, including tags split between chunks.
    // Once the answer starts, preserve every character of code and tool JSON.
    func add(_ chunk: String) throws {
        if let available=remaining {
            let length=chunk.unicodeScalars.count
            guard length<=available else {throw DraftBudget.Limit.response}
            remaining=available-length
        }
        size += chunk.utf8.count
        if size > 2 * 1024 * 1024 { throw ModelFailure("Model output exceeded 2 MB.") }
        if answerStarted { emit(chunk); return }
        var rest = (pending + chunk)[...]
        pending = ""
        while !rest.isEmpty {
            if let end = closing {
                if let range = rest.range(of: end) {
                    rest = rest[range.upperBound...]
                    closing = nil
                } else {
                    pending = String(rest.suffix(end.count - 1))
                    break
                }
            } else {
                let i = rest.firstIndex(where: { !$0.isWhitespace }) ?? rest.endIndex
                emit(String(rest[..<i]))
                rest = rest[i...]
                if let tag = tags.first(where: { rest.hasPrefix($0) }) {
                    closing = "</" + tag.dropFirst()
                    rest = rest.dropFirst(tag.count)
                } else if tags.contains(where: { $0.hasPrefix(rest) }) {
                    pending = String(rest)
                    break
                } else {
                    answerStarted = true
                    emit(String(rest))
                    break
                }
            }
        }
    }

    func finish() throws -> String {
        if closing == nil { emit(pending) }
        guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ModelFailure("The model returned no visible answer. Check the model and token limit.")
        }
        return full
    }
}

private extension ModelRun {
    func cli(_ file: URL, data: Data, reply: ModelReply, bonsai:BonsaiInstallation?=nil,done:Int=0,timing:ModelTiming?=nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    var input=data
                    // Re-prefill the SAME assistant turn on a 512 token boundary.
                    // No extra requests or repair text are added to the chat.
                    for block in done..<8 {
                        if bonsai != nil && input.count>65_535 {throw ModelFailure("Bonsai input is too large. Start a shorter session.")}
                        let part=try self.runBridge(file, data:input, reply:reply, bonsai:bonsai, continued:block>0, timing:timing)
                        guard let part else{return}
                        input.append(part)
                    }
                    throw ModelFailure("Bonsai reached its token limit (4096). The unfinished reply cannot request an action.")
                })
            }
        }
    }

    // Drain both output streams while writing input. Nonblocking descriptors
    // let cancellation interrupt a bridge even if it never reads stdin.
    func runBridge(_ file: URL, data: Data, reply: ModelReply, bonsai:BonsaiInstallation?, continued:Bool,timing:ModelTiming?) throws -> Data? {
        try check()
        let task = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        task.executableURL = file
        task.standardInput = input
        task.standardOutput = output
        task.standardError = errors
        task.currentDirectoryURL = FileManager.default.temporaryDirectory
        task.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                            "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
        if let bonsai {
            task.arguments=[bonsai.checkpoint.path,String(draft?.tokens ?? 512)]
            task.environment?.merge(bonsai.environment){ _, value in value }
            if timing != nil && ["V21 Compass","V22 Contour"].contains(bonsai.name) { task.environment?["FORGE_TIMING"] = "1" }
        }
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading, err = errors.fileHandleForReading
        let fd = writer.fileDescriptor
        for handle in [writer, reader, err] {
            let d = handle.fileDescriptor
            guard fcntl(d, F_SETFL, fcntl(d, F_GETFL) | O_NONBLOCK) == 0 else {
                throw ModelFailure("Failed to prepare model adapter pipes.")
            }
        }
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0 else { throw ModelFailure("Failed to prepare adapter input.") }
        try task.run()
        if bonsai != nil { timing?.bonsaiLaunch() }
        defer {
            try? writer.close()
            try? reader.close()
            try? err.close()
            if task.isRunning {
                task.terminate()
                for _ in 0..<20 where task.isRunning { usleep(10_000) }
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
                task.waitUntilExit()
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + (bonsai == nil ? 600 : 7200)
        var written = 0, warning = Data(), remainder = Data(), segment = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            try check()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw ModelFailure("Model adapter timed out.") }
            let running = task.isRunning
            if written < data.count {
                let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!.advanced(by: written), data.count - written) }
                if n > 0 { written += n }
                else if n < 0 && errno == EPIPE { written = data.count }
                else if n < 0 && errno != EAGAIN && errno != EINTR { throw ModelFailure("Failed to write to model adapter.") }
                if written == data.count { try? writer.close() }
            }
            let e = Darwin.read(err.fileDescriptor, &buffer, buffer.count)
            if e > 0 {
                warning.append(contentsOf:buffer.prefix(e))
                if warning.count>4096 {warning.removeFirst(warning.count-4096)}
            }
            let n = Darwin.read(reader.fileDescriptor, &buffer, buffer.count)
            if n > 0 {
                if bonsai != nil {segment.append(contentsOf:buffer.prefix(n))}
                // Hold one terminal newline until the next chunk or EOF. The
                // native client always appends exactly one LF to its output.
                remainder.append(contentsOf:buffer.prefix(n))
                // A split UTF-8 scalar can leave at most three bytes pending.
                // Never replace malformed bytes inside a proposed source edit.
                let held = bonsai != nil && remainder.last==10 ? 1 : 0
                for tail in held...min(3+held, remainder.count) {
                    if let text = String(data: remainder.dropLast(tail), encoding: .utf8) {
                        try reply.add(text)
                        remainder = Data(remainder.suffix(tail))
                        break
                    }
                }
                if remainder.count > 3+held { throw ModelFailure("Model adapter sent invalid UTF-8.") }
            } else if !running && e <= 0 { break }
            else if e <= 0 { usleep(10_000) }
        }
        if bonsai != nil && remainder.last==10 {remainder.removeLast()}
        guard remainder.isEmpty else { throw ModelFailure("Model adapter sent incomplete UTF-8.") }
        guard task.terminationStatus == 0 else {
            throw ModelFailure("Model adapter exited with status \(task.terminationStatus). \(String(decoding: warning, as: UTF8.self))")
        }
        guard bonsai != nil else{return nil}
        guard segment.last==10 else {throw ModelFailure("Bonsai stream ended before completion.")}
        segment.removeLast()
        let log=String(decoding:warning,as:UTF8.self)
        timing?.bonsaiReport(log)
        if let draft, log.contains("Reached the \(draft.tokens)-token limit.") {
            throw DraftBudget.Limit.response
        }
        if log.contains("Reached the 512-token limit.") && !segment.isEmpty {
            guard !String(decoding:segment,as:UTF8.self).contains("<|") else {throw ModelFailure("Invalid chat delimiter in continuation.")}
            return segment
        }
        if continued && segment.isEmpty && log.contains("ended the reply without producing text") {return nil}
        guard !segment.isEmpty,log.range(of:#"Finished [0-9]+ tokens in [0-9]+ s\."#,options:.regularExpression) != nil else {
            throw ModelFailure("Bonsai stream ended before completion. No edit was authorized.")
        }
        return nil
    }
}
