import AVFoundation
import Foundation

/// A recording begins only after a user gesture and macOS permission. The app
/// owns the returned WAV after stop() succeeds and must delete it after use.
@MainActor
final class DictationRecorder {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let maximumDuration: TimeInterval = 120
    private var permissionRequest: UUID?
    private var active: AVAudioRecorder?
    private var monitor: Task<Void, Never>?

    // Includes a finished clip waiting for the normal Stop / transcribe path.
    var isRecording: Bool { active != nil }

    func start(onLevel: @escaping (Double) -> Void, onLimit: @escaping () -> Void) async throws {
        guard active == nil, permissionRequest == nil else { throw Failure("Dictation is already active.") }
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            throw Failure("This build is missing its microphone permission description.")
        }
        let token = UUID()
        permissionRequest = token
        defer { if permissionRequest == token { permissionRequest = nil } }
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
        case .restricted: throw Failure("Microphone access is restricted on this Mac.")
        default: allowed = false
        }
        // The user may have cancelled dictation while the system prompt was open.
        guard permissionRequest == token, !Task.isCancelled else { throw CancellationError() }
        guard allowed else {
            throw Failure("Allow Reflect Forge in System Settings → Privacy & Security → Microphone, then try again.")
        }
        guard AVCaptureDevice.default(for: .audio) != nil else {
            throw Failure("Choose an available microphone in System Settings → Sound → Input.")
        }
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent("Reflect-voice-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord() else { throw Failure("Could not prepare the microphone.") }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            guard recorder.record(forDuration: Self.maximumDuration) else {
                throw Failure("Could not start recording.")
            }
            active = recorder
        } catch {
            try? fm.removeItem(at: url)
            throw Failure("Cannot start dictation. Check the selected microphone and available disk space. " + error.localizedDescription)
        }

        let deadline = ContinuousClock.now.advanced(by: .seconds(Self.maximumDuration))
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                guard !Task.isCancelled, let recorder = self?.active else { return }
                if !recorder.isRecording || ContinuousClock.now >= deadline {
                    recorder.stop()
                    onLimit()
                    return
                }
                recorder.updateMeters()
                let db = Double(recorder.averagePower(forChannel: 0))
                onLevel(db.isFinite ? min(1, max(0, (db + 60) / 54)) : 0)
            }
        }
    }

    func stop() throws -> URL {
        guard let url = finish() else { throw Failure("There is no active recording.") }
        do {
            try Self.validateRecording(at: url)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func cancel() {
        if let url = finish() { try? FileManager.default.removeItem(at: url) }
    }

    private func finish() -> URL? {
        permissionRequest = nil
        monitor?.cancel()
        monitor = nil
        guard let recorder = active else { return nil }
        active = nil
        recorder.stop()
        return recorder.url
    }

    deinit {
        monitor?.cancel()
        if let recorder = active {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
        }
    }

    // Check the finalized file rather than relying on a single metering sample.
    // Reject silence before a speech model can invent a transcript for it.
    static func validateRecording(at url: URL) throws {
        guard let audio = try? AVAudioFile(forReading: url),
              audio.fileFormat.commonFormat == .pcmFormatInt16,
              audio.fileFormat.sampleRate == 16_000, audio.fileFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4_096),
              let samples = buffer.floatChannelData?[0] else {
            throw Failure("The microphone did not produce a usable audio file. Check your input device.")
        }
        guard audio.length >= 3_200 else { throw Failure("Record a little more audio and try again.") }
        var audible = 0
        while audio.framePosition < audio.length {
            try audio.read(into: buffer, frameCount: buffer.frameCapacity)
            if buffer.frameLength == 0 { break }
            for i in 0..<Int(buffer.frameLength) where abs(samples[i]) > 0.001 {
                audible += 1
                if audible >= 160 { return }
            }
        }
        throw Failure("No audio detected. Check your input level or unmute the microphone, then try again.")
    }
}
