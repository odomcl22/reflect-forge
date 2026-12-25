import Foundation

// Narrow headless approval policy for an empty trial folder. No command tool.
// Preserve createOnly and apply the exact change approved by this test fixture.
@main struct TrialWorkspace {
    static func main() throws {
        let request=try JSONSerialization.jsonObject(with:FileHandle.standardInput.readDataToEndOfFile()) as! [String:Any]
        let space=try Workspace(root:URL(fileURLWithPath:CommandLine.arguments[1]))
        let name=request["name"] as! String, args=request["args"] as! [String:Any]
        guard (name=="list" && args["path"] as? String==".") ||
            (args["path"] as? String=="index.html" && (name=="read" || (name=="propose" && args["createOnly"] as? Bool==true))) else {exit(2)}
        var result=try space.perform(name,args)
        if name=="propose" {
            let plan=result
            result=try space.perform("apply",["id":plan["id"]!])
            result["diff"]=plan["diff"]
        }
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:result))
    }
}
