import Foundation
import Darwin

/// A private stdin/stdout channel keeps the MLX model resident between agent steps.
/// stop() can interrupt either startup or a long generation, including a blocked pipe.
final class MLX: @unchecked Sendable {
    private let queue = DispatchQueue(label:"dev.reflect.mlx",qos:.userInitiated)
    private let lock = NSLock()
    private var session: Worker?
    private let script: URL?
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
        guard let script,FileManager.default.fileExists(atPath:script.path) else { throw Failure("Missing bundled MLX worker.") }
        guard python.hasPrefix("/"),folder.hasPrefix("/"),!python.utf8.contains(0),!folder.utf8.contains(0),!adapter.utf8.contains(0),
              FileManager.default.isExecutableFile(atPath:python),
              FileManager.default.fileExists(atPath:folder+"/config.json") else {throw Failure("Choose the Python executable in your MLX environment and a local model folder.")}
        let worker=Worker()
        try lock.withLock {
            session?.stop();session=nil
            try worker.launch(python:python,args:["-I","-B","-u",script.path,folder,adapter])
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
        return URL(fileURLWithPath:folder).lastPathComponent + (adapter.isEmpty ? "" : " + LoRA")
    }
    func chat(messages:[[String:String]], onToken:@escaping (String)->Void) async throws -> String {
        guard let worker=lock.withLock({session}),worker.process.isRunning else {throw Failure("Load your MLX model in Models first.")}
        let bytes=try JSONSerialization.data(withJSONObject:["messages":messages])+Data([10])
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let response=ModelReply(onToken)
                do {
                    try worker.send(bytes)
                    try worker.receive(reply:response,timeout:600)
                    // The worker consumed a complete frame. A reasoning-only
                    // response is recoverable without unloading the model.
                    continuation.resume(with:Result { try response.finish() })
                } catch let limit as ResponseLimit {
                    continuation.resume(throwing:limit)
                } catch {
                    self.lock.withLock {
                        if self.session === worker {worker.stop();self.session=nil}
                    }
                    continuation.resume(throwing:error)
                }
            }
        }
    }
    private final class Worker: @unchecked Sendable {
        let process=Process()
        private let sink=Pipe(),source=Pipe()
        private var pending=Data(),diagnostic=""
        func launch(python:String,args:[String]) throws {
            process.executableURL=URL(fileURLWithPath:python)
            process.arguments=args
            process.environment=["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8","HOME":NSHomeDirectory(),
                "TMPDIR":NSTemporaryDirectory(),"HF_HUB_OFFLINE":"1","HF_HUB_DISABLE_TELEMETRY":"1",
                "TRANSFORMERS_OFFLINE":"1","TOKENIZERS_PARALLELISM":"false"]
            process.currentDirectoryURL=URL(fileURLWithPath:"/",isDirectory:true)
            process.standardInput=sink;process.standardOutput=source;process.standardError=source
            let fd=sink.fileHandleForWriting.fileDescriptor
            guard fcntl(fd,F_SETNOSIGPIPE,1)==0,fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK)==0 else { throw Failure("Could not prepare MLX input.") }
            try process.run()
        }
        func send(_ bytes:Data) throws {
            var offset=0
            let deadline=ProcessInfo.processInfo.systemUptime+30
            while offset<bytes.count {
                guard process.isRunning else {throw Failure("MLX worker stopped.")}
                guard ProcessInfo.processInfo.systemUptime<deadline else {throw Failure("MLX input timed out.")}
                let n=bytes.withUnsafeBytes { Darwin.write(sink.fileHandleForWriting.fileDescriptor,$0.baseAddress!.advanced(by:offset),bytes.count-offset) }
                if n>0 {offset+=n}
                else if errno==EAGAIN || errno==EINTR {usleep(1000)}
                else {throw Failure("The MLX worker closed its input.")}
            }
        }
        func receive(reply:ModelReply?,timeout:Double) throws {
            let deadline=ProcessInfo.processInfo.systemUptime+timeout
            let fd=source.fileHandleForReading.fileDescriptor
            var buffer=[UInt8](repeating:0,count:16384)
            while ProcessInfo.processInfo.systemUptime<deadline {
                while let end=pending.firstIndex(of:10){
                    let line=String(decoding:pending[..<end],as:UTF8.self)
                    pending.removeSubrange(...end)
                    guard line.hasPrefix("REFLECT "),
                          let obj=try? JSONSerialization.jsonObject(with:Data(line.dropFirst(8).utf8)) as? [String:Any] else {
                        diagnostic=String((diagnostic+" "+line).suffix(700));continue
                    }
                    if let message=obj["error"] as? String {
                        if reply != nil && message.hasPrefix("Reached the MLX response limit.") {
                            throw ResponseLimit(errorDescription:message)
                        }
                        throw Failure(message)
                    }
                    if reply==nil, obj["ready"] as? Bool==true {return}
                    if let token=obj["token"] as? String {try reply?.add(token)}
                    if reply != nil, obj["done"] as? Bool==true {return}
                }
                guard pending.count<1024*1024 else {throw Failure("Unexpected MLX response.")}
                var event=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
                let n=poll(&event,1,200)
                if n==0 || (n<0 && errno==EINTR) {continue}
                guard n>0 else {throw Failure("MLX output failed.")}
                let count=Darwin.read(fd,&buffer,buffer.count)
                if count<0 && errno==EINTR {continue}
                guard count>0 else {throw Failure("MLX worker stopped. "+diagnostic)}
                pending.append(contentsOf:buffer.prefix(count))
            }
            throw Failure("MLX timed out. Try a smaller model or shorter input.")
        }
        func stop(){
            guard process.isRunning else {return}
            process.terminate()
            for _ in 0..<25 where process.isRunning {usleep(10000)}
            if process.isRunning {_ = kill(process.processIdentifier,SIGKILL)}
            process.waitUntilExit()
        }
    }
}
