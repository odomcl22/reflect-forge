# Freefall in Reflect Forge

## What runs inside Forge

Open [Computer use](Desktop-Ability.md) with **⌘8**. The native path works independently of the Freefall companion. It uses Forge's own model selection, voice input, confirmation sheets and activity panel.

| Function | Implementation in Forge |
| --- | --- |
| Fast spoken or typed commands | [Local grammar](UI/computerCommands.js) resolves one exact label or fresh control ID. Dictation waits for you to finish, review and submit. |
| Dry run, Guide, Background and Foreground | [Accessibility driver](Sources/DesktopAbility.swift) scopes each action to a selected app and a supported control. Guide highlights. Background supports only specific actions. |
| Screen context | [Window preview](Sources/WindowPreview.swift) samples one chosen window. Changed frames stay in the panel. Apple Vision can extract text locally for a separate review. |
| Stop and duplicate protection | [ComputerSession](Sources/ComputerSession.swift) adapts Freefall's recent-command cache and double Escape logic. The shortcut is local to Forge. |
| Agent tasks | [Controller](UI/agent.js) calls the desktop tool with reviewed steps. [Practice pad](ComputerUse.png) simulates the controls without operating a Mac app. |

The native path does not continuously listen, act on partial speech, stream screen pixels to a model, move the system pointer to arbitrary coordinates or run an unattended Freefall task. For provider-specific tools, the separate connector below remains available.

The source reference is [Freefall v0.3.0](https://github.com/walidboulanouar/freefall/tree/v0.3.0). Its [MIT notice](ThirdParty/Freefall-LICENSE.txt) is included in the source package and in the app under `Contents/Resources/Notices`. The external Python server, its virtual environment and the Freefall app are excluded.

## Optional MCP connector

Use **Abilities → Connections → Freefall → Set up**. If the field is empty, browse to a trusted installation's `freefall` executable. You can reuse a working installation from Reflect Forge Next. Leave that environment at its existing path and verify the executable before connecting. Leave the argument `mcp` as supplied. Save the profile and choose **Connect**. Review the executable and arguments before approving. Expand the connection to see its current tools. No connection starts automatically after a restart.

![Connections](Connections.png)

## What Forge verified

On the development Mac, Forge used the [Freefall v0.3.0 tag](https://github.com/walidboulanouar/freefall/tree/v0.3.0) at commit `8fc22dd0255aebf05d1aa777dd2920ebdcdd472a`. The source was installed with its pinned dependencies under `build/freefall/.venv`. This installation is local to the development checkout and is excluded from the download. It is separate from the app bundle.

The [CLI](https://github.com/walidboulanouar/freefall/blob/v0.3.0/src/freefall/cli.py) routes `freefall mcp` to the [stdio server](https://github.com/walidboulanouar/freefall/blob/v0.3.0/src/freefall/mcp/__init__.py). [ForgeMCP](Sources/ForgeMCP.swift) connected to that real process, negotiated the protocol, read the advertised tool list and disconnected. All nine names matched. No tool was called. This verifies discovery only. No microphone, screen frames, keystrokes or desktop actions were part of the test.

| Commands discovered | Role according to the server |
| --- | --- |
| `freefall_observe`, `freefall_decide` | Inspect state or ask questions about the screen |
| `freefall_run_task`, `freefall_tasks`, `freefall_task_status` | Delegate a task and check its status |
| `freefall_act`, `freefall_point` | Request actions or pointer operations |
| `freefall_set_mode`, `freefall_stop` | Change mode or stop work |

To repeat **only discovery**, run `./test.command --freefall` in a development checkout with the v0.3.0 executable at the path above. This separate integration test is excluded from offline checks. To experiment with a local server that requires no screen or model, use the [word counter](MCP.md).

## Boundaries when using it

- The host runs the selected executable as your Mac user. Verify the path. Freefall is a separate program and may have its own providers and permissions. Review its settings before sending a task. Select a local provider there as well if data needs to stay on the Mac.
- The preset adds `mode: "dry-run"` to a `freefall_run_task` request when the mode is omitted. It displays the actual request before approval. Explicit modes and other tools can have real effects. Only approve an operation you understand.
- A single delegation can start several actions. Stopping Forge cancels its own pending request. To stop an already delegated task, use the separate Freefall stop control. Disconnect when finished.
- Forge consumes bounded text and structured MCP responses. It omits image blocks. Freefall manages screen interpretation and any live capture session. The built-in [Mac Accessibility provider](Desktop-Ability.md) works with labeled controls in one selected app.
