import AppKit
import XCTest
@testable import PressCockpitEditor

private final class DelayedDocument: MarkdownDocument {
    nonisolated let started = DispatchSemaphore(value: 0)
    nonisolated let resume = DispatchSemaphore(value: 0)

    override nonisolated func write(to url: URL, ofType typeName: String) throws {
        let snapshot = try data(ofType: typeName)
        unblockUserInteraction()
        started.signal()
        guard resume.wait(timeout: .now() + 10) == .success else {
            throw CocoaError(.fileWriteUnknown)
        }
        try snapshot.write(to: url)
    }
}

@MainActor
private final class CloseObserver: NSObject {
    let finished = XCTestExpectation(description: "close decision")
    var allowed = false

    @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        allowed = shouldClose
        finished.fulfill()
    }
}

@MainActor
final class MarkdownDocumentTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-test-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func document(_ text: String, url: URL? = nil) throws -> MarkdownDocument {
        _ = NSApplication.shared
        let document = MarkdownDocument()
        try document.read(from: Data(text.utf8), ofType: MarkdownDocument.markdownType)
        document.fileType = MarkdownDocument.markdownType
        document.fileURL = url
        document.makeWindowControllers()
        document.undoManager?.groupsByEvent = false
        return document
    }

    private func insert(_ text: String, in document: MarkdownDocument) {
        let editor = document.textView!
        editor.breakUndoCoalescing()
        document.undoManager!.beginUndoGrouping()
        editor.insertText(text, replacementRange: editor.selectedRange())
        editor.breakUndoCoalescing()
        document.undoManager!.endUndoGrouping()
    }

    private func save(_ document: MarkdownDocument, to url: URL,
                      operation: NSDocument.SaveOperationType = .saveOperation) async throws {
        let error: (any Error)? = await withCheckedContinuation { continuation in
            document.save(to: url, ofType: MarkdownDocument.markdownType, for: operation) {
                continuation.resume(returning: $0)
            }
        }
        if let error { throw error }
    }

    func testSourceRoundTripsThroughViewAndSave() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, text) in ["", "no trailing newline", "  # Title\n\n- [ ] task  \n",
                              "# Title\r\n\r\nUnknown :::syntax:::  \r\n",
                              "one\rtwo\r", "\u{FEFF}# UTF-8 BOM\r\n",
                              "Café e\u{301} 中文 👩🏽‍💻\n[[unknown|id]] $math$\n"].enumerated() {
            let url = root.appendingPathComponent("\(index).md")
            try Data(text.utf8).write(to: url)
            let document = try document(text, url: url)
            XCTAssertEqual(document.textView?.string, text)
            XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownType), Data(text.utf8))
            try await save(document, to: url)
            XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8))
            document.close()
        }
    }

    func testInvalidUTF8DoesNotReplaceLoadedText() throws {
        let document = try document("keep me")
        defer { document.close() }
        XCTAssertThrowsError(try document.read(from: Data([0xFF, 0xFE, 0x80]), ofType: MarkdownDocument.markdownType))
        XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownType), Data("keep me".utf8))
    }

    func testBackgroundConstructionAndRead() async throws {
        let data = try await Task.detached {
            XCTAssertEqual(MarkdownDocument.readableTypes, [MarkdownDocument.markdownType])
            let document = MarkdownDocument()
            try document.read(from: Data("background read".utf8), ofType: MarkdownDocument.markdownType)
            return try document.data(ofType: MarkdownDocument.markdownType)
        }.value
        XCTAssertEqual(data, Data("background read".utf8))
    }

    func testNarrowAndWideWindowsKeepEditorInTheViewport() throws {
        let document = try document(String(repeating: "A wrapping paragraph with ample room to write. ", count: 100))
        defer { document.close() }
        let window = try XCTUnwrap(document.windowForSheet)
        for size in [NSSize(width: 480, height: 320), NSSize(width: 1400, height: 1000)] {
            window.setContentSize(size)
            window.contentView!.layoutSubtreeIfNeeded()
            let editor = document.textView!
            let scroll = try XCTUnwrap(editor.enclosingScrollView)
            XCTAssertEqual(scroll.frame.width, size.width, accuracy: 1)
            XCTAssertLessThanOrEqual(editor.frame.width, size.width)
            XCTAssertGreaterThan(scroll.contentSize.height, 200)
            XCTAssertTrue(editor.textContainer!.widthTracksTextView)
        }
    }

    func testSelectionUndoRedoAndSaveKeepTheirLifecycle() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("first second".utf8).write(to: url)
        let document = try document("first second", url: url)
        defer { document.close() }
        document.textView!.setSelectedRange(NSRange(location: 6, length: 6))
        insert("Café 👩🏽‍💻", in: document)
        let selection = document.textView!.selectedRange()
        XCTAssertTrue(document.isDocumentEdited)
        try await save(document, to: url)
        XCTAssertEqual(document.textView!.selectedRange(), selection)
        XCTAssertFalse(document.isDocumentEdited)
        document.undoManager!.undo()
        XCTAssertEqual(document.textView!.string, "first second")
        XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownType), Data("first second".utf8))
        XCTAssertTrue(document.isDocumentEdited)
        document.undoManager!.redo()
        XCTAssertEqual(document.textView!.string, "first Café 👩🏽‍💻")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "first Café 👩🏽‍💻")
    }

    func testFailedDestinationRetainsDraftUndoAndCanRetryElsewhere() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: original)
        let document = try document("original", url: original)
        defer { document.close() }
        insert("new ", in: document)
        do {
            try await save(document, to: root.appendingPathComponent("missing/note.md"))
            XCTFail("Saving into a missing folder must fail")
        } catch { }
        XCTAssertNotNil(document.lastSaveError)
        XCTAssertTrue(document.isDocumentEdited)
        XCTAssertEqual(document.textView!.string, "new original")
        XCTAssertTrue(document.undoManager!.canUndo)
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "original")
        let alternate = root.appendingPathComponent("rescued.md")
        try await save(document, to: alternate, operation: .saveAsOperation)
        XCTAssertNil(document.lastSaveError)
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertEqual(try String(contentsOf: alternate, encoding: .utf8), "new original")
    }

    func testPermissionDenialLeavesOriginalAndDraftIntact() async throws {
        let root = try directory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: url)
        let document = try document("original", url: url)
        defer { document.close() }
        insert("pending ", in: document)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        do {
            try await save(document, to: url)
            XCTFail("Writing in a read-only directory must fail")
        } catch { }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original")
        XCTAssertEqual(document.textView!.string, "pending original")
        XCTAssertTrue(document.isDocumentEdited)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try await save(document, to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "pending original")
    }

    func testEarlierSaveCannotClearNewerEdits() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let document = DelayedDocument()
        try document.read(from: Data("original".utf8), ofType: MarkdownDocument.markdownType)
        let url = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: url)
        document.fileURL = url
        document.fileType = MarkdownDocument.markdownType
        document.makeWindowControllers()
        document.undoManager!.groupsByEvent = false
        defer { document.close() }
        insert("first ", in: document)
        let finished = expectation(description: "save completes")
        document.save(to: url, ofType: MarkdownDocument.markdownType, for: .saveOperation) { error in
            XCTAssertNil(error)
            finished.fulfill()
        }
        let started: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: document.started.wait(timeout: .now() + 5) == .success)
            }
        }
        XCTAssertTrue(started)
        insert("newer ", in: document)
        document.resume.signal()
        await fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "first original")
        XCTAssertEqual(document.textView!.string, "first newer original")
        XCTAssertTrue(document.isDocumentEdited)
    }

    func testDocumentsHaveIndependentTextAndUndo() throws {
        let first = try document("same")
        let second = try document("same")
        defer { first.close(); second.close() }
        insert("one ", in: first)
        XCTAssertEqual(second.textView!.string, "same")
        XCTAssertFalse(second.undoManager!.canUndo)
        XCTAssertFalse(second.isDocumentEdited)
    }

    func testCloseDuringPendingSaveCanBeCancelled() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let url = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: url)
        let document = DelayedDocument()
        try document.read(from: Data("original".utf8), ofType: MarkdownDocument.markdownType)
        document.fileURL = url
        document.fileType = MarkdownDocument.markdownType
        document.makeWindowControllers()
        document.showWindows()
        document.undoManager!.groupsByEvent = false
        defer { document.close() }
        insert("pending ", in: document)
        let saved = expectation(description: "save completes before closing")
        document.save(to: url, ofType: MarkdownDocument.markdownType, for: .saveOperation) { error in
            XCTAssertNil(error)
            saved.fulfill()
        }
        let started: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: document.started.wait(timeout: .now() + 5) == .success)
            }
        }
        XCTAssertTrue(started)
        let observer = CloseObserver()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { document.resume.signal() }
        document.canClose(withDelegate: observer, shouldClose: #selector(CloseObserver.document(_:shouldClose:contextInfo:)),
                          contextInfo: nil)
        func cancel(in view: NSView) -> Bool {
            if let button = view as? NSButton, button.title == "Cancel" {
                button.performClick(nil)
                return true
            }
            return view.subviews.contains { cancel(in: $0) }
        }
        let sheet = try XCTUnwrap(document.windowForSheet?.sheets.first)
        XCTAssertTrue(cancel(in: try XCTUnwrap(sheet.contentView)))
        await fulfillment(of: [saved, observer.finished], timeout: 10)
        XCTAssertFalse(observer.allowed)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "pending original")
    }

    func testTypedNewlineUsesExistingConvention() throws {
        for newline in ["\n", "\r\n", "\r"] {
            let document = try document("first\(newline)second")
            defer { document.close() }
            document.textView!.setSelectedRange(NSRange(location: document.textView!.string.utf16.count, length: 0))
            document.undoManager!.beginUndoGrouping()
            document.textView!.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            document.textView!.breakUndoCoalescing()
            document.undoManager!.endUndoGrouping()
            XCTAssertEqual(document.textView!.string, "first\(newline)second\(newline)")
        }
    }

    func testRevertLoadsExternalTextAndClearsUndo() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: url)
        let document = try document("original", url: url)
        defer { document.close() }
        insert("pending ", in: document)
        try Data("external".utf8).write(to: url)
        try document.revert(toContentsOf: url, ofType: MarkdownDocument.markdownType)
        XCTAssertEqual(document.textView!.string, "external")
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertFalse(document.undoManager!.canUndo)
    }

    func testRecoverySnapshotLeavesOriginalUntouched() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("note.md")
        try Data("original".utf8).write(to: url)
        let document = try document("original", url: url)
        NSDocumentController.shared.addDocument(document)
        defer { document.close() }
        insert("recovery ", in: document)
        let error: (any Error)? = await withCheckedContinuation { continuation in
            document.autosave(withImplicitCancellability: false) { continuation.resume(returning: $0) }
        }
        XCTAssertNil(error)
        let recoveryURL = try XCTUnwrap(document.autosavedContentsFileURL)
        XCTAssertNotEqual(recoveryURL, url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOf: recoveryURL, encoding: .utf8), "recovery original")
        XCTAssertTrue(document.isDocumentEdited)
        let reopened = MarkdownDocument()
        try reopened.read(from: Data(contentsOf: recoveryURL), ofType: MarkdownDocument.markdownType)
        XCTAssertEqual(try reopened.data(ofType: MarkdownDocument.markdownType), Data("recovery original".utf8))
    }
}
