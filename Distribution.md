# Reflect Forge distribution plan

The [1.0.0 source release](RELEASES.md) builds a local Mac application. This document describes proposed distribution channels and remaining work. It does not grant a license or announce a Store release.

## What stays free

Keep the Mac app useful offline. Include local model selection, multimodel support, projects and permissions, the editor, Markdown, themes, skills, work history and the local timing panel. Publish an auditable source tree, the [contributor cookbook](Cookbook.md), the [changelog](CHANGELOG.md) and a signed build. Keep the user in control of every permission. Downloading a model should be a separate decision with a size estimate, its own terms and a way to remove it.

## One codebase, two proposed distribution targets

| Channel | Initial scope | Release checks |
| --- | --- | --- |
| GitHub | Source, build instructions and a complete direct Mac download with local tools. Allow extensions through reviewed changes, skill manifests and permissioned tool integrations. | Resolve licenses, verify a clean build, sign the app and embedded code with Developer ID, enable the hardened runtime, notarize and staple the result. Verify launch and recovery on a second Mac. |
| Free Mac App Store app | Start with a sandboxed project workspace, bundled local inference, user-selected folders, editing, chat, Markdown, themes, history and private WebKit research. | Build an Xcode distribution target with explicit entitlements, sandboxed helpers, scoped file bookmarks, a privacy policy and a tested review workflow. Defer unrestricted shell execution, external automation, executable add-ons and runtime installation pending compatibility tests. |

These targets share the renderer, provider interface, event schema and tests. Keep a build-time capability list and enforce it at the native operation boundary as well as in menus. Give reviewers an offline sample project and an explicit permission walkthrough. Verify keyboard access, VoiceOver, model availability without other applications, cancellation, denial and an app launch from an empty profile. A signed build alone cannot establish Store eligibility. The proposed split follows [Apple’s App Review Guidelines, sections 2.4.5 and 2.5](https://developer.apple.com/app-store/review/guidelines/) and [Apple’s Developer ID and notarization instructions](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Open-source release checklist

1. Review ownership and contributor rights. Consider [Apache 2.0](https://choosealicense.com/licenses/apache-2.0/) for original code after approval. Maintain a separate record of each dependency, runtime, model, font, icon, example and documentation asset with its license and redistribution rights. A public repository alone does not supply a reuse license. [GitHub licensing guide](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)
2. Replace local sibling-directory requirements with pinned dependency recipes and verified downloads where redistribution is allowed. A fresh checkout must build the core without personal weights or private toolchains. Keep optional providers disabled with a clear explanation when absent.
3. Use a clean source export. Include reviewed implementation files, recipes, synthetic test data, the public changelog and public roadmap. Exclude credentials, local release evidence, live travel logs, accounts, personal screenshots, private restore paths and model weights. Inspect embedded library paths and notices. Scan the actual final tree, including repository history.
4. Run the cookbook checks, provider fixtures, permission and rollback tests on a clean Mac. Document which capabilities each target supports. Publish versioned tags and checksums only after the release is approved. Keep an independent restore point for each build, test the reverse patch and attach the release notes.
5. Start with small contributions such as a new theme or Markdown enhancement. Require test coverage and permission review for native operations. Keep the default configuration usable without installing any community package. Document how to report issues privately.
