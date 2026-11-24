# Immediate Quick Notes capture — 2026-11-13

Version 0.4 / build 5, AppKit/NSDocument/NSTextView, no package dependencies. Apple M3 Pro / 18 GB, macOS 26.6.2, Swift 6.3.3, arm64 release, local synthetic files. No live notes or legacy runtime/source used.

## Checks and commands

[Full release log](release-tests.log): **42 passed**, zero failures/skips, 12.345 seconds. Nine added draft checks cover no-setup editing, throttled protection during continuous typing, Undo persistence, newer edits during paused saving, concurrent flushes, failed protection/cancel/retry, New note/close flush, startup draft selection, immediate typing during asynchronous resume, optional-folder failure, Save As separation, assignment reconciliation, and native recovery retaining draft mode. The other editor/store/workspace regressions and both performance checks pass. After strengthening the late-startup guard to remember editing even after a completed protection write, the nine draft checks passed again; see [focused final log](draft-tests.log). The SDK's pre-existing nonisolated NSDocument.init warning remains documented.

All workspace tests inject disposable draft roots. XCTest lacks the app's Markdown type mapping: the startup-selection test registers a freshly read MarkdownDocument before exercising the real selection/switching path. It is not claimed as a full cold-process application test.

From the code repository:

```sh
rtk proxy python3 scripts/benchmark.py --fixtures-only
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy env scripts/run-editor.sh
```

Use `--drafts /private/tmp/presscockpit-rebuild/capture-ui/drafts` for synthetic runtime checks. Native UI testing used an otherwise identical generated bundle with test-only identity `nl.presscockpit.capture-check`, so user app/preferences/drafts remained untouched. This identity is not in source build configuration.

## Measured results

Exact 16 KiB / 1 MiB fixtures; five standalone editor API-to-layout samples per operation, 100 character samples, twenty editor cycles per size. Board tests use the Projects page. These are not physical keyboard latency, capture-autosave cost, or fresh-process shell launch timings. Raw arrays/ranges are in [measurements.json](measurements.json) and [summary.json](summary.json).

| Fixture | Open/layout median, ms | Insert 128 KiB median, ms | Character median, ms | Scroll median, ms |
| --- | --- | --- | --- | --- |
| 16,384 bytes | 15.190 | 3.235 | 1.069 | 2.380 |
| 1,048,576 bytes | 22.200 | 2.960 | 1.106 | 2.293 |

Five visible Projects-page scan/render/layout medians: 62.790 ms for 100 folders and 117.312 ms for 1,000. Harness peak 223.09 MiB; includes all earlier tests/framework warmup, not app RSS. Twenty-cycle harness RSS per size: 164.41 → 168.89 MiB; then 169.20 → 183.08 MiB. These samples do not establish leak-free long-running behavior. Fresh-process launch, idle CPU, and app peak RSS were not remeasured in this step.

## Native UI observations

Observed the blank, focused editor with neither notes folder nor Projects configured, no picker. Typed and pasted synthetic phone-call text with composed Unicode, navigated Projects → Quick Notes, and used Cmd-N: a fresh editor appeared without Finder. Exact ordinary Markdown files were asserted for both captured buffers. Pasted the second buffer and immediately used Cmd-Q; it flushed and the isolated process exited without a save-location decision. No command was used to quit or replace the user's running app session.

The initial CUA connection stalled and the Mac locked during restart verification; neither tool delay is an app-performance result. After unlock, both deferred native checks passed on the delivered code, copied into the separately signed test identity: a clean quit/relaunch resumed the correct protected draft with exact text, focused editor, selected row and automatic protection mode. The native Save As panel created a named Markdown file outside drafts and kept the original exact bytes. Editing the filed copy showed Modified and did not write it automatically; Cmd-S changed the status to Saved and wrote exactly the edited text, while the protected original stayed unchanged. The isolated test process then exited. [Follow-up assertions and executable provenance](native-followup.json) record these checks. This is clean-restart verification, not a new forced-interruption trial. No application-code change or new full-suite run was needed for this follow-up.

## Limits

Native plain Markdown remains the baseline; D1 stays open. An untouched blank creates no file. Protection can retain only the latest completed native safe write or recovery snapshot; scheduling, failed writes, or interruption can leave more recent keystrokes only in memory. File operations run off-main, automatic writes are confined to the designated drafts collection, and existing external notes retain explicit Save. Save As preserves a separate protected draft; later copies can diverge. Timestamp/UUID filenames are provisional and rows show a short timestamp. Assignment history reconciliation follows native Save asynchronously; interruption can leave a note Unassigned without losing text/copy.

New project and automatic Finder discovery are intentionally not implemented in this capture slice. Full VoiceOver, cloud providers, other OS versions, and long-running memory remain unverified.
