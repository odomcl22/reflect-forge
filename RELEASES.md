# Reflect Forge releases

## 1.0.0 · Build 43

The [full development history](CHANGELOG.md) covers 43 entries from 0.1.0 through 1.0.0. Build 42 was an internal candidate. Build 43 is the published source snapshot.

### What changed

- Save projects, linked folders and access settings. Restore draft conversations after closing the app.
- Review a feature and its test together. Reopen a saved task and approve verification without repeating an edit.
- Follow commands, browser activity and elapsed time in a collapsible history.
- Give coding models bounded requests, explain format errors and verify candidate edits in disposable copies.
- Check combined unittest and verbose doctest reports. Stop when results cannot be verified.

### What the development build demonstrated

Three local configurations received the same three prompts on separate copies of small Python projects. Each run had one user prompt and no mid-run operator input. The agent and native tools ran through a test driver. The team repeated the same inputs after correcting the first candidate.

| Objective | Build 42 | Build 43 |
| --- | ---: | ---: |
| Repair a seeded conversion bug | 3/3 | 3/3 |
| Add a duration helper and tests | 0/3 | 1/3 |
| Ask about an undecided import rule before editing | 2/3 | 3/3 |

All 228 previously passing test instances remained green on build 43. The single successful feature passed 30 independent checks. Its generated test detected four of seven additional defects. Two feature attempts stopped without editing after returning invalid test data. The clarification task measured a correct pause. These results describe the development setup with optional runtimes on one Mac. They do not establish general success rates.

### Build and distribution

See the [build instructions](README.md#build-on-a-mac) for a local source build. The source distribution keeps optional runtime packaging separate. It has no notarized installer. Back up projects and settings before changing versions. Older entries in the changelog describe development milestones and may have no corresponding public tag.
