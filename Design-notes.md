# How the desktop references informed Forge

The coding workspace owns its tools, connections, policies and task history. The user chooses the model. Switching models does not sign in to accounts, replay approvals or transfer memory from Reflect. The core remains useful with the network off.

| Reference | Behavior worth keeping | How to inspect the implementation |
| --- | --- | --- |
| [OpenAI's agent loop](https://openai.com/index/unrolling-the-codex-agent-loop/) and [skills](https://developers.openai.com/plugins/concepts/skills) | Return real tool results to the model, continue multi-step work and let a user intervene. | [Agent controller](UI/agent.js), [continuation](UI/runs.js), [clarification and steering](UI/abilities.js) |
| [Claude Code extensions](https://code.claude.com/docs/en/features-overview) | Separate instructions, executable tools and connection lifetime. | [Declarative packages](UI/registry.js), [native review](Sources/AbilityHost.swift) |
| [Gemini CLI MCP](https://geminicli.com/docs/tools/mcp-server/) | Discover tools on connection and distinguish identically named tools on different servers. | [Local stdio implementation](Sources/ForgeMCP.swift) |
| [Bionic and Claude desktop inventory](Reference-study.md) | Let users select a local runtime, review a diff and see what runs. | [Runtimes](Sources/Models.swift), [project tools](Sources/Workspace.swift) |
| [Unsloth, ChatGPT, Gemini and Soup](Studio-guide.md#reference-study) | Separate model development from coding, keep a browser in the workspace and allow reviewed context. | [Training](Sources/Training.swift), [isolated browser](Sources/Browser.swift) |
| [Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows) and [Freefall](Freefall.md) | Choose a desktop target deliberately and keep observation and action visible. | [Mac controls](Sources/DesktopAbility.swift), [Freefall discovery](Tests/FreefallDiscovery.swift) |

The local bundle observations and the public product descriptions are separate sources of evidence. The latter do not establish how a proprietary client is implemented. The Forge implementation uses its own code and prompts. It does not bundle private vendor tools, provider credentials, third-party accounts or a copy of an app's private skill collection. Freefall is a separate open-source project.

## Publishing a fork

Use the source archive for review. The native app currently targets Apple silicon. Start with the [build steps](README.md#build-and-verify) and [cookbook](Abilities.md). Verify the notices for all material you plan to distribute, choose a license for code you own and replace branding if appropriate. Never commit model directories, sessions, profile data or local credentials. The source package excludes the test server installation, development checkpoints, speech weights and run folders. Keep [voice notices](Voice/Notices/) with any build that includes those dependencies. The developer build is ad hoc signed. See the [distribution notes](Studio-guide.md#distribution-choices) before distributing a Mac build.
