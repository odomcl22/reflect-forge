# Dictation in Reflect Forge

The microphone sits in the message composer. You can dictate a prompt before loading a coding model or choosing a project. The transcript stays editable until you choose Send. A single misheard filename or missing “don't” can change what an agent attempts.

## Evidence

The [read-only study](Reference-study.md) covered the five supplied macOS apps. Each main bundle declares `NSMicrophoneUsageDescription` in `Contents/Info.plist`. The table separates local evidence from vendor documentation. The applications were never opened for this study. No microphone, profile, traffic capture or source recovery was involved.

| Reference | Evidence from this Mac | Publicly documented behavior |
| --- | --- | --- |
| Bionic 1.2.6+2 | Its English labels distinguish downloading a speech model, microphone permission, model readiness and waiting for a transcript before sending. | [LM Studio](https://lmstudio.ai/docs/bionic/voice-input) describes local recognition using Mistral Voxtral. Optional preloading trades memory for faster startup. |
| Claude 19.9903.1 | Its microphone and speech recognition permission labels mention dictation. The English labels cover a start/stop toggle, cancellation, a missing microphone and silence. | The separate [Claude Code CLI](https://code.claude.com/docs/en/voice-dictation) streams audio to Anthropic. Its hold mode shows input level, inserts text at the cursor and waits for confirmation by default. |
| ChatGPT 26.1209.22210 | The microphone label describes voice input. A separate audio capture label addresses meeting recording. | [OpenAI](https://help.openai.com/en/articles/12168547-voice-dictation-faq) describes a microphone in the composer, server transcription and an editable prompt. |
| Unsloth Studio 0.1.934-beta | Its microphone label mentions a selected input device and local dictation. | [Unsloth's project discussion](https://github.com/unslothai/unsloth/issues/6081) identifies local Whisper and Qwen3-ASR options. Its [release discussion](https://github.com/unslothai/unsloth/discussions/7262) also describes a custom dictionary. |
| Gemini 1.156.8.1774 | Its microphone label covers voice input. | [Google](https://support.google.com/gemini/answer/17208717?hl=en) describes speaking tasks from a remote device. The transcription path for the local Mac composer remains unverified. |

For reproducibility, Bionic's English catalog at `main/bionic-locales/en.json` includes keys `B0NidJ`, `5GXhNW`, `3o2HDV` and `HPGzYX`. Claude's `ion-dist.asar` English catalog at `i18n/en-US.json` includes `77wp2/msqJ`, `/y6QfR8Sui`, `//j4ADGP28` and `16sn/LsQQg`. A label shows that a state was anticipated. It cannot establish whether the feature is enabled, which model the installed app executes, or how long it retains audio.

## What to check in Reflect Forge

1. Start with a typed draft. Dictate “Open Reflect Forge and run the tests. Do not edit any files.” Verify the existing text, the negative instruction and the absence of a sent message.
2. Start a second recording and cancel. The original draft and any attachments should remain intact.
3. Test silence and denied microphone access separately. Each should leave the draft untouched and suggest a specific next step.
4. Before choosing a default model by accuracy, compare the same recordings on the target Mac. Check names such as “Reflect Forge,” “LoRA,” and “GGUF,” file paths, numbers and negation. Track time from Stop to editable text and memory use while the coding model is loaded. This reference study did not benchmark recognition accuracy.

## Bundled speech engine

Reflect Forge includes the quantized English [Moonshine Medium Streaming model](https://github.com/moonshine-ai/moonshine/blob/main/docs/models/available-models.md), with 245 million parameters, and [Moonshine Voice 0.1.6](https://pypi.org/project/moonshine-voice/0.1.6/). This is a speech recognizer that can run independently of the selected chat model. The [technical report](https://arxiv.org/abs/2602.12241) describes the model family. The selection prioritized offline operation, low memory use alongside the coding model, easy deployment and English command recognition. No head-to-head accuracy test against Whisper was performed.

The engine runs on the CPU after Finish. The live display shows input volume and elapsed time. The composer receives a completed transcript. English technical terms such as README, TypeScript, MLX and GGUF guide recognition. It can still mishear a name, a path, a number or a negative instruction. Confirm the exact text before sending. A short-lived helper releases the model after each request. A coding model can stay loaded.

### Recording and privacy

Reflect Forge asks for microphone access on the first recording. Audio is kept in a temporary WAV file accessible to the user, with a two-minute maximum. Normal completion, errors, cancellation and ordinary app shutdown remove the temporary file. A forced crash could leave a temporary file. The helper uses local weights and the app has no speech upload step. Once you choose Send, the text goes to your chosen model and can appear in local session history. External tools or model servers may have their own data policies.

If there is no level activity, choose the correct input in **System Settings → Sound → Input**. Check **System Settings → Privacy & Security → Microphone** for **Reflect Forge**. If your selection was previously denied, enable it there and reopen Reflect Forge. The permission for the earlier Next build may be listed separately.

### Verification

The original 0.3 Mac test used synthesized English, including four short coding prompts and a longer passage of approximately 28 seconds. An initial run lost the last word of the long prompt. Adding silence at the edges and adjusting how longer clips are segmented restored the full ending. Short recordings use separate timing to preserve their first word. In the final check the model preserved “Do not edit any files,” recognized “README,” “Python” and “TypeScript,” and produced the intended words in the longer sample. Punctuation and capitalization varied.

The test window exercises the real decoder with a generated clip in place of the microphone. It verifies insertion alongside typed text, cancellation and no automatic sending. Recorder tests cover invalid format, silence, short inputs and late audio. The screenshots show the test window with simulated input levels. These are integration checks. A live microphone, real room noise and the user's accent have yet to be tested.

### Source builds

The application bundle includes the pinned English model and two native libraries. The [manifest](Voice/manifest.json) lists original file hashes and the signed copies for local rebuilds. The installer checks these before use. The bundled [Moonshine license](Voice/Notices/Moonshine-LICENSE.txt), [ONNX Runtime license](Voice/Notices/ONNX-LICENSE.txt) and [dependency notices](Voice/Notices/ONNX-ThirdPartyNotices.txt) accompany the runtime. A full commercial distribution review remains separate.

## Optional speech model

![Local voice models](VoiceModels.png)

Open **Abilities → Voice input → Manage**. If you used Parakeet in an earlier build, check the installed recognizer and [upgrade notes](Upgrade.md) before downloading it again. The included English recognizer works without a download on macOS 15 and later. **Download Parakeet** installs an optional 685 MB pack on Apple silicon. It requires Python 3 from Apple's command line developer tools. Choose **Use** explicitly after the download. A recording finishes before decoding. Dictation can fill a prompt, a running task update or an answer to a clarification. Review and submit the text yourself.

[NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) supports 25 European languages. Forge uses the [community INT8 ONNX export](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8) with sherpa-onnx for local CPU decoding. The export quantizes NVIDIA's model, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The original and export are separate from this project's source. The choice adds language coverage without reserving the coding model's GPU. A single audio sample cannot establish superiority over Whisper on your voice.

The installer uses pinned file sizes and SHA-256 values for the model and Python wheels. Reflect Forge checks for an existing Parakeet installation in `~/Library/Application Support/Reflect Forge Next/VoiceModels/`. Leave the earlier model there while using it. New installations use `~/Library/Application Support/Reflect Forge/Unified/VoiceModels/`. Downloading contacts the package and model hosts. The decoder itself works offline. Cancel leaves an existing installation intact. Repair checks replacement files before switching them in. The recognizer is independent of active coding models and MCP profiles.

A test with the official English audio sample verified local decoding on the development Mac. A live microphone and the remaining languages were outside that test.
