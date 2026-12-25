import Foundation
import Darwin

// The model receives only the controller's original messages. The process owns
// one local runtime and has no access to the trial workspace or approval policy.
@main struct SmallTransport {
    static func main() async {
        let args=CommandLine.arguments
        guard args.count==4,["mlx","gguf"].contains(args[1]) else { exit(2) }
        let client=Models(), server=GGUF()
        let script=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Runtime/mlx_worker.py")
        let worker=MLX(script:script)
        let emit:(String)->Void = { FileHandle.standardOutput.write(Data($0.utf8)) }
        do {
            defer {client.cancel();server.stop();worker.stop()}
            let request=FileHandle.standardInput.readDataToEndOfFile()
            let messages=try JSONDecoder().decode([[String:String]].self,from:request)
            if args[1]=="mlx" {
                _=try await worker.start(python:args[2],folder:args[3],adapter:"")
                _=try await worker.chat(messages:messages,onToken:emit)
            } else {
                let config=try await server.start(server:args[2],file:args[3])
                _=try await client.chat(config,messages:messages,onToken:emit)
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
}
