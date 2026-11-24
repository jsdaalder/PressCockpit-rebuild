# Build 14: column visibility — 2026-11-16

Version 0.11 / build 14 adds a native Columns pull-down menu. Checked categories are visible; the button displays “Columns · 1 column hidden” or the plural count. Recheck a category or choose Show all columns to restore. All six start visible. Allow hiding every column, with an explanation pointing back to the always-available control.

The app-wide hiddenProjectColumns preference stores category names in UserDefaults, not project/status/history files. Ignore unknown saved names; clear the preference on Show all columns. Root/year switches, refresh and reopened workspaces preserve the view choice. All project discovery, assignment choices and selected-project column actions remain available; no project is moved/deleted, status changed or dirty editor closed. Visibility changes rebuild only the board presentation, without invoking project scanning. Workspace preferences are injectable so tests use isolated suites; existing root preferences retain their standard app domain by default.

Release command:

```sh
rtk proxy scripts/swiftpm.sh test -c release
```

The full release suite reports **83 tests: 81 passed, two opt-in performance checks skipped, zero failures, 30.262 seconds**. [Captured output](release-checks.txt) has trailing whitespace normalised. Two new native-menu checks exercise checkmarks/counts, hide/show all, the all-hidden recovery path, unknown preferences and reopening, retained project/status/files, unchanged dirty buffer/Undo and availability of hidden move destinations. Existing drag, folder discovery/movement, save/failure/recovery and workspace regressions pass. All data/preferences used by new checks are isolated synthetic fixtures.

Plist lint and strict ad-hoc signature verification passed. [Package provenance](package.json). The app was atomically packaged under /private/tmp without restarting the running user session. Quit normally, then:

```sh
rtk proxy env scripts/run-editor.sh
```

No fresh performance benchmark, physical pointer/menu-click or full VoiceOver check was run. Native NSMenu actions/rendered controls were exercised through AppKit tests. The existing NSDocument SDK initializer warning remains. No user project files, status metadata, folders, legacy source, remotes or publishing were changed. Broader design/D1 decisions remain open.
