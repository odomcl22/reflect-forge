import Foundation
import Darwin

/// A private stdin/stdout channel keeps the MLX model resident between agent steps.
/// stop() can interrupt either startup or a long generation, including a blocked pipe.
final class MLX: @unchecked Sendable {
    private let queue = DispatchQueue(label:"dev.reflect.mlx",qos:.userInitiated)
    private let lock = NSLock()
    private var session: Worker?
    // Both fields are protected by lock. A cancelled queued request must not
    // terminate a preceding request, a replacement worker or a later reply.
    private final class Ticket: @unchecked Sendable {var cancelled=false}
    private var current: Ticket?
    private let script: URL?
    // Each instance owns exactly one pipe worker. The native GGUF helper
    // implements the same framed protocol as the isolated MLX interpreter.
    func startGGUF(helper:URL, file:String) async throws -> String {
        guard file.hasPrefix("/"), !file.utf8.contains(0), file.lowercased().hasSuffix(".gguf"),
              (try? FileManager.default.attributesOfItem(atPath:file)[.type] as? FileAttributeType) == .typeRegular,
              let handle=FileHandle(forReadingAtPath:file) else {throw Failure("Choose a local GGUF model file.")}
        defer {try? handle.close()}
        guard try handle.read(upToCount:4)==Data("GGUF".utf8) else {throw Failure("Invalid GGUF header.")}
        try await startWorker(binary:helper.path,args:[file],native:true)
        return URL(fileURLWithPath:file).deletingPathExtension().lastPathComponent
    }
    func startBundled(archive:URL,folder:String,adapter:String) async throws -> String {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appendingPathComponent("ForgeMLX-"+UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do {
            try await Task.detached(priority:.userInitiated){
                let proc=Process()
                proc.executableURL=URL(fileURLWithPath:"/usr/bin/tar")
                proc.environment=["PATH":"/usr/bin:/bin","LC_ALL":"C"]
                proc.arguments=["-xf",archive.path,"-C",root.path]
                try proc.run();proc.waitUntilExit()
                if proc.terminationStatus != 0 {throw Failure("Could not unpack the offline MLX runtime. Check available disk space.")}
            }.value
            try Task.checkCancellation()
            return try await start(python:root.appendingPathComponent("bin/python3.12").path,folder:folder,adapter:adapter,cleanup:root)
        }catch{try? fm.removeItem(at:root);throw error}
    }
    init(script: URL? = Bundle.main.url(forResource:"mlx_worker",withExtension:"py")) { self.script = script }
    struct Failure: LocalizedError {
        let errorDescription:String?
        init(_ value:String){errorDescription=value}
    }
    // Only complete worker error frames are safe to retry on the same pipe.
    private struct ResponseLimit: LocalizedError {
        let errorDescription:String?
    }
    var isRunning:Bool {lock.withLock { session?.process.isRunning == true }}
    func stop(){
        lock.withLock {
            session?.stop()
            session=nil
        }
    }
    deinit {stop()}

    func start(python:String,folder:String,adapter:String) async throws -> String {
        try await start(python:python,folder:folder,adapter:adapter,cleanup:nil)
    }
    private func start(python:String,folder:String,adapter:String,cleanup:URL?) async throws -> String {
        guard let script,FileManager.default.fileExists(atPath:script.path) else { throw Failure("Missing bundled MLX worker.") }
        guard python.hasPrefix("/"),folder.hasPrefix("/"),!python.utf8.contains(0),!folder.utf8.contains(0),!adapter.utf8.contains(0),
              FileManager.default.isExecutableFile(atPath:python),
              FileManager.default.fileExists(atPath:folder+"/config.json") else {throw Failure("Choose the Python executable in your MLX environment and a local model folder.")}
        try await startWorker(binary:python,args:["-I","-B","-u",script.path,folder,adapter],cleanup:cleanup)
        return URL(fileURLWithPath:folder).lastPathComponent + (adapter.isEmpty ? "" : " + LoRA")
    }
    private func startWorker(binary:String,args:[String],cleanup:URL?=nil,native:Bool=false) async throws {
        let worker=Worker()
        worker.cleanup=cleanup
        try lock.withLock {
            session?.stop();session=nil
            try worker.launch(python:binary,args:args,native:native)
            session=worker
        }
        do{
            try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in
                queue.async {
                    c.resume(with:Result {try worker.receive(reply:nil,timeout:120)})
                }
            }
        }catch{
            lock.withLock { if session === worker {worker.stop();session=nil} }
            throw error
        }
    }
    func chat(messages:[[String:String]], cacheScope:String="", draft:DraftBudget? = nil, onMetrics:(([String:Int])->Void)?=nil,
              onToken:@escaping (String)->Void) async throws -> String {
        guard let worker=lock.withLock({session}),worker.process.isRunning else {throw Failure("Load your local model in Models first.")}
        let deadline=draft?.deadline
        var request:[String:Any]=["messages":messages]
        if let draft { request["maxTokens"]=draft.tokens }
        if !cacheScope.isEmpty && cacheScope.utf8.count<=256 {request["cacheScope"]=cacheScope}
        let bytes=try JSONSerialization.data(withJSONObject:request)+Data([10])
        let ticket=Ticket()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    let ok=self.lock.withLock {
                        guard !ticket.cancelled,self.session===worker else {return false}
                        self.current=ticket
                        return true
                    }
                    guard ok else {continuation.resume(throwing:CancellationError());return}
                    let response=ModelReply(onToken,draft:draft)
                    var answer:Result<String,Error>
                    if let deadline,ContinuousClock.now >= deadline {
                        answer = .failure(DraftBudget.Limit.time)
                    } else {
                        do {
                            try worker.send(bytes,draftDeadline:deadline)
                            try worker.receive(reply:response,timeout:600,draftDeadline:deadline,onMetrics:onMetrics)
                            // A complete frame is safe to reuse even if all of
                            // its contents were hidden or the token cap fired.
                            answer=Result {try response.finish()}
                        } catch let limit as ResponseLimit {
                            answer = .failure(draft == nil ? limit as Error : DraftBudget.Limit.response)
                        } catch {
                            self.lock.withLock {
                                if self.session === worker {worker.stop();self.session=nil}
                            }
                            answer = .failure(error)
                        }
                    }
                    self.lock.withLock {
                        self.current=nil
                        if ticket.cancelled {answer = .failure(CancellationError())}
                    }
                    continuation.resume(with:answer)
                }
            }
        } onCancel: {
            self.lock.withLock {
                ticket.cancelled=true
                if self.current===ticket && self.session===worker {
                    worker.stop();self.session=nil
                }
            }
        }
    }
    private final class Worker: @unchecked Sendable {
        var cleanup:URL?
        deinit {
            if let root=cleanup {try? FileManager.default.removeItem(at:root)}
        }
        let process=Process()
        private let sink=Pipe(),source=Pipe()
        private var pending=Data(),diagnostic=""
        func launch(python:String,args:[String],native:Bool) throws {
            process.executableURL=URL(fileURLWithPath:python)
            process.arguments=args
            process.environment=["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","HOME":NSHomeDirectory(),
                "TMPDIR":NSTemporaryDirectory(),"HF_HUB_OFFLINE":"1","HF_HUB_DISABLE_TELEMETRY":"1",
                "TRANSFORMERS_OFFLINE":"1","TOKENIZERS_PARALLELISM":"false"]
            process.currentDirectoryURL=URL(fileURLWithPath:"/",isDirectory:true)
            process.standardInput=sink;process.standardOutput=source
            // Model metadata and diagnostic output are not protocol frames.
            if native {process.standardError=FileHandle.nullDevice}
            else {process.standardError=source}
            let fd=sink.fileHandleForWriting.fileDescriptor
            guard fcntl(fd,F_SETNOSIGPIPE,1)==0,fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK)==0 else { throw Failure("Could not prepare model input.") }
            try process.run()
        }
        func send(_ bytes:Data,draftDeadline:ContinuousClock.Instant?) throws {
            var offset=0
            let deadline=ProcessInfo.processInfo.systemUptime+30
            while offset<bytes.count {
                if let draftDeadline, ContinuousClock.now >= draftDeadline {throw DraftBudget.Limit.time}
                guard process.isRunning else {throw Failure("Local worker stopped.")}
                guard ProcessInfo.processInfo.systemUptime<deadline else {throw Failure("model input timed out.")}
                let n=bytes.withUnsafeBytes { Darwin.write(sink.fileHandleForWriting.fileDescriptor,$0.baseAddress!.advanced(by:offset),bytes.count-offset) }
                if n>0 {offset+=n}
                else if errno==EAGAIN || errno==EINTR {usleep(1000)}
                else {throw Failure("The local worker closed its input.")}
            }
        }
        func receive(reply:ModelReply?,timeout:Double,draftDeadline:ContinuousClock.Instant? = nil,onMetrics:(([String:Int])->Void)?=nil) throws {
            let deadline=ProcessInfo.processInfo.systemUptime+timeout
            let fd=source.fileHandleForReading.fileDescriptor
            var buffer=[UInt8](repeating:0,count:16384)
            while ProcessInfo.processInfo.systemUptime<deadline {
                if let draftDeadline, ContinuousClock.now >= draftDeadline {throw DraftBudget.Limit.time}
                while let end=pending.firstIndex(of:10){
                    if let draftDeadline, ContinuousClock.now >= draftDeadline {throw DraftBudget.Limit.time}
                    let line=String(decoding:pending[..<end],as:UTF8.self)
                    pending.removeSubrange(...end)
                    guard line.hasPrefix("REFLECT "),
                          let obj=try? JSONSerialization.jsonObject(with:Data(line.dropFirst(8).utf8)) as? [String:Any] else {
                        diagnostic=String((diagnostic+" "+line).suffix(700));continue
                    }
                    if let message=obj["error"] as? String {
                        if reply != nil && (message.hasPrefix("Reached the MLX response limit.") || message.hasPrefix("Reached the GGUF response limit.")) {
                            throw ResponseLimit(errorDescription:message)
                        }
                        throw Failure(message)
                    }
                    if reply==nil, obj["ready"] as? Bool==true {return}
                    if let token=obj["token"] as? String {try reply?.add(token)}
                    if reply != nil, obj["done"] as? Bool==true {
                        var counts=[String:Int]()
                        for field in ["promptMS","generateMS","promptTokens","generatedTokens","cachedTokens"] {
                            if let n=obj[field] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                               let value=Int(exactly:n.doubleValue), (0...16_777_216).contains(value) {counts[field]=value}
                        }
                        onMetrics?(counts)
                        return
                    }
                }
                guard pending.count<1024*1024 else {throw Failure("Unexpected local model response.")}
                var event=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
                let n=poll(&event,1,200)
                if n==0 || (n<0 && errno==EINTR) {continue}
                guard n>0 else {throw Failure("Local model output failed.")}
                let count=Darwin.read(fd,&buffer,buffer.count)
                if count<0 && errno==EINTR {continue}
                guard count>0 else {throw Failure("Local worker stopped. "+diagnostic)}
                pending.append(contentsOf:buffer.prefix(count))
            }
            throw Failure("Local model timed out. Try a smaller model or shorter input.")
        }
        func stop(){
            defer {
                if let root=cleanup {
                    try? FileManager.default.removeItem(at:root)
                    cleanup=nil
                }
            }
            guard process.isRunning else {return}
            process.terminate()
            for _ in 0..<25 where process.isRunning {usleep(10000)}
            if process.isRunning {_ = kill(process.processIdentifier,SIGKILL)}
            process.waitUntilExit()
        }
    }
}
