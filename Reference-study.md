# Reflect Forge desktop study · original 0.1 prototype

See the [follow-up reference study and deployment notes](Studio-guide.md#reference-study) for Unsloth Studio, ChatGPT, Gemini and Soup.

12 December 2026 · Read-only inspection of two installed Mac app bundles and their public documentation.

The most useful design decision for Reflect Forge is to keep the model, project and permission choices independent. A developer can ask one model to map a project, switch to another to propose a patch, then decide about that patch with the original file and diff available.

## Evidence from the supplied builds

The local study followed the offline inventory and evidence approach from [Reverse Engineer 1.1.0](https://github.com/afonsoft/skills/tree/main/skills/reverse-engineer). It used macOS property lists, directory inventories, the JSON indexes of Electron archives, and English resource labels. The REA engine was unavailable. No supplied app was launched, instrumented or modified. No app code, artwork, user profiles, network captures or proprietary prompts are included in Reflect Forge. The observations below do not establish the internal execution order, server behavior, entitlements or protections of either product.

| ID | Observation in the installed bundle | What it supports |
| --- | --- | --- |
| B1 | Bionic 1.2.6+2. `Contents/Info.plist` and `Contents/Resources/app/package.json` identify the desktop package and an Electron main entry under `.webpack-bionic`. | A packaged desktop host, with a renderer directory and a separate main process entry. |
| B2 | Under `Contents/Resources/app/.webpack-bionic/`, the inventory includes `renderer/monaco-editor`, `bin/rg`, `bin/liblmstudio`, and `bundled-skills/` entries for models, file history, session control and MCP management. | Separate resources for code display, search, inference and reusable capabilities. Presence alone cannot show which paths are active. |
| B3 | In `main/bionic-locales/en.json`, example IDs include `DC8fDP` for local models, `+BSmhh` for sessions, `8UhwIl` for diffs, and `+Lkbav` for approval. | The user interface has vocabulary for model choice, history and review. |
| C1 | Claude 19.9903.1. `Contents/Info.plist` and `Contents/Resources/` identify the desktop package, Electron archives and native helper directory. | A desktop application with bundled helpers. |
| C2 | The `app.asar` index includes `.vite/build/session-code.json`, `.vite/build/mcp-runtime/directMcpHost.js` and frame runtime entries for permissions and sessions. `ion-dist.asar` includes editor workers and session context and progress assets. | Evidence of separate session, extension and presentation components. |
| C3 | In `ion-dist.asar` → `i18n/en-US.json`, examples include `31WIaU93U6` for plan mode, `2cgv2OxXLv` for change review, `+YNdAMXrbC` for terminal and `+7q49yZLhG` for worktrees. | UI concepts worth verifying against documentation. |

### Identifying the observations

The Bionic English JSON file has SHA-256 `c0e68a17b8bc328ee45c560494fdd1df391f44757a41c22e9328ebb637d79b0b`. The Claude ASAR **index JSON bytes only**, starting at byte 16, have the following identities.

| Archive | Bytes | SHA-256 |
| --- | ---: | --- |
| app.asar | 668748 | `3d155608ab48778036b0e5d59a99d295e11d8516d790d90f7c10b8c057a7b9da` |
| ion-dist.asar | 1843942 | `82040917d82f1c0939e326f88f36a9c515d473f47dadcc95c452539bad201a59` |

## Design decisions for Reflect Forge

| Reference behavior | Original coding harness (0.1) |
| --- | --- |
| [Bionic project and session setup](https://lmstudio.ai/docs/bionic/quick-start) connects a coding task to a directory, a chosen model and a running conversation. | A folder picker establishes the file boundary. Each saved session remembers its project. One active model can be replaced between messages. |
| [Bionic model choice](https://lmstudio.ai/docs/bionic/models) separates the task from the inference provider. | OpenAI-compatible and Ollama loopback clients, a managed llama.cpp process, and a documented stdin/stdout interface. There is no required vendor account. |
| [Claude desktop](https://code.claude.com/docs/en/desktop) describes file context, permission modes, session management, tools, an editor and change review. | Chat, Plan and Agent permissions, visible tool results, a project drawer, text editor, single-command runner, diff review and limited undo. |
| B2 and C2 show that capabilities can have separate lifecycles. | Reusable prompt skills are editable in the UI. A selected model or skill has no direct handle to a filesystem or shell tool. The controller dispatches validated actions. |

The graphite theme, reflected mountain mark, procedural contour illustration and interaction layout are original design choices. The colors and typography live in `UI/theme.css`. No Reflect Forge style guide was present in the supplied workspace.

### Scope of this first build

It handles one local run at a time. It does not implement hosted services, parallel Git worktrees, arbitrary MCP servers, browser control, cloud connectors, scheduled jobs, IDE language servers or multimodal inference. These would each need their own permissions, lifecycle and tests. In particular, adding an external tool host should keep tool execution separate from model transport and display the actual requested operation before approval.
