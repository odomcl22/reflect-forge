import Foundation
import CryptoKit

// The controller driver grants one create and (only after a failed browser
// check) one replacement. Bind that grant to the exact bytes tested. No model
// action can request a shell, a second path, or a partial replacement.
@main struct RecoveryWorkspace {
    struct Refusal: Error {}
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Workspace refused the requested operation. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    static func run() throws {
        guard CommandLine.arguments.count == 2,
              let req = try JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? [String:Any],
              let name = req["name"] as? String, let args = req["args"] as? [String:Any] else { throw Refusal() }
        let project = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        let attrs = try FileManager.default.attributesOfItem(atPath: project.path)
        guard project.lastPathComponent == "Project", attrs[.type] as? FileAttributeType == .typeDirectory else { throw Refusal() }
        let space = try Workspace(root: project)
        let contents = try FileManager.default.contentsOfDirectory(atPath: project.path)
        let keys = Set(args.keys)
        let file = args["path"] as? String == "index.html"
        switch name {
        case "list":
            guard contents.isEmpty, keys == ["path"], args["path"] as? String == "." else { throw Refusal() }
        case "read":
            guard file, contents == ["index.html"], keys == ["path"] ||
                (keys == ["path","count"] && args["count"] as? Int == 2000) else { throw Refusal() }
        case "propose":
            guard file else { throw Refusal() }
            if keys == ["path","createOnly","content"] {
                guard contents.isEmpty, args["createOnly"] as? Bool == true,
                      let content = args["content"] as? String, !content.isEmpty, req["failedSHA256"] == nil else { throw Refusal() }
            } else {
                guard contents == ["index.html"], keys == ["path","find","replace","expected"],
                      let previous = args["find"] as? String, !previous.isEmpty,
                      let expected = args["expected"] as? String, expected.utf8.elementsEqual(previous.utf8),
                      let next = args["replace"] as? String, !next.isEmpty,
                      let failed = req["failedSHA256"] as? String else { throw Refusal() }
                let hash = Data(SHA256.hash(data:Data(previous.utf8)))
                guard failed == hash.map({ String(format:"%02x", $0) }).joined(),
                      try space.perform("verifyEdit", ["path":"index.html","digest":hash.base64EncodedString()])["matches"] as? Bool == true
                else { throw Refusal() }
            }
        default: throw Refusal()
        }
        var result = try space.perform(name, args)
        if name == "propose" {
            guard let id = result["id"] as? String else { throw Refusal() }
            let diff = result["diff"]
            result = try space.perform("apply", ["id": id])
            result["diff"] = diff
        }
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:result))
    }
}
