import Foundation
@main
struct MLXTests {
    static func main() async throws {
        let args=CommandLine.arguments
        let runner=MLX(script:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/Runtime/mlx_worker.py"))
        defer{runner.stop()}
        let name=try await runner.start(python:args[1],folder:args[2],adapter:args.count>3 ? args[3]:"")
        print("Loaded",name)
        for question in ["Reply only with the word hello.","What is 2 plus 2? Answer in a single digit."] {
            var stream=""
            let answer=try await runner.chat(messages:[["role":"user","content":question]]){stream+=$0}
            guard !stream.isEmpty,answer==stream else {throw MLX.Failure("Stream did not match.")}
            print("MLX streamed",answer.prefix(140))
        }
        runner.stop()
        precondition(!runner.isRunning)
        print("PASS MLX startup, two turns, streaming and unload")
    }
}
