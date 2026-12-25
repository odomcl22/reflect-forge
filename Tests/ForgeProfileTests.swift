import Foundation

/// Every call supplies an isolated support root. No app, saved profile or model is used.
@main struct ForgeProfileTests {
    typealias Record = [String:Any]
    static let fm = FileManager.default
    static let original = "Reflect Forge"
    static let next = "Reflect Forge Next"
    static let legacy = "ReflectHarness/Voice"
    static let unified = "Reflect Forge/Unified"
    struct Failure: Error { let reason: String }
    static func check(_ ok: Bool, _ reason: String) throws {
        if !ok { throw Failure(reason: reason) }
    }
    static func json(_ value: Any) throws -> Data {
        // Distinct formatting ensures the snapshot preserves bytes, not just parsed data.
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    }
    static func read<T>(_ directory: URL, _ file: String = "sessions.json") throws -> T {
        let bytes = try Data(contentsOf: directory.appendingPathComponent(file))
        guard let value = try JSONSerialization.jsonObject(with: bytes) as? T else {
            throw Failure(reason: "Unexpected JSON shape in " + file)
        }
        return value
    }
    struct Input {
        let url: URL
        let bytes: Data
        let date: Date
        let inode: NSNumber
        init(_ base: URL, _ path: String, _ bytes: Data) throws {
            self.bytes = bytes
            url = base.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .withoutOverwriting)
            let attrs = try fm.attributesOfItem(atPath: url.path)
            date = attrs[.modificationDate] as! Date
            inode = attrs[.systemFileNumber] as! NSNumber
        }
        func verify(_ backup: URL? = nil) throws {
            let attrs = try fm.attributesOfItem(atPath: url.path)
            try check(try Data(contentsOf: url) == bytes, "Changed source contents")
            try check(attrs[.modificationDate] as? Date == date && attrs[.systemFileNumber] as? NSNumber == inode,
                      "Source file rewritten")
            if let backup {
                let file = backup.appendingPathComponent(url.lastPathComponent)
                try check(try Data(contentsOf: file) == bytes, "Snapshot differs from original bytes")
                try check(try fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber != inode,
                          "Snapshot shares an inode with source")
            }
        }
    }
    static func seed(_ base: URL, _ profile: String, _ state: Record, _ projects: [String]) throws -> [Input] {
        try [Input(base, profile + "/sessions.json", json(state)),
             Input(base, profile + "/projects.json", json(projects))]
    }
    static func session(_ id: String, _ text: String) -> Record {
        ["id":id, "title":text, "events":[["type":"user", "text":text]]]
    }
    static func mergeAndReopen(_ base: URL) throws {
        let old: Record = [
            "sessions":[session("a","Legacy 1"), session("b","Legacy 2")],
            "prefs":["limit":9, "instructions":"Keep this instruction"],
            "profiles":["cli":["endpoint":"fixture","key":"old-secret"]],
            "trainConfig":["rank":8, "data":"/old/Reflect Forge.app/Contents/Resources/sample-training.jsonl"]
        ]
        let newer: Record = [
            "sessions":[session("c","Next")], "project":"/sample/shared",
            "config":["kind":"mlx","key":"active-secret"],
            "profiles":["mlx":["file":"test-model","key":"next-secret"]],
            "prefs":["limit":16, "pages":false],
            "trainConfig":["epochs":2, "data":"/new/Reflect Forge Next.app/Contents/Resources/sample-training.jsonl"],
            "abilities":["settings":["training":true], "profiles":[["id":"example"]]]
        ]
        let inputs = try seed(base, original, old, ["/sample/shared","/sample/original"])
        let additions = try seed(base, next, newer, ["/sample/next","/sample/shared"])
        let sample = base.appendingPathComponent("Current/sample-training.jsonl")
        let dir = try ForgeProfile.prepare(at: base, sample: sample)
        try check(dir.path == base.appendingPathComponent(unified).path, "Wrong destination")
        let state: Record = try read(dir)
        let projects: [String] = try read(dir,"projects.json")
        try check(projects == ["/sample/next","/sample/shared","/sample/original"], "Project union/order")
        try check(state["project"] as? String == "/sample/shared", "Active project lost")
        let sessions = state["sessions"] as! [Record]
        try check(sessions.compactMap { $0["id"] as? String } == ["c","a","b"], "Expected 2 + 1 sessions")
        try check((sessions[2]["events"] as? [[String:String]])?.first?["text"] == "Legacy 2", "Changed events")
        let prefs = state["prefs"] as! Record
        try check(prefs["limit"] as? Int == 16 && prefs["instructions"] as? String == "Keep this instruction" &&
                  prefs["pages"] as? Bool == false, "Merged preferences")
        let training = state["trainConfig"] as! Record
        try check(training["rank"] as? Int == 8 && training["epochs"] as? Int == 2 &&
                  training["data"] as? String == sample.path, "Training options or sample path lost")
        let profiles = state["profiles"] as! [String:Record]
        try check(profiles["mlx"]?["file"] as? String == "test-model" &&
                  profiles["cli"]?["endpoint"] as? String == "fixture", "Provider profiles lost")
        try check(profiles.values.allSatisfy { $0["key"] == nil } &&
                  (state["config"] as? [String:String]) == ["kind":"mlx"], "Imported credential")
        try check((state["abilities"] as? NSDictionary)?.isEqual(to: newer["abilities"] as! Record) == true,
                  "Lost Next abilities")
        for file in inputs { try file.verify(dir.appendingPathComponent("Import backup/Original")) }
        for file in additions { try file.verify(dir.appendingPathComponent("Import backup/Next")) }

        // A deletion and a preference change in the new profile must survive relaunch.
        let updated = try json(["sessions":[session("edited","After upgrade")], "prefs":["limit":3]] as Record)
        let paths = try json(["/sample/reopened"])
        try updated.write(to: dir.appendingPathComponent("sessions.json"))
        try paths.write(to: dir.appendingPathComponent("projects.json"))
        let reopened = try ForgeProfile.prepare(at: base, sample: sample)
        try check(try Data(contentsOf: reopened.appendingPathComponent("sessions.json")) == updated, "Reimported history")
        try check(try Data(contentsOf: reopened.appendingPathComponent("projects.json")) == paths, "Reimported projects")
        for file in inputs { try file.verify(dir.appendingPathComponent("Import backup/Original")) }
        for file in additions { try file.verify(dir.appendingPathComponent("Import backup/Next")) }
    }
    static func collisions(_ base: URL) throws {
        let common = session("same","Shared")
        let old: Record = [
            "sessions":[common,session("dup","Original")],
            "flows":[["id":"dup","name":"Original"]],
            "skills":[["name":"debug","text":"A"],["name":"abilities","text":"B"],["name":"lint","text":"C"]]
        ]
        let newer: Record = [
            "sessions":[common,session("dup","Next")],
            "flows":[["id":"dup","name":"Next"]],
            "skills":[["name":"debug","text":"D"],["name":"debug-forge1","text":"E"]],
            "abilities":["packages":[["manifest":["skills":[["name":"lint"]]]]]]
        ]
        let inputs = try seed(base, original, old, []) + seed(base, next, newer, [])
        let state: Record = try read(ForgeProfile.prepare(at: base))
        let sessions = state["sessions"] as! [Record], flows = state["flows"] as! [Record]
        try check(sessions.count == 3 && Set(sessions.compactMap { $0["id"] as? String }).count == 3 &&
                  sessions.compactMap { $0["title"] as? String } == ["Shared","Next","Original"], "Session collision")
        try check(flows.count == 2 && flows[0]["id"] as? String == "dup" && flows[1]["id"] as? String != "dup" &&
                  flows[1]["name"] as? String == "Original (original)", "Flow collision")
        let skills = state["skills"] as! [[String:String]]
        try check(skills.compactMap { $0["name"] } == ["debug","debug-forge1","debug-forge2","abilities-forge1","lint-forge1"] &&
                  skills.compactMap { $0["text"] } == ["D","E","A","B","C"], "Skill collision or lost text")
        for file in inputs { try file.verify() }
    }
    static func refuse(_ base: URL, _ inputs: [Input], existing: Bool = false) throws {
        do {
            _ = try ForgeProfile.prepare(at: base)
            throw Failure(reason: "Unexpectedly accepted incomplete or invalid profile")
        } catch is ForgeProfile.Failure {}
        for input in inputs { try input.verify() }
        try check(fm.fileExists(atPath: base.appendingPathComponent(unified).path) == existing, "Incorrect publication")
        let old = base.appendingPathComponent(original)
        if fm.fileExists(atPath: old.path) {
            let files = try fm.contentsOfDirectory(atPath: old.path)
            try check(!files.contains(where: { $0.hasPrefix(".import-") }), "Abandoned staging folder")
        }
    }
    static func rejection(_ base: URL) throws {
        for (i,invalid) in ["{","[]","{\"sessions\":[{\"id\":\"lost\"}]}","{\"flows\":[{}]}"].enumerated() {
            let root = base.appendingPathComponent("invalid-\(i)")
            let inputs = try seed(root, original, ["sessions":[session("ok","Keep")]], [])
            try refuse(root, inputs + [Input(root, next + "/sessions.json", Data(invalid.utf8))])
        }
        let partial = base.appendingPathComponent("partial")
        let history = try seed(partial, next, ["sessions":[session("ok","Keep")]], [])
        let lone = try Input(partial, unified + "/sessions.json", json(["sessions":[session("only","Partial")]]))
        try refuse(partial, history + [lone], existing: true)
        try check(try fm.contentsOfDirectory(atPath: lone.url.deletingLastPathComponent().path) == ["sessions.json"],
                  "Filled in missing profile data silently")
        let wrong = base.appendingPathComponent("wrong-projects")
        try refuse(wrong, [Input(wrong, original + "/projects.json", json([1]))])
        let full = base.appendingPathComponent("overflow")
        let flows = (0..<49).map { ["id":"flow-\($0)"] }
        try refuse(full, seed(full, original, ["flows":flows], []))
    }
    static func fallback(_ base: URL) throws {
        let blank = try ForgeProfile.prepare(at: base.appendingPathComponent("blank"))
        let empty: Record = try read(blank)
        let projects: [String] = try read(blank,"projects.json")
        try check(projects.isEmpty && (empty["sessions"] as? [Record])?.isEmpty == true &&
                  !fm.fileExists(atPath: blank.appendingPathComponent("Import backup").path), "New-user defaults")
        let prototype = base.appendingPathComponent("prototype")
        let custom = "/sample/personal/sample-training.jsonl"
        let files = try seed(prototype, legacy, ["sessions":[session("legacy","Earlier")],
                            "trainConfig":["data":custom]], ["/sample/earlier"])
        let dir = try ForgeProfile.prepare(at: prototype, sample: base.appendingPathComponent("fresh.jsonl"))
        let state: Record = try read(dir)
        try check((state["sessions"] as? [Record])?.first?["id"] as? String == "legacy" &&
                  (state["trainConfig"] as? [String:String])?["data"] == custom, "Prototype fallback or custom dataset")
        for file in files { try file.verify(dir.appendingPathComponent("Import backup/Prototype")) }
        let newer = base.appendingPathComponent("next-only")
        _ = try seed(newer, legacy, ["sessions":[session("prototype","Ignore")]], [])
        _ = try seed(newer, next, ["sessions":[session("new","Keep")]], [])
        let only: Record = try read(ForgeProfile.prepare(at: newer))
        try check((only["sessions"] as? [Record])?.compactMap { $0["id"] as? String } == ["new"], "Prototype mixed into Next")
    }
    static func main() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("ForgeProfileTests-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try mergeAndReopen(root.appendingPathComponent("union"))
        try collisions(root.appendingPathComponent("collisions"))
        try rejection(root.appendingPathComponent("rejection"))
        try fallback(root.appendingPathComponent("fallback"))
        print("PASS  Profile union, source preservation, import backups, relaunch, collision handling, credentials, training, invalid inputs and prototype fallback")
    }
}
