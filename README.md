# Reflect Forge 0.8.0

Reflect Forge is a local coding workspace for Apple silicon Macs. It keeps project files, agent runs and code reviews separate from Reflect, the personal assistant.

Open [Reflect Forge.app](build/Reflect%20Forge.app) in the build folder. The Swift desktop host uses AppKit, an embedded WebKit interface, and a separate browser view. You can use a local model without a cloud account. This development build is ad hoc signed and targets macOS 14 or newer. Bundled Moonshine dictation and the supplied MLX setup require macOS 15 or newer. Testing took place on an M2 Mac with 8 GB of unified memory and macOS 15.3.

[Getting started, training and distribution](Studio-guide.md) · [Home](Preview.png) · [Agent flows](AgentFlows.png) · [Training](Training.png) · [Change review](Review.png) · [Original reference study](Reference-study.md)

## Development and testing

The project began with the [original design goals](Project-origins.md). The consolidated harness uses Swift and AppKit for the Mac host and a local WebKit interface for the coding workspace. Development pairs integration tests with recorded local-model trials. The [test sources](Tests/) and [verification report](Checks.md) show which checks used real runtimes and which used fixtures. Run `./test.command --offline` with Node.js and Apple developer tools. For a fresh source checkout, run `./"Setup Voice.command"` to obtain pinned speech assets before `./build.command`.

## What changed in 0.8.0

Reflect Forge 0.8.0 brings **Reflect Forge 0.3.1** and **Reflect Forge Next 0.7.0** together in one app. It uses Next’s agent controller and the original Forge name and bundle identifier, `dev.reflect.forge`.

- **Coming from Forge** — Keep using local models, dictation, the browser and draggable flows. Press **⌘6** to open Abilities for skills, plugins, MCP connections and optional Training. Press **⌘8** for Computer use.
- **Coming from Next** — Look for **Reflect Forge.app**. The agent can still ask questions during a run, accept corrections, check work and resume paused tasks.

Quit older builds before opening the new app. See [Upgrading and restoring an earlier build](Upgrade.md) for saved data and backups. Some screenshots and test reports show the build used when they were recorded.

## Try Computer use in under a minute

Press **⌘8** and choose **Open practice pad**. Send **Click Pin note** in Dry run, then try Guide and Background. In Guide, look for the mint outline. In Background, watch the box change. This exercise works without a coding model, Freefall installation or desktop permission. Use **⇧⌘D** for optional dictation on supported Macs.

![Practice pad with Guide highlighting the checkbox](ComputerUse.png)

[Desktop controls and privacy](Desktop-Ability.md) · [What comes from Freefall](Freefall.md) · [Agent approval example](PracticeAgent.png)

## Start with Abilities

Press **⌘6** for [Abilities](Abilities.md). Keep a project and its workflows when switching local models. **Connections** lists MCP servers, **Skills** holds reusable instructions, **Plugins** groups skills and dependencies, and **Tools** shows which actions a role can request. Training is hidden until you enable it. Once enabled, open it with **⌘9**.

![Abilities on Mac](Abilities.png)

- **One example to try** — Import [Review bench](Examples/review-workflow.json) from **Plugins**, enable it, then select **/review-scope** in Skills. Open a project and add a filename and question. In **Agent flows**, choose a Plan node and set **Linked skill** to reuse the same review.
- **Clarify or steer** — Answer a [quick question](Clarify.png) with a choice, text or dictation. During generation, type an update and press Return. The superseded answer cannot trigger an action. Use the square Stop button or Escape to end a run.
- **Voice input** — Open **Voice input → Manage** to add [Parakeet TDT v3](Voice-study.md) or keep the included English recognizer. Use **⇧⌘D** to start and finish a recording. Review the transcript before sending.
- **External access** — Choose [a local MCP server](MCP.md), [Freefall](Freefall.md) or [one Mac app](Desktop-Ability.md). A saved profile never launches itself. Every new session of the desktop app starts disconnected.

[Current checks and limits](Checks.md) · [Design references](Design-notes.md) · [Build and distribution](Studio-guide.md#distribution-choices)

## Bonsai and browser games

Choose **Models → Bonsai** for the V19 Circuit, V18 Lattice and V17 Trellis CPU clients. Start in an empty folder to build and check a single-file browser game with one prompt. The optional **Game QA** flow lets you inspect, test and report on a saved game.

In a new session with an empty folder, a guided game build now gets **one repair attempt** after a source check or completed browser test fails. Leave at least seven tool steps available for a write, read, check and repair cycle. Each edit and browser test still needs review. A passed smoke test does not establish correct gameplay.

[Model setup and live trial](Bonsai.md) · [Smaller model results and repeatable tests](Small-models.md) · [Use the game review nodes](Game-QA.md)

## Try the agent loop

Use an empty folder for this exercise so you can see exactly which files the agent creates.

1. In **Models → MLX**, review the suggested paths and load the base model. Open your empty folder. Leave **Agent** selected.
2. In a new session, try “Design a web page called Orchard with a heading, a button to count apples, and a visible counter that starts at zero. Make the button functional.”
3. Look for a complete proposed `index.html`. Read the diff and choose **Apply edit** or **Skip**. Skipping ends the run. After approval, **File matched** means the host compared the on-disk bytes against the reviewed edit. It says nothing about runtime behavior. Review generated code before opening it.
4. Try a second task with a model that supports structured actions. Ask it to create `about.html` and `site.css`, link the stylesheet and read back the files. Watch the tool list and model call count. The optional half-billion-parameter sample model may struggle with this exercise.
5. **Paused** records why the controller stopped. If the model is stuck, choose **Models** to switch it or load it again. **Continue** gives the same task a fresh budget and requires new approvals. The last paused task can be reopened in Recent sessions. The controller compares earlier tracked edits to their saved hashes. When a file differs, inspect it and submit a fresh request. Stopping or pausing never rolls back applied edits.

[Multi-step run](MultiStep.png) · [Pause](Paused.png) · [Continuation](Continued.png) · [Verification](Checks.md)

## How the controller works

A single user request can span many model calls. Each valid tool request receives a real result before the next call. The controller keeps a compact record of the goal, edited paths, command outcome and remaining work. This follows the general cycle described in [OpenAI’s Codex engineering article](https://openai.com/index/unrolling-the-codex-agent-loop/). Inference uses the local backend you select. Forge never silently switches to an online provider.

- **Agent** looks for an unfinished promise, a malformed action, missing edits on clear build requests, common explicit filenames and requested checks. It asks for another action when work is missing. These English-language rules can miss an instruction or misclassify it. They cannot certify that arbitrary programs meet their requirements. Read the actual diff and command output.
- An empty or interrupted response can trigger one fresh model request. Partial tool output is discarded. A repeated read during an edit task gets one redirect. Duplicate commands before an intervening edit, declined actions, stop requests, refusal or a hard limit can end the attempt. No action is reconstructed from a damaged JSON object.
- **Settings** defaults to 12 tools per request or flow node, adjustable from 1 to 40. The controller permits at most two consecutive corrective prompts and four total. Model calls are capped at the tool budget plus five. A repeated stall pauses the task. Long-running operations retain the existing backend timeouts.
- **Guided pages** help small models in a fresh session with an empty project and a clear single-page request. The model supplies the full HTML source. The controller handles the path, review and read-back, so one model call can produce multiple host actions. Basic static checks catch incomplete markup and some missing literal IDs. Up to two new drafts can be requested. Generated code never runs automatically. Turn off this path under **Settings** for the ordinary tool protocol.
- The general loop and flow nodes share the controller. The next node gets recent tool results, subject to the context budget. Flow order is still sequential. A paused Agent node can resume at that node. Chat stays text-only and Plan stays read-only.

## Try dictation first

1. Open **Reflect Forge 0.8.0** on an Apple silicon Mac with macOS 15 or later. Leave the model picker closed. Type “Please check my work.” in the message box.
2. Click the mic next to Send or press **⇧⌘D**. Allow microphone access when macOS asks. Wait for **Listening** and check that the level meter reacts.
3. Say “Open Reflect Forge and run the tests. Do not edit any files.” Choose **Finish** or press **⇧⌘D** again. Your words should appear beside the draft and the conversation should stay unsent.
4. Check the text, especially names and negations. Correct it before sending. To test cancellation, start a second recording and press **Escape**. Your draft should stay intact.

English speech recognition runs locally once you finish. Each clip is limited to two minutes. No coding model or network connection is required. [Recording preview](Dictation.png) · [Transcript preview](Transcript.png) · [Speech model choice, privacy and troubleshooting](Voice-study.md)

## Double-click test

In Finder, open [Test Reflect Forge.command](Test%20Reflect%20Forge.command) from this folder. It requires Apple's command line developer tools, a writable source folder, and the Samantha macOS voice. A separate test window opens, works on its own sample project and closes. Leave it alone while it runs. The check validates the app signature, runs generated audio through the release decoder, tests the composer, browser, screenshot reader, edits and undo, and runs Planner → Coder → Reviewer using the demo adapter. If the adjacent sample MLX environment is available, it asks that model two fixed questions. No physical microphone is used.

The last line of `build/Reflect Forge test results.txt` reports the outcome. If MLX is skipped, the app and speech results are still available. The test leaves its sample project and screenshots in `build/`. Run the microphone check above separately.

## First run

1. Choose **Models → MLX**. With the sample setup, the app suggests a Python environment and the Qwen2.5 Coder model. Review the paths, leave the adapter blank and choose **Load model**. Alternatively, **GGUF** suggests the nearby llama.cpp server and Qwen3.5 weights. No model starts automatically. On another Mac, follow [the setup guide](Studio-guide.md#another-mac).
2. Select **Chat** and ask a short question to confirm the model works. Use **⌘O** to open a project folder you trust.
3. Choose **Plan**. Ask “Read README.md and summarize the setup steps.” Click a completed tool row to see what the model received.
4. Choose **Agent** for changes. Try “Propose a small documentation improvement and wait for my review.” Read the diff, then apply or skip. Review each shell command separately.
5. Open **Agent flows** for a draggable Planner → Coder → Reviewer example. Edit the starting task and choose **Run flow**. **Skills** stores reusable prompts and modes. Type `/` in a blank composer to expand a skill. **Settings** controls the recent history budget and tool-step limit.
6. Turn on **Training** in Abilities to preview sample conversations, export a Soup recipe or fine-tune a local adapter. Use **Browser** for side-by-side reference material or **Review Screenshot** for on-device text recognition.

The small suggested models help check the connection. For challenging coding work, choose an instruction-tuned model with enough context and test its tool use. English dictation ships inside the app. The ZIP excludes coding model weights, Python, Soup, llama.cpp, personal histories and training runs.

## Local backends

| Choice | What to supply |
| --- | --- |
| Bonsai | A local Bonsai-2.5 installation with a V19 Circuit, V18 Lattice or V17 Trellis checkpoint, native text client, manifest and shared libraries. |
| MLX | A trusted Python environment with MLX-LM, a local text model directory with its tokenizer and safetensors weights, and optionally a matching LoRA output folder. Reflect Forge loads one worker and streams over private pipes. Cancelling a generation unloads the worker. |
| OpenAI-compatible | A local Chat Completions server. For example, enter `http://127.0.0.1:1234/v1`. Choose Discover, or type a model ID directly if the server has no model listing. |
| Ollama | A local host such as `http://127.0.0.1:11434`. Reflect Forge uses the native tags and chat endpoints. |
| GGUF | A trusted executable named `llama-server` and a compatible text GGUF. Reflect Forge starts one process on a random loopback port using an ephemeral key, 8192 context tokens and one request slot. Stop it in Models or quit Reflect Forge. Loading MLX stops the GGUF server. Switching to a client or CLI can leave it loaded until you unload it. |
| CLI | The absolute path to a trusted executable implementing the bridge below. This supports custom runtimes without changing the interface. |

The built-in HTTP clients accept only localhost, 127.0.0.1 and ::1. They decline redirects. Trust the service you select, since a local proxy can forward prompts. The managed GGUF launcher expects a recent llama.cpp supporting automatic port assignment, offline mode, `--no-mmproj`, and `LLAMA_API_KEY`. For other versions you can start your own compatible server and use its loopback address.

### Bridge contract

Every turn starts a process with no arguments. The full request is written as one UTF-8 JSON object to stdin. The input closes after the newline. The executable writes streamed plain text on stdout, sends diagnostics to stderr and exits with zero for success. The model ID is optional. Use an absolute interpreter in your shebang or an executable that knows its own runtime path.

```json
{"model":"my-local-model","messages":[{"role":"system","content":"..."},{"role":"user","content":"..."}]}
```

[Examples/reflect-demo.py](Examples/reflect-demo.py) is a working deterministic adapter, useful for trying tools without model weights. Choose it under CLI, open a disposable folder with a README, select Agent and ask “Create a workspace note.” It will request the listing, read the README when present, then propose `reflect-note.md`. It requires Python 3. Replace its response function with the inference call for another runtime.

### Tool protocol and boundaries

The model returns either Markdown or one complete JSON object. A representative turn looks like this.

```json
{"tool":"read","args":{"path":"README.md","start":1,"count":80}}
```

The controller returns the result as a user-role message with a `Tool result (read)` header and JSON data. Plain text models can use this format without native function calling. Following the protocol depends on the model. Full content proposals from agents are create-only. Existing files require an exact find/replace. Each write still requires review. The controller also accepts a terminal `finish` tool with a `summary` string and a `blocked` tool with a `reason` string.

| Mode | Automatic access | Requires your approval |
| --- | --- | --- |
| Chat | Conversation and explicitly attached file previews | No model tool calls |
| Plan | Inspect the project, ask questions, list connected tools | Each agent web request. Edits and commands unavailable |
| Agent | Plan tools plus staging an edit preview | Each write, shell command, game check, web request, MCP invocation or desktop action |

- The project tools reject traversal, links, common credential paths and binary files. They do not detect every secret in source code. File previews default to 400 lines and at most 64 KiB. The file limit is 512 KiB. Search stops at 100 hits or its work budget.
- Reflect Forge checks for intervening changes before applying or undoing edits. Undo covers the most recent edit per file, up to 32 distinct files, while the project stays open. File replacement preserves ordinary permission bits. Keep a separate backup for extended metadata. Undo cannot reverse shell commands.
- Git inspection expects a repository rooted at the chosen folder and skips linked worktrees and configurations with executable filters. New untracked files may have only status entries. Applied patches remain in session history.
- **Approved commands and trusted executables run with your Mac permissions.** They can read and write outside the project or access the network. Check the exact command and executable path. The command runner uses a fresh zsh process, with 90 seconds and 64 KiB of displayed output per command.
- Forge stores session text, tool output excerpts, diffs, preferences and paths in unencrypted JSON under `~/Library/Application Support/Reflect Forge/Unified/`. See the [upgrade guide](Upgrade.md) for the earlier storage locations. Reflect’s personal memory stays separate. Delete a session from its sidebar menu. API keys stay in memory. Your selected backend receives the conversation, attachments and tool results. Older messages and large results can be shortened to fit the character budget.

## Controls

Use **⌘N** for a new session, **⌘K** for session search, **⌘B** for the sidebar, **⌘1** for project files, **⌘2** for changes, and **⌘3** for commands. Use **⌘⇧B** for the browser, **⌘4** for screenshot review, **⌘5** for flows, **⌘6** for Abilities, **⌘7** for models, **⌘8** for Computer use and **⌘9** for Training once enabled. Press Return to send, Shift–Return for a new line and Escape to stop a run. The file drawer searches literal text with Return. Select a file to attach its preview or edit it manually.

## Build and verify

Run these from the Reflect Forge source directory. The app compiles with Apple command line developer tools. The build restores pinned voice assets from the existing app when needed. For a source-only checkout, run `./"Setup Voice.command"` to download the missing engine and English model before building. The release app already contains them. The test suite also uses Node and Python 3.

```sh
./build.command
./test.command --offline
./test.command
./test.command --window
./test.command --page mlx
./test.command --steps
./test.command --live /absolute/path/to/llama-server /absolute/path/to/model.gguf
```

The offline tests exercise tools, the agent protocol, flow graphs, training fixtures and the executable adapter. The standard tests add temporary HTTP fixtures bound to loopback. The window option adds a separate QA build and an isolated sample project. The live option starts and stops the named local model process. See the [live MLX and training checks](Studio-guide.md#repeat-the-live-checks) for additional commands. To rebuild the icon, run `swift Tools/Icon.swift` and `python3 Tools/pack-icon.py` before building.

## Where to extend it

Start with the [Abilities cookbook](Abilities.md#extend-the-host). The browser-side registry describes the request format and required mode. The native host owns the connection, user approval and actual action.

- `UI/registry.js` validates plugins and expands skill dependencies. `UI/abilities.js` manages the catalog, requests for clarification, and updates.
- `Sources/AbilityHost.swift` routes trusted native operations. `Sources/ForgeMCP.swift` and `Sources/DesktopAbility.swift` implement local server and accessibility sessions.
- `Sources/DictationLibrary.swift` and `Runtime/parakeet.py` install and run the optional speech model.

- `Sources/App.swift` owns the AppKit window, native pickers, storage and WebKit message bridge. It loads only bundled interface files.
- `Sources/Models.swift` handles model discovery, streaming, CLI execution, timeouts and cancellation. `Sources/GGUF.swift` manages the optional llama.cpp child process.
- `Sources/DictationRecorder.swift` owns microphone permission, recording and the level meter. `Sources/Dictation.swift` manages the temporary file and cancellation. `Runtime/VoiceHelper.swift` loads Moonshine in a short-lived process. `UI/voice.js` inserts the result into the draft.
- `Sources/Browser.swift` owns the temporary browsing session. `Sources/Review.swift` lays out the split view and extracts text with Vision.
- `Sources/MLX.swift` supervises `Runtime/mlx_worker.py`. `Sources/Training.swift` validates the data, writes Soup recipes and monitors training.
- `UI/flows.js` edits and checks the graph. `UI/studio.js` passes results between steps, displays training and handles shared text.
- `Sources/Workspace.swift` implements file, search, Git, patch and command operations.
- `UI/tasks.js` identifies tasks and checks single-page drafts. `UI/runs.js` handles progress, recorded tool results and continuation.
- `UI/agent.js` sets tool policy, maintains context and runs the loop. `UI/app.js` renders the session and asks for review. `UI/skills.js` manages personal prompt templates. `UI/art.js` draws the original landscape.
- Add an inference backend through a CLI bridge first. For a native protocol, add discovery and chat handling to Models, expose the configuration in the model picker and add a local fixture. For a new tool, define its mode and argument rules, implement it in Workspace, and add the matching UI review path and negative tests.

## Verification notes

The following experiments were recorded during development of the earlier builds. See [verification and limits](Checks.md) for repeatable checks and [the upgrade guide](Upgrade.md) for how to check your saved work.

The workspace suite passed 95 checks. Native and JavaScript tests covered proposals, repeated calls, failed commands, step limits, partial streams, approvals, cancellation and file hashes. The browser, dictation and flow checks use synthetic data. The desktop regression adapter in `Tests/multistep.py` first returned a promise, then proposed an edit, requested a read and returned a summary. The native test required exactly one user request and an approved file on disk. A second scenario deliberately claimed completion after one of two files. The saved session resumed and requested the missing edit separately.

The [multi-call MLX trace](MLX-steps.txt) shows how the small model originally attempted to replace text in a nonexistent file. The host returned the failure and narrowed the next request to a new-file proposal. The model supplied the correct content on the second call and summarized on the third. The fixture only accepted the expected file and text in memory.

A separate [live page test](MLX-page.txt) used the local Qwen2.5 Coder 0.5B Instruct 4-bit MLX model with simulated file tools and the Orchard prompt above. The revised workflow generated the page, and an independent offline browser check verified that the counter advanced twice at both 390 and 1280 pixels. This was one sample. For ordinary web pages, the app checks the source and compares the saved file. Guided browser games also support a reviewed WebKit check. The test runner needs the adjacent model paths and writes the synthetic source as text under `build/tests/`. The graphical regression suite remains separate from this live experiment.

## Build release archives locally

Run `./"Setup Voice.command"` for a fresh source tree, then `./build.command`, `./test.command --offline` and `/usr/bin/python3 -I -B Tools/package.py`. The packager verifies the app's signature, version and UI files before writing separate **Mac** and **Source** archives and SHA-256 files beside this folder. Review their contents before publishing. The source version excludes the app, recognizer assets, checkpoints, connector installations and private session data. The Mac archive contains the same source and the ready-to-run development app with English speech support.
