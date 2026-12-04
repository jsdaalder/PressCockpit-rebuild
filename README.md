# PressCockpit rebuild — app source

A small native macOS app with two pages: **Quick Notes** for capture and writing, and **Projects** for a Finder-led folder kanban. They share the same Markdown editor and safe native document persistence. Version 1.0.0 / build 23 has no external package dependencies.

The authoritative product decisions and handover live in the [planning project](../../../Projects/2026/unsorted/presscockpit_rebuild/START_HERE.md). All application code, tests, and build files belong here. The code remote is private. No legacy app runtime or migration is involved.

## Run

```sh
rtk proxy env scripts/run-editor.sh
```

The launcher builds release into `/private/tmp/presscockpit-rebuild` and opens `/private/tmp/presscockpit-rebuild/PressCockpit Editor.app`. The `env` prefix preserves the executable path through RTK when it contains spaces. The executable is replaced atomically. If an older process is running, quit and relaunch to use a rebuilt executable or new startup arguments. The separate identity remains `nl.presscockpit.editor-prototype` so existing prototype recovery stays available.

macOS 14 is the provisional minimum; runtime verification is limited to macOS 26.6.2, Apple M3 Pro / 18 GB, Swift 6.3.3.

## Current delivery

Build 5 fixes the first-use capture blocker: a focused native editor appears immediately, and New note needs no Finder/name/destination decision. Build 6 adds New project creation with the agreed starter files and immediate Unsorted display. Build 7 starts a fresh capture on normal launch and Quick Notes sidebar entry, retaining prior drafts for explicit reopening. Build 8 adds save-and-name assignment, editable Markdown filenames and simpler file actions. Build 9 moves app-owned drafts on assignment and keeps a Recent reference. Build 10 adds automatic shallow Finder updates, project-folder rename/removal handling and Recent reference reconciliation. Build 11 fixes folder selection so choosing Projects/2026 loads that year directly, including an already remembered year-folder path. Build 12 supports physical category folders, optional preview/confirmation of year organisation, and real folder moves for column changes in organised years. Build 16 adds compact board cards, Drive-backed fresh captures, unassigned document copies and confirmed Trash for eligible notes. Build 17 applies the reviewed Quick Notes frame and session Back/Forward across pages, folders and selected notes. Build 18 accepts bare note names and opens assigned projects from Quick Notes. Build 19 scopes Quick Notes to Markdown files recursively under the selected Projects year. Build 20 shows Projects as soon as its scan completes and streams Quick Notes entries as each folder is read, so a slow Google Drive subfolder cannot keep the whole workspace blank. Build 21 applies the reviewed Project folder browser styling with file type cues and a direct Open in Notes action. Build 22 adds live filename/path search, a resizable/hideable Quick Notes list, aligned page/editor action groups, an in-context project link, and a no-results state. Build 23 adds Command-F access to note search, an accessible Open project card-menu action, and clearer VoiceOver names for the Quick Notes list, note status/location and list/editor split view; full keyboard-only and VoiceOver review remains open. The planning BUILD_PLAN.md owns that scope.

## Quick Notes

The app starts in Quick Notes with a focused editor: type immediately. **New note / Cmd-N** starts a fresh draft without Finder or setup. Normal startup and clicking the Quick Notes sidebar button start fresh, after protecting the previous draft. Reopen previous notes explicitly from the list. An untouched capture has no dated row or selected note; its row appears on the first edit. Explicit list/file/project Markdown opening still selects that file. Quick Notes lists Markdown files anywhere inside the selected Projects year, including nested project folders. It skips hidden items, links, aliases and the unassigned_docs attachment folder. Files outside that year are not listed, though an explicitly opened external file can still be edited without appearing in the list.

New captures get a unique timestamp/UUID Markdown path in the mounted Google Drive account under `My Drive/coding_projects/Projects/2026/unassigned_notes`. An untouched blank creates no file. After typing begins, native safe Save writes automatically, coalesced roughly every 500 ms, with serialized writes and a flush before switching/closing. A write failure retains the text and native Save/Discard/Cancel protection. **Cmd-S** retries. Existing drafts in `~/Library/Application Support/PressCockpit Rebuild/Drafts` remain listed and editable in place; they are not moved. **Add document…** copies a selected regular file, without replacing an existing same-named file, to `unassigned_notes/unassigned_docs` and reveals the copy in Finder. **Move to Trash…** confirms before moving an unassigned note from a configured Quick Notes folder to macOS Trash; filed/project files are not deletable from this action. **Save As… / Shift-Cmd-S** still exports a separate copy. Existing opened Markdown continues to require explicit Save. **Cmd-O** opens Markdown; standard selection, paste, undo/redo shortcuts work. Existing UTF-8 text preserves whitespace, unsupported syntax, BOM, line endings, and trailing-newline state. Invalid UTF-8 is rejected without rewriting it.

**Recent** lists regular Markdown notes under the currently selected Projects year folder, including arbitrarily nested project folders, sorted by last edit. **Unassigned** filters notes without a recorded successful project assignment. Hidden files, symlinks, aliases and the `unassigned_docs` subtree are excluded. Quick Notes does not include a separate notes folder, files outside the selected year, or an active external note outside that tree. **Add document…** copies a file to `unassigned_notes/unassigned_docs` and reveals the copy in Finder. Only the selected note body is loaded; folder discovery runs off the UI thread. **More** groups Trash and Refresh; the editor’s **More** menu groups Finder/external-editor actions. The breadcrumb identifies Recent or Unassigned.

Edit **Note filename**, then press Enter/**Rename**, or assign directly to commit it. Include .md/.markdown. Names stay stable when note text changes; manual collisions never replace another file. **Open in external editor** saves and opens the same file using the macOS Markdown default (confirmed Typora on this Mac). **Open in Finder** selects it in its folder, protecting a draft first but retaining pending external-file edits in memory. **Open note…** and **Save As…** were removed from the writing pane; use File → Open / Cmd-O to edit an existing file inside PressCockpit, and File → Save As / Shift-Cmd-S to export an independent copy outside a project.

Filing uses a same-volume atomic, non-overwriting move. A failed move keeps the draft. Pending version-2 references are written before moving, so Recent can recover after interruption; older version-1 copy records remain readable. Missing/linked filed destinations show Unavailable. In-app renames update references. Cross-volume filing currently fails safely. Category moves change Finder paths; external references held by other apps are not rewritten. Build 12 follows same-year project-folder renames and category moves by identity, including filed Recent references; individual Finder-side note renames and moves across years/roots are not globally reconciled. Existing copies are left untouched. File bodies remain ordinary Markdown, with no migration or project indexing.

**Assign to project…** saves an app-owned draft, then moves that one file into project `docs` and keeps its editor/undo open. Recent stores a reference labelled Filed in <project>, without a duplicate draft body. Subsequent edits and explicit Save affect the project file; repeating Assign to that project creates no extra copy. Notes opened from other folders keep their locations and retain the existing assignment-copy behaviour. A save failure stops assignment without losing text. For a generated draft filename it uses the first non-empty line, shortened to eight words/60 characters, with filename separators cleaned and a safe collision suffix. Existing/custom filenames are respected. For external-note copies, the original stays open and the two files remain independent. Successful destinations persist in the source collection's `.presscockpit-notes.json`; the original remains in Recent labelled “Copied to <project>” and leaves Unassigned. A copy failure does not mark it assigned. If copying succeeds but history fails, the app reports the existing copy separately. Malformed/linked/unsupported history is preserved and disables Unassigned until resolved; it does not block editing. Native Save carries known history across safe replacement at the same file path; Save As elsewhere does not inherit it. See the planning DATA_AND_MIGRATION.md for the identity/schema contract.

Going to Projects retains the buffer, selection, and undo. Clicking Quick Notes starts a fresh capture after protecting previous text; earlier notes remain listed. Undo is not persisted across closing/reopening a saved note. Switching documents or closing/quitting uses native Save / Don't Save / Cancel protection. A failed Save retains text and undo for retry/Save As. External edits receive native conflict protection. Explicit Save remains the baseline for external files; automatic protection is limited to the designated drafts folder. Separate AppKit recovery snapshots retain their existing behavior. Recovery retains the latest completed snapshot, with a five-second minimum delay subject to AppKit scheduling. Additional recovered drafts can use separate native windows rather than being dropped.

## Projects

Build 15 applies the reviewed Projects layout: a warm neutral sidebar, restrained orange accents, a clear heading and primary New project action, wrapping folder cards, and secondary Columns/Refresh controls. Build 16 makes cards shorter and more compact; full names remain available on hover. Native light/dark appearance and the existing drag/drop, accessible column actions, folder browser and file protections remain.

Choose **Projects**, then **Change location…** in the bottom path bar: select the parent Projects directory or a four-digit year such as Projects/2026. The native picker also supports Go to Folder (Shift-Cmd-G). Selection is validated off-main before replacing or remembering a working workspace; cancellation or failed access retains its location. Changing location does not move files. The year picker remains available; existing selections and --projects overrides use the same path handling.

The Finder-style bottom path bar shows the selected year or project browsing folder. Click an ancestor inside the project to browse there, or the year/category to return to the board. Higher ancestors open the location picker at that folder. Quick Notes shows the active file path; its existing filename/filing actions remain unchanged.

**Back / Forward** in the shared header revisit successful page, project-folder and selected-note locations for this session. New visits after Back clear Forward. Refresh, typing, saving and column visibility do not create visits. Dirty-note Save/Discard/Cancel protection applies when changing the active document; a cancelled/failed switch leaves the history position unchanged. Missing/replaced folders and notes report an error rather than adopting a same-name replacement. History changes views and selections only; it does not reverse file moves, restore old text, or retain a closed document’s Undo stack. Direct **Back to project folder** remains available.

Build 12 uses these ordinary folders as kanban status:

```text
Projects/2026/
  unsorted/<project>/
  ideas/<project>/
  research/<project>/
  editing/<project>/
  done/<project>/
  discarded/<project>/
```

An existing layout loads directly without writes. Category names are recognised case-insensitively; existing spelling stays, new folders use lowercase. These six names are reserved as category containers at year level. Duplicate category names, aliases, links or non-directory containers are refused. Ordinary visible real project folders need no README/template; project contents are not recursively indexed or read.

When a selected/remembered year has loose projects or missing categories, Projects offers a preview listing the year, missing category folders and every source/destination. **Organise folders** creates missing categories and moves loose project directories into unsorted, with their status becoming Unsorted. **Not now** leaves the filesystem unchanged; **Organise folders…** remains available later. Categorised projects retain their categories; loose files and hidden entries remain in place. A flat year declined for organisation keeps earlier metadata status/creation behaviour. Partial layouts remain readable; complete a missing destination before creating/moving there. CLI overrides do not automatically offer the prompt; use the toolbar action.

The operation revalidates the preview and preflights collisions before making changes. Each project move is native coordinated, exclusive and same-volume: no merge, overwrite, suffix renaming or copy/delete fallback. If it stops, the app reports completed moves and the remaining original paths. Refresh and review a new preview to continue; mixed layouts stay visible after interruption. No global transaction, automatic rollback/cleanup or migration framework is introduced.

**Columns** lets you show/hide any kanban column. Checked entries are visible; the button displays a persistent count such as **Columns · 1 column hidden**. Recheck a column or choose **Show all columns** to restore it. Choices are remembered app-wide across launches, roots and years. All columns start visible. Hiding changes only the board display: projects, folders, assignment choices and the selected project’s column menu remain available. If every column is hidden, an explanation points back to Columns.

Hover over a project card or its truncated label to see the full project name in a native tooltip.

In an organised year, drag a card or use its **column menu** to move the project directory to that category. Finder location is authoritative; old .presscockpit-board.json is ignored and retained. A failed move leaves existing destinations intact. Same-year moves/renames preserve stable identity, browser context, the active note/editor/Undo and its later explicit Save destination, plus filed Recent references even after an offline move. Moving a project does not save pending note text.

**New project…** creates inside unsorted in an organised year, with readme.md, <name>.docx and docs/. It retains native DOCX export and complete hidden staging/non-overwrite publication. A missing unsorted folder gives a clear request to complete organisation first. In a flat year it retains the old year-level destination. Existing files are never adopted or replaced.

Native observation watches the selected year, Projects root/parent and existing category directories, coalescing bursts for 150 ms before the shallow actor scan. New Finder folders inside a category appear there automatically; new loose year-level folders appear in Unsorted without being moved/scaffolded. Root/year changes and close rebind/dispose observers. Page return, activation and Refresh reconcile missed events; Refresh retries observation. Missing/replaced roots are reported rather than successful empty boards. Nested project content remains on-demand; no recursive watcher or idle polling.

Click a project to browse its actual directory layout. Click folders to descend, **Up** to return one level, or **Project overview** for the board. Visible ordinary files are listed; hidden files, symlinks, and aliases are skipped. Click `.md` / `.markdown` anywhere in this hierarchy to edit that exact file in Quick Notes. Its selected row, filename, project-relative path, and full path identify the file; **Back to project folder** returns to the session's browser location. **Open in Finder** keeps Finder available for folder/file management. Markdown rows offer **Rename…** in their existing directory, with validation and atomic collision refusal. An already open note retains its editor, undo and updated Save path; the configured source collections' assignment destination paths are reconciled separately. Non-Markdown files are shown for context; their management remains in Finder.

## Startup overrides

An optional Markdown path and `--projects <folder>` override that run without remembering the Projects folder. Quick Notes follows that selected year tree; the retired `--notes` argument is ignored so older launchers cannot reintroduce a separate notes folder. `--drafts <folder>` isolates draft storage for synthetic checks without changing preferences. For example, using synthetic fixtures already prepared:

```sh
rtk proxy env scripts/run-editor.sh --projects /private/tmp/presscockpit-rebuild/two-page-demo/Projects
```

Without overrides, new drafts are saved directly in the configured Google Drive CloudStorage folder above. PressCockpit requires the existing `Projects/2026` parent and will not create a lookalike path if the Drive mount is missing. If the destination cannot be written, text remains in the editor and native Save/Discard/Cancel protection applies. The app cannot confirm provider upload completion; Google Drive handles that sync. `--drafts` redirects new captures for isolated synthetic runs. Typing and saving never initiate project scanning.

## Populated local demo

The local review workspace contains only synthetic project, document and note examples. Existing user drafts are separate. New project becomes available after selecting a valid Projects/year folder; an unconfigured root leaves it disabled.

The running app now remembers these demo selections. Fixture creation/checks are recorded in [demo setup evidence](Experiments/2026-11-13-demo-setup/README.md). To make another demo, run the following with a **new unused destination**; the creator refuses an existing directory and never resets demo edits:

```sh
rtk proxy swift -module-cache-path /private/tmp/presscockpit-rebuild/demo-module-cache scripts/create-demo-workspace.swift "$HOME/PressCockpit Demo 2"
```

## Build and test

From this repository:

```sh
rtk proxy scripts/swiftpm.sh build -c release
rtk proxy scripts/swiftpm.sh test
rtk proxy python3 scripts/benchmark.py --fixtures-only
rtk proxy env PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release
```

The wrapper keeps all SwiftPM scratch products/configuration/caches outside synced My Drive. In Codex, build/test needs normal process permissions outside the nested sandbox; do not disable SwiftPM's own sandbox. Tests use disposable temporary files, never live user notes. An isolated UI-test bundle still needs --drafts on every launch: after quitting, use the app inventory to verify exit rather than a state getter that may relaunch it without arguments.

There are **88 release checks**, including two opt-in measurement checks (default runs skip those two). Five Projects navigation/layout checks cover folder history and branching with a dirty editor, rename/replacement handling, failed location changes and preference retention, and minimum/wide light/dark layout including visible card rows. Two native-menu visibility checks cover counts/checkmarks, persistence with isolated preferences, unknown stored names, all-hidden recovery, unchanged project files/status and retained dirty editor/Undo/move destinations. Seven category-folder checks and the native organised-year drop adapter cover read-only existing layout, preview cancel/confirm, stale/colliding/linked/denied moves, partial retry, New project in unsorted, dirty note Save/Undo, category observation and offline Recent repair. Six Finder checks cover selecting current/older year folders as well as the parent, observation of the selected year, and exercise real directory events, burst coalescing, idle/nested-write silence, observer stop/rebind, missing year/root recovery, stale root/year events, offline/live project renames, dirty-document Save/undo, unavailable replacement references and non-rewriting history failures. Six filing checks cover one-file persistence/reopen, failure/retry, staged-reference recovery, boundary refusal and typing during filing. Twelve naming checks cover safe title derivation, manual/pending names, exclusive collisions/symlinks, save-before-assignment and failure retry, source/copy history, native external-conflict refusal for assignment and protected drafts, open-project renaming/undo and rename during pending saves with newer edits. Fresh-capture checks cover startup/sidebar entry, preservation/reopening, no empty files, first-edit visibility, and cancellation after failed protection. Six build 6 checks cover project creation/DOCX readability, invalid names, collision rollback, permission retry, missing/replaced/linked year folders, concurrent creation, and the actual prompt/cancel/retry workflow without losing the note. Existing coverage includes UTF-8 round trips, invalid encoding, failed writes/retry, newer edits during Save, close during Save, independent documents/undo, native recovery snapshots, discovery boundaries, status/copy safety, Quick Notes creation/list/history, actual Save history handoff, active-file selection without import, page/resize state, nested folder safety, and the native drag/drop adapter with external/stale source rejection and persisted flat-year checks plus organised-year physical movement.

The macOS 26.5 SDK emits an actor-isolation warning at `NSDocument.init()`: AppKit constructs concurrently readable documents off-main despite that SDK annotation. The explicit nonisolated initializer is required here; background construction, real opening, and recovery are checked. UI methods stay on the main actor.

## Measurements and remaining limits

[Build 12 category evidence](Experiments/2026-11-16-category-folders/README.md) records the current filesystem/status contract and checks. [Build 10 Finder evidence](Experiments/2026-11-15-finder-observation/README.md) records directory-event checks and local event-to-board timings. [Build 9 filing evidence](Experiments/2026-11-14-draft-filing/README.md) records the 67-check release run, interruption-state recovery and native reopen/relaunch checks. [Build 8 naming evidence](Experiments/2026-11-13-note-naming/README.md) records checks and the native Typora/Finder handoff. [Build 7 fresh-capture evidence](Experiments/2026-11-13-fresh-capture/README.md) records the 49-check release run and isolated native UI checks. [Build 6 creation evidence](Experiments/2026-11-13-new-project/README.md) records the 48-check release run, native UI checks, and rendered DOCX validation. [Build 5 capture evidence](Experiments/2026-11-13-capture/README.md) contains release checks, real UI observations, and measured timings/memory. [Build 4 evidence](Experiments/2026-11-12-two-pages/README.md) remains historical. Older [editor comparison](Experiments/2026-11-11/README.md) and [build 3 measurements](Experiments/2026-11-12/README.md) are historical. SwiftMarkdownEngine 0.15.0 was evaluated and removed; native editing is the temporary baseline and final D1 writing feel remains open. There is no runtime editor selector.

For fresh-process standalone editor measurements after building:

```sh
rtk proxy python3 scripts/benchmark.py
```

This creates exact 16 KiB / 1 MiB synthetic files and runs five read-only child launches per size, terminating only those children. Warm editor measurements use native API-to-layout insertion/scrolling, not physical input latency. Project tests measure five 100-/1,000-folder scans through the visible Projects page. These benchmarks do not establish a production memory budget or leak-free operation.

Physical mouse dragging needs a human check: CUA gestures did not complete despite the native drop adapter passing. Full VoiceOver speech/navigation, cloud placeholders/sync, other OS versions, numeric budgets, and long-running memory behavior remain unverified. Unfiled drafts initially use timestamp/UUID; assignment gives generated names a first-line filename and either page supports explicit Markdown renaming. In-place autosave for external typing remains open. Recovery/protection can retain only the latest completed write or snapshot, not every keystroke. Interruption between document Save and history reconciliation may return a note to Unassigned without losing its text or completed copy. Recovery restores the note path/selected row, but the session-only project return context is not restored. No recursive index, recursive watcher, filesystem editing beyond explicit New project, Markdown renaming and confirmed category organisation/status moves, broad Capture system, legacy migration, remote, or publication is included. Interruption before project publication can leave an ignored hidden staging directory; cloud providers and power-loss behavior remain unverified.

Build artifacts and caches remain under `/private/tmp`. The app source repository is maintained separately from the planning project.
