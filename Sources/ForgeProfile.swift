import Foundation

/// The 0.3.1 and Next profiles are inputs only. Publish both JSON files
/// together, exactly once, before the web view can save any state.
enum ForgeProfile {
    typealias Record = [String:Any]
    static let limit = 72 * 1024 * 1024
    static let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]

    struct Failure: LocalizedError {
        let message: String
        init(_ text:String) { message = text }
        var errorDescription: String? { message }
    }

    private struct Source {
        var state: Record = [:]
        var projects: [String] = []
        var files: [String:Data] = [:]
    }

    private static func read(_ dir:URL) throws -> Source {
        var result=Source()
        for name in ["sessions.json","projects.json"] {
            let file=dir.appendingPathComponent(name)
            let data:Data
            do { data=try Data(contentsOf:file,options:.mappedIfSafe) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile {continue}
            guard data.count < limit,let obj=try? JSONSerialization.jsonObject(with:data) else {
                throw Failure("Could not read \(file.path). Check the file before trying again.")
            }
            if name=="projects.json" {
                guard let paths=obj as? [String] else {throw Failure("Invalid projects list in \(file.path).")}
                result.projects=paths
            } else {
                guard let state=obj as? Record else {throw Failure("Invalid history in \(file.path).")}
                for field in ["sessions","flows","skills"] where state[field] != nil {
                    guard let items=state[field] as? [Record] else {throw Failure("Invalid \(field) in \(file.path).")}
                    for item in items {
                        let key=field=="skills" ? "name":"id"
                        guard let id=item[key] as? String,!id.isEmpty else {throw Failure("Missing \(field) identifier in \(file.path).")}
                        if field=="sessions" && !(item["events"] is [Record]) {throw Failure("Invalid events in \(file.path).")}
                    }
                }
                result.state=state
            }
            result.files[name]=data
        }
        return result
    }

    private static func merge(_ original:Record, _ next:Record, sample:URL?) throws -> Record {
        var result=original.merging(next){_,value in value}
        for field in ["prefs","trainConfig","profiles"] {
            var entries=original[field] as? Record ?? [:]
            if let newer=next[field] as? Record {entries.merge(newer){_,value in value}}
            result[field]=entries
        }
        if var training=result["trainConfig"] as? Record,let path=training["data"] as? String,let sample,
           ["Reflect Forge Next.app","Reflect Forge.app"].contains(where:{path.hasSuffix("/"+$0+"/Contents/Resources/sample-training.jsonl")}) {
            training["data"]=sample.path
            result["trainConfig"]=training
        }
        // Model credentials are kept in memory by the app. Do not promote
        // old keys or live authorizations to a new persistent profile.
        if var config=result["config"] as? Record {config.removeValue(forKey:"key");result["config"]=config}
        if let profiles=result["profiles"] as? Record {
            result["profiles"]=profiles.mapValues { value -> Any in
                guard var entry=value as? Record else {return value}
                entry.removeValue(forKey:"key")
                return entry
            }
        }
        let packs=(next["abilities"] as? Record)?["packages"] as? [Record] ?? []
        var reserved:Set<String>=["files","terminal","models","new","skills","abilities","explore","review","tests"]
        for pack in packs {
            let skills=(pack["manifest"] as? Record)?["skills"] as? [Record] ?? []
            for skill in skills {if let name=skill["name"] as? String {reserved.insert(name)}}
        }
        for field in ["sessions","flows","skills"] {
            let key=field=="skills" ? "name":"id"
            var items=[Record](), index=[String:Int]()
            for state in [next,original] {
                for var item in state[field] as? [Record] ?? [] {
                    guard var id=item[key] as? String else {throw Failure("Invalid entry in \(field).")}
                    if let previous=index[id], (items[previous] as NSDictionary).isEqual(to:item) {continue}
                    if index[id] != nil || (field=="skills" && reserved.contains(id)) {
                        if field=="skills" {
                            let stem=String(id.prefix(21))
                            var n=1
                            repeat {id=stem+"-forge"+String(n);n+=1} while index[id] != nil || reserved.contains(id)
                        } else {
                            id=UUID().uuidString
                            if field=="flows",let title=item["name"] as? String {
                                item["name"]=String(title.prefix(50))+" (original)"
                            }
                        }
                        item[key]=id
                    }
                    index[id]=items.count
                    items.append(item)
                }
            }
            if field=="flows" && items.count>48 {throw Failure("The saved flows exceed the combined limit. No profiles were changed.")}
            result[field]=items
        }
        return result
    }

    static func prepare(at base:URL=support, sample:URL?=nil) throws -> URL {
        let fm=FileManager.default
        let original=base.appendingPathComponent("Reflect Forge",isDirectory:true)
        let target=original.appendingPathComponent("Unified",isDirectory:true)
        if fm.fileExists(atPath:target.path) {
            let current=try read(target)
            guard current.files.count==2 else {
                throw Failure("Incomplete profile at \(target.path). Restore its missing file before opening Forge.")
            }
            return target
        }
        var old=try read(original)
        let next=try read(base.appendingPathComponent("Reflect Forge Next"))
        var oldName="Original"
        if old.files.isEmpty && next.files.isEmpty {
            old=try read(base.appendingPathComponent("ReflectHarness/Voice"))
            oldName="Prototype"
        }
        let state=try merge(old.state,next.state,sample:sample)
        var seen=Set<String>()
        let projects=(next.projects+old.projects).filter {seen.insert($0).inserted}
        let staging=original.appendingPathComponent(".import-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:staging)}
        for (name,source) in [(oldName,old),("Next",next)] where !source.files.isEmpty {
            let backup=staging.appendingPathComponent("Import backup").appendingPathComponent(name)
            try fm.createDirectory(at:backup,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            for (file,bytes) in source.files {try bytes.write(to:backup.appendingPathComponent(file),options:.withoutOverwriting)}
        }
        for (name,value) in [("sessions.json",state as Any),("projects.json",projects as Any)] {
            let bytes=try JSONSerialization.data(withJSONObject:value,options:.sortedKeys)
            guard bytes.count<limit else {throw Failure("The combined profile exceeds the size limit. No records were dropped.")}
            try bytes.write(to:staging.appendingPathComponent(name),options:.withoutOverwriting)
        }
        _=try read(staging)
        try fm.moveItem(at:staging,to:target)
        return target
    }
}
