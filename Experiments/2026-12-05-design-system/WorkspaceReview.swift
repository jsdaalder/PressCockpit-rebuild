import AppKit

// A real workspace controller, with disposable synthetic files and separate preferences.
@MainActor
private final class WorkspaceReview: NSObject, NSApplicationDelegate {
    private var workspace: WorkspaceWindowController!
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-workspace-review-\(UUID().uuidString)", isDirectory: true)
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let year = Calendar.current.component(.year, from: Date())
            let names = ["Neighbourhood tip", "Procurement lead", "River water quality", "School meals", "Riverside flood barrier", "Housing permits", "Hospital parking", "Bus route changes", "Library hours", "Cycle lanes", "Duplicate energy lead", "Stadium rumour"]
            for (index, column) in ProjectColumn.allCases.enumerated() {
                for name in names[(index * 2)..<(index * 2 + 2)] {
                    let folder = root.appendingPathComponent("Projects/\(year)/\(column.folderName)/\(name)")
                    try FileManager.default.createDirectory(at: folder.appendingPathComponent("docs"), withIntermediateDirectories: true)
                    for (path, text) in [("readme.md", "# \(name)\n\nFictional project for reviewing the production UI.\n"), ("docs/Groundwater survey.md", "# Groundwater survey\n\nFictional material for reviewing the writing surface.\n\n- Compare published figures.\n- Confirm the timeline with a second source.\n")] {
                        let url = folder.appendingPathComponent(path)
                        if !FileManager.default.fileExists(atPath: url.path) { try Data(text.utf8).write(to: url, options: .withoutOverwriting) }
                    }
                }
            }
            let preferences = UserDefaults(suiteName: "nl.presscockpit.workspace-review.settings")!
            preferences.removePersistentDomain(forName: "nl.presscockpit.workspace-review.settings")
            workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("Projects/\(year)/unassigned_notes"), preferences: preferences)
            workspace.window?.subtitle = "Production UI · Synthetic content"
            workspace.useProjectsRoot(root.appendingPathComponent("Projects"), remember: false)
            workspace.startCapture(); workspace.present()
            menu()
            NSApp.activate(ignoringOtherApps: true)
        } catch { NSApp.presentError(error) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    private func menu() {
        let main = NSMenu()
        for (title, items) in [
            ("PressCockpit UI Review", [("Quit", #selector(NSApplication.terminate(_:)), "q")]),
            ("File", [("New note", #selector(WorkspaceWindowController.newNote), "n"), ("Save", #selector(NSDocument.save(_:)), "s"), ("Save As…", #selector(NSDocument.saveAs(_:)), "")]),
            ("Edit", [("Undo", #selector(undo), "z"), ("Redo", #selector(redo), ""), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"), ("Find Notes", #selector(findNotes), "f")]),
            ("Review", [("Projects", #selector(board), ""), ("Fresh capture", #selector(WorkspaceWindowController.newNote), ""), ("Light", #selector(light), ""), ("Dark", #selector(dark), ""), ("Minimum window", #selector(narrow), ""), ("Wide window", #selector(wide), "")])
        ] {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            for (label, action, key) in items {
                let item = NSMenuItem(title: label, action: action, keyEquivalent: key)
                if action == #selector(WorkspaceWindowController.newNote) { item.target = workspace }
                else if title == "Review" || [#selector(undo), #selector(redo), #selector(findNotes)].contains(action) { item.target = self }
                menu.addItem(item)
            }
            parent.submenu = menu; main.addItem(parent)
        }
        NSApp.mainMenu = main
    }
    @objc private func board() { workspace.showPage(.projects) }
    @objc private func findNotes() { workspace.focusNoteSearch() }
    @objc private func undo() { workspace.activeNote?.undoManager?.undo() }
    @objc private func redo() { workspace.activeNote?.undoManager?.redo() }
    @objc private func light() { workspace.window?.appearance = NSAppearance(named: .aqua) }
    @objc private func dark() { workspace.window?.appearance = NSAppearance(named: .darkAqua) }
    @objc private func narrow() { workspace.window?.setContentSize(NSSize(width: 1080, height: 640)) }
    @objc private func wide() { workspace.window?.setContentSize(NSSize(width: 1380, height: 860)) }
}
@main private enum WorkspaceReviewMain {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let delegate = WorkspaceReview(); app.delegate = delegate; app.run()
    }
}
