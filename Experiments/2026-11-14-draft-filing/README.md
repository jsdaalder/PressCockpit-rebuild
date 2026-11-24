# Draft filing — build 9

2026-11-14. Version 0.8 / build 9, arm64 release on the review Mac. No new dependencies.

Assign now moves a saved app-owned draft into project docs, preserves its document/editor/undo, and records a Recent reference rather than another Markdown body. Repeating assignment to that project saves the same file. Existing external notes retain copy semantics and are not implicitly moved. No older duplicates are consolidated or removed. Project files retain explicit Save.

The existing safe rename path now accepts a validated destination. It saves/drains pending work, prepares recoverable reference metadata, checks source modification date and project/directory boundaries, then performs an exclusive same-volume move. Native saved-location bookkeeping is refreshed before later saves. Failed moves preserve the source; after a successful move, a metadata-completion failure retains the file/reference and reports the actual path. Version 1 history remains readable; the first filing writes version 2 with pending/finalized file references. Reference loading reads only known paths/metadata, not all project contents. Missing/linked targets are unavailable rather than silently replaced or followed.

## Verification

```sh
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy scripts/swiftpm.sh test -c release --filter FilingTests
rtk proxy env scripts/run-editor.sh
```

The final release suite passed **67 checks**, zero failures/skips, **104.515 seconds**, including both opt-in measurements. Six new filing checks cover single-file persistence/editing/reopen/relaunch and repeated Assign, denied movement/retry with retained undo, malformed reference metadata preserved before any move, interruption after the atomic move before reference completion and false-collision refusal, missing/linked project references, and newer typing while filing. Updated existing checks cover readable destination names/collisions, in-app project rename/reference reconciliation, explicit Save after filing, and retained external-note copy/conflict behavior. All native editor/board regressions pass. Raw output: release-tests.log. The longer aggregate includes an unusually slow DraftTests run; it is not an application filing-latency measurement.

Native UI checks used nl.presscockpit.filing-check and only synthetic fixture notes for filing. Verified Assign changes the active path/title and row to the project note; subsequent typing/Cmd-S saves that file; New note starts blank while Recent retains one Filed in Example row; reopening, clean quit/relaunch with explicit fixture arguments, and reopening Recent all return the exact saved project bytes. File assertions found one project Markdown file, zero Markdown files in the test drafts folder, and one completed version-2 reference. Test instance exited. Native checks preceded final success-message wording and filed-reference symlink/revalidation hardening. The final six filing checks passed after those corrections and the pending-filename repeat-assignment check (1.732 seconds); final-filing-tests.log records them.

The app-control tool unexpectedly reopened the isolated app without its CLI overrides during the quit check, displaying the default Drafts collection. No existing note was assigned/moved. That instance was closed, then restarted with explicit synthetic paths. The empty draft displayed during that relaunch was left intact; native-checks.json records its path/size. The user's app process was not forced to restart. No legacy source or live-note filing/deletion was used.

## Measurements and limits

Retained five-trial warm editor API-to-layout medians: **25.769 ms** at 16,384 bytes and **29.530 ms** at 1,048,576 bytes. Paste of 131,072 bytes plus layout: **4.927 / 4.498 ms**. Samples/harness memory/board timings are in measurements.json. These are not fresh-process or physical-input/filing-latency measurements.

Filing currently requires a same-volume atomic move. Cross-volume attempts fail safely with the draft retained; no copy/delete fallback is added. Cloud providers, full VoiceOver, other OS versions, power loss and long-running memory were not newly checked. The interruption test simulates the persisted before/after-move states; no new forced-process-interruption UI trial was performed. External Finder renames can leave an unavailable reference; in-app Markdown renames update it. General project-file autosave and automatic project-folder observation remain out of scope. Recovery retains only its latest completed write/snapshot. No migration, legacy inspection, remotes or publication.
