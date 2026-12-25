// Single-use, on-device decoder. No microphone API, account, cloud endpoint or file output.
// Free model memory on exit so the coding model can use it between dictations.
import Foundation
import AVFoundation

func recognize(_ model:String, _ wav:String) throws -> String {
    let audio = try AVAudioFile(forReading:URL(fileURLWithPath:wav))
    guard audio.fileFormat.sampleRate == 16000, audio.fileFormat.channelCount == 1,
          (3200...1_952_000).contains(audio.length),
          let buffer = AVAudioPCMBuffer(pcmFormat:audio.processingFormat, frameCapacity:AVAudioFrameCount(audio.length)),
          let samples = buffer.floatChannelData?[0] else { exit(12) }
    try audio.read(into:buffer)
    guard buffer.frameLength>0, moonshine_get_version()==30000 else { exit(13) }
    // Short prompts need the default attack time to preserve their first word.
    // Longer dictation benefits from grouping brief pauses into one phrase.
    let decoder = buffer.frameLength <= 16000 * 10
        ? moonshine_load_transcriber_from_files(model,5,nil,0,30000)
        : reflect_load_english(model)
    guard decoder>=0 else { exit(14) }
    defer { moonshine_free_transcriber(decoder) }
    // Hint at common technical terms. Never rewrite or autocorrect the decoded text.
    _ = moonshine_transcriber_set_keyterms(decoder, "Reflect,Forge,README,GitHub,Python,JavaScript,TypeScript,Swift,MLX,GGUF,LoRA,JSON,API")
    var result:UnsafePointer<VoiceTranscript>?
    // Supply quiet margins so the recognizer can finalize speech right up to Finish.
    let count=Int(buffer.frameLength)
    var padded=[Float](repeating:0,count:count+16000)
    withExtendedLifetime(buffer) {
        padded.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by:4000).update(from:samples,count:count) }
    }
    let code=padded.withUnsafeBufferPointer {
        moonshine_transcribe_without_streaming(decoder,$0.baseAddress,UInt64($0.count),16000,0,&result)
    }
    guard code == 0, let output = result?.pointee, output.count<=2048 else { exit(15) }
    guard let lines=output.lines else { return "" }
    var parts=[String]()
    for i in 0..<Int(output.count) {
        if let p = lines[i].text, let text = String(validatingUTF8:p)?.trimmingCharacters(in:.whitespacesAndNewlines),
           !text.isEmpty {parts.append(text)}
    }
    return parts.joined(separator:" ")
}

guard CommandLine.arguments.count==3 else { exit(10) }
do {
    let text = try recognize(CommandLine.arguments[1],CommandLine.arguments[2])
    guard text.utf8.count < 32000 else {exit(16)}
    FileHandle.standardOutput.write(Data(text.utf8))
} catch { exit(11) }
