# PressCockpit

I use one app for keeping notes, Notion’s kanban board for tracking project status, and Google Drive for storing project files. PressCockpit brings those parts together in one native Mac app: write notes, see project status, and browse the project files from the same place.

Projects are ordinary folders and files in Finder. They can live on the Mac or in a synced location such as Google Drive. PressCockpit works with local folders, so you do not need Google Drive or a project-file migration.

## The app

PressCockpit has three pages:

- **Quick Notes** opens ready for writing. It lists Markdown notes in the selected projects folder, lets you reopen them, and assign notes to projects.
- **Projects** shows project folders as a kanban board. A project's column reflects its folder in Finder. Open a project to browse its files, or open a Markdown file in Quick Notes.
- **Docs** collects regular files in the selected year's `unassigned_docs` folder. Add, paste, or drop files, then move them into a project's `doc` folder. Docs can list assigned files without editing their contents.

The app is under active development. For the full product scope and decisions, see the [planning project](../../../Projects/2026/non-journalism/presscockpit_rebuild/START_HERE.md).

## Screenshots

These screenshots use fictional notes and projects.

### Quick Notes

![Quick Notes showing a fictional note and sample note list](Screenshots/quick-notes.png)

### Projects

![Projects kanban board showing fictional projects across six columns](Screenshots/projects-board.png)

## Run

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

## Build and checks

The app is a native macOS project built with Swift Package Manager. From this repository:

```sh
scripts/swiftpm.sh build -c release
scripts/swiftpm.sh test
```

The wrapper keeps build products and caches outside the synced project folders. Tests use temporary sample files rather than personal notes.

## Native design reference

The proposed shared design system has a separate synthetic AppKit reference app:

```sh
scripts/run-design-preview.sh
scripts/check-ui.sh
```

It uses fictional in-memory content and its own app identity. It does not change the working app or its files. The [reference notes](Experiments/2026-12-05-design-system/README.md) describe the review states, checks and remaining production-adoption gate. Build output stays under `/private/tmp`.

## Local secret scanning

Install the pinned Gitleaks 8.30.1 scanner and repository-local hooks with:

```sh
scripts/install-gitleaks.sh
scripts/install-hooks.sh
```

The installer verifies the official macOS arm64 archive SHA-256 before extracting it into the private cache. Pre-commit scans the staged index; pre-push scans outgoing commit history and annotated tag messages. Both use Gitleaks built-in rules with redacted output and fail closed if the scanner is missing or fails. The hook installer leaves existing hooks and `core.hooksPath` settings untouched; if either already exists, it stops and asks for manual composition. Re-run neither installer as a way to replace a different existing version or hook.

Secret scanning does not find every credential and does not cover all personal information. Before sharing source or screenshots, manually inspect personal paths and account identifiers, private project details, screenshots, logs and embedded documents. See [SECURITY_AND_PROVENANCE.md](SECURITY_AND_PROVENANCE.md).

## Project layout

All app source, tests, and build files are in this repository. Product planning lives in the companion [planning project](../../../Projects/2026/non-journalism/presscockpit_rebuild/START_HERE.md). The code repository is private; its source is not published publicly.

## License

PressCockpit is licensed under the MIT License; see [LICENSE](LICENSE). The license does not grant trademark rights to Follow the Money names or marks.
