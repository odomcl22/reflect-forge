# Reflect Forge 0.8.0 · Local models, agents and training

If you used an earlier build, see [the upgrade guide](Upgrade.md) before starting.

Open [Reflect Forge 0.8.0](build/Reflect%20Forge.app) and press **⌘7**. For Bonsai, follow [the single-prompt game trial](Bonsai.md) and [the agent flow example](Game-QA.md). Leave the LoRA field empty to try the base MLX model. To try the four-example test run, choose its `output` directory in the LoRA field and load the same Qwen2.5 Coder base. Click a path to see the complete location.

## Speech input

Use **⇧⌘D** or click the microphone in the message box. Dictate in English, then choose **Finish**. The editable transcript appears after recognition. Escape discards a recording. [See the speech study and privacy notes](Voice-study.md). [Run the desktop test](Test%20Reflect%20Forge.command) to check the installed decoder with a synthesized sentence and the agent workflow in a sample project.

See [Abilities](Abilities.md) for the optional multilingual download, skills, linked nodes and computer use.

## How the app runs

Reflect Forge is a Swift macOS desktop app. AppKit owns the window, menus, file pickers and confirmation sheets. The interface runs from files inside the application. A separate WebKit view handles websites. The app starts a model process only when requested. Local coding requires no account or hosted service.

| Choose | Where the model runs | What to select |
| --- | --- | --- |
| Bonsai | A local CPU client on this Mac | A [Bonsai-2.5 installation](Bonsai.md) with a supported checkpoint |
| GGUF | llama.cpp on this Mac, through an authenticated loopback connection | A trusted `llama-server` and compatible text `.gguf` file |
| MLX | [MLX-LM](https://github.com/ml-explore/mlx-lm) on Apple silicon, via a worker that stays loaded between turns | Python, a compatible MLX model directory and optionally its LoRA adapter directory |
| Ollama or OpenAI API | A server you start separately on this computer | Local base address and model ID |
| CLI | An executable on this computer | A program implementing the [JSON input and streamed text contract](README.md#bridge-contract) |

Reflect Forge keeps at most one managed inference process loaded. Training asks you to unload that process. Separately launched servers continue to consume memory. A model needs a compatible runtime, a working chat format and sufficient memory. Tool use also depends on the model following instructions. A custom CLI bridge is the extension point for other engines.

## Another Mac

The included binary targets Apple silicon and macOS 14 or later. Moonshine and the MLX packages used here require macOS 15 or later. Keep the extracted Reflect Forge folder intact in a user-writable location to retain automatic path suggestions. If macOS declines the ad hoc build, review the included source and build it locally with Apple command line developer tools using `./build.command`. The ZIP bundles the English voice model, Moonshine and ONNX Runtime. Coding model weights, llama.cpp, MLX and Soup remain separate. The training sample uses four fictional conversations.

For MLX, supply a trusted arm64 Python 3.11–3.13 installation. The tested environment used 3.12. Run the following from the extracted `Reflect Forge` directory. The first command installs dependencies from PyPI into a dedicated environment beside the `Reflect Forge` folder and downloads about 290 MiB of [Qwen2.5 Coder 0.5B Instruct 4-bit](https://huggingface.co/mlx-community/Qwen2.5-Coder-0.5B-Instruct-4bit) from Hugging Face. The helper checks the downloaded files against [a pinned revision and checksums](Tools/sample-model.json). Omit `--sample` to supply your own weights. Use a clean parent directory if another project already has a `.reflect-runtime` there.

```sh
./"Setup MLX.command" --sample
./"Setup MLX.command" --check
```

The setup keeps the existing `Reflect Models` and `Reflect Training Runs` folder names so earlier weights and training results remain available. Reopen Reflect Forge, choose **Models → MLX** and review the Python and model paths. The helper pins Soup CLI 0.78.1, MLX 0.32.5 and MLX-LM 0.32.2. Virtual environments depend on the Python installation that created them. Recreate the environment on a new Mac. You can also configure your own paths manually. With Finder's file picker, press **⌘⇧G** to enter a full path to a hidden directory.

For GGUF, select your own trusted llama.cpp server and weights. To work without any model installation, use an existing local server or try the deterministic [demo adapter](Examples/reflect-demo.py) with Python 3.

## Build an agent flow

Open **Agent flows** with **⌘5**. The starter uses a Planner to read the project, a Coder to propose changes, and a Reviewer to check the result. Select **Task** and enter your goal. Select any step to edit its name, instructions and tool permissions. Add a role with **Add step** or create a Custom step.

Drag cards to reposition them. Drag from an output port to the next input or use **Connect to**. Click a connection to remove it. The arrows determine execution order. **Run flow** validates one connected path from Task to Output with up to eight role steps. Each step receives your goal, excerpts from recent tool actions and the previous answer, subject to the context budget. All steps share one selected model. A new session records the steps and results. Flows save locally. Branches, loops and parallel execution are outside this version.

Chat steps have no tools. Plan steps can inspect the project. Agent steps can also propose edits and commands for approval. Inspect every diff and command. Approved commands and external programs have your Mac permissions and can act beyond the selected folder.

## Fine-tune a model

The [Soup CLI MLX backend](https://trysoup.dev/docs/mlx-backend) provides supervised fine-tuning on Apple silicon. Reflect Forge uses LoRA to save a small set of learned changes separately, so you can switch back to the unchanged base model. The GGUF path in Reflect Forge is for inference only.

1. Press **⌘6**, switch on Training and open **Training** from the sidebar or press **⌘9**. Choose the MLX base, [sample-training.jsonl](Examples/sample-training.jsonl) or your own dataset, a trusted `soup` executable, and an existing output directory outside the model.
2. For a first check use one epoch, rank 4 and learning rate 0.0001. Choose **Validate & preview**. Review the example, count and expandable YAML recipe. Validation checks the local model layout and data structure. It cannot guarantee model compatibility, useful examples or a fit in available memory.
3. Choose **Export recipe** to write the normalized examples and YAML without running training. Or choose **Train adapter** and approve the local process. If prompted to unload your model, unload it and choose **Train adapter** again. Follow the log or stop the run.
4. After success choose **Load in Models**. Confirm the base, Python environment and adapter directory. For an older run, browse to its `output` folder in Models. To return to the base, clear the adapter field and reload.
5. Compare replies with and without the adapter on a separate set of prompts you kept out of training. For coding tasks, compare tests passed, correct tool usage and rejected or unnecessary actions.

Use UTF-8 JSONL with one object per line. A record can contain a `messages` list with an optional initial system message and alternating user and assistant turns ending with an assistant reply. Reflect Forge also converts `prompt` plus `completion`, or `instruction` plus optional `input` and `output`. Each training file is limited to 64 MiB, 100,000 examples and 1 MiB per line. The starter recipe uses at most 512 tokens per example, batch size one and no validation split. Keep examples short enough that the response fits. The app checks the structure of the returned adapter and its rank.

Each export or run creates a private folder containing a **copy of the dataset** and `soup.yaml`. Successful runs include `output/adapter_config.json` and `output/adapters.safetensors`. Partial runs can leave files. Keep confidential material and credentials out of datasets and logs. Reflect Forge requests offline operation from the selected runtime. Only run programs you trust.

## Browser and screenshot review

Use **⌘⇧B** to open the Reflect Forge browser alongside your project. Enter a URL, including a local development address, or search with DuckDuckGo. Web requests go to those sites. This temporary WebKit session uses separate storage and has no Reflect Forge tool bridge. Closing the pane discards its session. File upload, download and media capture prompts are disabled.

**Share text** adds the selection or an excerpt of visible text, up to 6,000 characters, to your editable draft. **⌘4** opens a screenshot you select and uses Apple's Vision framework on the Mac to extract up to 10,000 characters of text. Check the draft for secrets and recognition errors. Only send the text you want the selected model to receive. The original image stays out of the prompt. For agent research, enable **Web search & reading** under Abilities. Each search or read asks for approval before loading the page and returning its text and links. The page is untrusted input. For desktop actions, see [computer use](Abilities.md#choose-a-computer-use-provider).

## Distribution choices

| Target | Practical next step |
| --- | --- |
| Full Mac app | For distribution outside the store, package and test trusted runtime dependencies, sign with Developer ID, enable the hardened runtime and notarize. Review redistributable licenses for any bundled models and engines. See [Apple's guide to Mac distribution](https://developer.apple.com/macos/distribution/). This ZIP is an ad hoc development build. |
| Mac App Store | Develop a sandboxed, self-contained edition with user-selected project access, security-scoped bookmarks and a bundled inference engine. Replace unrestricted shell execution, arbitrary executable selection and external Python installation with bounded features. Review [Apple guidelines 2.4.5 and 2.5.2](https://developer.apple.com/app-store/review/guidelines/) before submission. Apple decides approval. |
| Windows | Port the native window, process management, file pickers, approvals, OCR and WebKit bridge. A Windows host using WebView2 could reuse the JavaScript interface, agent logic, flow data and model protocol. Start with llama.cpp and local HTTP backends. Training would need a separately tested Windows backend. This package has no Windows or iOS binary. |

## Reference study

The [original study](Reference-study.md) covers Bionic and Claude. For this extension, the Reverse Engineer workflow was limited to a read-only inventory of the three supplied bundles and a separate review of public documentation. No account data or browser profiles were accessed. No reference app code, assets, installers or embedded instructions were used in Reflect Forge. Bundle observations give clues about product structure. They do not establish how an app works internally.

| Reference | Evidence and design choice |
| --- | --- |
| Unsloth Studio 0.1.934-beta | Its Mac bundle contains a launcher, an installation script and a local-network usage description mentioning the browser pane. [Unsloth Data Recipes](https://unsloth.ai/docs/new/studio/data-recipe) describes a visual dataset editor. Reflect Forge adopts preview and validation for training, and uses draggable nodes for agent roles. Training runs through Soup. |
| ChatGPT 26.1209.22210 | Its resources include application and webview archives. The [desktop browser guide](https://help.openai.com/en/articles/20001277-using-the-built-in-browser-in-the-chatgpt-desktop-app) informed the separate browsing pane and explicit handoff to chat. Reflect Forge uses Apple's WebKit. |
| Gemini 1.156.7.1764 | The bundle includes a Git helper and folder usage descriptions. [Gemini for Mac](https://support.google.com/gemini/thread/425384124/introducing-gemini-for-mac-a-native-ai-experience-for-your-desktop?hl=en) describes bringing desktop context into a conversation. Reflect Forge uses a selected screenshot and local text recognition. |
| Soup | The [Soup project](https://github.com/MakazhanAlpamys/Soup) and [configuration guide](https://trysoup.dev/docs/configuration) informed the visible recipe and local execution. This UI exposes supervised MLX LoRA training. Other Soup methods are outside this build. |

## What was tested

These earlier checks document the original training and workspace integration. See [verification and limits](Checks.md) to repeat the checks on your build.

A live run on the M2 Mac used four fictional conversations, one epoch and a rank-4 LoRA adapter with Qwen2.5 Coder 0.5B Instruct 4-bit. Soup completed four steps and produced a 1,091,411-byte adapter. Reflect Forge loaded the base and the adapter, streamed two responses and unloaded the worker. This checks integration only. There was no held-out quality evaluation. The optional setup helper's environment and model checks passed on this Mac. A fresh installation on another computer remains untested.

The window test used sample data to exercise the flow canvas, training preview, file review, browser selection and local OCR. A separate live browser check verified HTTPS navigation and Back. The [README](README.md#verification-notes) describes additional tests.

## Repeat the live checks

From the Reflect Forge directory, run these only with a trusted environment and base model. The training command starts a new job and writes a separate copy of the dataset. Pass the resulting absolute output directory as a final argument to the MLX command to check the adapter.

```sh
parent="$(dirname "$PWD")"
envdir="$parent/.reflect-runtime/bin"
base="$parent/Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit"
./test.command --mlx "$envdir/python" "$base"
./test.command --train "$envdir/soup" "$base" "$PWD/Examples/sample-training.jsonl" "$parent/Reflect Training Runs"
```
