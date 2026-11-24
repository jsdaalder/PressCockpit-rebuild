import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class FilingTests: XCTestCase {
    private func fixture() async throws -> (URL, ProjectFolder) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-filing-\(UUID())").resolvingSymlinksInPath()
        let year = Calendar.current.component(.year, from: Date())
        let projects = root.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: projects.appendingPathComponent("\(year)/Example/docs"), withIntermediateDirectories: true)
        return (root, try await ProjectStore().load(projectsRoot: projects, year: year).projects[0])
    }
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }
    private func button(_ title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.compactMap { button(title, in: $0) }.first
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "FilingTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "State did not settle"])
    }
    private func assigned(_ workspace: WorkspaceWindowController) async throws {
        try await waitUntil { self.button("Assign to project…", in: workspace.window!.contentView!)?.isEnabled == true }
    }

    func testFiledNoteStaysSingleEditableAndRecentAcrossRestart() async throws {
        let (root, project) = try await fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote), old = try XCTUnwrap(workspace.activeNote?.fileURL)
        defer { workspace.activeNote?.close(); workspace.close() }
        let text = "# One filed note\n\nCafé 中文 👩🏽‍💻\n"
        insert(text, in: note)
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        var filed = project.url.appendingPathComponent("docs/One filed note.md")
        XCTAssertEqual(note.fileURL?.standardizedFileURL, filed.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(note.isQuickDraft)
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertEqual(try Data(contentsOf: filed), Data(text.utf8))
        // A repeated assignment saves this same project file without creating another copy.
        insert("later", in: note)
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        XCTAssertEqual(try String(contentsOf: filed, encoding: .utf8), text + "later")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: filed.deletingLastPathComponent().path), [filed.lastPathComponent])
        func filenameField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.identifier?.rawValue == "note-filename" { return field }
            return view.subviews.compactMap { filenameField(in: $0) }.first
        }
        let field = try XCTUnwrap(filenameField(in: workspace.window!.contentView!))
        field.stringValue = "Renamed filed note.md"
        workspace.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: filed.path))
        filed = project.url.appendingPathComponent("docs/Renamed filed note.md")
        XCTAssertEqual(note.fileURL?.standardizedFileURL, filed.standardizedFileURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: filed.deletingLastPathComponent().path), [filed.lastPathComponent])
        let loaded = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(loaded.notes.count, 1)
        XCTAssertTrue(loaded.notes[0].isFiled)
        XCTAssertNil(loaded.notes[0].availabilityIssue)
        XCTAssertEqual(loaded.notes[0].url.standardizedFileURL, filed.standardizedFileURL)
        workspace.newNote()
        try await waitUntil { workspace.activeNote !== note }
        let restarted = WorkspaceWindowController(draftsRoot: drafts)
        restarted.startCapture()
        defer { restarted.activeNote?.close(); restarted.close() }
        try await waitUntil { restarted.quickNotes.count == 1 }
        XCTAssertEqual(restarted.activeNote?.textView?.string, "")
        XCTAssertTrue(restarted.quickNotes[0].isFiled)
        // XCTest has no app document-type mapping, so register the on-disk file explicitly.
        let reopened = MarkdownDocument()
        try reopened.read(from: Data(contentsOf: filed), ofType: MarkdownDocument.markdownType)
        reopened.fileURL = filed; reopened.fileType = MarkdownDocument.markdownType
        reopened.fileModificationDate = try filed.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        NSDocumentController.shared.addDocument(reopened)
        restarted.openNote(filed)
        try await waitUntil { restarted.activeNote === reopened }
        insert("reopened ", in: reopened)
        let saved = await reopened.saveForFileAction()
        XCTAssertTrue(saved)
        XCTAssertEqual(try String(contentsOf: filed, encoding: .utf8), "reopened " + text + "later")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testDeniedMoveLeavesOriginalAndUndoThenRetryFilesOnce() async throws {
        let (root, project) = try await fixture()
        let docs = project.url.appendingPathComponent("docs")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs.path); try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote), source = try XCTUnwrap(workspace.activeNote?.fileURL)
        defer { note.close(); workspace.close() }
        insert("Permission test", in: note)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: docs.path)
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        XCTAssertEqual(note.fileURL?.standardizedFileURL, source.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "Permission test")
        XCTAssertTrue(note.isQuickDraft)
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: docs.path).isEmpty)
        let failed = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(failed.notes.count, 1)
        XCTAssertTrue(failed.notes[0].assignments.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs.path)
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(note.fileURL?.lastPathComponent, "Permission test.md")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: docs.path), ["Permission test.md"])
    }

    func testMalformedReferenceMetadataStopsMoveWithoutRewritingIt() async throws {
        let (root, project) = try await fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("Keep this draft", in: note)
        let saved = await note.protectDraft(); XCTAssertTrue(saved)
        let history = drafts.appendingPathComponent(".presscockpit-notes.json")
        let unsupported = Data("{\"version\":99,\"records\":{}}".utf8)
        try unsupported.write(to: history)
        let source = try XCTUnwrap(note.fileURL)
        workspace.assignCurrentNote(to: project)
        try await assigned(workspace)
        XCTAssertEqual(try Data(contentsOf: history), unsupported)
        XCTAssertEqual(note.fileURL?.standardizedFileURL, source.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "Keep this draft")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: project.url.appendingPathComponent("docs").path).isEmpty)
    }

    func testPreparedReferenceRecoversInterruptedMoveAndRejectsFalseCollision() async throws {
        let (root, project) = try await fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        let source = drafts.appendingPathComponent("Source.md"), destination = project.url.appendingPathComponent("docs/Source.md")
        try Data("one real file".utf8).write(to: source)
        let store = QuickNotesStore()
        let key = try await store.prepareFiling(in: drafts, source: source, project: project, destination: destination)
        let before = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(before.notes.count, 1)
        XCTAssertFalse(before.notes[0].isFiled)
        // A conflicting file cannot be mistaken for a completed filing.
        try Data("other file".utf8).write(to: destination)
        let collision = try await QuickNotesStore().load(drafts)
        XCTAssertFalse(collision.notes[0].isFiled)
        try FileManager.default.removeItem(at: destination)
        let move = NoteFileRename(source: source, destination: destination, validate: { try ProjectStore().validate(project) })
        _ = try await Task.detached { try move.run() }.value
        // Simulates interruption after atomic move but before completing the reference write.
        let resumed = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(resumed.notes.count, 1)
        XCTAssertTrue(resumed.notes[0].isFiled)
        XCTAssertNil(resumed.notes[0].availabilityIssue)
        XCTAssertEqual(try Data(contentsOf: resumed.notes[0].url), Data("one real file".utf8))
        try await store.completeFiling(in: drafts, key: key)
        let final = try await QuickNotesStore().load(drafts)
        XCTAssertTrue(final.notes[0].isFiled)
    }

    func testTypingDuringFilingRetainsNewerTextAndSavesOnlyToProjectPath() async throws {
        let (root, project) = try await fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote), source = try XCTUnwrap(workspace.activeNote?.fileURL)
        defer { note.close(); workspace.close() }
        insert("initial", in: note)
        let destination = project.url.appendingPathComponent("docs/Typing.md")
        let store = QuickNotesStore()
        var reference: String?
        try await note.fileDraft(to: destination, validate: { try ProjectStore().validate(project) }, prepare: { savedSource in
            reference = try await store.prepareFiling(in: drafts, source: savedSource, project: project, destination: destination)
            self.insert(" newer", in: note)
        }, didMove: { _ in
            try await store.completeFiling(in: drafts, key: reference!)
        })
        XCTAssertFalse(note.isQuickDraft)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertEqual(note.textView?.string, "initial newer")
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "initial")
        XCTAssertTrue(note.undoManager!.canUndo)
        let saved = await note.saveForFileAction()
        XCTAssertTrue(saved)
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "initial newer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testMissingOrLinkedProjectDoesNotHydrateAnotherFileFromReference() async throws {
        let (root, project) = try await fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        let source = drafts.appendingPathComponent("Source.md"), docs = project.url.appendingPathComponent("docs")
        let destination = docs.appendingPathComponent("Source.md")
        try Data("filed note".utf8).write(to: source)
        let store = QuickNotesStore()
        let key = try await store.prepareFiling(in: drafts, source: source, project: project, destination: destination)
        let move = NoteFileRename(source: source, destination: destination, validate: { try ProjectStore().validate(project) })
        _ = try await Task.detached { try move.run() }.value
        try await store.completeFiling(in: drafts, key: key)
        try FileManager.default.removeItem(at: destination)
        let missing = try await store.load(drafts)
        XCTAssertTrue(missing.notes[0].isFiled)
        XCTAssertNotNil(missing.notes[0].availabilityIssue)
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("unrelated".utf8).write(to: outside.appendingPathComponent("Source.md"))
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: outside.appendingPathComponent("Source.md"))
        let linkedFile = try await store.load(drafts)
        XCTAssertNotNil(linkedFile.notes[0].availabilityIssue)
        XCTAssertEqual(linkedFile.notes[0].url.standardizedFileURL, destination.standardizedFileURL)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.removeItem(at: docs)
        try FileManager.default.createSymbolicLink(at: docs, withDestinationURL: outside)
        let linked = try await store.load(drafts)
        XCTAssertNotNil(linked.notes[0].availabilityIssue)
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("Source.md"), encoding: .utf8), "unrelated")
    }
}
