# Desktop controls

Forge can inspect and operate supported macOS Accessibility controls in one running app. You choose the app and the mode in **Computer use**. Every new connection starts in **Dry run**. Review each request, including inspections, before it runs.

| Mode | What happens after you approve |
| --- | --- |
| Dry run | Forge checks the window, control and proposed action without activating or changing the target. |
| Guide | Forge brings the app forward and outlines the control for about two seconds. The outline lets clicks through. You perform the action. |
| Background | Forge can scroll or press a checkbox, radio button or disclosure triangle without bringing the app forward. The app may change its own window or focus in response. |
| Foreground | Forge brings the app forward and sends the reviewed action directly to the control. This mode supports ordinary buttons, focus, typing and scrolling. |

Background never switches to Foreground automatically. A checkbox or radio button can change a setting immediately. Confirm the effect before approving.

## Practice inside Forge

1. Press **⌘8**. Choose **Open practice pad** on the [start panel](ComputerStart.png). No desktop permission or coding model is needed for typed commands.
2. Type **Click Pin note** and press Return. Dry run leaves the box unchecked. Pick **Guide** and repeat to see the [outline](ComputerUse.png). Pick **Background** and repeat to toggle it.
3. In **Foreground** try **Type Hello into Note**. Practice appends to the disposable note. On a real supported field, typing replaces the current selection or inserts at the caret.
4. To dictate, use **⇧⌘D**, speak one command, then **⇧⌘D** again. Check the transcript and press Return. See [Voice input](Voice-study.md) for installation and microphone requirements.
5. To try a model, select **Ask agent**, choose a model and ask it to inspect the pad and toggle the checkbox. A practice action that would change the pad requires [your approval](PracticeAgent.png). Model support for tool calls varies.

Quick command also understands **Inspect controls**, **Focus e1**, **Press e2**, **Scroll down in Results** and **Stop**. The names and IDs depend on the current inspection. Use a specific ID when two labels match. Review the destination even when the request comes from dictation.

**Stop** or two presses of **Escape** within one second in Forge end the session. Hiding or minimizing Forge disconnects it. These controls cannot undo a completed operation. If another app is in front, return to Forge to use its shortcut.

## Optional window preview

After connecting a real application, choose **Choose window**, select a visible window and approve **Start preview**. macOS may request Screen Recording permission. The preview samples one window about twice per second, subject to device speed. The controls still address the front window of the selected application. Always verify both destinations.

**Read text** uses Apple Vision on a fresh sample. Review and edit the excerpt, then choose **Add to draft** or **Discard**. When an agent requests text, approve recognition first, then inspect the excerpt before sharing. Shared text can enter local history and reach the selected model, including a remote model if configured. The model never receives raw frames through this tool. **Stop preview** clears the image and pending text. Opening Browser also stops the preview. Close Browser to see the panel again.

## Try it on a disposable document

1. For a simulation, open **Computer use** and try the practice pad. To test on a real app, open TextEdit and make an empty, unsaved document. Avoid open dialogs, sensitive windows or private documents.
2. In **System Settings → Privacy & Security → Accessibility**, grant Reflect Forge permission if you want to use this feature. macOS grants this permission to the app as a whole. The narrower target selection is enforced by Forge. The module does not request this permission automatically.
3. In **Computer use**, choose TextEdit and **Connect app**. Keep **Dry run** selected. In **Ask agent**, try “Inspect TextEdit. Propose typing ‘Hello from Forge’ into the empty editor if it supports typing. Stop after one proposal.” Review the app name and proposed action. The document should remain empty.
4. Switch to **Guide** and repeat the request. If the editor offers a supported action, approving the action shows a temporary outline. Switch back to Forge to continue the review if needed.
5. If you want a live edit, select **Foreground**. Ask “Inspect TextEdit. Enter ‘Hello from Forge’ in the empty document. Leave the document unsaved.” Review each action and verify the result in TextEdit.
6. Choose **Stop** when finished. To revoke macOS permission, turn off the app’s Accessibility access in System Settings.

If the editor does not expose a writable selection, Forge will not insert text. Select a supported text field in a disposable app or stop there. The steps above are a manual check for an opted-in user. Automated tests use simulated controls only.

## What the model receives

An observation returns the selected app name, window role and up to 64 supported controls. Each has a local reference, role, short label, focus state and available actions. Any labels are untrusted data and can contain personal information. The selected model sees them, so check the target before you approve inspection.

The Accessibility driver skips protected fields, marked secure text fields, hidden items, modal windows and recognized sensitive labels. This filtering depends on the target’s accessibility metadata. It never requests field values, selected text, static document text or URLs. Text fields expose their placeholder or a generic name. If a window contains credentials or other private content, do not select it.

Native controls work without screenshots, clipboard access, simulated keystrokes, pointer events or scripts. **Window preview** is a separate, optional feature. It may require Screen Recording permission and can expose private text. A preview window is independent of the focused window that receives control requests.

## How a control request works

The host owns target selection, mode, consent and disconnection. The model only supplies arguments to the desktop tool. The table describes actions in Foreground. Other modes follow the limits above.

| Request | Effect |
| --- | --- |
| `{"op":"observe"}` | Inspect the selected app’s front window. |
| `{"op":"focus","ref":"e4"}` | Focus an available text input. |
| `{"op":"type","ref":"e7","text":"Hello from Forge"}` | Insert at the caret of a focused field, replacing any selected text. Text is a single line of at most 1,024 UTF-8 bytes. |
| `{"op":"press","ref":"e9"}` | Invoke the native press action on a listed control. This can have external effects. |
| `{"op":"scrollDown","ref":"e11"}` | Scroll down one native step in a supported scroll area or vertical scrollbar. |
| `{"op":"scrollUp","ref":"e11"}` | Scroll up one native step. The target app determines the distance. |

References are illustrative. Use only the current observation and listed actions. The host can resolve a unique observed label to a reference, ignoring case. Duplicate labels require a specific reference. A missing or stale reference, changed target, changed window, lost focus, denied permission or failed visibility check stops an action. Observe again after each action, including a dry run or highlight, after a mode change and after cancellation.

Every result reports `mode` and `executed`. Observe, Dry run and Guide always return `executed: false`. A true value means the target accepted a native operation. Check the actual result before continuing. If an operation times out, inspect the app before deciding whether to retry.

The target remains selected in memory during the session until disconnection, loss of permission or app termination. A pending review is valid for one request with the same arguments, mode and app instance. Cancellation and mode changes discard pending reviews.

## Verify without controlling a live app

The host uses `DesktopAbility` in `Sources/DesktopAbility.swift`. Its driver boundary allows local tests to substitute a simulated target. The following test uses the same command validation, ticket checks and reference lifecycle as the native app.

```sh
mkdir -p build/tests
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors -module-cache-path "$TMPDIR/ReflectModules" Sources/DesktopAbility.swift Tests/DesktopTests.swift -o build/tests/DesktopTests
build/tests/DesktopTests
```
