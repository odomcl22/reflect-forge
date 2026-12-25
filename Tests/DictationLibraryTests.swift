import Foundation

/// No real download, speech input or personal settings. A small local script
/// simulates the installer contract with sparse files and a test preferences key.
@main @MainActor struct DictationLibraryTests {
    struct Failure: Error {let reason:String}
    static func check(_ value:Bool, _ message:String) throws {
        guard value else {throw Failure(reason:message)}
    }
    static func main() async throws {
        let fm=FileManager.default
        let sandbox=fm.temporaryDirectory.appendingPathComponent("SpeechFixture-"+UUID().uuidString)
        let name="dev.reflect.test.speech."+UUID().uuidString
        let prefs=UserDefaults(suiteName:name)!
        defer {
            try? fm.removeItem(at:sandbox)
            prefs.removePersistentDomain(forName:name)
        }
        try fm.createDirectory(at:sandbox,withIntermediateDirectories:true)
        let script=sandbox.appendingPathComponent("fixture.py")
        let root=sandbox.appendingPathComponent("test-models")
        let library=DictationLibrary(storage:root,script:script,defaults:prefs)
        try check(library.engine=="moonshine","Moonshine should start selected")
        do{_=try library.select("parakeet");throw Failure(reason:"Selected missing model")}
        catch is DictationRecorder.Failure {}
        try check(library.status()["installed"] as? Bool == false,"unexpected install")
        let body=#"""
        import os, sys
        from pathlib import Path
        folder=Path(sys.argv[2])
        (folder/'engine/bin').mkdir(parents=True)
        (folder/'engine/bin/python3').symlink_to(sys.executable)
        for name,size in [('tokens.txt',93939), ('encoder.int8.onnx',653312901), ('decoder.int8.onnx',11845274), ('joiner.int8.onnx',6355277)]:
            with (folder/name).open('wb') as f:
                f.truncate(size)
        (folder/'ready').write_text('1b9656b62082e659d631466eedad15e7fa75b2e0 2.0.4\n')
        """#
        try Data(body.utf8).write(to:script)
        let first=try await library.install()
        try check(first["installed"] as? Bool == true && library.engine=="moonshine","auto-switch on install")
        _=try library.select("parakeet")
        let next=DictationLibrary(storage:root,script:script,defaults:prefs)
        try check(next.engine=="parakeet","selection lost")
        let p=Process(),testClip=sandbox.appendingPathComponent("clip.wav")
        try next.configure(p,clip:testClip)
        try check(p.arguments?.last==testClip.path && p.arguments?.contains("-I")==true, "wrong decoder process")

        // Upgrade from a separate preference domain and a sparse model fixture.
        // No decoder runs and all writes must stay in this sandbox or test defaults.
        let newRoot=sandbox.appendingPathComponent("Unified/VoiceModels")
        let oldName=name+".next"
        let oldPrefs=UserDefaults(suiteName:oldName)!
        defer {oldPrefs.removePersistentDomain(forName:oldName)}
        oldPrefs.set("parakeet",forKey:"ReflectForgeNext.speechEngine")
        prefs.removeObject(forKey:"ReflectForge.speechEngine")
        func upgrade() -> DictationLibrary {
            DictationLibrary(storage:newRoot,script:script,defaults:prefs,previousStorage:root,previousDomain:oldName)
        }
        let merged=upgrade()
        try check(merged.engine=="parakeet","did not carry Next selection")
        let previousProcess=Process()
        try merged.configure(previousProcess,clip:testClip)
        try check(previousProcess.arguments==p.arguments && !fm.fileExists(atPath:newRoot.path),"legacy model was moved or duplicated")
        _=try merged.select("moonshine")
        try check(upgrade().engine=="moonshine" && oldPrefs.string(forKey:"ReflectForgeNext.speechEngine")=="parakeet","migration clobbered a preference")
        _=try merged.select("parakeet")
        let legacyPython=root.appendingPathComponent("Parakeet-v3-2.0.4/engine/bin/python3")
        let target=try fm.destinationOfSymbolicLink(atPath:legacyPython.path)
        try fm.removeItem(at:legacyPython)
        try fm.createSymbolicLink(atPath:legacyPython.path,withDestinationPath:"/usr/bin/true")
        try check(merged.engine=="moonshine","adopted an unexpected executable")
        try fm.removeItem(at:legacyPython)
        try fm.createSymbolicLink(atPath:legacyPython.path,withDestinationPath:target)
        try Data((body+"\n(folder/'tokens.txt').unlink()\n").utf8).write(to:script)
        do{_=try await merged.install();throw Failure(reason:"legacy install masked a corrupt new download")}
        catch is DictationRecorder.Failure {}
        try check(merged.engine=="parakeet","failed upgrade damaged Next model")
        try Data(body.utf8).write(to:script)
        _=try await merged.install()
        let upgradedProcess=Process()
        try merged.configure(upgradedProcess,clip:testClip)
        try check(upgradedProcess.arguments?.contains(newRoot.appendingPathComponent("Parakeet-v3-2.0.4").path)==true,
                  "repair did not prefer the new model")
        try check(next.engine=="parakeet" && fm.fileExists(atPath:legacyPython.path),"repair removed Next model")
        print("PASS  Speech upgrade, preference precedence, trusted local fallback and independent repair")

        try Data("raise SystemExit('broken fixture')".utf8).write(to:script)
        do{_=try await library.install();throw Failure(reason:"failed install accepted")}
        catch is DictationRecorder.Failure {}
        try check(library.engine=="parakeet","lost valid model during failed repair")
        try Data("import time; time.sleep(70)".utf8).write(to:script)
        let job=Task{try await library.install()}
        try await Task.sleep(for:.milliseconds(350))
        try check(library.status()["installing"] as? Bool==true,"install progress missing")
        library.cancelInstall()
        do{_=try await job.value;throw Failure(reason:"ignored cancellation")}
        catch is DictationRecorder.Failure{}
        try check(library.status()["installing"] as? Bool==false,"stale download")
        try check(library.engine=="parakeet","changed engine while cancelling")
        try fm.removeItem(at:root.appendingPathComponent("Parakeet-v3-2.0.4/tokens.txt"))
        try check(library.engine=="moonshine","missing model fallback")
        print("PASS  Speech installation, explicit selection, private decoder, missing files, failed repair and cancellation")
    }
}
