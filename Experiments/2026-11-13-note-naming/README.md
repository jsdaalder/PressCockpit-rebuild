# Note names, assignment and file actions — build 8

2026-11-13. Version 0.7 / build 8, arm64 release; Apple M3 Pro / 18 GB, macOS 26.6.2, Swift 6.3.3. No dependencies added.

Assign now saves the source before writing the independent project copy, stopping on failure. Generated drafts receive a first-line filename (up to eight words/60 characters, safe Unicode/filename bounds and non-overwriting numeric suffixes). Existing/manual filenames win, including edits committed directly through Assign. Quick Notes exposes a filename field; project Markdown rows offer Rename…. Renames preserve the active editor/undo and serialize against saves, using coordinated exclusive filesystem rename off-main. Destination-history paths in configured collections reconcile separately and partial failure is reported. Typing does not repeatedly rename files.

The writing pane now uses Assign to project…, Open in external editor, Open in Finder and the filename row. File → Open/Cmd-O and Save As/Shift-Cmd-S remain available. External opening saves first and uses the macOS Markdown default; Finder selects the file, protecting a draft if necessary but not writing pending external-file edits. Neither action changes the system default.

## Verification

```sh
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy scripts/swiftpm.sh test -c release --filter NoteNamingTests
rtk proxy env scripts/run-editor.sh
```

The complete final suite passes **61 release checks**, zero failures/skips, **20.223 seconds**, including two opt-in measurements and twelve naming checks. Naming coverage: title/UTF-8/extension/path validation, exclusive collisions and symlink refusal, draft rename with future save/undo, source and project-copy persistence/history, failed-source-save refusal/retry, opened external source saving, pending-save/newer-edit ordering, generated-name collisions, open-project rename without replacing the editor, honoring a filename typed before assignment, and native overwrite refusal for both assignment and protected drafts. Declining overwrite preserves the external file and local text/undo and creates no project copy. The native saved-location bookkeeping is refreshed after exclusive rename, avoiding a redundant moved-file prompt. Existing persistence/recovery, fresh-capture, board and store regressions pass. Raw output: release-tests.log. No debug logging or stalled test process remains.

Native checks used only synthetic local files and the separate nl.presscockpit.naming-check identity. Verified assignment without a save dialog, the readable default name, naming from Quick Notes, Rename… inside the actual project docs directory, opening that renamed file selected in the shared editor, saving a pending edit before Typora opens it, and Finder selecting the exact file. Only the synthetic Typora document was closed. The isolated app quit cleanly; the user app was not forced to restart. Native checks preceded final status/pending-name/button and native-save safety corrections, covered by automated AppKit checks. Native assertions confirm exact source/copy bytes, independent later project edits, unchanged seeded file and updated assignment destination. See native-checks.json for provenance.

## Measurements and limits

Retained warm editor API-to-layout medians from five trials: **19.429 ms** at 16,384 bytes; **32.197 ms** at 1,048,576 bytes. Paste of 131,072 bytes plus layout: **3.220 / 3.458 ms**. These are harness measurements, not physical input or fresh-process launch timings. Raw samples/memory/board measurements: measurements.json.

No new forced-interruption, full VoiceOver, cloud-provider, other-OS or long-running memory trial. Renaming is limited to regular Markdown notes; other filesystem management remains in Finder. Unknown/unconfigured source collections and Finder-side renames are not globally reconciled. Rename/history updates are separate, so interruption can leave history paths stale while the note files remain intact. Recovery still retains only its latest completed write/snapshot. Subsequent source/copy edits and renames are independent. Automatic Finder project discovery and final D1 writing feel remain open. No legacy inspection, migration, remotes or publishing.
