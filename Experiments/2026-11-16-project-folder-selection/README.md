# Year-folder selection fix — 2026-11-16

Version 0.9.1 / build 11 fixes selection of Projects/2026: the previous implementation always appended the active year, trying Projects/2026/2026. The shared selection entry point now recognizes a four-digit year (1000–9999), uses its parent as Projects root and selects that year. Parent selections retain existing behavior. The picker explains both options; errors include the full attempted year path.

Remembered preferences still store the selected path, so an already saved year-folder selection is corrected on next launch without modifying preferences or files externally. CLI --projects uses the same entry point. Board discovery, file validation, observation, status/creation paths and note persistence remain unchanged. No filesystem access was added to the selection normalization.

The new synthetic AppKit regression opens a current year directly, selects an older year, creates a Finder-style folder and sees it in Unsorted automatically, then selects the parent and verifies the same year remains accessible. It confirms no extra nested year was created. The full release suite reports **73 checks: 71 passed, two opt-in measurements skipped, zero failures**, **20.844 seconds**. Existing save/failure/recovery, filing, rename, observer/root/year-switch and New project checks pass. [Raw output](release-checks.txt).

Commands from the code repository:

```sh
rtk proxy scripts/swiftpm.sh test -c release
rtk proxy plutil -lint Support/Info.plist
```

A read-only metadata check of the user's selected Google Drive 2026 directory confirmed it exists, has 40 visible immediate directories, and has no nested 2026. No note bodies or legacy source were opened, and no user project/metadata files were changed. This checks local directory availability, not complete cloud-provider runtime behavior.

Packaged release under /private/tmp/presscockpit-rebuild/PressCockpit Editor.app; plist lint and strict ad-hoc signature verification passed. [Package provenance](package.json). The running app was not restarted. Quit normally and launch:

```sh
rtk proxy env "$HOME/My Drive/coding_projects/Resources/Overig/presscockpit_rebuild/scripts/run-editor.sh"
```

No fresh app UI session, cloud sync/placeholder, other OS, VoiceOver or fresh performance benchmark was run. The existing NSDocument initializer SDK warning remains. All write tests used synthetic files; live project folders, saved kanban state, notes and drafts were preserved. No migration, new dependency, remotes or publication.
