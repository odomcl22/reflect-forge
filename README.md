# Reflect Forge

A native Mac workspace for working with a coding agent. Choose a model, open a project, review proposed edits and run tests from the same conversation.

**1.0.0 · Build 43 · Source release**

[Release history](CHANGELOG.md) · [Contributor cookbook](Cookbook.md) · [Abilities](Abilities.md) · [Design guide](Reflect%20Design%20Guide.md)

## Screenshots

These screenshots show the browser preview of the interface bundled with build 43.

### Main workspace

![New session with the project sidebar, task composer and model selector](docs/screenshots/workspace.png)

### Agent flows editor

![Feature delivery workflow connecting the task, planner, coder, reviewer and output](docs/screenshots/agent-flows.png)

## Build on a Mac

Use Apple silicon, macOS 15 or newer, and Apple developer tools with Swift and Python 3. Run these commands from the repository root.

```sh
./build.command
open "build/Reflect Forge.app"
```

The default build compiles the Swift host, generates the icon, packages the web interface and signs the app locally. It downloads no models and requires no private runtime kit. Choose **Models** and connect to an existing Ollama or llama.cpp server, a configured API, or a trusted command-line provider. The default build does not include engines for direct loading of model files or the speech decoder.

If you already use Forge, quit the other copy before opening this build. Both use the same app identifier and profile. Back up your projects and profile before trying a different version.

## Try a coding task

1. Open a disposable copy of a project with an existing test suite. Start with **Ask every time** in project permissions.
2. Choose **Agent** and describe a bug with `/repair`, or request a small function with tests using `/feature`. For example, try `/feature Add clamp(value, low, high) to keep a number within inclusive bounds. Include tests.`
3. Review the commands, diffs and test results. Expand **Worked for** to see what ran. Use **Undo task** to reverse a grouped edit while the files still match.

The guided repair and feature tools target small projects with recognizable Python unittest or Node test layouts. Forge can compare repairs in temporary copies, challenge generated tests and pause on an unresolved decision. Review the resulting code even after a successful run.

## Run the checks

Install Node.js 22 or newer. No npm packages or model credentials are required.

```sh
./test.command --offline
```

The included JavaScript tests cover the agent, test parsing, interruption recovery, review, themes, Markdown and browser fixtures. The [cookbook](Cookbook.md) maps common changes to source files and checks.

## Optional components

- **English dictation** — Review [the download manifest](Voice/manifest.json), then run `./"Setup Voice.command"` and `./build.command --voice`. Setup fetches pinned speech resources and verifies their hashes.
- **Embedded engines** — `./build.command --engines` requires the separate llama.cpp archives, Bonsai runtime kit and Python 3.12 MLX environment described in [the packaging script](Tools/engines.sh). These dependencies are outside this repository. The two build flags can be combined.
- **Web and computer use** — Enable only the tools you need. Desktop actions require macOS permissions. Review sites, applications, commands and file access before approving them. A local model can still request network access through tools.

## Release scope

Open [Releases.html](Releases.html) from your local checkout to search by version, build number or feature. On GitHub, use the [Markdown history](CHANGELOG.md).

The repository contains source, example workflows, selected tests and [43 development history entries](CHANGELOG.md). The [release notes](RELEASES.md) describe the verification scope and known limits. No precompiled app, model weights, private benchmark projects, user profiles, screenshots or recordings are distributed here.

No project-wide license has been selected. Third-party licenses apply to their respective components. See [Freefall](ThirdParty/Freefall-LICENSE.txt), [Moonshine](Voice/Notices/Moonshine-LICENSE.txt) and [ONNX Runtime](Voice/Notices/ONNX-LICENSE.txt).
