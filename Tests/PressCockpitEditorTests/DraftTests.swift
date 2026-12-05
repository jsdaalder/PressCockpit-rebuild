import AppKit
import XCTest
@testable import PressCockpitEditor

private final class PausedDraft: MarkdownDocument {
    nonisolated let started = DispatchSemaphore(value: 0)
    nonisolated let resume = DispatchSemaphore(value: 0)
    override nonisolated func write(to url: URL, ofType typeName: String) throws {
        let snapshot = try data(ofType: typeName)
        unblockUserInteraction()
        started.signal()
        guard resume.wait(timeout: .now() + 10) == .success else { throw CocoaError(.fileWriteUnknown) }
        try snapshot.write(to: url)
    }
}

@MainActor
final class DraftTests: XCTestCase {
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-drafts-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }
    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("State did not settle", file: file, line: line)
        throw CocoaError(.fileReadUnknown)
    }
    private func click(_ title: String, in view: NSView) -> Bool {
        if title == "Quick Notes", let table = view as? NSTableView,
           table.accessibilityLabel() == "Main pages" {
            table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
            return true
        }
        if let button = view as? NSButton, button.title == title { button.performClick(nil); return true }
        return view.subviews.contains { click(title, in: $0) }
    }

    func testFirstLaunchIsImmediatelyEditableWithoutFoldersAndAutosaveKeepsUndo() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        XCTAssertEqual(workspace.notesCollectionRoot, drafts.deletingLastPathComponent().standardizedFileURL)
        XCTAssertNil(workspace.board)
        XCTAssertTrue(note.isQuickDraft)
        XCTAssertNotNil(note.textView)
        XCTAssertTrue(workspace.window!.sheets.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: drafts.path))
        XCTAssertTrue(workspace.noteURLs.isEmpty)
        XCTAssertEqual(workspace.window?.title, "New note")
        XCTAssertFalse(workspace.window!.isRestorable)
        let text = "  # Phone call\n\nCafé e\u{301} 中文 👩🏽‍💻\n\n"
        insert(text, in: note)
        XCTAssertTrue(workspace.noteURLs.contains(note.fileURL!))
        XCTAssertTrue(workspace.window!.isRestorable)
        let selection = note.textView!.selectedRange()
        workspace.showPage(.projects); workspace.showPage(.notes)
        XCTAssertEqual(note.textView!.selectedRange(), selection)
        try await waitUntil { !note.isDocumentEdited }
        XCTAssertEqual(try Data(contentsOf: note.fileURL!), Data(text.utf8))
        XCTAssertNil(note.lastSaveError)
        XCTAssertTrue(note.hasTextEdits)
        XCTAssertTrue(note.undoManager!.canUndo)
        note.undoManager!.undo()
        XCTAssertEqual(note.textView!.string, "")
        XCTAssertEqual(try note.data(ofType: MarkdownDocument.markdownType), Data())
        let protectedAfterUndo = await note.protectDraft()
        XCTAssertTrue(protectedAfterUndo)
        XCTAssertEqual(try Data(contentsOf: note.fileURL!), Data())
    }

    func testNewNoteAndCloseFlushDraftsButStartupBeginsFresh() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture(); workspace.present()
        let first = try XCTUnwrap(workspace.activeNote)
        insert("first call", in: first)
        workspace.newNote()
        try await waitUntil { workspace.activeNote !== first }
        let second = try XCTUnwrap(workspace.activeNote)
        XCTAssertTrue(workspace.window!.sheets.isEmpty)
        XCTAssertEqual(try String(contentsOf: first.fileURL!, encoding: .utf8), "first call")
        insert("second call", in: second)
        workspace.window!.performClose(nil)
        try await waitUntil { workspace.activeNote == nil }
        XCTAssertEqual(try String(contentsOf: second.fileURL!, encoding: .utf8), "second call")
        let reopened = WorkspaceWindowController(draftsRoot: drafts)
        reopened.startCapture()
        let fresh = try XCTUnwrap(reopened.activeNote)
        defer { reopened.activeNote?.close(); reopened.close(); workspace.close() }
        XCTAssertNotEqual(fresh.fileURL, second.fileURL)
        XCTAssertEqual(fresh.textView?.string, "")
        XCTAssertTrue(reopened.window!.sheets.isEmpty)
        try await waitUntil { reopened.quickNotes.count == 2 }
        XCTAssertFalse(reopened.noteURLs.contains(fresh.fileURL!))
        XCTAssertEqual(try String(contentsOf: first.fileURL!, encoding: .utf8), "first call")
        XCTAssertEqual(try String(contentsOf: second.fileURL!, encoding: .utf8), "second call")
        // Register the saved document because XCTest has no app document-type mapping.
        let saved = MarkdownDocument()
        try saved.read(from: Data(contentsOf: second.fileURL!), ofType: MarkdownDocument.markdownType)
        saved.fileURL = second.fileURL
        saved.fileType = MarkdownDocument.markdownType
        NSDocumentController.shared.addDocument(saved)
        reopened.openNote(saved.fileURL!)
        try await waitUntil { reopened.activeNote === saved }
        XCTAssertEqual(saved.textView?.string, "second call")
        XCTAssertTrue(reopened.noteURLs.contains { $0.standardizedFileURL == saved.fileURL?.standardizedFileURL })
    }

    func testQuickNotesSidebarStartsFreshAndProtectsPreviousTextWithoutBlankFiles() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root)
        workspace.startCapture(); workspace.present()
        let previous = try XCTUnwrap(workspace.activeNote)
        defer { workspace.activeNote?.close(); workspace.close() }
        insert("keep this call", in: previous)
        workspace.showPage(.projects)
        XCTAssertTrue(click("Quick Notes", in: workspace.window!.contentView!))
        try await waitUntil { workspace.activeNote !== previous }
        let fresh = try XCTUnwrap(workspace.activeNote)
        XCTAssertEqual(workspace.page, .notes)
        XCTAssertEqual(fresh.textView?.string, "")
        XCTAssertEqual(try String(contentsOf: previous.fileURL!, encoding: .utf8), "keep this call")
        try await waitUntil { workspace.quickNotes.contains { $0.url.standardizedFileURL == previous.fileURL?.standardizedFileURL } }
        XCTAssertFalse(workspace.noteURLs.contains(fresh.fileURL!))
        XCTAssertTrue(workspace.window!.firstResponder === fresh.textView)
        workspace.showPage(.projects)
        XCTAssertTrue(click("Quick Notes", in: workspace.window!.contentView!))
        try await waitUntil { workspace.activeNote !== fresh }
        XCTAssertEqual(workspace.activeNote?.textView?.string, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.fileURL!.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.activeNote!.fileURL!.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }.count, 1)
    }

    func testFailedDraftWriteRetainsTextAndSwitchCanCancelThenRetry() async throws {
        _ = NSApplication.shared
        let root = try root()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path); try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture(); workspace.present()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { workspace.activeNote?.close(); workspace.close() }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        insert("retain this call", in: note)
        let writeFailed = await note.protectDraft()
        XCTAssertFalse(writeFailed)
        XCTAssertNotNil(note.lastSaveError)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
        workspace.showPage(.projects)
        XCTAssertTrue(click("Quick Notes", in: workspace.window!.contentView!))
        try await waitUntil { !workspace.window!.sheets.isEmpty }
        XCTAssertTrue(click("Cancel", in: workspace.window!.sheets.first!.contentView!))
        try await waitUntil { workspace.window!.sheets.isEmpty }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertEqual(workspace.page, .projects)
        XCTAssertEqual(note.textView?.string, "retain this call")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let retried = await note.protectDraft()
        XCTAssertTrue(retried)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "retain this call")
        workspace.newNote()
        try await waitUntil { workspace.activeNote !== note }
        XCTAssertTrue(workspace.window!.sheets.isEmpty)
    }

    func testSaveAsFilesSeparatelyAndExternalEditsStillNeedExplicitSave() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("call notes", in: note)
        let protectedBeforeFiling = await note.protectDraft()
        XCTAssertTrue(protectedBeforeFiling)
        let original = try XCTUnwrap(note.fileURL), filed = root.appendingPathComponent("Named call.md")
        let error: (any Error)? = await withCheckedContinuation { continuation in
            note.save(to: filed, ofType: MarkdownDocument.markdownType, for: .saveAsOperation) { continuation.resume(returning: $0) }
        }
        XCTAssertNil(error)
        XCTAssertFalse(note.isQuickDraft)
        insert(" later", in: note)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(try String(contentsOf: filed, encoding: .utf8), "call notes")
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "call notes")
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
    }

    func testStartupListsPreviousDraftsWithoutOpeningThemAndRetainsImmediateTyping() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let previous = root.appendingPathComponent("previous.md")
        try Data("previous call".utf8).write(to: previous)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        let blank = try XCTUnwrap(workspace.activeNote)
        defer { blank.close(); workspace.close() }
        insert("new call now", in: blank)
        try await waitUntil { workspace.quickNotes.contains(where: { $0.url.standardizedFileURL == previous.standardizedFileURL }) }
        XCTAssertTrue(workspace.activeNote === blank)
        XCTAssertEqual(blank.textView?.string, "new call now")
        let protectedNewCall = await blank.protectDraft()
        XCTAssertTrue(protectedNewCall)
        XCTAssertEqual(try String(contentsOf: blank.fileURL!, encoding: .utf8), "new call now")
    }

    func testEditsDuringPendingDraftSaveAreSerializedAndRetained() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let note = PausedDraft()
        note.configureDraft(at: root.appendingPathComponent("draft.md"))
        note.makeWindowControllers()
        defer { note.resume.signal(); note.close() }
        insert("first", in: note)
        let saved = Task { await note.protectDraft() }
        let started: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: note.started.wait(timeout: .now() + 5) == .success) }
        }
        XCTAssertTrue(started)
        insert(" newer", in: note)
        let alsoSaved = Task { await note.protectDraft() }
        note.resume.signal(); note.resume.signal()
        let firstSave = await saved.value
        XCTAssertTrue(firstSave)
        let joinedSave = await alsoSaved.value
        XCTAssertTrue(joinedSave)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "first newer")
        XCTAssertFalse(note.isDocumentEdited)
        XCTAssertTrue(note.undoManager!.canUndo)
    }

    func testFiledDraftReferenceSurvivesExplicitSave() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects/\(year)/Example"), withIntermediateDirectories: true)
        let project = try await ProjectStore().load(projectsRoot: root.appendingPathComponent("Projects"), year: year).projects[0]
        let drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        insert("assign this draft", in: note)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { workspace.quickNotes.first?.assignments.isEmpty == false }
        let first = try await QuickNotesStore().load(drafts).notes[0]
        XCTAssertEqual(first.assignments.map(\.project), ["Example"])
        XCTAssertEqual(try String(contentsOfFile: first.assignments[0].path, encoding: .utf8), "assign this draft")
        insert(" independently", in: note)
        XCTAssertFalse(note.isQuickDraft)
        let protectedAssignedDraft = await note.saveForFileAction()
        XCTAssertTrue(protectedAssignedDraft)
        // History reconciliation follows the native save completion asynchronously.
        for _ in 0..<200 {
            let persisted = try await QuickNotesStore().load(drafts)
            if persisted.notes.first?.assignments.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let reloaded = try await QuickNotesStore().load(drafts)
        let after = try XCTUnwrap(reloaded.notes.first)
        XCTAssertEqual(after.assignments.map(\.project), ["Example"])
        let destination = try XCTUnwrap(after.assignments.first?.path)
        XCTAssertEqual(try String(contentsOfFile: destination, encoding: .utf8), "assign this draft independently")
    }
    func testContinuousTypingStillProtectsDraftBeforeTypingStops() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer { note.close(); workspace.close() }
        var savedWhileTyping = false
        for _ in 0..<12 {
            insert("a", in: note)
            try await Task.sleep(for: .milliseconds(80))
            if FileManager.default.fileExists(atPath: note.fileURL!.path) { savedWhileTyping = true }
        }
        XCTAssertTrue(savedWhileTyping)
        let protected = await note.protectDraft()
        XCTAssertTrue(protected)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), String(repeating: "a", count: 12))
    }

    func testNativeRecoverySnapshotDoesNotTurnDraftIntoExplicitSaveFile() async throws {
        _ = NSApplication.shared
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root)
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        defer {
            if let recovery = note.autosavedContentsFileURL { try? FileManager.default.removeItem(at: recovery) }
            note.close(); workspace.close()
        }
        insert("protected", in: note)
        let initial = await note.protectDraft()
        XCTAssertTrue(initial)
        insert(" recovery", in: note)
        let error: (any Error)? = await withCheckedContinuation { continuation in
            note.autosave(withImplicitCancellability: false) { continuation.resume(returning: $0) }
        }
        XCTAssertNil(error)
        XCTAssertTrue(note.isQuickDraft)
        let protectedAfterRecovery = await note.protectDraft()
        XCTAssertTrue(protectedAfterRecovery)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), "protected recovery")
    }

}
