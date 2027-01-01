import Foundation
import Darwin
import CryptoKit

// Persist folder identities, relationships, names and restrictions. Active
// folders and elevated grants live only for the current Workspace in App.
struct ProjectAccess {
    private struct Issue:LocalizedError {
        let message:String
        init(_ message:String) { self.message=message }
        var errorDescription:String? {message}
    }
    enum Level:String,CaseIterable {
        case read, review, edit, full
        var elevated:Bool {self == .edit || self == .full}
        func permits(_ tool:String,automatic:Bool)->Bool {
            if ["list","read","search","git","verifyEdit","discard"].contains(tool) {return true}
            guard self != .read else {return false}
            switch tool {
            case "propose","apply":return !automatic || elevated
            case "run":return !automatic || self == .full
            case "undo","gameCheck":return !automatic
            default:return false
            }
        }
    }
    // A command policy can only restrict the selected access level.
    enum CommandPolicy:String,CaseIterable {case access, ask, block}
    private(set) var restrictions=Set<String>()
    private(set) var names=[String:String]()
    private var commandPolicies=[String:CommandPolicy]()
    private var roots=Set<String>()
    private var identities=[String:String]()
    private var links=[String:[String]]()
    private(set) var active:String?
    private(set) var level:Level = .review
    init(_ saved:[String:Any]=[:],allowed:[String]=[]) {
        roots=Set(allowed)
        restrictions=Set((saved["readOnly"] as? [Any] ?? []).compactMap{$0 as? String}).intersection(roots)
        let labels=saved["names"] as? [String:Any] ?? [:]
        let commands=saved["commands"] as? [String:Any] ?? [:]
        let pins=saved["identities"] as? [String:Any]
        let related=saved["links"] as? [String:Any] ?? [:]
        for root in allowed {
            if let raw=labels[root] as? String,let name=try? Self.cleanName(raw),!name.isEmpty {names[root]=name}
            if let raw=commands[root] {
                // Unrecognized command restrictions must not grant more access.
                let policy=(raw as? String).flatMap(CommandPolicy.init(rawValue:)) ?? .block
                if policy != .access {commandPolicies[root]=policy}
            }
            if let value=pins?[root] {identities[root]=(value as? String) ?? ""}
            else if saved["identities"] != nil && pins == nil {identities[root]=""}
            // Keep the attachment order chosen for each folder.
            var seen=Set<String>()
            let others=(related[root] as? [Any] ?? []).compactMap{$0 as? String}
                .filter{$0 != root && roots.contains($0) && seen.insert($0).inserted}
            if !others.isEmpty {links[root]=others}
        }
        for root in allowed {for other in links[root] ?? [] {link(root,other)}}
    }
    var stored:[String:Any] {
        var result:[String:Any]=["readOnly":restrictions.sorted(),"links":links]
        if !names.isEmpty {result["names"]=names}
        if !commandPolicies.isEmpty {result["commands"]=commandPolicies.mapValues(\.rawValue)}
        if !identities.isEmpty {result["identities"]=identities}
        return result
    }
    private static func cleanName(_ label:String)throws->String {
        let name=label.trimmingCharacters(in:.whitespacesAndNewlines)
        guard name.count<=80,name.utf8.count<=320,
              name.rangeOfCharacter(from:CharacterSet.controlCharacters.union(.newlines))==nil else {
            throw Issue("Enter a project name on one line, up to 80 characters.")
        }
        return name
    }
    func displayName(_ root:String)->String {names[root] ?? (root as NSString).lastPathComponent}
    mutating func rename(_ root:String,to label:String)throws {
        guard roots.contains(root) else {throw Issue("Open this project before naming it.")}
        let name=try Self.cleanName(label)
        names[root]=name.isEmpty ? nil:name
    }
    // The path is a locator, never proof of identity. A file number is scoped
    // to its volume. Include birth time to catch re-use after deletion. For
    // filesystems lacking a volume UUID a changed device number fails closed.
    private static func identity(_ root:String)throws->String {
        guard root.hasPrefix("/"),root != "/",!root.contains("\0") else {
            throw Issue("Choose a local project folder.")
        }
        let url=URL(fileURLWithPath:root,isDirectory:true)
        var info=stat()
        guard lstat(root,&info)==0,(info.st_mode & S_IFMT)==S_IFDIR,
              url.standardizedFileURL.resolvingSymlinksInPath().path==root else {
            throw Issue("The saved project folder is missing, inaccessible or now a link. Locate the original folder to reconnect.")
        }
        let volume=(try? url.resourceValues(forKeys:[.volumeUUIDStringKey]).volumeUUIDString) ?? "device-\(info.st_dev)"
        let key="\(volume):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
        return Data(SHA256.hash(data:Data(key.utf8))).base64EncodedString()
    }
    func identifier(_ root:String)->String? {identities[root]}
    @discardableResult mutating func pinIfNeeded(_ root:String)throws->Bool {
        let current=try Self.identity(root)
        if let expected=identities[root] {
            guard expected==current else {throw Issue("A different folder is at this path. Locate the original project before continuing.")}
            return false
        }
        guard !identities.values.contains(current) else {
            throw Issue("This folder already belongs to a saved project. Reconnect it from Projects.")
        }
        roots.insert(root)
        identities[root]=current
        return true
    }
    @discardableResult mutating func remember(_ root:String)throws->Bool {
        try pinIfNeeded(root)
    }
    func verify(_ root:String)throws {
        guard let expected=identities[root],try Self.identity(root)==expected else {
            throw Issue("The project folder has changed. Reconnect the original folder before continuing.")
        }
    }
    mutating func relink(_ old:String,to new:String)throws {
        guard let expected=identities[old] else {
            throw Issue("The original project has no recorded folder identity. Open its original location first.")
        }
        guard try Self.identity(new)==expected else {
            throw Issue("Choose the original folder. A copy or another folder with the same name cannot replace it.")
        }
        guard old != new else {return}
        guard !roots.contains(new) else {throw Issue("This location is already a saved project.")}
        roots.remove(old)
        roots.insert(new)
        identities[old]=nil
        identities[new]=expected
        names[new]=names.removeValue(forKey:old)
        commandPolicies[new]=commandPolicies.removeValue(forKey:old)
        if restrictions.remove(old) != nil {restrictions.insert(new)}
        if let others=links.removeValue(forKey:old) {
            links[new]=others
            for other in others {links[other]=links[other]?.map{$0==old ? new:$0}}
        }
        if active==old {select(new)}
    }
    var commandPolicy:CommandPolicy {active.flatMap{commandPolicies[$0]} ?? .access}
    mutating func setCommands(_ value:CommandPolicy) {
        guard let root=active else {return}
        commandPolicies[root]=value == .access ? nil:value
    }
    func permits(_ tool:String,automatic:Bool)->Bool {
        guard active != nil,level.permits(tool,automatic:automatic) else {return false}
        if tool=="run" {
            switch commandPolicy {
            case .block:return false
            case .ask:return !automatic
            case .access:break
            }
        }
        return true
    }
    mutating func select(_ root:String?) {
        active=root
        level=root.map{restrictions.contains($0)}==true ? .read:.review
    }
    mutating func set(_ value:Level) {
        guard let root=active else {return}
        if value == .read {restrictions.insert(root)}
        if value == .review {restrictions.remove(root)}
        level=value
    }
    mutating func link(_ root:String,_ other:String) {
        if root==other {return}
        if links[root]?.contains(other) != true {links[root,default:[]].append(other)}
        if links[other]?.contains(root) != true {links[other,default:[]].append(root)}
    }
    mutating func detach(_ root:String,_ other:String) {
        links[root]?.removeAll{$0==other}
        links[other]?.removeAll{$0==root}
    }
    mutating func forget(_ root:String) {
        if root==active {select(nil)}
        for other in links[root] ?? [] {detach(root,other)}
        links[root]=nil;restrictions.remove(root)
        roots.remove(root);names[root]=nil;commandPolicies[root]=nil;identities[root]=nil
    }
    var folders:[String] {active.flatMap{links[$0]} ?? []}
    var presentation:[String:Any] {
        var result:[String:Any]=["access":level.rawValue,"folders":folders,"commands":commandPolicy.rawValue,"names":names]
        if let root=active {result["name"]=displayName(root)}
        return result
    }
}
