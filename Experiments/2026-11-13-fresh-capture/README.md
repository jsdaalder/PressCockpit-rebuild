# Fresh Quick Notes entry — build 7

2026-11-13. Version 0.6 / build 7. Apple M3 Pro, 18 GB, macOS 26.6.2, Swift 6.3.3; arm64 release. The user requested a blank capture screen when opening Quick Notes rather than automatic latest-draft resume.

## Change and checks

Normal startup and the Quick Notes sidebar use the existing guarded New note flow. Previous edited drafts flush before switching and remain listed. Explicit list/file/project Markdown opening still selects its requested file. Untouched capture screens have no selected note or dated list row and create no file; the first character edit exposes the draft row and enables window restoration. Native recovered content passes through existing protection before a fresh capture is shown. External files retain explicit Save and native Save/Discard/Cancel.

Command from the code repository:

```sh
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy env scripts/run-editor.sh
```

The complete release suite passed **49 checks, zero failures/skips, 15.973 seconds**. The ten draft checks cover blank startup, immediate typing, real sidebar entry, first-edit visibility, no untouched blank files, previous-draft protection/reopening, failed-write cancel/retry, ordered saving, Undo persistence, assignment, Save As separation, and native recovery snapshots. Existing project-file selection, external-file switch protection, round-trip and board regressions also passed. Raw output: release-tests.log.

Native UI testing used only `/private/tmp/presscockpit-rebuild/fresh-note-ui` and the separate `nl.presscockpit.fresh-note-check` identity. Verified blank focused startup with the existing note unselected; typing adds the selected row; Projects → Quick Notes starts fresh; the previous Unicode buffer reopens exactly; project readme.md opens at its original path with the correct selected row; clean quit/relaunch after that project file starts blank. File assertions confirmed exact prior/seed/project bytes and no files at three untouched capture paths. One additional short buffer appeared during testing and was retained in the isolated folder. The isolated instance quit cleanly. The user app was not forced to restart. Provenance/assertions: native-checks.json.

## Measurements and limits

The retained opt-in editor harness measured five warm opens per synthetic size: median **12.080 ms** for 16,384 bytes and **19.947 ms** for 1,048,576 bytes. A 131,072-byte paste plus layout had median **3.425 ms** and **2.971 ms** respectively. These are native API-to-layout timings in the test process, not fresh-process startup or physical typing latency. Raw samples, test-process memory and project measurements are in measurements.json and the log. No fresh-process benchmark or new performance claim was needed for this navigation change.

No new forced-interruption, full VoiceOver, cloud-provider, or other-OS trial was performed. Retained persistence regressions passed; recovery still reaches only its latest completed write/snapshot. Undo is not persisted across closing/reopening a saved note. Automatic Finder project observation remains planned. Native editing/D1 and all other scope boundaries remain unchanged. Old evidence documenting latest-draft resume is historical and superseded by build 7.
