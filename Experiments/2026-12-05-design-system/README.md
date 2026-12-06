# Native design system — candidate 1 adopted

The user approved the connected native reference gallery from commits `8f3aa96` and `b7611b0`. The production app now uses the shared roles, document header, rows and feedback, a native sidebar/toolbar and one session history across Quick Notes, Projects and Docs. Product scope, file operations and D1 remain unchanged. Docs inherits the shell and role substitutions; its contents were not redesigned.

## Run and verify

```sh
scripts/run-design-preview.sh
scripts/run-workspace-review.sh
scripts/check-ui.sh
```

The reference is an in-memory presentation fixture with 16 Review-menu states: capture, reopened/project notes, board, root/docs/nested folders, empty/search-empty/loading/partial/error and move feedback. It uses its own app identity and no production stores/documents/preferences.

Workspace Review runs the actual controller and stores against disposable fictional files under a unique `presscockpit-workspace-review-<UUID>` temporary directory, with bundle ID `nl.presscockpit.workspace-review` and a separate preference suite. It never restores the user's working workspace. File actions in this app operate on its synthetic files; reference actions only explain their purpose. Both scripts accept `--build` to package without launching. Build products use validated owner-private cache subdirectories, following the main build safeguards; captures stay outside Git.

The UI gate scans every app source and the reference for explicit fonts/custom color constructors outside `WorkspaceAppearance`. Generated DOCX template typography in ProjectStore is its one explicit exception, because it is not interface styling. A negative probe verified that a new source file with an explicit font fails before compilation. The probe was removed before delivery.

Reference checks cover all 16 scenarios at 1080/1380-point widths in light/dark: stable capture/editor geometry, visible filename space, board viewport, file alignment, distinct partial/error/search states, fixture history branching and hidden-list keyboard restoration. Production tests cover native document/file behavior and the real session history, including cross-page branching, missing/replaced destinations and retained live editor/Undo. The reference's fixture history is not used by the app.

The GitHub workflow invokes the same UI gate after push; remote CI has not run. Set `PRESSCOCKPIT_BUILD_ROOT` for an isolated checkout's build/cache directory. The ordinary gate explicitly excludes only the already parked FR-022 Finder/Recent test. To include it:

```sh
PRESSCOCKPIT_INCLUDE_FR022=1 scripts/check-ui.sh
```

## Results and limitations

Final merged gate: **119 tests executed, two opt-in benchmarks skipped, zero failures, 44.428 seconds**. Main’s current security/license and loose-project changes are retained. The build-directory safety checks also pass. An earlier unrestricted full run executed 119 tests with two opt-in skips and two failure reports, both from FR-022's known observation timeout/XCTest transition. No clean full-suite claim is made. Release compilation and shell/diff checks pass; the existing `NSDocument.init()` actor-isolation warning remains.

A draft lifecycle test now uses its own collection instead of recursively scanning the entire temporary directory; its assertions and timeout remain intact.

Native review on macOS 27.2.1 / Xcode 27.2 (27B52), SDK 27.2, verified fresh capture, real project Markdown opening, Modified → Saved feedback, Undo after Save, board/folder hierarchy, initial 280-point list width and real cross-page Back/Forward without replacing the live editor. Native review caught and corrected collapsed filename/board space, floating file labels, initial note-list sizing and repeated board headings. Existing generated-draft assignment naming is preserved despite now displaying its filename in the header.

Full VoiceOver speech/navigation, Increase Contrast/Reduce Transparency/Reduce Motion and macOS 14 runtime checks remain unverified. The user confirmed on 2026-12-06 that dragging project cards works, in addition to the passing automated drag-adapter tests. This closes the physical-drag verification gap noted in the handoff. The target still compiles for macOS 14, with newer toolbar APIs availability-guarded. The running user app and live notes were not restarted or used.

## Future changes

The planning project's `Designs/visual-system.md` owns the maintained presentation contract, brand manual pages and official HIG sources. Existing approved-pattern changes need the UI gate and native before/after captures with source, OS/SDK, appearance and scenario provenance. New patterns, role values, navigation conventions or exceptions return for user review. Do not refresh references to conceal a failure. AGENTS.md repeats this delivery rule; no FR-023 item is created by this work.
