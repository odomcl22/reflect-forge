# Bonsai in Reflect Forge

## Select a checkpoint

1. Launch **Reflect Forge.app** from the build folder. The app supplies the native model transport, workspace and browser tester.
2. Choose **Models → Bonsai**. If the project is beside the Bonsai-2.5 installation, Forge fills the path automatically. Otherwise click **Browse** and pick the folder that contains the version directories.
3. Select **V19 Circuit**, **V18 Lattice** or **V17 Trellis** and click **Use Bonsai**. Review the path to the CPU executable. Choosing a folder lists checkpoints without running the model. Selecting a model unloads an existing Forge MLX worker or GGUF server.

![Bonsai picker](BonsaiModels.png)

The app starts the selected client for each reply. The local checkpoint, libraries, build manifest and native executable must remain together. No model download or local HTTP service is required. The final code runs with your Mac permissions, so select an installation you trust. The development build supports the text clients only.

## Run a one-prompt game trial

Open a new empty folder. Use **New session → Agent** and keep **Guide single-page builds in empty folders** on. Allow at least four tool steps for the first check, or seven for a repair and retest. Send one message.

> Build and test a tiny browser game called Orbit Rally. Let me play paddle tennis against the computer with the arrow keys and show the score.

Forge checks the folder and asks for a standalone HTML document. The system message supplies the delivery format. There is no starting code. The model chooses the design and implementation. Review the diff, choose **Apply edit** to save, and approve **Run browser check** to exercise the saved page. You can decline either request. If a source check or a completed browser check fails, the desktop app can ask for one corrected draft. Any replacement and retest require separate approval. The command-line benchmark below still takes a single answer for comparison with the original runs.

The browser check uses a separate, temporary WebKit page without the Forge bridge. It blocks external resources, samples rendered changes, dispatches simulated input, and reports exceptions. Hidden WebKit views can pause animation. In this case the test advances pending animation callbacks and reports how many it advanced. A changing canvas alone cannot tell you who won a point. Manually test both key directions, paddle hits, missed returns, score changes, and any restart control.

Try the [Game QA node walkthrough](Game-QA.md) on the saved folder as a separate exercise. The flow uses the selected model for each role. Its Inspect step can read, Test can request actions, and Report can summarize.

## Generation time and limits

This is a 26B-parameter CPU model. A full game can take over an hour on an 8 GB Mac. The page draft displays a character count. Keep the Mac awake and press Esc to stop. A token is a fragment of text, not necessarily a word.

The transport encodes system, user and assistant messages in order, uses the checkpoint's non-thinking format, and streams UTF-8 through pipes. A versioned CPU client can generate up to 512 tokens per call. At the limit Forge feeds the original prompt and exact answer prefix back into the same executable. It adds no new user turn or repair instructions. One answer may use up to eight such blocks. The client also enforces an 8,192-token total context and a byte limit. Stop markers, process failures, truncated streams and cycles are checked before a reply can request an edit.

## Reproduce from source

From this directory with Node.js and Apple developer tools, use the following commands. The live command creates a Project subfolder and an evidence record under a fresh output path. It preapproves creation of index.html in that empty folder and one browser check. It gives the model no shell access.

```sh
./test.command --offline
./test.command --browser-check
./test.command --game-window
./test.command --game "../New Orbit Trial" "../Bonsai-2.5" "V18 Lattice"
```

Run the browser tests in a logged-in macOS session. The game-window test uses scripted role replies with the real desktop UI and WebKit tester. The game trial invokes real inference and stores the messages, raw answer, file digest and tool results separately. To check a saved document again without another inference, run the following command.

```sh
./test.command --browser-check "../New Orbit Trial/Project/index.html"
```

### Recovery for an older capped draft

The limit introduced in version 0.6 allows up to 4,096 tokens in a single answer, subject to the client's context and byte limits. The version 0.5 test driver capped answers at 2,048. If an earlier trial stopped **exactly** at this limit, the optional final argument to the headless test names that trial. Start in a different empty output directory. For example, from this source directory run the following command.

```sh
./test.command --game "../Extended Orbit Trial" "../Bonsai-2.5" "V18 Lattice" "../Orbit Rally Trial"
```

The driver checks the original goal, model, messages, recorded error, tool history and SHA-256 of the assistant prefix. It reuses the same prompt bytes and assistant text with the same model. This creates a separate extended trial and keeps the original result intact. Treat the two outcomes separately. A later success does not change whether the first run finished. The main desktop app uses the longer allowance on new requests.
