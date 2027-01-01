import Foundation

extension ReflectBrowser {
    // A local command starts with a fresh inspection and exact label matching.
    // Page content and the temporary references stay in the native host.
    func quickRequest(_ steps:[[String:Any]]) async throws -> [String:Any] {
        guard (1...6).contains(steps.count) else {throw QuickError("Use one to six actions.")}
        let observation=try await interact(["op":"observe"])
        guard let token=observation["page"] as? String, let controls=observation["controls"] as? [[String:Any]]
        else {throw QuickError("No browser controls found.")}
        var actions=[[String:Any]]()
        for step in steps {
            let op=step["op"] as? String ?? ""
            if ["back","forward","reload","screenshot"].contains(op),steps.count==1 {
                return ["op":op,"page":token]
            }
            if op=="scrollDown" || op=="scrollUp" {
                guard step.count==1 else {throw QuickError("Use Scroll up or Scroll down for the whole page.")}
                actions.append(["op":"scroll","direction":op=="scrollDown" ? "down":"up"])
                continue
            }
            guard let label=step["label"] as? String,let action=["focus":"focus","type":"fill","press":"click"][op]
            else {throw QuickError("Use a visible label, such as Click Preview.")}
            let matches=controls.filter{row in
                guard let name=row["label"] as? String,let ops=row["ops"] as? [String] else{return false}
                return name.caseInsensitiveCompare(label) == .orderedSame && ops.contains(action)
            }
            guard matches.count==1, let ref=matches[0]["ref"] as? String else {
                throw QuickError(matches.isEmpty ? "No available control named “"+label+"” in view." : "Several controls have that label. Choose one manually.")
            }
            var item:[String:Any]=["op":action,"ref":ref]
            if action=="fill" {item["text"]=step["text"]}
            actions.append(item)
        }
        return ["op":"sequence","steps":actions,"page":token]
    }
    private struct QuickError:LocalizedError{
        let errorDescription:String?
        init(_ message:String){errorDescription=message}
    }
}
