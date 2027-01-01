import Foundation

/// Keep 0.9.3's profile files readable. A move also changes history, so publish a
/// single intent first. Finishing an interrupted publication is idempotent.
struct ProjectFiles {
    typealias Record = [String:Any]
    let directory:URL
    private let journal="pending-project-change.json"
    private let files=["project-options.json","projects.json","sessions.json"]
    private func url(_ name:String)->URL {directory.appendingPathComponent(name)}

    // Older versions omit some of these fields. Present fields must remain
    // well-formed so a malformed record cannot silently reset access or chats.
    private func validOptions(_ value:Any)->Bool {
        guard let options=value as? Record,
              options["readOnly"]==nil || options["readOnly"] is [String],
              options["links"]==nil || options["links"] is [String:[String]],
              options["names"]==nil || options["names"] is [String:String] else {return false}
        if let item=options["commands"] {
            guard let list=item as? [String:String],list.values.allSatisfy({["access","ask","block"].contains($0)}) else {return false}
        }
        if let item=options["identities"] {
            guard let list=item as? [String:String],list.values.allSatisfy({!$0.isEmpty}) else {return false}
        }
        return true
    }
    private func validHistory(_ value:Any)->Bool {
        guard let history=value as? Record,history["project"]==nil || history["project"] is String else {return false}
        for key in ["sessions","locations"] {
            guard let items=history[key] else {continue}
            guard let records=items as? [Record] else {return false}
            for record in records {
                if record["rootID"] != nil && !(record["rootID"] is String) {return false}
                if key=="sessions" {
                    guard let id=record["id"] as? String,!id.isEmpty,record["events"] is [Record],
                          record["path"]==nil || record["path"] is String else {return false}
                } else if !(record["path"] is String) {return false}
            }
        }
        return true
    }
    private func validate(_ value:Any,_ name:String)throws {
        let valid:Bool
        switch name {
        case files[0]:valid=validOptions(value)
        case files[1]:valid=value is [String]
        case files[2]:valid=validHistory(value)
        case journal:
            // Validate the complete intent before replacing even the first file.
            guard let change=value as? Record,let options=change[files[0]],
                  validOptions(options),change[files[1]] is [String],
                  change[files[2]].map(validHistory) ?? true else {
                throw ForgeProfile.Failure("Invalid pending project change. Saved projects are unchanged.")
            }
            return
        default:valid=false
        }
        guard valid else {throw ForgeProfile.Failure("Invalid data in "+name+". The saved file has been left in place.")}
    }
    func read<T>(_ name:String,default fallback:T) throws -> T {
        let data:Data
        do {data=try Data(contentsOf:url(name))}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return fallback}
        guard data.count < ForgeProfile.limit, let value=try JSONSerialization.jsonObject(with:data) as? T else {
            throw ForgeProfile.Failure("Cannot open "+name+". The saved file has been left in place.")
        }
        try validate(value,name)
        return value
    }
    private func encode(_ value:Any) throws -> Data {
        let data=try JSONSerialization.data(withJSONObject:value)
        guard data.count < ForgeProfile.limit else {throw ForgeProfile.Failure("History is full. Delete an old session to continue saving.")}
        return data
    }
    var pending:Bool {FileManager.default.fileExists(atPath:url(journal).path)}
    func write(_ value:Any,_ name:String) throws {
        guard !pending else {throw ForgeProfile.Failure("Restart Forge to finish the pending project change.")}
        try validate(value,name)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try encode(value).write(to:url(name),options:.atomic)
    }
    func publish(_ options:Record,roots:[String],history:Record?=nil) throws {
        var change:Record=[files[0]:options,files[1]:roots]
        if let history {change[files[2]]=history}
        try write(change,journal)
        try finish(change)
    }
    func recover() throws {
        if pending {try finish(read(journal,default:Record()))}
    }
    private func finish(_ change:Record) throws {
        // Both read and write validate the entire journal. Never interleave
        // per-file validation with publication.
        for name in files {
            if let value=change[name] {try encode(value).write(to:url(name),options:.atomic)}
        }
        try FileManager.default.removeItem(at:url(journal))
    }
    /// Only metadata owned by this folder follows it. Never rewrite chat text,
    /// commands, relative paths, evidence, or the user's other projects.
    static func moving(_ history:Record,from old:String,to new:String,identity:String) -> Record {
        var result=history
        if result["project"] as? String==old {result["project"]=new}
        for key in ["sessions","locations"] {
            guard var list=result[key] as? [Record] else {continue}
            for i in list.indices where list[i]["path"] as? String==old {
                if let id=list[i]["rootID"] as? String,id != identity {continue}
                list[i]["path"]=new
                list[i]["rootID"]=identity
            }
            result[key]=list
        }
        return result
    }
}
