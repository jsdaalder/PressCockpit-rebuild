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

The script builds and opens the app. Build products and local tools use the current user's `~/Library/Caches/PressCockpit` directory. The scripts validate write destinations before using them. Quit and reopen the app after rebuilding to use the new version.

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

The wrapper keeps build products and caches in the current user's cache directory. Tests use temporary sample files.

### UI development

UI code uses shared appearance roles and components. For previewing and checking UI changes, run:

```sh
scripts/run-design-preview.sh
scripts/check-ui.sh
scripts/run-workspace-review.sh
```

These commands use synthetic content. The [reference notes](Experiments/2026-12-05-design-system/README.md) describe the preview and review fixtures.

`check-ui.sh` validates shared styling rules and runs production regressions. Run it when changing UI code.

### Project layout

All app source, tests, and build files are in this repository.

## License

PressCockpit is licensed under the MIT License; see [LICENSE](LICENSE). The license does not grant trademark rights to Follow the Money names or marks.
