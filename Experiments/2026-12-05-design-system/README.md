# Native design reference — candidate 1

This is the first review checkpoint in the approved design-system plan. It is not the working app and is not production adoption. The production toolbar/sidebar, save-state integration, global history and whole-app style enforcement remain pending review of the new patterns.

The reference builds the proposed `WorkspaceAppearance` roles and `WorkspaceComponents` directly, using AppKit toolbar/sidebar, document header, rows and feedback. Fictional data stays in memory. It does not construct production stores/documents, access the working app's preferences, or perform file operations. System/AppKit appearance preferences still apply normally. Docs appears in the shared frame, in its current sidebar order, but its contents are outside this reference.

From this worktree:

```sh
scripts/run-design-preview.sh
scripts/check-ui.sh
```

The first command builds and opens **PressCockpit Design Preview**, with its own bundle identifier `nl.presscockpit.design-preview`. Use **Review** for capture/reopen/project-note/board/folder/empty/loading/partial/error/move-feedback states, **View** for light/dark and minimum/wide windows, and **Cmd-F** to restore/focus search. Buttons representing file operations show the preview explanation rather than touching files. Typing is disposable; no actual save/filing behavior is simulated as filesystem work.

`scripts/run-design-preview.sh --build` only builds/packages and prints the app path. The preview and compiler cache live in `/private/tmp/presscockpit-design-preview`; no generated files belong in Git. Its executable is replaced atomically to retain any running process's mapped binary. The normal application bundle and user session are not rebuilt or restarted.

## Checks and boundaries

`scripts/check-ui.sh` rejects explicit font sizes/custom color constructors in the shared component/reference implementation outside the appearance definitions, then runs the native reference checks. Its style guard is deliberately limited to the newly adopted reference files; existing app views are not claimed to conform before production adoption. Expand the guard during that adoption instead of allowing new exceptions.

The check walks all 16 scenarios at 1080/1380-point widths, each in light/dark appearance. It checks untouched capture/filename/selection, visible filename-field geometry, stable writing geometry, a usable board viewport, distinct partial/error feedback, search-empty presentation, file-cell alignment, fixture Back/Forward branching and keyboard restoration of the hidden list. This validates the reference presentation, not production document persistence or global history.

The isolated app release build passed. Two existing production checks passed (2 tests, 0 failures, 0.708 seconds):

- `WorkspaceTests.testBoardSelectionAndRefreshKeepTheSameEditorAndUndo`
- `WorkspaceTests.testQuickNoteControlsStayInPlaceAndMoreCombinesListAndFileActions`

The build emitted the existing `NSDocument.init()` actor-isolation warning. The full suite was not repeated for this unused-component/reference slice; known FR-022 remains separately parked. No claim is made that the production app already uses these components or has a unified history.

A negative probe also verified that adding an explicit font size outside the role definitions makes `scripts/check-ui.sh` fail before compilation. The probe was restored byte-for-byte before the final build/check.

Native window review on macOS 27.2.1 / Xcode 27.2 (27B52) covered light/dark capture, reopened/project notes, board and folder rows, empty search, persistent save failure, minimum window, hidden-list restore and the project → Markdown handoff. Native review found a collapsed board viewport, floating file-cell labels and a collapsed editable filename; viewport, alignment and filename assertions now guard those failures. Native captures are stored outside Git with scenario/OS/source provenance in the task's visualization directory.

Before approving production adoption, review the toolbar/sidebar, document-header hierarchy, list/card/file-row treatment and feedback states. Full VoiceOver, Increase Contrast/Reduce Transparency/Reduce Motion, physical drag feedback and a macOS 14 runtime check remain for the production adoption gate. The target still compiles for macOS 14; newer prominent toolbar APIs have availability guards.

## Files in this slice

- `Sources/PressCockpitEditor/WorkspaceAppearance.swift`: proposed shared type/spacing roles; existing production styling is retained.
- `Sources/PressCockpitEditor/WorkspaceComponents.swift`: proposed native controls, document header, rows and typed feedback.
- `Experiments/2026-12-05-design-system/DesignPreview.swift`: isolated reference executable and native presentation checks.
- `scripts/run-design-preview.sh`, `scripts/check-ui.sh`: isolated build/run/check commands.
- This README and the root README: scope, commands, results and review gate.
- The separate planning branch contains only `Designs/visual-system.md`; it does not change feature status or add a backlog item.
