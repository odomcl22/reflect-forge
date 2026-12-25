# Reflect Forge 0.8.0 verification

Start with [the upgrade guide](Upgrade.md) to check the transition from either earlier build. The [repeatable checks](#repeat-the-checks) below use the current app and source paths.

## Consolidated build

The following checks passed on an Apple silicon Mac with 8 GB of unified memory.

- [Profile tests](Tests/ForgeProfileTests.swift) checked the one-time merge, exact backup copies, duplicate records, conflicting identifiers, independent preferences, invalid data and rollback protection with temporary files.
- The original [desktop acceptance test](Test%20Reflect%20Forge.command) checked the signed release, a generated dictation clip, browser sharing and local OCR, edit approval and undo, session restoration, agent flows, and two replies from the local Qwen2.5 Coder 0.5B MLX model.
- The [second window test](Tests/GameWindowQA.swift) checked the Forge name, all four computer-use modes in the practice pad, a reviewed agent action, agent clarification, voice settings, Abilities, optional training, the Freefall preset and the game review workflow.
- The offline suite checked 95 workspace cases, 198 simulated desktop cases, 61 simulated window cases, profile migration, both speech engine choices, local MCP fixtures, workflows, agent recovery and model adapters. No live microphone, external app control or screen recording was used.

## Earlier evidence

The integration results and controlled checks below were recorded during development through Reflect Forge Next 0.7.0. A scripted reply tests orchestration. It cannot establish how well a particular model will perform.

## Real integrations

| Component | Observed | Limit |
| --- | --- | --- |
| [Local model picker](BonsaiModels.png) | Discovered installed V19 Circuit, V18 Lattice and V17 Trellis from their manifests | Discovery does not run inference |
| [Embedded browser](Studio-guide.md#browser-and-screenshot-review) | A temporary Mac window read Swift.org. DuckDuckGo returned an Apple developer documentation link for a Swift query. | Pages and search results can change. Each agent request needs review. |
| [Freefall](Freefall.md) | Connected to the installed v0.3.0 Python MCP process and enumerated all nine tools | Discovery only. No Freefall tool calls or companion access. |
| [Dictation](Voice-study.md) | Checked a pinned 685 MB download and decoded a supplied English sample offline with Parakeet TDT v3 | No live microphone test or accuracy comparison |
| Local project and MCP actions | Exercised the native workspace, multiple local subprocesses, argument handling, failure paths, timeout and cancellation | Tests use temporary data. Local MCP is stdio only. |

## Controlled checks

- [Session checks](Tests/ComputerSessionTests.swift) cover replay, expiry and double Escape. [Window checks](Tests/WindowPreviewTests.swift) cover 61 simulated cases including frame changes, OCR, target identity, timing and cancellation. No live screen recording or live recognition was exercised.
- The [practice window](ComputerUse.png) exercised all four modes with local controls and switched to Ask agent. With scripted replies and no project, the controller recovered from a plan-only reply, inspected the pad and waited for [approval](PracticeAgent.png) before toggling the checkbox. The window test verified that the tool log omitted the control label. [Command tests](Tests/computerCommands.test.cjs) reject ambiguous labels and unsupported operations.
- [Game recovery tests](Tests/game.test.cjs) cover source and runtime failures, unchanged replies, file conflicts, insufficient budget, declined reviews and failed retests. See [small-model evidence](Small-models.md) for the live attempts.

- [Approval tests](Tests/AbilityHostTests.swift) denied a connection, cancelled a pending request, approved a local word count of **5** and confirmed disconnect prevented subsequent calls. The companion preset supplied an omitted mode as dry-run in the review preview. This part used a harmless fixture instead of a desktop tool.

- A [Mac window test](Tests/GameWindowQA.swift) switched Training on and off, opened voice settings, checked the Freefall preset, installed a disabled plugin, enabled it, previewed a combined prompt and linked a skill in a Plan node.
- The [node walkthrough](Game-QA.md) used fixture model replies with an actual WebKit test of a synthetic animated HTML document. The same window answered a [clarification](Clarify.png) during a run and confirmed the reply reached the next request.
- [Agent tests](Tests/abilities.test.cjs) cover role permissions, stale replies, stopping, missing prerequisites and uncorrected failures. [Flow tests](Tests/FlowExampleTests.cjs) check handoff of a user correction to later steps. [Desktop tests](Tests/DesktopTests.swift) run 197 checks against a simulated accessibility target. No live Accessibility control was tested.
- The native workspace suite passed 95 checks. The Bonsai transport suite used a stub client for byte-preserving continuation, stop markers, cancellation, and refusal to act on incomplete answers. GGUF path checks and Soup fixtures ran offline.
- The [one-prompt game trial](Bonsai.md) is a separate benchmark. Its evidence stays in the user's chosen trial directory. No sample game or staged model reply is included in the release as a claimed model success.

## Repeat the checks

From the source directory, run `./test.command --offline` with Apple developer tools and Node.js. Use `./test.command --game-window` for the isolated UI suite. To include live public-page checks, run `./build.command --game-qa`, then `"./build/GameWindowQA.app/Contents/MacOS/Reflect Forge" --web`. Use `./test.command --browser-check` to exercise the isolated game tester. See [Freefall](Freefall.md) for the opt-in discovery check. No real account login is required for these examples.
