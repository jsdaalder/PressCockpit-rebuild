import AppKit
import XCTest
@testable import PressCockpitEditor

private final class PausedRenameSave: MarkdownDocument {
    nonisolated let started = DispatchSemaphore(value: 0)
    nonisolated let resume = DispatchSemaphore(value: 0)
    override nonisolated func write(to url: URL, ofType typeName: String) throws {
        let snapshot = try data(ofType: typeName)
        unblockUserInteraction(); started.signal()
        guard resume.wait(timeout: .now() + 10) == .success else { throw CocoaError(.fileWriteUnknown) }
        try snapshot.write(to: url)
    }
}

@MainActor
final class NoteNamingTests: XCTestCase {
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-naming-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("State did not settle")
    }
    private func findButton(_ title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.compactMap { findButton(title, in: $0) }.first
    }
    private func declineOverwrite(in workspace: WorkspaceWindowController) async throws {
        try await waitUntil { workspace.window!.sheets.first?.contentView.map { self.findButton("Don’t Save", in: $0) != nil } == true }
        let decline = try XCTUnwrap(findButton("Don’t Save", in: workspace.window!.sheets.first!.contentView!))
        decline.performClick(nil)
    }
    private func containsText(_ text: String, in view: NSView) -> Bool {
        if let field = view as? NSTextField, field.stringValue.contains(text) { return true }
        return view.subviews.contains { containsText(text, in: $0) }
    }
    private func project(in root: URL) async throws -> ProjectFolder {
        let year = Calendar.current.component(.year, from: Date())
        let projects = root.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: projects.appendingPathComponent("\(year)/Example/docs"), withIntermediateDirectories: true)
        return try await ProjectStore().load(projectsRoot: projects, year: year).projects[0]
    }

    func testSuggestedNamesAndManualValidation() throws {
        XCTAssertEqual(NoteFilename.suggested(for: "\n  # Call about housing permits\nKeep exact text."), "Call about housing permits.md")
        XCTAssertEqual(NoteFilename.suggested(for: "one two three four five six seven eight nine"), "one two three four five six seven eight.md")
        XCTAssertEqual(NoteFilename.suggested(for: "# A/B: C\\D"), "A B C D.md")
        XCTAssertEqual(NoteFilename.suggested(for: "\n#\n"), "Note.md")
        XCTAssertLessThanOrEqual(NoteFilename.suggested(for: String(repeating: "👩🏽‍💻", count: 100)).decomposedStringWithCanonicalMapping.utf8.count, 240)
        XCTAssertEqual(try NoteFilename.validated("Café 中文.md"), "Café 中文.md")
        XCTAssertEqual(try NoteFilename.validated("testnote3"), "testnote3.md")
        for name in ["", ".hidden.md", "../escape.md", "bad/name.md", "bad:name.md", "bad\nname.md", "note.txt", String(repeating: "e", count: 241) + ".md"] {
            XCTAssertThrowsError(try NoteFilename.validated(name), name)
        }
    }

    func testExclusiveRenameRefusesCollisionAndSymlinkAndRetainsBytes() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.md"), other = root.appendingPathComponent("other.md")
        try Data("source bytes".utf8).write(to: source)
        try Data("other bytes".utf8).write(to: other)
        let collision = NoteFileRename(source: source, filename: "other.md")
        let result = await Task.detached { Result { try collision.run() } }.value
        if case .success = result { XCTFail("Collision must be refused") }
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "source bytes")
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "other bytes")
        let link = root.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let linked = NoteFileRename(source: link, filename: "renamed.md")
        let linkedResult = await Task.detached { Result { try linked.run() } }.value
        if case .success = linkedResult { XCTFail("Linked source must be refused") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testDraftRenameKeepsUndoAndFutureSavesUseNewPath() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        let old = try XCTUnwrap(note.fileURL)
        insert("Café call\n", in: note)
        try await workspace.renameNote(note, to: "Café call.md")
        let renamed = try XCTUnwrap(note.fileURL)
        XCTAssertEqual(renamed.lastPathComponent, "Café call.md")
        XCTAssertTrue(containsText("Renamed to ", in: workspace.window!.contentView!))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: renamed), Data("Café call\n".utf8))
        XCTAssertTrue(note.undoManager!.canUndo)
        insert("later", in: note)
        let pendingSave = Task { await note.protectDraft() }
        try await waitUntil { !note.isDocumentEdited || !workspace.window!.sheets.isEmpty }
        if let sheet = workspace.window!.sheets.first?.contentView {
            XCTFail("An app-initiated rename must not require a second filename confirmation")
            let cancel = try XCTUnwrap(findButton("Cancel", in: sheet))
            cancel.performClick(nil)
        }
        let protected = await pendingSave.value
        XCTAssertTrue(protected)
        guard protected else { return }
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "Café call\nlater")
        note.undoManager!.undo()
        let protectedUndo = await note.protectDraft()
        XCTAssertTrue(protectedUndo)
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "Café call\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testAssignmentFilesOneNoteAndProjectRenameUpdatesReference() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        let draftPath = try XCTUnwrap(note.fileURL)
        let editor = note.textView
        let text = "# Call about housing permits\n\nCafé 中文 👩🏽‍💻\n"
        insert(text, in: note)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { workspace.quickNotes.first?.assignments.isEmpty == false }
        let source = try XCTUnwrap(note.fileURL)
        let destination = project.url.appendingPathComponent("docs/Call about housing permits.md")
        XCTAssertEqual(source.standardizedFileURL, destination.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draftPath.path))
        XCTAssertFalse(note.isQuickDraft)
        XCTAssertTrue(note.textView === editor)
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertEqual(try Data(contentsOf: source), Data(text.utf8))
        XCTAssertEqual(try Data(contentsOf: destination), Data(text.utf8))
        let renamed = destination.deletingLastPathComponent().appendingPathComponent("Edited project title.md")
        try await workspace.renameProjectNote(destination, to: renamed.lastPathComponent, in: project)
        XCTAssertTrue(containsText("Renamed to ", in: workspace.window!.contentView!))
        let history = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(history.notes.first?.assignments.first?.path, renamed.path)
        XCTAssertEqual(try Data(contentsOf: renamed), Data(text.utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(note.fileURL?.standardizedFileURL, renamed.standardizedFileURL)
    }

    func testFailedSourceSavePreventsAssignmentAndRenameThenCanRetry() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path); try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("Do not lose this call", in: note)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { note.lastSaveError != nil }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: project.url.appendingPathComponent("docs").path).isEmpty)
        do { try await workspace.renameNote(note, to: "Call.md"); XCTFail("Rename must fail") } catch {}
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertEqual(note.textView?.string, "Do not lose this call")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { workspace.quickNotes.first?.assignments.isEmpty == false }
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "Do not lose this call")
    }

    func testRenameWaitsForPendingSaveAndRetainsNewerEdits() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old.md")
        let note = PausedRenameSave()
        note.configureDraft(at: old); note.makeWindowControllers()
        defer { note.resume.signal(); note.close() }
        insert("first", in: note)
        let pending = Task { await note.protectDraft() }
        let started: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: note.started.wait(timeout: .now() + 5) == .success) }
        }
        XCTAssertTrue(started)
        let renamed = Task { try await note.renameFile(to: "renamed.md") }
        insert(" newer", in: note)
        note.resume.signal(); note.resume.signal()
        let protected = await pending.value
        XCTAssertTrue(protected)
        try await renamed.value
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "first newer")
        XCTAssertEqual(note.fileURL?.lastPathComponent, "renamed.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(note.undoManager!.canUndo)
    }

    func testAutomaticFilingDoesNotOverwriteExistingProjectNote() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let drafts = root.appendingPathComponent("drafts")
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        let existing = project.url.appendingPathComponent("docs/Call.md")
        try Data("existing note".utf8).write(to: existing)
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("Call", in: note)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { workspace.quickNotes.contains { !$0.assignments.isEmpty } }
        XCTAssertEqual(note.fileURL?.lastPathComponent, "Call 2.md")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing note")
        XCTAssertEqual(try String(contentsOf: project.url.appendingPathComponent("docs/Call 2.md"), encoding: .utf8), "Call")
    }

    func testProjectRenameOfOpenNoteKeepsEditorUndoAndNewSavePath() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let source = project.url.appendingPathComponent("docs/old.md")
        try Data("text".utf8).write(to: source)
        let note = MarkdownDocument()
        try note.read(from: Data("text".utf8), ofType: MarkdownDocument.markdownType)
        note.fileURL = source; note.fileType = MarkdownDocument.markdownType
        note.fileModificationDate = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        NSDocumentController.shared.addDocument(note)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.attach(note)
        defer { note.close(); workspace.close() }
        insert("new ", in: note)
        let editor = note.textView
        try await workspace.renameProjectNote(source, to: "new.md", in: project)
        XCTAssertTrue(note.textView === editor)
        XCTAssertEqual(note.fileURL?.lastPathComponent, "new.md")
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "new text")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testAssignmentHonorsEditedFilenameWithoutSeparateRenameClick() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("# Automatic name\nBody", in: note)
        func findField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.identifier?.rawValue == "note-filename" { return field }
            return view.subviews.compactMap(findField).first
        }
        let field = try XCTUnwrap(findField(workspace.window!.contentView!))
        field.stringValue = "My chosen filename"
        workspace.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        // A background protection completion must not clear the filename being edited.
        let saved = await note.protectDraft()
        XCTAssertTrue(saved)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { workspace.quickNotes.first?.assignments.isEmpty == false }
        XCTAssertEqual(note.fileURL?.lastPathComponent, "My chosen filename.md")
        XCTAssertEqual(try String(contentsOf: project.url.appendingPathComponent("docs/My chosen filename.md"), encoding: .utf8), "# Automatic name\nBody")
    }

    func testAssignmentExternalConflictCanDeclineWithoutOverwritingOrCopying() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let url = root.appendingPathComponent("Conflict.md")
        try Data("original".utf8).write(to: url)
        let note = MarkdownDocument()
        try note.read(from: Data("original".utf8), ofType: MarkdownDocument.markdownType)
        note.fileURL = url; note.fileType = MarkdownDocument.markdownType
        note.fileModificationDate = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        NSDocumentController.shared.addDocument(note)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.attach(note); workspace.present()
        defer { note.close(); workspace.close() }
        insert("local ", in: note)
        try Data("external version".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: url.path)
        workspace.assignCurrentNote(to: project)
        try await declineOverwrite(in: workspace)
        try await waitUntil { findButton("Assign to project…", in: workspace.window!.contentView!)?.isEnabled == true }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "external version")
        XCTAssertEqual(note.textView?.string, "local original")
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: project.url.appendingPathComponent("docs").path).isEmpty)
    }

    func testDraftProtectionAlsoRetainsExternalChangesWhenOverwriteDeclined() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root)
        workspace.startCapture(); workspace.present()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("original", in: note)
        let initial = await note.protectDraft()
        XCTAssertTrue(initial)
        let url = try XCTUnwrap(note.fileURL)
        insert(" local", in: note)
        try Data("Typora version".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: url.path)
        let protection = Task { await note.protectDraft() }
        try await declineOverwrite(in: workspace)
        let saved = await protection.value
        XCTAssertFalse(saved)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Typora version")
        XCTAssertEqual(note.textView?.string, "original local")
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
    }

    func testAssignmentSavesOpenedExternalNoteAndRespectsManualFilename() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let project = try await project(in: root)
        let url = root.appendingPathComponent("Chosen title.md")
        try Data("old".utf8).write(to: url)
        let note = MarkdownDocument()
        try note.read(from: Data("old".utf8), ofType: MarkdownDocument.markdownType)
        note.fileURL = url; note.fileType = MarkdownDocument.markdownType
        note.fileModificationDate = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        NSDocumentController.shared.addDocument(note)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.attach(note)
        defer { note.close(); workspace.close() }
        insert("new ", in: note)
        workspace.assignCurrentNote(to: project)
        let destination = project.url.appendingPathComponent("docs/Chosen title.md")
        try await waitUntil { FileManager.default.fileExists(atPath: destination.path) }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "new old")
        XCTAssertEqual(try Data(contentsOf: destination), Data("new old".utf8))
        XCTAssertTrue(note.undoManager!.canUndo)
    }
}
