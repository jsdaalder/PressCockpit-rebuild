# Shared workspace verification — 2026-11-12

Final release suite: **24 tests passed**, no skips or failures, 7.503 seconds. [release-tests.log](release-tests.log) contains the complete output; [release-measurements.json](release-measurements.json) retains every sample. The default suite skips the two opt-in performance checks.

Machine: Apple M3 Pro, 18 GB RAM, macOS 26.6.2 (25G83), Swift 6.3.3, arm64 release, local synthetic files. Other desktop applications remained running. Caches were not flushed. Performance budgets remain a product decision.

## Reproduce

From the application repository:

```sh
rtk proxy scripts/swiftpm.sh test
rtk proxy python3 scripts/benchmark.py --fixtures-only
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
```

Fixture generation restores the exact 16,384- and 1,048,576-byte notes; do it before measuring if the interactive sample files were edited. `WorkspacePerformanceTests` creates and removes its own temporary project roots, each with 100 or 1,000 immediate directories, with no README or note bodies.

## Measurements

Each board row has five trials. Complete scan/render/layout includes asynchronous filesystem enumeration, construction of the board rows, and the first forced layout. It excludes construction of the surrounding workspace window. The test awaits publication with a 1 ms polling interval. It does not measure process launch or physical input latency.

| Projects | Scan median (range), ms | Scan/render/layout median (range), ms |
| --- | --- | --- |
| 100 | 10.413 (6.570–11.209) | 49.983 (47.003–55.028) |
| 1,000 | 55.388 (53.294–115.320) | 96.906 (89.971–116.215) |

An initial implementation created one button view per folder and measured a 3,745 ms median for 1,000 folders. It was replaced before delivery with native table rows that reuse visible cell views. The delivered code retains no alternate renderer.

The existing native editor measurement was rerun against exact-size fixtures. Open, 131,072-byte insertion, and scroll timings use five samples each; character insertion uses 100. These measure native calls through layout in standalone editor windows, separately from the board timing.

| Note bytes | Open/layout median, ms | 128 KiB insertion median, ms | Character insertion median, ms | Scroll median, ms |
| --- | --- | --- | --- | --- |
| 16,384 | 28.878 | 3.125 | 1.040 | 2.357 |
| 1,048,576 | 25.418 | 2.905 | 1.098 | 2.246 |

Harness RSS before/after twenty editor cycles was 67.58 → 129.98 MiB for the small note, then 130.23 → 149.53 MiB for the large note. Full-suite peak harness RSS was 206.28 MiB, including preceding editor, failure, and UI tests. These values include framework warmup/caches and do not establish leak-free operation. Fresh-process launch trials were not rerun for this milestone; the editor comparison's five-trial process-launch evidence remains in the previous experiment.

[app-process.json](app-process.json) is one separate settled shared-app sample: 3 synthetic projects, a 175-byte original on disk and an 80-byte unsaved recovery draft; RSS 93,456 KiB (91.27 MiB), 0% CPU-time delta over two seconds. It was sampled during the interruption/recovery test, before final wording/filename-limit cleanup. It is not a repeated or large-board memory benchmark.

## Behavior verified

- Shared UI: select a Research card, see its docs list, edit an outside note, copy the unsaved snapshot, open the project copy in the same editor, and save independent changes. Checked original/copy bytes separately afterward.
- Native Save/Don't Save/Cancel on switching; Cancel retains draft and undo and permits retrying the same row. Cmd-S works with project notes focused. Save As updates the displayed path. Open in Finder opened the selected synthetic project. Year switching retained the open note. Focus writing hid the board.
- Interrupted only the identified synthetic app process after recovery snapshots could complete. Relaunch restored the unsaved draft into the shared window, marked Modified. Save As rescued it separately; the original remained unchanged.
- Automated checks cover shallow discovery and filtering, missing year, every column, rename/replacement/year-move identity, malformed/unsupported/linked metadata, failed metadata/copy writes and retry, collisions, hidden/long Unicode filenames, symlink destinations, independent files, native editor regressions, board refresh retaining selection/undo, protected switching, narrow/focus layout, and closing/reopening without a stale document.
- Keyboard editing and copying felt immediate during the small demo. This is a qualitative observation; it is not a measured keystroke or scrolling latency result.

## Limits

New-note capture and its creation location, drag/drop, folder watching, full VoiceOver speech/navigation, cloud-provider placeholders/synchronization, other OS versions, and long-running app memory/refresh profiling remain unverified or deferred. Additional recovered drafts retain native windows. Recovery reaches the latest completed snapshot. D1 final writing feel remains open; D2 and existing-note copy behavior are implemented. No legacy code/data, real project roots, migration, remotes, or publishing were used.
