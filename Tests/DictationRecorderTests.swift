import AVFoundation
import Foundation

/// Synthesized fixtures only. No permissions prompt or live microphone access.
@main @MainActor
struct DictationRecorderTests {
    static func tone(_ url: URL, frames: Int, rate: Double = 16_000, leadingSilence: Int = 0) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = buffer.floatChannelData![0]
        for i in 0..<frames {
            data[i] = i < leadingSilence ? 0 : Float(sin(Double(i) * 440 * 2 * .pi / rate) * 0.12)
        }
        try file.write(from: buffer)
    }

    static func main() throws {
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent("Reflect-synthetic-\(UUID()).wav")
        defer { try? fm.removeItem(at: url) }
        func reject(_ fragment: String) throws {
            do {
                try DictationRecorder.validateRecording(at: url)
                fatalError("Accepted invalid audio")
            } catch let problem as DictationRecorder.Failure {
                precondition(problem.localizedDescription.contains(fragment))
            }
        }
        try reject("usable audio")
        try tone(url, frames: 16_000, rate: 48_000)
        try reject("usable audio")
        try tone(url, frames: 500)
        try reject("more audio")
        try tone(url, frames: 16_000, leadingSilence: 16_000)
        try reject("No audio")
        try tone(url, frames: 16_000, leadingSilence: 12_000)
        try DictationRecorder.validateRecording(at: url)
        let recorder = DictationRecorder()
        recorder.cancel()
        precondition(!recorder.isRecording)
        do {
            _ = try recorder.stop()
            fatalError("Stop without an active recording succeeded")
        } catch is DictationRecorder.Failure {}
        print("PASS Dictation WAV validation, silent and short clips, late signal and idle cancellation")
    }
}
