import Foundation

/// Owns optional local recognizers. Selection never installs or launches code.
/// Installs have a private staging area. Only a verified worker becomes visible.
@MainActor final class DictationLibrary {
    typealias Failure = DictationRecorder.Failure
    static let modelTag = "1b9656b62082e659d631466eedad15e7fa75b2e0 2.0.4"
    private static let key = "ReflectForge.speechEngine"
    private static let modelFolder = "Parakeet-v3-2.0.4"
    private static let interpreters = ["/Library/Developer/CommandLineTools/usr/bin/python3",
                                       "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]
    private let storage: URL
    private let previousModel: URL?
    private let defaults: UserDefaults
    private let script: URL
    private var download: Process?
    private var staging: URL?
    private var cancelled = false
    private var fm: FileManager { .default }
    // This is always the new write destination, even when decoding with Next's installation.
    private var model: URL { storage.appendingPathComponent(Self.modelFolder,isDirectory:true) }
    private let installer = URL(fileURLWithPath:"/usr/bin/python3")
    private func isInstalled(at model:URL) -> Bool {
        let python=model.appendingPathComponent("engine/bin/python3")
        // The pinned installer makes a venv with a link to Apple Python. Never
        // adopt an arbitrary executable just because it has a matching marker.
        let executable=python.resolvingSymlinksInPath().path
        guard fm.isReadableFile(atPath:script.path),fm.isExecutableFile(atPath:python.path),
              Self.interpreters.contains(where:{URL(fileURLWithPath:$0).resolvingSymlinksInPath().path==executable}),
              model.resolvingSymlinksInPath().path == model.standardizedFileURL.path,
              let attrs=try? fm.attributesOfItem(atPath:model.path),
              attrs[.ownerAccountID] as? UInt32 == getuid(),
              let mode=attrs[.posixPermissions] as? Int, mode & 0o022 == 0,
              (try? fm.attributesOfItem(atPath:model.appendingPathComponent("ready").path)[.type]) as? FileAttributeType == .typeRegular,
              (try? String(contentsOf:model.appendingPathComponent("ready"),encoding:.utf8))?
                .trimmingCharacters(in:.whitespacesAndNewlines) == Self.modelTag else {return false}
        for (name,bytes) in ["tokens.txt":93939,"encoder.int8.onnx":653312901,
                             "decoder.int8.onnx":11845274,"joiner.int8.onnx":6355277] {
            guard let attrs=try? fm.attributesOfItem(atPath:model.appendingPathComponent(name).path),
                  attrs[.type] as? FileAttributeType == .typeRegular,attrs[.size] as? Int == bytes else {return false}
        }
        return true
    }
    private var decoder: URL? {
        if isInstalled(at:model) {return model}
        if let previousModel, isInstalled(at:previousModel) {return previousModel}
        return nil
    }
    private var installed: Bool {decoder != nil}
    private var available: Bool {
        #if arch(arm64)
        return fm.isExecutableFile(atPath:installer.path) && fm.isReadableFile(atPath:script.path) &&
            Self.interpreters.contains(where:fm.isExecutableFile(atPath:))
        #else
        return false
        #endif
    }
    var engine: String {
        defaults.string(forKey:Self.key) == "parakeet" && installed ? "parakeet" : "moonshine"
    }
    static var environment: [String:String] {
        ["LANG":"en_US.UTF-8","PATH":"/usr/bin:/bin","TMPDIR":NSTemporaryDirectory(),"HOME":NSHomeDirectory()]
    }

    init(storage: URL? = nil, script: URL? = nil, defaults:UserDefaults = .standard,
         previousStorage: URL? = nil, previousDomain: String? = nil) {
        let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        self.storage = storage ?? support.appendingPathComponent("Reflect Forge/Unified/VoiceModels",isDirectory:true)
        // Test bundles and temporary libraries must not read the user's old settings.
        let upgrade=storage == nil && Bundle.main.bundleIdentifier == "dev.reflect.forge"
        let old=previousStorage ?? (upgrade ? support.appendingPathComponent("Reflect Forge Next/VoiceModels",isDirectory:true) : nil)
        self.previousModel=old?.appendingPathComponent(Self.modelFolder,isDirectory:true)
        self.script = script ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/parakeet.py")
        self.defaults = defaults
        if defaults.object(forKey:Self.key)==nil,
           let domain=previousDomain ?? (upgrade ? "dev.reflect.forge.next" : nil),
           let choice=defaults.persistentDomain(forName:domain)?["ReflectForgeNext.speechEngine"] as? String,
           ["parakeet","moonshine"].contains(choice) {
            defaults.set(choice,forKey:Self.key)
        }
    }

    func status() -> [String:Any] {
        let text=staging.flatMap {try? String(contentsOf:$0.appendingPathComponent("progress"),encoding:.utf8)}
        let progress=cancelled ? "Cancelling download…" : (text?.isEmpty==false ? text! : "Starting download…")
        return ["engine":engine,"installed":installed,"installing":download != nil,
                "progress":download == nil ? "" : String(progress.prefix(180)),"available":available]
    }

    func select(_ name:String) throws -> [String:Any] {
        guard name=="moonshine" || name=="parakeet" else {throw Failure("Unknown speech recognizer.")}
        guard name != "parakeet" || installed else {throw Failure("Download Parakeet before selecting it.")}
        defaults.set(name,forKey:Self.key)
        return status()
    }

    func configure(_ process:Process,clip:URL) throws {
        guard let model=decoder else {throw Failure("Parakeet is unavailable. Switch to Moonshine in Abilities.")}
        process.executableURL=model.appendingPathComponent("engine/bin/python3")
        process.arguments=["-I","-B",script.path,"transcribe",model.path,clip.path]
    }

    func cancelInstall() {
        guard let download else { return }
        cancelled=true
        if download.isRunning {download.terminate()}
    }

    func install() async throws -> [String:Any] {
        guard download==nil else {throw Failure("A speech download is already in progress.")}
        guard available else {throw Failure("Parakeet requires Apple silicon and Python 3 from Apple’s developer tools.")}
        try fm.createDirectory(at:storage,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let stage=storage.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let task=Process(), errors=Pipe()
        task.executableURL=installer
        task.arguments=["-I","-B",script.path,"install",stage.path]
        task.environment=Self.environment
        task.currentDirectoryURL=URL(fileURLWithPath:"/",isDirectory:true)
        task.standardInput=FileHandle.nullDevice
        task.standardOutput=FileHandle.nullDevice
        task.standardError=errors
        download=task
        staging=stage
        cancelled=false
        defer {
            if task.isRunning {task.terminate()}
            try? fm.removeItem(at:stage)
            download=nil
            staging=nil
            cancelled=false
        }
        try task.run()
        let problem=Task.detached {try errors.fileHandleForReading.readToEnd() ?? Data()}
        let start=ContinuousClock.now
        while task.isRunning {
            guard !cancelled else {throw Failure("Download cancelled.")}
            guard ContinuousClock.now<start.advanced(by:.seconds(3600)) else {
                throw Failure("Speech download timed out. Retry with a faster connection.")
            }
            try await Task.sleep(for:.milliseconds(180))
        }
        let detail=String(decoding:try await problem.value,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !cancelled else {throw Failure("Download cancelled.")}
        guard task.terminationStatus==0,
              (try? String(contentsOf:stage.appendingPathComponent("ready"),encoding:.utf8))?
                .trimmingCharacters(in:.whitespacesAndNewlines)==Self.modelTag else {
            throw Failure(detail.isEmpty ? "Parakeet download failed. Check the connection and try again." : String(detail.suffix(300)))
        }
        // Repair only this module's exact installation, never unrelated contents.
        var backup:URL?
        if fm.fileExists(atPath:model.path) {
            guard (try? String(contentsOf:model.appendingPathComponent("ready"),encoding:.utf8))?
                    .trimmingCharacters(in:.whitespacesAndNewlines)==Self.modelTag else {
                throw Failure("An unrecognized folder occupies the Parakeet location. Inspect it before installing.")
            }
            let old=storage.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at:model,to:old)
            backup=old
        }
        do{
            try fm.moveItem(at:stage,to:model)
            guard isInstalled(at:model) else {
                try fm.moveItem(at:model,to:stage)
                throw Failure("Cannot start the downloaded recognizer. Check Apple’s developer tools.")
            }
        }catch{
            if let backup {try? fm.moveItem(at:backup,to:model)}
            throw error
        }
        if let backup {try? fm.removeItem(at:backup)}
        download=nil
        staging=nil
        return status()
    }
}
