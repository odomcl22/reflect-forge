import Foundation
@main struct BonsaiTransport {
    static func main() async {
        let config=["kind":"bonsai","endpoint":CommandLine.arguments[1],"model":CommandLine.arguments[2]]
        do {
            let request=FileHandle.standardInput.readDataToEndOfFile()
            let messages=try JSONDecoder().decode([[String:String]].self,from:request)
            let models=Models()
            let prefix=CommandLine.arguments.count==4 ? try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[3])) : nil
            _ = try await models.chat(config,messages:messages,resuming:prefix.map{($0,4)}){token in
                FileHandle.standardOutput.write(Data(token.utf8))
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
}
