# Build 15 — Projects layout and path bar

The user approved implementing the Projects board mockup on 2026-11-18. This is a bounded Projects slice: shared sidebar/header, restrained FTM-inspired orange/off-white, wrapping folder cards, responsive columns, existing column menu/drag support, and a native bottom NSPathControl with Change location. System fonts/SF Symbols substitute for unconfirmed FTM font/logo assets. No dependencies or storage schema changes.

Back/Forward covers session-only Projects locations. It validates the destination off-main, follows project identity through same-year renames, refuses unavailable/replaced destinations and clears Forward after a new visit. It never closes or saves the active document. Cross-page/note history and the detailed Quick Notes/folder-browser redesign remain separate work.

The native folder picker validates Projects/year before changing the active root or its preference. Native Go to Folder remains available in that picker. Path ancestors browse inside the project or return to the board; ancestors outside the selected year seed the picker. Choosing a root does not move files or bypass the existing organisation confirmation.

Verification uses disposable synthetic folders and notes. Five new release checks cover history/branching with a dirty editor and Undo, same-year rename following, missing/replaced history, failed folder/root selection and preference retention, and light/dark minimum/wide layouts including actual row counts and table viewport space. Existing resize coverage caught a cross-clip-view constraint that fixed the window width; explicit column sizing outside that constraint graph resolves it. Native captures exposed cached empty table row counts; reloading after binding the table's project list resolves that issue.

Commands (from the application repository):

```sh
rtk proxy env scripts/swiftpm.sh test -c release
rtk proxy env PRESSCOCKPIT_LAYOUT_CAPTURE=1 scripts/swiftpm.sh test -c release --filter ProjectsNavigationTests.testBoardLayout
rtk proxy env scripts/run-editor.sh
```

The optional capture command screenshots only its own synthetic test window to /private/tmp/presscockpit-board-NSAppearanceNameAqua.png and /private/tmp/presscockpit-board-NSAppearanceNameDarkAqua.png. It needs screen-capture permission; the normal suite does not. In-memory cacheDisplay did not represent the composed AppKit window reliably, so final visual checks use native window captures.

Limits: no fresh performance budget or typing/scroll benchmark; no full VoiceOver speech review or new physical-mouse drag verification. System Events accessibility automation is unavailable on this Mac, so native picker click-through was not automated. Persistence, document switching/cancellation, filing, category moves and observation retain their existing release coverage. The pre-existing NSDocument initializer actor-isolation SDK warning remains.

Final release result: 88 checks, 86 passed, two opt-in measurement checks skipped, zero failures (30.867 seconds). The light/dark native window captures were visually inspected after fixing the cached row count: both synthetic project cards, column headings, sidebar, toolbar and bottom path bar are present. Final test output is /private/tmp/presscockpit-build15-final-tests.log. Finder-observation checks incidentally measured five create-to-board trials of 182.47, 292.34, 193.20, 193.63 and 184.67 ms; these are test-workload observations, not a new product performance budget.
