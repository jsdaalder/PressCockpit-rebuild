# Two-page capture evidence — 2026-11-12

Native AppKit version 0.3 / build 4. Apple M3 Pro, 18 GB, macOS 26.6.2 (25G83), Swift 6.3.3, arm64 release, local synthetic files; other desktop apps remained running, filesystem caches not flushed. No live notes, legacy source/runtime, remote or publishing was used.

## Checks

The [release log](release-tests.log) records **33 passed**, zero failures/skips, 9.947 seconds. Following an immediate project-row context refresh fix, the six workspace checks passed again, including a filename/project-path assertion; see [final workspace log](workspace-tests.log). The drop adapter test uses native NSTableViews and NSPasteboard through the actual controller delegate: reject external/stale sources, accept a current project, persist its Research status, leave its directory in place. Store tests retain permission-denial/retry and corrupt metadata checks.

Commands from the code repository:

```sh
rtk proxy python3 scripts/benchmark.py --fixtures-only
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy scripts/swiftpm.sh test -c release --filter WorkspaceTests
rtk proxy env scripts/run-editor.sh --projects /private/tmp/presscockpit-rebuild/two-page-demo/Projects
```

The raw JSON marker payloads were extracted from the test log into [measurements.json](measurements.json). [summary.json](summary.json) computes trial counts, medians, and min/max from those exact arrays.

## Measurements

Fixtures are exactly 16,384 and 1,048,576 UTF-8 bytes. Five open/insertion/scroll trials, 100 character insertion samples, and twenty standalone native editor cycles per size. Results are API-to-layout timings, not clipboard/hardware latency or fresh-process launch. Editor tests use standalone native editor windows; board tests show Projects through the two-page shell.

| Fixture | Open/layout median (range), ms | Insert 131,072 bytes median (range), ms | Character median, ms | Scroll median, ms |
| --- | --- | --- | --- | --- |
| 16 KiB | 39.429 (37.278–169.418) | 3.551 (3.278–10.313) | 1.164 | 2.630 |
| 1 MiB | 40.467 (33.092–42.723) | 3.606 (3.103–3.636) | 1.234 | 2.641 |

| Immediate folders | Scan median (range), ms | Scan/render/layout median (range), ms |
| --- | --- | --- |
| 100 | 19.726 (7.100–22.074) | 77.358 (72.355–78.479) |
| 1,000 | 60.176 (58.562–69.692) | 135.243 (130.112–146.613) |

Harness peak RSS: 182,140,928 bytes (173.70 MiB), includes the entire suite. Twenty-cycle harness RSS: 70,647,808 → 135,036,928 bytes (67.38 → 128.78 MiB), then 135,299,072 → 153,927,680 (129.03 → 146.80 MiB). Includes caches/framework warmup; no leak verdict. Fresh-process five-launch comparison was not repeated for this shell; historical editor-only samples remain in ../2026-11-11.

One exercised app point sample: [app-sample.json](app-sample.json), RSS 88,129,536 bytes (84.05 MiB), 0% CPU-time delta over 2.007 seconds. It had three projects and a small dirty project note after capture, assignment, navigation, and window zoom. This is neither app peak nor a launch benchmark.

## Real native UI observations

- First-use folder picker selected a disposable Quick Notes directory; New note created an empty timestamp-named Markdown file. Typed Unicode, Cmd-S, active grey row selected; thirteen notes remained scrollable.
- Assign to project created an exact byte-for-byte copy in Council spending/docs. History had one successful destination. Original stayed available in Recent with its destination label; Unassigned hid it after another note opened.
- Quit/relaunch remembered the folder and assignment label.
- Browsed Council spending → reporting → interviews → interview.md. Quick Notes displayed the same file with a selected row; Save updated the original nested project path. Inbox file count stayed thirteen.
- Left a dirty marker in that project note, navigated pages, waited for recovery, sampled CPU/RSS, and killed only the identified synthetic app process. Confirmed marker absent from original file. Relaunch restored marker as Modified in the shared Notes page. Save As wrote recovered-interview.md with marker while original stayed unchanged; file assertions passed.
- Small-note typing/page navigation felt immediate, a qualitative observation. Earlier editor-stage selection, paste, composed input, undo, Save/conflict checks remain separately recorded; no new physical-input latency claim.
- Native mouse drag automation did not change the board. Physical dragging is **not manually verified**. Native delegate acceptance/persistence/rejection paths pass automated coverage. Full VoiceOver, cloud providers, other OS versions and long-running memory remain unverified.

Native plain Markdown and explicit Save are the baseline. D1 remains open. Recovery reaches only its latest completed snapshot; assignment history can lag a safe Save during interruption without losing text/copy. Session-only project-return context is not recovered. All filesystem fixtures and generated app/scratch products remain under /private/tmp.
