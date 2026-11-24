# Persistent local demo setup — 2026-11-13

The user's running app had no Projects root selected. The board was empty and New project was disabled because no valid year board had loaded; the native interface displayed “Choose the Projects folder containing year folders.” No application bug or runtime-code change was needed to enable it.

Created `$HOME/PressCockpit Demo` as a new, local, non-synced demo directory. The fixture creator refuses an existing destination and uses non-overwriting writes. The generated data lives outside both repositories; it contains only clearly marked fictional material.

- 12 projects in 2026, two in each of Unsorted, Ideas, Research, Editing, Done, Discarded.
- Two older projects in 2025.
- 12 Quick Notes; two have independent project copies and recorded assignment history.
- Per-project README, two docs notes, nested interview Markdown, DOCX, PDF, CSV, text, and SVG files.
- 145 generated files total. Existing user drafts and files remain separate and untouched.

Used the real running app's Projects folder… picker to select `.../PressCockpit Demo/Projects`, and Include folder… to select `.../PressCockpit Demo/Quick Notes`. Native AX observations verified 12 cards with two in each column, enabled New project, 12 sample-note rows and both copied-to labels. The active document URL stayed unchanged. Left the app on the populated Projects page. The app's own preferences persisted both paths; no relaunch or forced quit was used.

The Swift fixture creator re-read every generated DOCX through NSAttributedString and every PDF through PDFKit (one page). Additional verification checked all DOCX ZIP CRCs/XML, PDF signatures, SVG XML, CSV rows, JSON, and file counts. A second invocation against the populated directory was refused, and SHA-256 snapshots of all 145 files matched before/after. [Verification summary](checks.json).

Reproduce with a **new unused destination** from the code repository (the original destination now exists and will be refused):

```sh
rtk proxy swift -module-cache-path /private/tmp/presscockpit-rebuild/demo-module-cache scripts/create-demo-workspace.swift "$HOME/PressCockpit Demo 2"
```

Then select its Projects folder and optionally include its Quick Notes folder in the running app. No app source, dependencies, build version, legacy source, migration, remotes, or publishing changed. The full app suite was not repeated because this step only added fixture tooling/data and selected folders. Automatic Finder observation is still pending; manual Refresh picks up external folder changes. The user can edit the demo files freely; the creator will not reset those edits.
