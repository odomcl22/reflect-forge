# Orbit Rally with small local models

Four small local checkpoints tried the original request. Two produced files that reached WebKit. The other two stopped before writing. None of the four single-answer runs produced a playable game.

| Model loaded by Forge | Launch and answer | Whole trial | Saved HTML | WebKit result |
| --- | ---: | ---: | ---: | --- |
| Qwen2.5 Coder 0.5B Instruct, MLX 4-bit | 7.0 s | 11.4 s | 1,114 bytes | No visible canvas or game controls |
| Qwen3.5 0.8B, GGUF Q8_0 | 104.9 s | 108.9 s | 6,999 bytes | Undefined `ballSpeed` at line 133 |

The 0.5B reply incremented a number every second and changed an internal count with the arrow keys. It contained no paddles, ball or computer opponent. The 0.8B reply included a canvas and a left/right keyboard handler, but its first update stopped before rendering. Source inspection also found an undefined `paddleY`, no second paddle and a scoring condition that the preceding wall clamp prevents.

These were single trials on an 8 GB M2 Mac. The timings include model startup and shutdown, exclude compilation, and do not predict the result of another prompt. The two checkpoints use different architectures, quantization, runtimes and generation settings. The [extended Bonsai trial](Bonsai.md) is a separate comparison with a larger output allowance.

## What the models received

> Build and test a tiny browser game called Orbit Rally. Let me play paddle tennis against the computer with the arrow keys and show the score.

The system and user messages matched the prior Bonsai run exactly. Each small model started from an empty project, received one model call, and supplied all of its own code. The [controller](UI/agent.js) handled the folder check, standalone HTML formatting, creation, read-back and offline WebKit test. The runner preapproves only creating `index.html` in the empty project and checking it. No follow-up coaching, repair or shell access was given to the model.

## Repeat with installed local models

From the source folder on an Apple silicon Mac, use a logged-in desktop session, Apple developer tools, Node.js and a trusted local runtime. Choose a new output folder for each run. Model files and executables are separate from the source archive.

```sh
./test.command --small-game mlx "../New Orbit MLX" "/absolute/path/to/mlx-python" "/absolute/path/to/mlx-model-directory"
./test.command --small-game gguf "../New Orbit GGUF" "/absolute/path/to/llama-server" "/absolute/path/to/model.gguf"
```

For the original development layout, omit both final paths. The defaults expect the adjacent `.reflect-runtime/bin/python` and `Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit` for MLX. GGUF uses `Bonsai-2.5/runtime/bin/llama-server` and `Bonsai-2.5/small/original/Qwen3.5-0.8B-Q8_0.gguf`. The GGUF server listens only on the loopback interface for the duration of the request. Each run uses the app's [native inference adapters](Tests/SmallTransport.swift).

A failed check returns a nonzero exit code. Inspect the output folder before retrying. `trial.json` contains the messages, source hashes, times, tool results and failure reason. `model-output.txt` preserves the visible model reply. If Forge accepted the HTML, `Project/index.html` contains the saved version with any wrapping Markdown fence removed and a final newline. To repeat just the browser check, run `./test.command --browser-check "../New Orbit GGUF/Project/index.html"`. A passing smoke test still needs separate gameplay checks for movement, scoring and the opponent.

## Two more trials with compressed Qwen models

Pocket and Pocket Lean are local derivatives of Qwen3.5 0.8B. They live in the Bonsai development folder but contain no Bonsai weights. The smaller files reduce storage relative to the 811.84 MB Q8_0 file. All four original trials used the same message pair and ran one at a time. None produced a playable game.

| Model | GGUF size | Whole trial | Visible reply | Outcome before WebKit |
| --- | ---: | ---: | ---: | --- |
| Pocket Lean V8 Q8/Q4 | 693.20 MB | 113.8 s | 9,117 bytes | The original parser rejected usage notes before a single fenced HTML block. |
| Pocket V8 Q8/Q5 | 711.78 MB | 248.1 s | 0 bytes | The model reached its token limit before any visible answer arrived. |

To run those models with the current controller and the original local folder layout, use fresh destinations.

```sh
./test.command --small-game gguf "../New Orbit Lean" "../Bonsai-2.5/runtime/bin/llama-server" "../Bonsai-2.5/v8/pocket/lean/Qwen3.5-Pocket-Lean-V8-MoE-Q8-Q4.gguf"
./test.command --small-game gguf "../New Orbit Pocket" "../Bonsai-2.5/runtime/bin/llama-server" "../Bonsai-2.5/v8/pocket/Qwen3.5-Pocket-V8-MoE-Q8-Q5.gguf"
```

## Offline replay of the Lean reply

The updated parser accepts a single complete HTML block surrounded by usage notes. A separate replay used the original Lean bytes and made zero model calls. Forge extracted the document and caught a real defect before saving it. The script uses `startBtn` while the button is named `btnStart`. The file and browser steps therefore never ran. Source review also found an impossible collision test and a scoreboard that displays ball coordinates. The original reply is unchanged.

With the evidence archive unpacked beside the Forge source folder, run this command from that source folder. The expected result is a nonzero exit and a missing `startBtn` diagnostic.

```sh
./test.command --replay-small "../Orbit Rally Lean" "../New Orbit Lean Replay"
```

The replay verifies the original messages, rejection, tool history and reply hash. It records the original trial hash in a fresh directory. The other three replies were ineligible for this replay because two reached WebKit and one returned no visible text.

`Orbit-Rally-Small-Trials.zip` includes the four original trials and the separate Lean replay. Each contains a trace, visible model output and the exact runner source files listed by hash in the trace. Only the MLX and Q8_0 trials contain a saved project. Treat the generated HTML as untrusted and use the isolated browser check. The archive contains no weights or executables.

## One automatic correction in Forge 0.7.0

The guided game workflow starts from a new conversation and an empty directory. It checks the draft, asks to save it, reads the saved file and offers a WebKit smoke test. A failed source check or completed failing browser check can trigger **one** more model answer. Forge uses the diagnostic, the original request and, when appropriate, the complete draft that failed. A user can still decline each review. A replacement has to match the exact bytes Forge previously verified. The controller pauses if the replacement fails, the file changed, the budget is insufficient or a test could not run.

To test the repair loop, two additional trials used the same initial messages in new folders. The [runner](Tests/RecoverGame.cjs) allowed only two model calls and the [test workspace](Tests/RecoveryWorkspace.swift) allowed only the new file and one exact replacement. I supplied no manual feedback or game code. The original benchmark still uses one answer. These additional runs test the controller, so their timings may include other build activity.

| Model | First failure in the new run | Automatic correction | Total |
| --- | --- | --- | ---: |
| 0.5B MLX | No visible canvas or controls | Added a canvas. WebKit stopped at `event.key` on line 43. | 14.6 s |
| 0.8B GGUF Q8_0 | WebKit found an uninitialized variable on line 117. | The model hit its token limit. Forge kept the first file and had no replacement to test. | 324.4 s |

Neither correction produced a verified game. The MLX run exercised the full two-write, two-test loop. The GGUF run demonstrated that an incomplete second answer cannot overwrite the file. The GGUF checkpoint returned a different first draft on this run, so its initial error differs from the single-answer benchmark.

The two runs can be repeated separately with fresh output folders. The same optional runtime and model arguments described above are supported.

```sh
./test.command --recover-game mlx "../New Orbit MLX Recovery"
./test.command --recover-game gguf "../New Orbit GGUF Recovery"
```

`Orbit-Rally-Recovery-Trials.zip` contains the two new traces, model outputs, saved files and the corresponding runner sources. Use the two entries in `calls` to distinguish the initial request from the automatic retry. Each `gameCheck` entry identifies the tested file by SHA-256 digest.
