# Run a game review with Agent flows

Use **Game QA** on a game you already have. This is a separate review after the initial build. You can change its steps without touching the original game.

1. In Reflect Forge, open the project folder containing `index.html`. Choose a model that can request Forge tools.
2. Open **Agent flows** with **⌘5**. Click the flow name at the top left and choose **Game QA template**. Forge creates an editable copy. No model calls start yet.
3. Click **Output** to see the run order. Click any step to inspect its mode and instructions.
4. Choose **Run flow**. Review the browser check when Forge requests permission. Choose **Skip** to stop the flow. If an unexpected command or edit appears, skip it and inspect the request.
5. In the session, compare the report with the recorded browser result. If a step pauses, read the reason before continuing. Treat anything missing from the results as unverified.

![Game QA and its run order](GameNodes.png)

## Follow the arrows

**Task → Inspect → Test → Report → Output**

| Node | Mode | Job |
| --- | --- | --- |
| Task | Start | Gives every step the same goal. |
| Inspect | Plan | Reads the game source and identifies controls, scoring and restart behavior. Its tools are read-only. |
| Test | Agent | Requests the built-in browser check for `index.html` and passes its findings forward. This mode can also request commands or edits, which need approval. |
| Report | Chat | Summarizes the evidence and gives you a short playthrough checklist. It has no tools. |
| Output | Finish | Shows the final answer in your session. |

The same selected model takes each role in sequence. The next step receives the previous answer and a compact record of recent tool results. A browser check records drawing, changes between frames, and which inputs the checker sent. You still need to verify that the game handled the inputs correctly. A complete playthrough can still expose a scoring bug or a restart that leaves the old score in place.

## Add your own node

For a two-player game, select **Test**, click **Add step** and choose **Reviewer**. Name it **Controls** and replace its instructions with the following.

> Read the input handlers. Identify which keys each player uses and whether both players can move at once. Pass the browser result and control findings to Report. Mark simultaneous input as unverified unless it was tested.

The new step uses **Plan** mode. Select **Output** to confirm that **Controls** now sits between **Test** and **Report**. Dragging a card changes its position on the canvas. To change execution order, use the step's up and down arrows or reconnect its ports. Keep a single connected path from Task to Output.

![Insert an optional Controls reviewer](ExtendedNodes.png)

## Reuse a skill

In **Abilities → Skills**, create a personal skill named `control-review` in Plan mode. Give it one instruction, “Compare the control labels shown to the player with the actual key handlers. Flag any discrepancy.” Back in **Agent flows**, select **Inspect**, choose **Linked skill → /control-review** and preview the combined instructions. Keep the step in Plan mode. The linked skill runs with that node. Choose **None** to detach it.

[See a linked Plan node](LinkedSkill.png) · [Build a skill package](Abilities.md#compose-skills) · [Answer a question mid-run](Clarify.png)
