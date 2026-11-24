# New project creation — 2026-11-13

Native version 0.5 / build 6, Apple M3 Pro / 18 GB, macOS 26.6.2, Swift 6.3.3, arm64 release. Local synthetic folders only; no live user notes/projects, legacy code/runtime, remotes, push, or publishing.

## Delivered behavior

Projects → New project… asks for a name and creates `<selected Projects>/<selected existing year>/<name>/` containing `readme.md`, `<name>.docx`, and an empty `docs/`. Starter text is only the project name. macOS's native Office Open XML exporter produces Word bytes inside ProjectStore; the app invokes no helper tools and adds no package dependency or template system.

Preparation uses a hidden owned directory in the selected year and native file coordination. A non-overwriting move publishes only the complete project. A year identity captured before discovery is revalidated before creation/publication. Existing folders/files/links, invalid/path/hidden/overlong names, inaccessible/missing/replaced/linked years, and racing creates are protected. Failed attempts clean up only their own staging identity, reporting any retained temporary path. The new project appears in Unsorted without writing board metadata. Failed names remain available for retry; Cancel creates nothing. New project does not change the editor document, caret, or undo.

## Checks

[Full release log](release-tests.log): **48 passed**, zero failures/skips, 15.696 seconds. Five new store tests cover complete selected-year creation and native DOCX re-read, Unicode and metadata preservation, invalid names, existing directory/file/link/NFC collisions, cleanup after failed publication, permission failure/retry, missing/replaced/linked year boundaries, and concurrent attempts publishing exactly one project. One new workspace test exercises the actual prompt, Cancel/Create/duplicate/retry, Unsorted publication, and intact Quick Notes state. Existing editor/draft/board regressions plus both performance checks pass. The prior intentional NSDocument.init SDK actor warning is unchanged.

Commands from the application repository:

```sh
rtk proxy scripts/swiftpm.sh test -c release --filter ProjectCreationTests
rtk proxy scripts/swiftpm.sh test -c release --filter WorkspaceTests.testNewProjectPromptCancelCreateAndRetryKeepQuickNoteState
rtk proxy python3 scripts/benchmark.py --fixtures-only
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
rtk proxy env scripts/run-editor.sh
```

## Native UI and DOCX validation

A generated local bundle with separate test identity `nl.presscockpit.new-project-check` used `/private/tmp/presscockpit-rebuild/new-project-ui/Projects` and its own disposable drafts. The user app/preferences/session stayed untouched. Verified New project creating “Council Café & Budget”, card in Unsorted, readable duplicate refusal, retained retry name and cancellation. Project browsing showed exactly docs/, the Word file and readme.md. Opening readme.md routed to its original path in Quick Notes with the correct selected row/project context; reopening the original quick draft retained its exact phone-note text. The test process exited cleanly.

[Native assertions](native-checks.json) include starter hashes, no staging residue, unchanged metadata, exact note retention, and unchanged starter bytes after the duplicate attempt. Python ZipFile CRC validation and XML parsing passed for the 3,511-byte app-generated DOCX. Native NSAttributedString import recovered the project title in the store test. The document skill renderer converted that actual DOCX to a one-page PDF/PNG using bundled headless LibreOffice, then the full page image was visually inspected: accented title visible, no clipping or layout defects. [Renderer log](docx-render.log) records the commands. The user's desktop LibreOffice was not used. PNG/PDF intermediates stay under /private/tmp, not app resources or final deliverables. A transient CUA capture error after Create was resolved by reading the current AX state; the project was present and file assertions passed.

## Retained performance baseline

Same deterministic local 16 KiB / 1 MiB notes, five API-to-layout trials (100 character insertions) and twenty editor cycles per size. This measures standalone editor operations and visible board scan/layout, not physical input or project-creation latency. Raw arrays/ranges: [measurements.json](measurements.json), [summary.json](summary.json).

| Fixture | Warm open/layout median, ms | Insert 128 KiB median, ms | Character median, ms | Scroll median, ms |
| --- | --- | --- | --- | --- |
| 16,384 bytes | 11.691 | 3.158 | 1.029 | 2.348 |
| 1,048,576 bytes | 18.706 | 2.971 | 1.122 | 2.469 |

Five warm Projects-page scan/render/layout medians: 130.445 ms for 100 folders and 142.893 ms for 1,000. Harness peak 181.58 MiB includes the whole suite and native exporter/font caches, not app RSS. Twenty-cycle editor harness RSS: 153.92 → 161.53 MiB, then 161.92 → 160.72 MiB. These samples are not a leak verdict. Fresh launch, app idle/peak memory/CPU, and project-creation latency were not newly benchmarked.

## Remaining limits

Automatic Finder observation is the next milestone; Finder-created folders still need Refresh and are not scaffolded. The selected year must already exist. Interruption before publication can leave an ignored hidden staging directory; there is no orphan cleanup/adoption system. Cloud providers, abrupt interruption/power-loss during creation, Microsoft Word UI, other OS versions, full VoiceOver, and long-running memory are unverified. Starter content is intentionally minimal; broader templates/scaffolding remain deferred.
