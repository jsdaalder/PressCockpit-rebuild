import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let start = ProcessInfo.processInfo.systemUptime
    private let measuring = CommandLine.arguments.contains("--measure")
    private var workspace: WorkspaceWindowController?
    private var restoredDocument = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !measuring else { return }
        let arguments = CommandLine.arguments
        let draftOverride = arguments.firstIndex(of: "--drafts").flatMap {
            arguments.indices.contains($0 + 1) ? URL(fileURLWithPath: arguments[$0 + 1]) : nil
        }
        let workspace = draftOverride.map { WorkspaceWindowController(draftsRoot: $0) } ?? WorkspaceWindowController()
        self.workspace = workspace
        MarkdownDocument.windowHost = { [weak self, weak workspace] note in
            // shortcut: Extra recovered drafts keep native windows; consolidate when multiple editors are supported.
            guard let workspace, workspace.activeNote == nil else { return false }
            self?.restoredDocument = true
            workspace.attach(note)
            return true
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { workspace?.present(); workspace?.startCapture() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard !filenames.isEmpty else {
            sender.reply(toOpenOrPrint: .failure)
            return
        }
        func openNext(_ index: Int) {
            guard index < filenames.count else { sender.reply(toOpenOrPrint: .success); return }
            workspace?.openNote(URL(fileURLWithPath: filenames[index])) { success in
                if success { openNext(index + 1) }
                else { sender.reply(toOpenOrPrint: .failure) }
            }
        }
        openNext(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSDocumentController.shared.autosavingDelay = 5
        NSApp.activate(ignoringOtherApps: true)
        var paths = Array(CommandLine.arguments.dropFirst().filter { $0 != "--measure" })
        if let index = paths.firstIndex(of: "--drafts"), paths.indices.contains(index + 1) {
            paths.removeSubrange(index...(index + 1))
        }
        if let index = paths.firstIndex(of: "--notes"), paths.indices.contains(index + 1) {
            // Retire the old separate-folder override; Quick Notes is scoped to the selected Projects year.
            paths.removeSubrange(index...(index + 1))
        }
        UserDefaults.standard.removeObject(forKey: "notesRoot")
        if let index = paths.firstIndex(of: "--projects"), paths.indices.contains(index + 1) {
            let root = URL(fileURLWithPath: paths[index + 1])
            workspace?.useProjectsRoot(root, remember: false)
            paths.removeSubrange(index...(index + 1))
        } else { workspace?.restoreProjectsRoot() }
        workspace?.present()
        if let path = paths.first {
            if let workspace { workspace.openNote(URL(fileURLWithPath: path)); return }
            NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: path), display: true) {
                [self] document, _, error in
                if let error { NSApp.presentError(error) }
                if document != nil, measuring {
                    document?.windowForSheet?.contentView?.layoutSubtreeIfNeeded()
                    print("EDITOR_READY_MS=\((ProcessInfo.processInfo.systemUptime - start) * 1000)")
                    fflush(stdout)
                }
            }
        } else if restoredDocument { workspace?.newNote() }
        else { workspace?.startCapture() }
    }

    @objc func openWorkspaceNote(_ sender: Any?) {
        if let workspace { workspace.chooseNote() }
        else { NSDocumentController.shared.openDocument(sender) }
    }

    @objc func newQuickNote(_ sender: Any?) { workspace?.present(); workspace?.newNote() }

    @objc func findNotes(_ sender: Any?) { workspace?.focusNoteSearch() }
    @objc func goBack(_ sender: Any?) { workspace?.goBack() }
    @objc func goForward(_ sender: Any?) { workspace?.goForward() }
    @objc func toggleSidebar(_ sender: Any?) { workspace?.toggleSidebar() }
    @objc func changeLocation(_ sender: Any?) { workspace?.changeLocation() }
    @objc func newProject(_ sender: Any?) { workspace?.newProjectFromMenu() }

    @objc func paste(_ sender: Any?) {
        guard let workspace else { return }
        if workspace.page == .docs { workspace.pasteIntoDocs() }
        else { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: sender) }
    }

    @objc func undo(_ sender: Any?) {
        if workspace?.page == .projects { workspace?.undoProjectChange() }
        else { workspace?.activeNote?.undoManager?.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if workspace?.page == .projects { workspace?.redoProjectChange() }
        else { workspace?.activeNote?.undoManager?.redo() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let workspace else { return false }
        if menuItem.action == #selector(goBack(_:)) { return workspace.canGoBack }
        if menuItem.action == #selector(goForward(_:)) { return workspace.canGoForward }
        if menuItem.action == #selector(undo(_:)) {
            return workspace.page == .projects ? workspace.canUndoProjectChange : workspace.canUndoActiveNote
        }
        if menuItem.action == #selector(redo(_:)) {
            return workspace.page == .projects ? workspace.canRedoProjectChange : workspace.canRedoActiveNote
        }
        if menuItem.action == #selector(paste(_:)), workspace.page == .docs {
            return workspace.canPasteIntoDocs
        }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

@MainActor
func makeMenus() {
    let menu = NSMenu()
    func submenu(_ title: String, _ items: [(String, Selector, String)]) {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let child = NSMenu(title: title)
        for (label, action, key) in items {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: key)
            if action == #selector(AppDelegate.newQuickNote(_:)) ||
                action == #selector(AppDelegate.openWorkspaceNote(_:)) ||
                action == #selector(AppDelegate.findNotes(_:)) ||
                action == #selector(AppDelegate.undo(_:)) ||
                action == #selector(AppDelegate.redo(_:)) ||
                action == #selector(AppDelegate.paste(_:)) ||
                action == #selector(AppDelegate.goBack(_:)) ||
                action == #selector(AppDelegate.goForward(_:)) ||
                action == #selector(AppDelegate.toggleSidebar(_:)) ||
                action == #selector(AppDelegate.changeLocation(_:)) ||
                action == #selector(AppDelegate.newProject(_:)) {
                item.target = NSApp.delegate
            }
            if label == "Save As…" { item.keyEquivalentModifierMask = [.command, .shift] }
            if label == "Redo" { item.keyEquivalentModifierMask = [.command, .shift] }
            if label == "Toggle Full Screen" { item.keyEquivalentModifierMask = [.command, .control] }
            child.addItem(item)
        }
        parent.submenu = child
        menu.addItem(parent)
    }
    submenu("PressCockpit", [
        ("About PressCockpit", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
        ("Hide PressCockpit", #selector(NSApplication.hide(_:)), "h"),
        ("Quit PressCockpit", #selector(NSApplication.terminate(_:)), "q")
    ])
    submenu("File", [
        ("New note", #selector(AppDelegate.newQuickNote(_:)), "n"),
        ("New project…", #selector(AppDelegate.newProject(_:)), ""),
        ("Change Projects location…", #selector(AppDelegate.changeLocation(_:)), ""),
        ("Open…", #selector(AppDelegate.openWorkspaceNote(_:)), "o"),
        ("Save", #selector(NSDocument.save(_:)), "s"),
        ("Save As…", #selector(NSDocument.saveAs(_:)), "s"),
        ("Revert to Saved…", #selector(NSDocument.revertToSaved(_:)), ""),
        ("Close", #selector(NSWindow.performClose(_:)), "w")
    ])
    submenu("Edit", [
        ("Undo", #selector(AppDelegate.undo(_:)), "z"),
        ("Redo", #selector(AppDelegate.redo(_:)), "z"),
        ("Cut", #selector(NSText.cut(_:)), "x"),
        ("Copy", #selector(NSText.copy(_:)), "c"),
        ("Paste", #selector(AppDelegate.paste(_:)), "v"),
        ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ("Find Notes", #selector(AppDelegate.findNotes(_:)), "f")
    ])
    submenu("View", [
        ("Back", #selector(AppDelegate.goBack(_:)), "["),
        ("Forward", #selector(AppDelegate.goForward(_:)), "]"),
        ("Toggle Sidebar", #selector(AppDelegate.toggleSidebar(_:)), ""),
        ("Toggle Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f")
    ])
    NSApp.mainMenu = menu
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
makeMenus()
app.run()
