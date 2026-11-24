# Build 10: bounded Finder connection — 2026-11-15

Version 0.9 / build 10, release arm64, Apple M3 Pro / 18 GB, macOS 26.6.2, Swift 6.3.3. macOS 14 remains the provisional deployment target. Synthetic local APFS fixtures only; no user notes/demo folders or legacy source were changed. No dependencies, remotes or publication.

## Delivered

Native directory event sources watch the selected year, Projects root and parent, with descriptor work on a utility queue and a 150 ms trailing coalescing delay. They feed the existing shallow ProjectStore actor scan. Root/year changes and close invalidate stale callbacks; missing year/root paths recover on recreation through their surviving parent. Activation/page return/Refresh reconcile missed events; Refresh retries observation. Missing/renamed roots report failure at the chosen path rather than a successful empty board. A moved root requires choosing its new location.

Plain Finder-created folders receive no starter files and begin Unsorted. Same-year renames preserve stable-identity column, selected browser-relative location, open document/text/selection/undo and later explicit Save path. Filed Recent references follow the same identity, including offline renames, by atomically updating existing version-2 history metadata only. Deleted/replaced projects leave unavailable references; a different same-named folder starts Unsorted. Unchanged history is not rewritten and malformed history is preserved/reported. Native external-change protection remains active; no autosave of project text is introduced.

## Checks

Run from the application repository:

```sh
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy plutil -lint Support/Info.plist
```

All **72 release checks passed**, no failures/skips, **23.877 seconds** wall time reported by XCTest, including both opt-in measurement checks. Raw output: [release-checks.txt](release-checks.txt). Derived values: [measurements.json](measurements.json).

Five new AppKit/filesystem checks cover actual directory event delivery, 40-folder bursts, idle/nested-write silence, stop, live create/rename/remove, column identity, no scaffolding, retained draft/editor/selection/undo, missing/recreated year/root, stale root/year callbacks, filed Recent repair after online/offline renames, dirty document Save and Undo, replacement refusal, and unchanged/malformed metadata. Existing New project UI checks now wait for button readiness while refresh completes; cancellation, duplicate-name error and retry still pass. Existing native save/failure/retry/conflict/recovery/filing tests remain in the full suite. The rename check confirms unsaved text is absent from disk until explicit Save, which completes at the new path without an additional overwrite prompt.

Native event tests use FileManager operations against synthetic folders, exercising the same directory events as Finder; no physical Finder gesture or new standalone-app UI session was run. The existing NSDocument initializer SDK actor warning and AppKit's related-item extension diagnostics remain; native save and recovery assertions pass.

## Measurements

Create-to-board is measured from a local directory creation to the actual workspace board model publication, sampled every 10 ms; it includes event coalescing and native board update, not physical Finder input or display-frame latency. Five sequential trials grow an empty year to five plain projects:

187.978 ms, 272.540 ms, 186.670 ms, 196.881 ms, 185.788 ms. Median **187.978 ms**; range **185.788–272.540 ms**.

A 40-folder burst produced **one** refresh callback after initial binding. Twenty atomic Markdown writes inside a project produced **zero** callbacks. A separate **500 ms** idle interval produced zero callbacks; stopping observation prevented subsequent events. These are bounded event assertions, not a long-running CPU or power budget.

Retained warm API-to-layout editor measurements (five open/paste/scroll samples per size; 100 insertion samples) are not fresh-process launch or physical-input latency:

| Bytes | Open median ms | 131,072-byte paste median ms | Scroll median ms | Harness RSS before/after 20 cycles MiB |
| --- | --- | --- | --- | --- |
| 16,384 | 9.805 | 2.760 | 2.132 | 160.41 / 167.52 |
| 1,048,576 | 19.527 | 2.843 | 2.241 | 167.91 / 187.58 |

Five warm Projects-page scan/render/layout medians: **61.783 ms at 100 folders** (scan-only 16.382 ms); **109.248 ms at 1,000 folders** (scan-only 50.811 ms). Harness peak RSS **227.47 MiB** includes the whole test suite and caches. No leak verdict or production memory budget follows from these samples. Fresh-process launch, standalone idle CPU and standalone peak memory were not repeated; no new subjective typing/scrolling claim is made.

## Package and run

The release app was atomically packaged and ad-hoc signed under `/private/tmp/presscockpit-rebuild/PressCockpit Editor.app`, then passed `codesign --verify --strict`. [package.json](package.json) records the executable hash. The running user app was not restarted. Quit the old app normally, then:

```sh
rtk proxy env "$HOME/My Drive/coding_projects/Resources/Overig/presscockpit_rebuild/scripts/run-editor.sh"
```

## Limits and next review

Individual Finder-side Markdown renames, moves between years/roots, unconfigured history collections and cross-provider identities are not globally reconciled. Nested folder contents are refreshed on demand/page return/activation/Refresh, not recursively observed. Existing external-source copy records remain intact; the durable filed Recent links use project identity. Cross-volume draft filing still fails safely. Existing duplicate copies are untouched. No migration or duplicate cleanup.

Cloud/file-provider placeholders, other OS versions, full VoiceOver, physical drag/drop and long-running memory/CPU/event-loss or power-loss behavior were not newly verified. Observation can lag while the app is suspended; activation/Refresh reconciles it. Recovery still retains only its latest completed write/snapshot. D1 remains open. Next is user review of the connected capture/file/browse workflow, followed by the focused two-page design pass.
