# Build 12: category-folder kanban — 2026-11-16

Version 0.10 / build 12. Native macOS arm64 release; Apple M3 Pro / 18 GB, macOS 26.6.2, Swift 6.3.3; provisional macOS 14 minimum. No external dependency, legacy source access, remote or publishing.

## Delivered contract

Organised years use Projects/<year>/{unsorted,ideas,research,editing,done,discarded}/<project>. Existing layouts load read-only. Case-insensitive category names are recognised without renaming existing spelling; duplicate/linked/alias/non-directory containers are refused. Partial layouts remain readable and loose year-level projects are visible in Unsorted.

Selecting/remembering an unorganised year offers an exact native preview on Projects. Only Organise folders confirmation creates missing categories and moves loose directories into unsorted. Not now changes nothing, and the toolbar action remains available. Already categorised projects, loose files, hidden items and old board JSON are preserved. A flat year declined for organisation retains earlier status/creation behaviour. The original real year was not reorganised by this task.

Snapshot/year identity and collision preflight prevent applying stale plans or merging destinations. Directory moves use native coordination and same-volume exclusive rename, with no overwrite or copy/delete fallback. Failures stop and report completed moves/counts and remaining original paths; mixed layouts support a refreshed preview/retry after interruption, without a migration journal or automatic cleanup. In organised years, card drops and the column menu move project directories; folder location is authoritative and old JSON is ignored/preserved. New project stages and publishes in unsorted.

The observer adds only the existing six category boundaries to the year/root/parent watch. Project contents remain on-demand and unobserved. Stable project identity reconciles same-year category moves and renames, browser context, native dirty document/text/selection/Undo/Save path, and version-2 filed Recent references, including moves while the app is closed. Project movement does not save pending note text. Individual Finder note renames, moves across years/roots and unknown collections are not globally repaired.

## Verification

Run from the recovered application repository:

```sh
rtk proxy scripts/swiftpm.sh test -c release
```

The complete suite reports **81 checks: 79 passed, two opt-in measurements skipped, zero failures, 25.964 seconds**. [Raw output](release-checks.txt); [summary](checks-summary.json).

Seven organisation tests plus one organised-year native drop adapter test cover existing/case-varied category layout without changes; ignored old status metadata; preview without writes, Not now and explicit confirmation; stale preview; preflight/exclusive collision refusal; linked category rejection; permission failure and partial-layout retry; retained categorised projects/hidden/loose files; New project staging in unsorted; Finder additions and category moves; offline Recent repair; dirty filed note movement, unchanged on-disk bytes before explicit Save, native Save at the destination, Undo and identity. The retained suite covers native save/failure/conflict/recovery, draft filing, rename, root/year changes, observation boundaries and old flat behaviour.

After adding a more explicit missing-unsorted assertion, the focused partial-layout/permission/retry check passed again in **0.151 seconds**; [focused output](focused-checks.txt). Native project-location notifications are asynchronous: assertions wait for NSDocument.fileURL before checking later Save. This fixes the test ordering, not the note text or save policy. Earlier debug runs were stopped after tests asserted an old native URL too early and then waited on a Save sheet; only isolated test processes were interrupted.

Native UI checks here use actual AppKit sheets/controls and the native drop adapter through XCTest, not physical mouse gestures or a new standalone app-control session. All writes used disposable synthetic fixtures. Existing NSDocument SDK initializer warning and AppKit related-item extension diagnostics remain; assertions for persistence and failure retention pass.

The retained flat-year create-to-board trials were 196.356, 280.783, 185.140, 188.102 and 187.507 ms (median 188.102 ms). A 40-folder burst coalesced to one callback; 20 nested writes and a separate 500 ms idle interval produced none. These are the existing flat observer/model checks, not a category-move latency measurement. No fresh editor/launch/memory/CPU or new category performance benchmark was run.

## Relocation and package

During development, the working checkout moved. The source and evidence were verified from the recovered working copy; no unrelated checkout or project data was changed.

Build 12 was atomically packaged and ad-hoc signed under /private/tmp/presscockpit-rebuild/PressCockpit Editor.app. Plist lint and codesign --verify --strict passed. [Package hash/provenance](package.json). The running user app was not restarted and the real project year was not changed. Quit the old app normally, then:

```sh
rtk proxy env scripts/run-editor.sh
```

## Limits

Cloud provider sync/placeholders, cross-provider identity, physical drag gestures, full VoiceOver, other OS versions, long-running memory/CPU and power loss remain unverified. Same-volume movement only; cross-volume movement fails safely. Organisation is serial rather than a global transaction: interruption can leave a mixed layout, which must be reviewed before retrying. Category moves change Finder paths; references held by other apps or external documents are not rewritten. Recovery retains only its latest completed write/snapshot. D1 remains open; workflow review and focused two-page design are next.
