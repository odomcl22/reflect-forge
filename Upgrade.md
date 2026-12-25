# Moving to Reflect Forge 0.8.0

Use **Reflect Forge.app** in the **build** folder. This release uses the original `dev.reflect.forge` identifier and Next’s coding controller. Quit either earlier version before switching. The original and consolidated apps share a bundle identifier, so launch the exact file you intend to use.

## How the import works

On the first launch Forge reads the two coding profiles in **~/Library/Application Support**. It creates a separate **Reflect Forge/Unified** profile. The two earlier sets of `projects.json` and `sessions.json` files stay in place. The separate Reflect personal assistant is outside this import.

- **Projects and conversations** are combined. A shared project path appears once. Matching records with the same ID are kept once. When content differs, the original record receives a fresh ID so both survive.
- **Agent flows and personal skills** are combined. The flow library can hold 48 flows, enough for both earlier libraries. Conflicting original skill names receive a suffix such as `-forge1`.
- **Preferences and models** use Next’s value when the two profiles disagree. Other original settings and model profiles carry over. Bundled sample training paths point to the new app. Credentials and live approvals are never granted by the import. Review your model in **Models** before sending a message.
- **Voice and connections** reuse compatible installations. Keep any existing Next Parakeet installation in place until you install a new copy through **Abilities → Voice input**. If Freefall lives in Next's development folder, keep that folder in place or select another trusted installation under **Connections**. No MCP server starts during import.
- **Training** is optional under **Abilities → Plugins**. Use **⌘6** for Abilities, **⌘7** for Models, **⌘8** for Computer use and **⌘9** for Training. When Training is hidden, its shortcut opens the Plugins panel.

If neither coding profile has saved files, Forge also checks the older `ReflectHarness/Voice` prototype. A fresh installation starts empty. An incomplete or malformed history file stops startup to prevent an empty history from replacing the data. The import runs only once. Changes in older versions after that point do not sync.

## Backups and rollback

In Finder, choose **Go → Go to Folder** and enter `~/Library/Application Support/Reflect Forge/Unified/Import backup`. **Original** and **Next** contain byte-for-byte copies of the saved JSON files found during the first import. These files can contain private project names and conversations. Keep them out of published archives.

To use the previous app again, quit 0.8.0 and open a separate copy of your earlier app from its backup. It reads its earlier data. Keep **Unified** intact for the next time you use 0.8.0. Any files edited in a shared project remain changed across versions. The profile backup covers saved Forge data, not external project folders, model weights or training output.

See [verification](Checks.md) for repeatable tests and the [Abilities cookbook](Abilities.md) for workflows.
