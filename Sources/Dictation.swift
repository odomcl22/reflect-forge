import Foundation

/// Only called by the bundled composer. A web page in the browser pane has no bridge.
/// Every attempt owns one short-lived WAV and one disposable local decoder.
@MainActor final class Dictation {
    private let recorder = DictationRecorder()
    private let library = DictationLibrary()
    private var takeEngine = "moonshine"
    func status() -> [String:Any] {library.status()}
    func select(_ name:String) throws -> [String:Any] {
        guard generation==nil else {throw Failure("Finish the current dictation before switching recognizers.")}
        return try library.select(name)
    }
    func install() async throws -> [String:Any] {
        guard generation==nil else {throw Failure("Finish the current dictation before downloading.")}
        return try await library.install()
    }
    func cancelInstall() {library.cancelInstall()}

    private var worker:Process?
    private var clip:URL?
    private var generation:UUID?
    private var voiceFolder: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/English") }
    private var executable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ReflectVoice") }
    typealias Failure = DictationRecorder.Failure

    func start(level:@escaping (Double)->Void, limit:@escaping ()->Void) async throws {
        guard generation==nil else {throw Failure("Finish or cancel the current recording first.")}
        takeEngine=library.engine
        let fm=FileManager.default
        if takeEngine=="moonshine" {
            guard #available(macOS 15, *) else {throw Failure("Moonshine needs macOS 15 or later.")}
            guard fm.isExecutableFile(atPath:executable.path),
                  ["encoder.ort","decoder_kv.ort","tokenizer.bin"].allSatisfy({fm.fileExists(atPath:voiceFolder.appendingPathComponent($0).path)})
            else {throw Failure("Missing voice model. Run Setup Voice.command in Reflect Forge and rebuild the app.")}
        }
        let id=UUID()
        generation=id
        do {
            #if QA
            // The QA app never asks for or opens a real microphone.
            let testFile=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/SpeechTest.wav")
            guard fm.fileExists(atPath:testFile.path) else {throw Failure("Missing speech test fixture.")}
            let copy=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
            try fm.copyItem(at:testFile,to:copy)
            clip=copy
            #else
            try await recorder.start(onLevel:{[weak self] value in
                if self?.generation==id {level(value)}
            },onLimit:{[weak self] in
                if self?.generation==id {limit()}
            })
            #endif
        } catch {
            if generation==id {cancel()}
            throw error
        }
    }

    func finish() async throws -> String {
        guard let id=generation, worker==nil else {throw Failure("There is no active recording.")}
        defer { if generation==id { cancel() } }
        #if QA
        guard let url=clip else { throw Failure("No test clip.") }
        try DictationRecorder.validateRecording(at:url)
        #else
        let url=try recorder.stop()
        clip=url
        #endif
        let process=Process()
        if takeEngine=="parakeet" {
            try library.configure(process,clip:url)
        }else{
            process.executableURL=executable
            process.arguments=[voiceFolder.path,url.path]
        }
        process.environment=DictationLibrary.environment
        process.currentDirectoryURL=URL(fileURLWithPath:"/",isDirectory:true)
        let channel=Pipe()
        process.standardInput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        process.standardOutput=channel
        worker=process
        do {try process.run()} catch {throw Failure("Could not launch the selected speech recognizer. Check the Voice settings in Abilities.")}
        let output=Task.detached {try channel.fileHandleForReading.readToEnd() ?? Data()}
        let deadline=ContinuousClock.now.advanced(by:.seconds(120))
        while process.isRunning {
            guard generation==id else {throw CancellationError()}
            if ContinuousClock.now>=deadline {throw Failure("Transcription timed out. Please try a shorter recording.")}
            try await Task.sleep(for:.milliseconds(35))
        }
        let data=try await output.value
        guard generation==id else {throw CancellationError()}
        guard process.terminationStatus==0, let text=String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)
        else {
            if takeEngine=="parakeet" {throw Failure("Parakeet could not transcribe this clip. Try a shorter recording, switch to Moonshine or repair Parakeet in Abilities.")}
            throw Failure("Speech recognition failed. Try a shorter recording or restart Reflect Forge.")
        }
        guard !text.isEmpty else {throw Failure("No speech detected. Check your input device and try again.")}
        return text
    }

    func cancel(){
        generation=nil
        recorder.cancel()
        if let worker,worker.isRunning {worker.terminate()}
        worker=nil
        if let clip {try? FileManager.default.removeItem(at:clip)}
        clip=nil
    }
}
