# Reflect Forge · Abilities cookbook

Open **Abilities** with **⌘6** between runs. This is where you decide what your agents can use. Switch coding models in **Models** with **⌘7**. Your saved skills, flows and connection profiles stay in Forge. Each model still needs to follow the tool instructions reliably.

## Try a review without editing anything

1. Open the **Reflect Forge** source folder as your project. Choose a local coding model. For an offline review, turn off **Web search & reading** and leave connections and computer use disconnected.
2. Open [review-workflow.json](Examples/review-workflow.json). Read the four skills, then copy the entire JSON object.
3. Choose **Abilities → Plugins → Import package**. Paste the JSON, choose **Install disabled** and switch on **Review bench**.
4. Under **Abilities → Skills**, click **Use** beside `/review-scope`. You can also type `/review-scope` and select it in the composer. Check that **Plan** is selected. The two instruction paragraphs come from `/trace-input` and `/review-scope`, in that order.
5. Append the following to the draft and send it.

> In Examples/reflect-demo.py, when would the demo propose a workspace note? Assume a fresh project with no existing note and a successful folder listing.

If the model calls `askUser`, choose **Boundary case** or type your own response. Look for a recorded read of [reflect-demo.py](Examples/reflect-demo.py). In `respond`, “create a workspace note” can produce a proposal. “Do not create a workspace note” should be suppressed by the negation check. A source review predicts behavior. You need a separate test run to verify execution.

If the reply skips the read, check the activity record before trusting it. Try a model that can issue one JSON tool call at a time. The example file is the **subject** of this review. Selecting it as your model adapter would run its fixed demo script.

## Choose the right component

| Component | What you control | Example |
| --- | --- | --- |
| **Abilities** | The set of tools, skills, connections and optional workspaces available in Forge | Enable web research and leave Training hidden |
| **Tool** | One operation requested by the model | Read one file, ask one question or call a connected tool |
| **Skill** | Reusable instructions you can review and edit before sending | `/review-scope` includes `/trace-input` |
| **Plugin** | A package of skills and their dependencies | Turn Review bench off to hide its shortcuts |
| **Connection** | A live link to a tool provider | Launch a trusted local MCP server named `demo` |
| **Agent flow** | A sequence of roles, each with its own instructions and mode | Inspect a file in Plan, then summarize in Chat |

### Match permissions to the role

- **Chat** answers from the conversation and any context you supply. It has no automatic tools.
- **Plan** can inspect a selected project, ask a question, list tools on connected servers and request enabled web research. It cannot invoke a server tool or operate the desktop.
- **Agent** adds reviewed edits, commands, browser game checks, connected calls and selected desktop controls. A command or server process can use your Mac account’s access beyond the project folder.

Check **Abilities → Tools** before a run. Tool results and excerpts can reach the selected model and appear in local history. A local model can still use a networked tool. Review both the destination and the data.

### Intervene while a model is working

When **Quick question** appears, select an option or enter a reply and choose **Answer**. **Skip and stop** ends the request. You can also type a correction during generation and choose **Update**. Forge discards the superseded reply before executing any tool it requested and passes the correction to the next call. Some runtimes finish generating before the update takes effect. Updates cannot undo earlier actions. Resolve any pending approval first.

## Add one capability at a time

### Connect a word counter

1. Go to **Abilities → Connections → Add MCP server**. Enter `demo` as the connection name. Browse to [Tests/mcp_fixture.py](Tests/mcp_fixture.py) in this source folder and leave **Arguments** empty. The fixture needs Apple’s Python 3.
2. Choose **Save profile**, then **Connect**. Review the executable and arguments. Expand the tool list and look for `echo` and `word_count`.
3. Choose `/count-headline` from **Skills**, check **Agent** mode and send the draft. Only approve the call if it targets `demo`, tool `word_count`, with the text “Local tools stay useful offline”. Look for **5** in the returned tool result.
4. **Disconnect** the server. Trying the skill again should report the missing `mcp:demo` dependency. **Remove** forgets the saved profile.

MCP here uses a local process over standard input and output. Forge saves the executable path and arguments on this Mac. Keep credentials out of both. Profiles require an explicit connection each session. A server can contact other services itself. Direct HTTP MCP connections and interactive authentication are outside this version. See [MCP setup, limits and tests](MCP.md).

### Compare code with documentation

Enable **Web search & reading** in Overview and **Field notes** under Plugins. Choose `/review-docs` and append a public topic and a local file. For example, compare Python’s documented `re.search` behavior with `Examples/reflect-demo.py`. Review each query or URL before approving it. Decline any request that exposes private information.

The agent uses DuckDuckGo for searches and the built-in WebKit pane for HTTPS pages. It receives a bounded text excerpt and links. Inspect cited pages yourself if an excerpt is incomplete. To browse manually, open **Browser** with **⇧⌘B**, select text and choose **Share text**. Closing the pane clears its temporary browsing session. Text already sent to the conversation stays there.

### Choose a computer-use provider

**Computer use** is built into Forge. Press **⌘8** or choose **Abilities → Computer use → Open**. Choose **Open practice pad** to test all four modes locally. Quick command accepts one typed or dictated action without a model. Ask agent gives the selected model the desktop tool in Agent mode. For a real connection, choose an app, follow the Accessibility instructions and choose **Connect app**. Each observation and action needs approval. A fresh observation is required after an action. [Try the walkthrough](Desktop-Ability.md) before selecting a real document.

**Freefall** is an optional external MCP provider. Use **Abilities → Connections → Freefall → Set up**. Check the path to a trusted [Freefall installation](https://github.com/walidboulanouar/freefall), leave the preset argument `mcp`, save and connect. To check discovery alone, inspect the listed tools and disconnect. This does not establish that screen access or desktop actions work.

For live interaction the companion app manages screen access. Check its provider and privacy settings independently. Start with a dry run or guided mode. A single approved delegation can result in several actions. Stop a delegated task in Freefall itself. Disconnecting Forge may leave that task running.

### Dictate a request or an answer

Open **Abilities → Voice input → Manage**. Moonshine Medium is the included English option on macOS 15 or later. For the multilingual option, choose **Download Parakeet**, review the download, then select **Use** beside **Parakeet TDT v3**. If already installed, choose **Use** directly. Its [INT8 model](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8) and runtime need about 685 MB of downloads, 1 GB of free space, Apple silicon and Python 3 from Apple’s developer tools.

Press **⇧⌘D** to begin and again to finish. Escape cancels. Both recognizers transcribe locally. Check filenames and commands in the editable text before sending. See [voice setup and privacy](Voice-study.md).

### Turn on training when needed

Enable **Training** in Overview or Plugins. Press **⌘9** or open the new sidebar item to preview a dataset, export a recipe or train an MLX LoRA adapter with Soup. Training requires separate dependencies and explicit action. Switching the workspace off hides it and leaves your files intact. See the [studio guide](Studio-guide.md).

## Build your own workflow

### Compose skills

Use **Skills → New skill** for a personal shortcut. For a shareable workflow, copy [Review bench](Examples/review-workflow.json), give the package a unique `id`, rename its slash commands and update their references. Each command has a `name` without a slash, a `mode` and instruction `text`.

- `includes` lists skill names. Forge adds their instructions first, once per skill. The top-level skill sets the mode for the entire draft. A referenced skill can belong to another enabled plugin, as `source-check` does here.
- `requires` lists prerequisites checked when the command expands. Examples include `read` for an open project, `webRead` for enabled page reading and `mcp:demo` for a connected profile. A prerequisite neither grants access nor restricts the run to those tools. The selected mode and individual approvals still apply.
- Package IDs and command names start with a lowercase letter and use up to 32 lowercase letters, digits or hyphens. A version 1 manifest holds 1–16 skills. Circular references, missing dependencies and combined prompts above 12,000 characters block expansion.

Installing a package stores instructions. It cannot install executable code. Review the text and mode before each use. Disabling a package prevents future expansion. Drafts and saved conversations may still contain earlier instructions.

### Turn the review into two nodes

1. Open **Agent flows** with **⌘5**. Click the flow name and choose **New flow**. Set **Task** to the file and question from the first exercise.
2. Select the **Custom** node, name it **Inspect**, and choose **Plan**. Select **/review-scope** under **Linked skill**. Open **Preview combined instructions** to check both prompts. You can keep a short role-specific instruction in the text box. A typed slash command in that box remains literal text.
3. With **Inspect** selected, choose **Add step → Writer**. Leave it in **Chat**. Ask it to report the condition, a counterexample and one untested assumption.
4. Select **Output**. Check the order **Task → Inspect → Writer → Output**, then choose **Run flow**. Dragging moves cards. Reconnecting ports changes execution order.

Forge stores the linked command name. It resolves the enabled skill again before running or resuming. A missing dependency or a mode mismatch stops the run before the step. Choose **None** to unlink it.

![Preview a linked skill in a Plan node](LinkedSkill.png)

The same selected model runs each role. Each step gets the goal, the previous answer and excerpts from recent tool actions within the context budget. A flow supports one connected path with up to eight role steps. For a three-role example with an approved browser check, see [Game QA](Game-QA.md).

## Extend the host

For an external executable, use a trusted stdio MCP server. To add a native operation, keep the model interface, review and implementation separate. Follow the existing `desktop` operation through these files.

| Layer | Where to change it |
| --- | --- |
| Advertise a capability | In [UI/registry.js](UI/registry.js), define the argument validator in `fields` and add a descriptor in `live` only when available. Specify the lowest suitable mode and an exact JSON example. |
| Expose controls | In [UI/abilities.js](UI/abilities.js), add any settings and controls, a `handles` entry and a label for `perform`. Keep live grants out of `serialize`. |
| Route and approve | In [Sources/App.swift](Sources/App.swift), extend the explicit `ability` allowlist. In [Sources/AbilityHost.swift](Sources/AbilityHost.swift), validate again, show the concrete target and arguments before privileged actions, then recheck cancellation. |
| Implement and release | Put provider code in its own file under `Sources`. Return bounded data or an explicit failure. Hook cancellation and cleanup into `cancel()` and `close()`. |
| Verify | Exercise disabled, wrong-mode, malformed, denied, cancelled and successful calls. Use simulated targets first. From the source directory, run `./test.command --offline` and rebuild with `./build.command` after preparing the local dependencies described in the [README](README.md). |

[UI/runs.js](UI/runs.js) passes the enabled descriptors into [UI/agent.js](UI/agent.js) for both direct requests and flow nodes. Ordinary additions need no model-specific branch. To remove a provider, disconnect it, remove its descriptor, controls and native route, then remove its implementation and check dependent skills. Test that an old saved configuration can open and that a missing provider gives a clear error before any action.

