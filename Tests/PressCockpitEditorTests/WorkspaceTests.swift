import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class WorkspaceTests: XCTestCase {
    private func document(_ text: String, at url: URL) throws -> MarkdownDocument {
        let document = MarkdownDocument()
        try Data(text.utf8).write(to: url)
        try document.read(from: Data(text.utf8), ofType: MarkdownDocument.markdownType)
        document.fileType = MarkdownDocument.markdownType
        document.fileURL = url
        NSDocumentController.shared.addDocument(document)
        return document
    }

    private func insert(_ text: String, in document: MarkdownDocument) {
        document.undoManager!.groupsByEvent = false
        document.undoManager!.beginUndoGrouping()
        document.textView!.insertText(text, replacementRange: document.textView!.selectedRange())
        document.textView!.breakUndoCoalescing()
        document.undoManager!.endUndoGrouping()
    }

    private func click(_ title: String, in view: NSView) -> Bool {
        if let button = view.window?.toolbar?.items.compactMap({ $0.view as? NSButton }).first(where: { $0.title == title }) {
            button.performClick(nil); return true
        }
        if let button = view as? NSButton, button.title == title { button.performClick(nil); return true }
        return view.subviews.contains { click(title, in: $0) }
    }
    private func view(_ identifier: String, in root: NSView) -> NSView? {
        if root.identifier?.rawValue == identifier { return root }
        return root.subviews.compactMap { view(identifier, in: $0) }.first
    }
    private func buttons(titled title: String, in root: NSView) -> [NSButton] {
        var result: [NSButton] = []
        if let button = root as? NSButton, button.title == title { result.append(button) }
        for subview in root.subviews { result += buttons(titled: title, in: subview) }
        return result
    }
    private func waitForNewProject(in view: NSView) async throws {
        func enabled(_ view: NSView) -> Bool {
            if view.window?.toolbar?.items.compactMap({ $0.view as? NSButton })
                .contains(where: { $0.title == "New project…" && $0.isEnabled }) == true { return true }
            if let button = view as? NSButton, button.title == "New project…" { return button.isEnabled }
            return view.subviews.contains { enabled($0) }
        }
        for _ in 0..<200 where !enabled(view) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(enabled(view))
    }

    func testBoardSelectionAndRefreshKeepTheSameEditorAndUndo() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-workspace-test-\(UUID())")
        let year = Calendar.current.component(.year, from: Date())
        try FileManager.default.createDirectory(at: root.appendingPathComponent("\(year)/A project/docs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        let note = try document("source", at: root.appendingPathComponent("outside.md"))
        defer { note.close(); workspace.close() }
        workspace.attach(note)
        let editor = try XCTUnwrap(note.textView)
        let view = note.makeEditorView()
        insert("draft ", in: note)
        let selection = editor.selectedRange()
        let board = try await ProjectStore().load(projectsRoot: root, year: year)
        workspace.useProjectsRoot(root, remember: false)
        workspace.selectProject(try XCTUnwrap(board.projects.first))
        workspace.refreshBoard()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertTrue(note.makeEditorView() === view)
        XCTAssertEqual(editor.string, "draft source")
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertTrue(note.isDocumentEdited)
        note.undoManager!.undo()
        XCTAssertEqual(editor.string, "source")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("outside.md"), encoding: .utf8), "source")
    }

    func testSwitchCancelRetainsDraftAndDiscardOpensNextInSameWindow() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-switch-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try document("first", at: root.appendingPathComponent("first.md"))
        let second = try document("second", at: root.appendingPathComponent("second.md"))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.attach(first)
        workspace.present()
        defer { first.close(); second.close(); workspace.close() }
        let window = workspace.window
        insert("draft ", in: first)
        let cancelled = expectation(description: "switch cancelled")
        workspace.openNote(second.fileURL!) { allowed in XCTAssertFalse(allowed); cancelled.fulfill() }
        for _ in 0..<50 where workspace.window?.sheets.isEmpty == true { try await Task.sleep(for: .milliseconds(10)) }
        let cancelSheet = try XCTUnwrap(workspace.window?.sheets.first?.contentView)
        XCTAssertTrue(click("Cancel", in: cancelSheet))
        await fulfillment(of: [cancelled], timeout: 5)
        XCTAssertTrue(workspace.activeNote === first)
        XCTAssertEqual(first.textView?.string, "draft first")
        XCTAssertTrue(first.undoManager!.canUndo)
        let switched = expectation(description: "next note opened")
        workspace.openNote(second.fileURL!) { allowed in XCTAssertTrue(allowed); switched.fulfill() }
        for _ in 0..<50 where workspace.window?.sheets.isEmpty == true { try await Task.sleep(for: .milliseconds(10)) }
        let discardSheet = try XCTUnwrap(workspace.window?.sheets.first?.contentView)
        XCTAssertTrue(click("Don’t Save", in: discardSheet))
        await fulfillment(of: [switched], timeout: 5)
        XCTAssertTrue(workspace.window === window)
        XCTAssertTrue(workspace.activeNote === second)
        XCTAssertEqual(second.textView?.string, "second")
        XCTAssertEqual(try String(contentsOf: first.fileURL!, encoding: .utf8), "first")
        XCTAssertFalse(second.isDocumentEdited)
    }

    func testNarrowAndWideWindowsAndPageNavigationKeepTheEditor() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-size-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = try document("A comfortable writing surface.", at: root.appendingPathComponent("note.md"))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.attach(note)
        defer { note.close(); workspace.close() }
        let window = try XCTUnwrap(workspace.window)
        window.setContentSize(NSSize(width: 1120, height: 680))
        window.contentView!.layoutSubtreeIfNeeded()
        let viewport = try XCTUnwrap(note.textView?.enclosingScrollView)
        XCTAssertGreaterThan(viewport.frame.width, 400)
        XCTAssertGreaterThan(viewport.frame.height, 180)
        let normalWidth = viewport.frame.width
        workspace.showPage(.projects)
        XCTAssertEqual(workspace.page, .projects)
        workspace.showPage(.notes)
        window.setContentSize(NSSize(width: 1400, height: 900))
        window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(viewport.frame.width, normalWidth + 100)
        XCTAssertTrue(workspace.activeNote === note)
    }

    func testQuickNoteControlsStayInPlaceAndMoreCombinesListAndFileActions() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-fr017-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        defer { workspace.activeNote?.close(); workspace.close() }
        for _ in 0..<200 where workspace.activeNote == nil { try await Task.sleep(for: .milliseconds(10)) }
        let content = try XCTUnwrap(workspace.window?.contentView)
        let area = try XCTUnwrap(view("note-control-area", in: content))
        let assign = try XCTUnwrap(view("assign-note", in: content) as? NSButton)
        let filenameRow = try XCTUnwrap(view("note-filename", in: content))
        let rename = try XCTUnwrap(view("rename-note", in: content) as? NSButton)
        let more = try XCTUnwrap(workspace.window?.toolbar?.items.first { $0.itemIdentifier.rawValue == "more" } as? NSMenuToolbarItem)
        content.layoutSubtreeIfNeeded()
        let untouchedHeight = area.frame.height
        XCTAssertEqual(untouchedHeight, 64, accuracy: 1)
        XCTAssertTrue(assign.isHidden)
        XCTAssertFalse(assign.isEnabled)
        XCTAssertTrue(filenameRow.isHidden)
        XCTAssertFalse(rename.isEnabled)
        XCTAssertEqual(more.label, "More")
        let untouchedMenu = workspace.quickNotesMenu().items.map(\.title)
        XCTAssertFalse(untouchedMenu.contains("Add document…"))
        XCTAssertFalse(untouchedMenu.contains("Rename…"))
        XCTAssertFalse(untouchedMenu.contains("Open in Finder"))

        let editorFrame = try XCTUnwrap(workspace.activeNote?.textView?.enclosingScrollView).frame
        insert("A first line", in: try XCTUnwrap(workspace.activeNote))
        for _ in 0..<200 where assign.isHidden { try await Task.sleep(for: .milliseconds(10)) }
        content.layoutSubtreeIfNeeded()
        XCTAssertFalse(assign.isHidden)
        XCTAssertTrue(assign.isEnabled)
        XCTAssertFalse(filenameRow.isHidden)
        XCTAssertGreaterThan(filenameRow.frame.width, 120)
        XCTAssertTrue(rename.isEnabled)
        XCTAssertEqual(area.frame.height, untouchedHeight, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(workspace.activeNote?.textView?.enclosingScrollView).frame, editorFrame)
        let activeMenu = workspace.quickNotesMenu().items.map(\.title)
        XCTAssertTrue(activeMenu.contains("Open in external editor"))
        XCTAssertTrue(activeMenu.contains("Open in Finder"))
        XCTAssertFalse(activeMenu.contains("Rename…"))
        XCTAssertNotNil(more)
    }

    func testClosedDocumentIsNotDisplayedWhenShellReopens() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-reopen-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = try document("saved text", at: root.appendingPathComponent("note.md"))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.attach(note)
        workspace.present()
        defer { note.close(); workspace.close() }
        workspace.window!.performClose(nil)
        XCTAssertNil(workspace.activeNote)
        workspace.present()
        XCTAssertEqual(workspace.window?.title, "New note")
        XCTAssertNil(workspace.window?.representedURL)
        XCTAssertNil(note.textView?.window)
    }

    func testQuickNotesShowsPendingQueueAndKeepsActiveProjectFileOutOfIt() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-active-test-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let noteRoot = root.appendingPathComponent("notes")
        let store = QuickNotesStore()
        for _ in 0..<12 { _ = try await store.create(in: noteRoot) }
        let filedURL = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: noteRoot, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "md" })
        try await store.recordAssignment(in: noteRoot, source: filedURL, project: "Example",
                                         destination: root.appendingPathComponent("Example/docs/filed.md"))
        let projectFile = try document("# Project file", at: root.appendingPathComponent("project.md"))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.useNotesTree(noteRoot)
        let opened: Bool = await withCheckedContinuation { continuation in
            workspace.openNote(projectFile.fileURL!) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(opened)
        defer { projectFile.close(); workspace.close() }
        for _ in 0..<100 where workspace.quickNotes.count != 12 { try await Task.sleep(for: .milliseconds(10)) }
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.compactMap { find(type, in: $0) }.first
        }
        XCTAssertFalse(workspace.noteURLs.contains(projectFile.fileURL!))
        XCTAssertFalse(workspace.noteURLs.contains(filedURL))
        XCTAssertEqual(workspace.noteURLs.count, 11)
        XCTAssertEqual(workspace.quickNotes.count, 12)
        let table = try XCTUnwrap(find(NSTableView.self, in: workspace.window!.contentView!))
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertTrue(workspace.activeNote === projectFile)
        XCTAssertEqual(workspace.page, .notes)
    }

    func testAssignedQuickNoteOpensItsProjectFromQuickNotes() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-note-project-link-\(UUID())").resolvingSymlinksInPath()
        let projectsRoot = root.appendingPathComponent("Projects")
        let notesRoot = root.appendingPathComponent("notes")
        let year = Calendar.current.component(.year, from: Date())
        try FileManager.default.createDirectory(at: projectsRoot.appendingPathComponent("\(year)/Example/docs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let board = try await ProjectStore().load(projectsRoot: projectsRoot, year: year)
        let project = try XCTUnwrap(board.projects.first)
        let sourceURL = notesRoot.appendingPathComponent("source.md")
        let copyURL = project.url.appendingPathComponent("docs/source.md")
        let note = try document("source", at: sourceURL)
        try Data("source".utf8).write(to: copyURL)
        try await QuickNotesStore().recordAssignment(in: notesRoot, source: sourceURL, project: project.name, destination: copyURL)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.useNotesTree(notesRoot)
        workspace.useProjectsRoot(projectsRoot, remember: false)
        defer { note.close(); workspace.close() }
        for _ in 0..<200 where workspace.board?.projects.isEmpty != false || workspace.quickNotes.first?.assignments.isEmpty != false {
            try await Task.sleep(for: .milliseconds(10))
        }

        let opened: Bool = await withCheckedContinuation { continuation in
            workspace.openNote(sourceURL) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(opened)
        XCTAssertTrue(click("Open project · Example", in: workspace.window!.contentView!))
        XCTAssertEqual(workspace.page, .projects)
        XCTAssertEqual(workspace.selectedProject?.id, project.id)
        for _ in 0..<200 where workspace.displayedPath?.standardizedFileURL != copyURL.deletingLastPathComponent().standardizedFileURL {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(workspace.displayedPath?.standardizedFileURL, copyURL.deletingLastPathComponent().standardizedFileURL)
    }

    func testQuickNotesOnlyListsMarkdownInsideSelectedProjectsYearRecursively() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-recursive-notes-\(UUID())").resolvingSymlinksInPath()
        let projectsRoot = root.appendingPathComponent("Projects")
        let year = Calendar.current.component(.year, from: Date())
        let yearRoot = projectsRoot.appendingPathComponent(String(year))
        let docs = yearRoot.appendingPathComponent("unsorted/Example/docs")
        let nested = docs.appendingPathComponent("nested/deeper")
        let unassignedDocs = yearRoot.appendingPathComponent("unassigned_notes/unassigned_docs")
        let demo = root.appendingPathComponent("PressCockpit Demo/Quick Notes")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unassignedDocs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: demo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = [yearRoot.appendingPathComponent("top.md"), docs.appendingPathComponent("call.md"), nested.appendingPathComponent("detail.md")]
        for file in expected + [unassignedDocs.appendingPathComponent("hidden-from-notes.md"), demo.appendingPathComponent("demo.md")] {
            try Data("synthetic".utf8).write(to: file)
        }
        let linked = yearRoot.appendingPathComponent("linked", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: demo)
        let outside = try document("outside", at: demo.appendingPathComponent("open-outside.md"))

        let workspace = WorkspaceWindowController(draftsRoot: yearRoot.appendingPathComponent("unassigned_notes"))
        defer { outside.close(); workspace.close() }
        workspace.useProjectsRoot(projectsRoot, remember: false)
        workspace.attach(outside)
        for _ in 0..<200 where workspace.board == nil || workspace.quickNotes.count != 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Set(workspace.quickNotes.map { $0.url.lastPathComponent }), Set(["top.md", "call.md", "detail.md"]))
        XCTAssertFalse(workspace.noteURLs.contains(outside.fileURL!))
        XCTAssertEqual(workspace.notesCollectionRoot.standardizedFileURL, yearRoot.standardizedFileURL)
    }

    func testNativeSaveCarriesKnownAssignmentToTheSavedFileIdentity() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-save-history-test-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = try document("source", at: root.appendingPathComponent("source.md"))
        let store = QuickNotesStore()
        try await store.recordAssignment(in: root, source: note.fileURL!, project: "A project", destination: root.appendingPathComponent("copy.md"))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.useNotesTree(root)
        for _ in 0..<100 where workspace.quickNotes.first?.assignments.isEmpty != false { try await Task.sleep(for: .milliseconds(10)) }
        workspace.attach(note)
        defer { note.close(); workspace.close() }
        insert("saved ", in: note)
        let error: (any Error)? = await withCheckedContinuation { continuation in
            note.save(to: note.fileURL!, ofType: MarkdownDocument.markdownType, for: .saveOperation) { continuation.resume(returning: $0) }
        }
        XCTAssertNil(error)
        for _ in 0..<100 {
            let loaded = try await store.load(root)
            if loaded.notes.first?.assignments.map(\.project) == ["A project"] { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let reloaded = try await store.load(root)
        XCTAssertEqual(reloaded.notes.first?.assignments.map(\.project), ["A project"])
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "saved source")
        XCTAssertTrue(note.undoManager!.canUndo)
    }
    func testNewProjectPromptCancelCreateAndRetryKeepQuickNoteState() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-create-ui-\(UUID())")
        let year = Calendar.current.component(.year, from: Date())
        try FileManager.default.createDirectory(at: root.appendingPathComponent("\(year)/Existing"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture(); workspace.present()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("Phone notes remain here", in: note)
        let selection = note.textView!.selectedRange()
        workspace.useProjectsRoot(root, remember: false)
        for _ in 0..<200 where workspace.board == nil { try await Task.sleep(for: .milliseconds(10)) }
        workspace.showPage(.projects)
        try await waitForNewProject(in: workspace.window!.contentView!)
        XCTAssertTrue(click("New project…", in: workspace.window!.contentView!))
        let cancelledSheet = try XCTUnwrap(workspace.window!.sheets.first?.contentView)
        XCTAssertTrue(click("Cancel", in: cancelledSheet))
        for _ in 0..<100 where !workspace.window!.sheets.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(workspace.board?.projects.count, 1)
        func nameField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "Project name" { return field }
            return view.subviews.compactMap { nameField(in: $0) }.first
        }
        XCTAssertTrue(click("New project…", in: workspace.window!.contentView!))
        let sheet = try XCTUnwrap(workspace.window!.sheets.first?.contentView)
        let name = try XCTUnwrap(nameField(in: sheet))
        name.stringValue = "Council spending"
        XCTAssertTrue(click("Create", in: sheet))
        for _ in 0..<200 where workspace.board?.projects.count != 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(workspace.board?.projects.first(where: { $0.name == "Council spending" })?.column, .unsorted)
        XCTAssertNil(workspace.selectedProject)
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertEqual(note.textView?.string, "Phone notes remain here")
        XCTAssertEqual(note.textView?.selectedRange(), selection)
        XCTAssertTrue(note.undoManager!.canUndo)
        try await waitForNewProject(in: workspace.window!.contentView!)
        XCTAssertTrue(click("New project…", in: workspace.window!.contentView!))
        let duplicateSheet = try XCTUnwrap(workspace.window!.sheets.first?.contentView)
        try XCTUnwrap(nameField(in: duplicateSheet)).stringValue = "Council spending"
        XCTAssertTrue(click("Create", in: duplicateSheet))
        func status(in view: NSView) -> Bool {
            if let field = view as? NSTextField, field.stringValue.contains("already exists") { return true }
            return view.subviews.contains { status(in: $0) }
        }
        for _ in 0..<200 where !status(in: workspace.window!.contentView!) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(status(in: workspace.window!.contentView!))
        XCTAssertEqual(workspace.board?.projects.count, 2)
        try await waitForNewProject(in: workspace.window!.contentView!)
        XCTAssertTrue(click("New project…", in: workspace.window!.contentView!))
        let retrySheet = try XCTUnwrap(workspace.window!.sheets.first?.contentView)
        XCTAssertEqual(try XCTUnwrap(nameField(in: retrySheet)).stringValue, "Council spending")
        XCTAssertTrue(click("Cancel", in: retrySheet))
        let protected = await note.protectDraft()
        XCTAssertTrue(protected)
    }

}
