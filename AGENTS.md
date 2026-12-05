# AGENTS.md — PressCockpit rebuild source

This is the independent application code repository for the new PressCockpit macOS app. All app source, tests, package/project files, and build scripts belong here.

## Product brief

Read the companion planning project's START_HERE.md, PRODUCT.md, DATA_AND_MIGRATION.md, and BUILD_PLAN.md:

    ../../../Projects/2026/non-journalism/presscockpit_rebuild/

That project is authoritative for rebuild scope and open product choices. Keep product planning there and implementation/build instructions here. These folders are separate Git repositories; use explicit git -C paths for each.

## Implementation boundaries

- Deliver one app with three main pages: Quick Notes, Projects, and Docs. Quick Notes supports capture/save/list/reopen without project setup, with assignment moving app-owned drafts into project `docs` and retaining a Recent reference; external notes stay in place and can be copied. Projects is the Finder-led kanban. Docs handles regular-file intake and assignment into project `doc` folders through its own store; do not conflate document/media handling with Quick Notes Markdown behavior. PRODUCT.md in the planning repository owns product decisions.
- Do not inspect, clone, copy, link, or run the legacy journalism_workflow_hub code, history, scripts, or agent configurations unless the user explicitly requests it. Hand-over source maps are optional context, not permission.
- The editor comparison and two-page technical baseline are complete. Reuse the editor, persistence, Quick Notes store, note-copy operation, and board store. Build 5 implements immediately writable Quick Notes without a picker, protected local Markdown drafts, and later Save As. Keep its automatic writes limited to the designated drafts collection. Build 6 adds the small New project action (readme.md, `<name>.docx`, docs/) with staged non-overwrite creation. Build 10 adds automatic shallow Finder discovery, project rename/removal handling and stable-identity Recent reconciliation. Build 25 adds the Docs page and independent regular-file intake/assignment store. Native editing and explicit Save for existing files remain the baseline; D1 stays open.
- Keep note editing, undo, and saving independent of project discovery and scanning. Do filesystem work off the UI thread and load note bodies when needed.
- The app includes kanban drag/drop through the existing status writer and real project-directory browsing on demand. Selected Markdown opens in place in the Quick Notes editor, with dirty-note protection. Keep a keyboard/menu column alternative; avoid a separate project editor, docs-only browsing, eager recursive scans, or filesystem editing beyond explicit New project creation, Markdown filename editing and confirmed category-folder organisation/status moves.
- Open selected existing notes and folders in place. No mandatory migration. Use synthetic/copied notes to test save ordering, failure/recovery, external changes, input behavior, and accessibility.
- Prefer a few concrete responsibilities and platform features. Add abstractions or dependencies only for a demonstrated need. Check meaningful new file/state logic and actual writing feel.

Build 7 clarification: normal startup and the Quick Notes sidebar start a fresh focused capture, after protecting previous text; prior drafts remain listed for explicit reopening. Untouched captures have no dated row/selected note. Explicit list/file/project Markdown opens select the requested file. Do not restore the latest-note default.

Build 8: Assign saves the source before writing an independent project copy, deriving a first-line name for generated drafts and honoring edited/existing filenames. Quick Notes and Projects support explicit non-overwriting Markdown renaming. Keep Open/Save As in File, with external-editor and Finder actions in the pane. This user-requested rename scope supersedes the earlier blanket rename deferral; no general file manager or autosave for external typing is authorized.

Build 9 clarification (2026-11-14): Assign moves a saved app-owned draft into project docs and keeps editing that one file, retaining a metadata reference in Recent. This replaces copy-and-retain only for Drafts. Preserve existing external notes/copies, failed-move retention and explicit Save for project files. Reuse the safe rename path and version-2 references; do not add automatic duplicate cleanup or a migration system.

## Delivery

Build 15 (2026-11-18): the user approved the Projects board mockup for implementation. Reuse its native layout, bottom path bar and validated Change location picker. Back/Forward currently covers session-only Projects/root/year/folder locations, preserving the active editor; cross-page/note history is still for the Quick Notes design pass. Keep the new layout/row-count/resize and missing/replaced-location checks. Do not infer approval for custom categories or a new editor.

- Keep SwiftPM scratch data outside synced My Drive. Document app-specific build/run/test commands in README.md once code exists; old-app commands do not apply here.
- Use `main` as the integration branch and keep commits small and coherent. For parallel development, start each independent outcome from a clean, up-to-date `main` in its own Codex Git worktree and unique `codex/<topic>` branch. Give each task a clear outcome and file or area ownership; do not let concurrent chats edit the same checkout or overlapping files. Serialize work when tasks depend on each other or must touch the same files. Each task chat commits only its own changes and reports its branch, commit(s), changed files, checks, and limitations. Review and integrate task branches into `main` one at a time. Archive a task chat only after its work is committed and integrated or otherwise safely retained; archiving may remove its managed worktree.
- Keep generated files out of Git, and report checks and limitations.
- The private `https://github.com/jsdaalder/PressCockpit-rebuild` remote is configured as `origin`; `main` is pushed through build 15. Do not change its visibility or publish this code publicly unless the user chooses.

Build 10 (2026-11-15): observe only the selected year, Projects root and its parent; coalesce native directory events into the existing off-main shallow scan. Reconcile on page return/activation and keep Refresh as a retry. Same-year project-folder renames preserve status, browser context, active document/undo/Save path and filed Recent references by identity, including renames while closed. Missing/replaced destinations stay unavailable. Individual Finder note renames and moves across years/roots are not globally reconciled. No recursive observation/index, polling, scaffold generation for Finder folders, file-body rewrite or new dependency.

Build 12 (2026-11-16): organised years use Projects/<year>/{unsorted,ideas,research,editing,done,discarded}/<project> as the status source. Read existing layouts directly. Only explicit acceptance of an exact in-app preview creates missing categories and moves loose directories into unsorted; preserve categorised projects, loose/hidden files and old JSON. Not now leaves the filesystem unchanged; flat-year metadata behaviour remains available until opt-in. Drag/drop/column changes in an organised year physically move the project exclusively; no overwrite, merge, copy/delete or generic migration. New project uses unsorted. Bound observation to root/year/parent and the six category directories. Preserve native dirty editor/Undo/Save and version-2 Recent references across same-year moves, including offline. This supersedes earlier metadata-only/no-project-moves restrictions for this narrow user request.

This code repository and its companion planning project are the active pair. Use these repositories for new work; do not use archived backups.

## Maintained visual system

The user approved the native reference patterns in `Experiments/2026-12-05-design-system` after reviewing candidate 1. The companion planning project's `Designs/visual-system.md` owns the presentation contract and brand/HIG sources. Keep product behavior in PRODUCT.md.

- Use `WorkspaceAppearance` roles and `WorkspaceComponents` for interface typography, color, document headers, rows and feedback. Keep native controls, focus/selection and sidebar/toolbar behavior. Do not copy private palettes or font sizes into new views.
- Run `scripts/check-ui.sh` for UI changes. It scans every app source file, checks native reference states and runs production regressions. Generated document-template typography in ProjectStore is not interface styling; the check names that one exception explicitly.
- Provide native before/after captures with source revision, OS/SDK, appearance and affected state. Keep generated captures outside Git. Existing approved-pattern changes need checks and evidence; new patterns, role values, navigation conventions or exceptions require user review. Never update a reference simply to conceal a failure.
- Preserve native document Save/Undo and file safety. Report incomplete manual accessibility/drag/OS checks and known FR-022 separately; do not claim a clean full suite when that test fails.
