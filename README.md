# PressCockpit

PressCockpit brings quick notes, project tracking, and project files together in one native macOS app. Write in Quick Notes, track work on a Finder-led kanban board, and browse project documents from the same workspace.

Projects remain ordinary folders and files in Finder. They can live on the Mac or in a synced location such as Google Drive; no project-file migration is required.

This README serves two audiences: the **Product overview** describes PressCockpit, while the **Developer guide** covers building, checking, and working on its source.

## Product overview

PressCockpit has three pages:

- **Quick Notes** opens ready for writing. It lists Markdown notes in the selected projects folder, lets you reopen them, and assign notes to projects.
- **Projects** shows project folders as a kanban board. A project's column reflects its folder in Finder. Open a project to browse its files, or open a Markdown file in Quick Notes.
- **Docs** collects regular files in the selected year's `unassigned_docs` folder. Add, paste, or drop files, then move them into a project's `doc` folder. Docs can list assigned files without editing their contents.

PressCockpit is under active development.

## Developer guide

The sections below are for developers building or reviewing the app.

### Run

From this repository, run:

```sh
scripts/run-editor.sh
```

The script builds and opens the app. Build products and local tools live in the owner-private `~/Library/Caches/PressCockpit` directory, outside synced project folders. The scripts reject unsafe ownership, permissions and symlinks before writing or launching. Quit and reopen the app after rebuilding to use the new version.

By default, the app uses the configured Projects folder and saves new notes to the configured notes folder. To use a local-only workspace, pass local folders for both projects and new notes:

```sh
scripts/run-editor.sh --projects "$HOME/PressCockpit/Projects" --drafts "$HOME/PressCockpit/Notes"
```

Choose a year folder, such as `Projects/2026`, in the app. The folders must exist. You can also pass a Markdown file path to open that note directly.

### Build and checks

The app is a native macOS project built with Swift Package Manager. From this repository:

```sh
scripts/swiftpm.sh build -c release
scripts/swiftpm.sh test
```

The wrapper keeps build products and caches outside the synced project folders. Tests use temporary sample files rather than personal notes.

### Native design reference

The approved visual system uses shared roles and components in the app.

```sh
scripts/run-design-preview.sh
scripts/check-ui.sh
scripts/run-workspace-review.sh
```

The reference uses fictional in-memory content. The workspace-review app runs the actual production controller against disposable synthetic files under a unique `presscockpit-workspace-review-<UUID>` temporary directory, with its own bundle identifier and preferences. Neither launches or reconfigures the user's working app. Both scripts accept `--build` to package without opening a window. The [reference notes](Experiments/2026-12-05-design-system/README.md) describe the states and evidence.

`check-ui.sh` scans every app source for unapproved font/color constructors, checks native reference geometry/state, then runs production regressions. It also runs on macOS in the GitHub UI workflow once pushed. The one explicit source exception is generated DOCX template typography in ProjectStore, which is not UI styling.

The gate excludes only the already parked FR-022 Finder/Recent observation test and names this exclusion in its output. Two performance benchmarks remain opt-in. Include FR-022 for release investigation with:

```sh
PRESSCOCKPIT_INCLUDE_FR022=1 scripts/check-ui.sh
```

For concurrent checkouts, set `PRESSCOCKPIT_BUILD_ROOT` to a separate owner-private directory outside synced Drive. The shared validator rejects symlinks, writable parents and unsafe ownership. New patterns or role changes need review; ordinary changes using approved patterns need the gate plus native before/after evidence. Full manual accessibility, physical drag and older-macOS verification must be reported separately.

### Local secret scanning

Install the pinned Gitleaks 8.30.1 scanner and repository-local hooks with:

```sh
scripts/install-gitleaks.sh
scripts/install-hooks.sh
```

The installer verifies the official macOS arm64 archive SHA-256 before extracting it into the private cache. Pre-commit scans the staged index; pre-push scans outgoing commit history and annotated tag messages. Both use Gitleaks built-in rules with redacted output and fail closed if the scanner is missing or fails. The hook installer leaves existing hooks and `core.hooksPath` settings untouched; if either already exists, it stops and asks for manual composition. Re-run neither installer as a way to replace a different existing version or hook.

Secret scanning does not find every credential and does not cover all personal information. Before sharing source or screenshots, manually inspect personal paths and account identifiers, private project details, screenshots, logs and embedded documents. See [SECURITY_AND_PROVENANCE.md](SECURITY_AND_PROVENANCE.md).

### Project layout

All app source, tests, and build files are in this repository.

## License

PressCockpit is licensed under the MIT License; see [LICENSE](LICENSE). The license does not grant trademark rights to Follow the Money names or marks.
