// Small test transport. Only model inference is linked. No Workspace, command
// runner, browser, shell tools, microphone or personal context are available.
import Foundation
@main struct Transport {
    static func send(_ fields:[String:String]) throws {
        let bytes=try JSONSerialization.data(withJSONObject:fields)
        try FileHandle.standardOutput.write(contentsOf:bytes+Data([10]))
    }
    static func main() async {
        let args=CommandLine.arguments
        guard args.count==4,["mlx","gguf"].contains(args[1]) else {exit(2)}
        let server=GGUF(), client=Models()
        let worker=MLX(script:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/Runtime/mlx_worker.py"))
        defer {client.cancel();server.stop();worker.stop()}
        do {
            var config:[String:Any]=[:]
            if args[1]=="gguf" {
                config=try await server.start(server:args[2],file:args[3])
            } else {
                _=try await worker.start(python:args[2],folder:args[3],adapter:"")
            }
            try send(["ready":"yes"])
            while let line=readLine() {
                let messages=try JSONDecoder().decode([[String:String]].self,from:Data(line.utf8))
                let watch=Task {
                    do {try await Task.sleep(for:.seconds(50))} catch {return}
                    client.cancel()
                    worker.stop()
                }
                defer {watch.cancel()}
                do {
                    let reply:String
                    if args[1]=="gguf" {reply=try await client.chat(config,messages:messages){_ in}}
                    else {reply=try await worker.chat(messages:messages){_ in}}
                    try send(["text":reply])
                } catch {
                    try send(["error":error is CancellationError ? "50 second model call timeout" : error.localizedDescription])
                    if args[1]=="mlx" && !worker.isRunning {
                        _=try await worker.start(python:args[2],folder:args[3],adapter:"")
                    }
                }
            }
        } catch { try? send(["error":error.localizedDescription]) }
    }
}
