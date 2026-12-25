import Foundation

/// Only compiled for a deliberate local training check, never shipped in the app binary.
@main
struct LiveTraining {
    static func main() async {
        let args=CommandLine.arguments
        guard args.count==5 else{print("Expected executable, model directory, input file and output folder.");exit(2)}
        do {
            let config:[String:Any]=["executable":args[1],"model":args[2],"data":args[3],"output":args[4],"epochs":1,"rate":0.0001,"rank":4]
            let trainer=Training()
            print(try trainer.inspect(config)["yaml"] ?? "")
            let results=try await trainer.run(config){print($0,terminator:"")}
            print("VERIFIED:",results["adapter"] ?? "")
        } catch {print("ERROR:",error.localizedDescription);exit(1)}
    }
}
