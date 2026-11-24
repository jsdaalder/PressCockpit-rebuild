import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class ColumnVisibilityTests: XCTestCase {
    private func menu(in view: NSView) -> NSPopUpButton? {
        if let menu = view as? NSPopUpButton, menu.identifier?.rawValue == "project-column-visibility" { return menu }
        return view.subviews.compactMap { menu(in: $0) }.first
    }
    private func tables(in view: NSView) -> [NSTableView] {
        if let table = view as? NSTableView, ProjectColumn(rawValue: table.identifier?.rawValue ?? "") != nil { return [table] }
        return view.subviews.flatMap { tables(in: $0) }
    }
    private func choose(_ name: String, in control: NSPopUpButton) throws {
        let menu = try XCTUnwrap(control.menu)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == name })
        XCTAssertTrue(menu.items[index].isEnabled)
        menu.performActionForItem(at: index)
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("State did not settle")
        throw CocoaError(.fileReadUnknown)
    }

    func testHiddenColumnKeepsProjectsEditorAndMoveDestinations() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-visibility-\(UUID())")
        let suite = "PressCockpit.VisibilityTests.\(UUID())", preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let year = Calendar.current.component(.year, from: Date())
        let yearURL = root.appendingPathComponent(String(year))
        for column in ProjectColumn.allCases {
            try manager.createDirectory(at: yearURL.appendingPathComponent(column.folderName), withIntermediateDirectories: true)
        }
        let projectURL = yearURL.appendingPathComponent("discarded/Hidden project")
        let url = projectURL.appendingPathComponent("docs/Note.md")
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data("saved note".utf8)
        try bytes.write(to: url)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        let note = MarkdownDocument()
        try note.read(from: bytes, ofType: MarkdownDocument.markdownType)
        note.fileType = MarkdownDocument.markdownType; note.fileURL = url
        NSDocumentController.shared.addDocument(note)
        defer { note.close(); workspace.close(); preferences.removePersistentDomain(forName: suite); try? manager.removeItem(at: root) }
        workspace.attach(note)
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText("pending ", replacementRange: NSRange(location: 0, length: 0))
        note.undoManager!.endUndoGrouping()
        workspace.useProjectsRoot(root, remember: false)
        try await waitUntil { workspace.board?.projects.count == 1 }
        let project = try XCTUnwrap(workspace.board?.projects.first)
        workspace.selectProject(project)
        let body = try XCTUnwrap(workspace.window?.contentView), control = try XCTUnwrap(menu(in: body))
        XCTAssertEqual(tables(in: body).count, 6)
        try choose("Discarded", in: control)
        XCTAssertEqual(control.item(at: 0)?.title, "Columns · 1 column hidden")
        XCTAssertEqual(control.item(withTitle: "Discarded")?.state, .off)
        XCTAssertFalse(tables(in: body).contains { $0.identifier?.rawValue == "Discarded" })
        XCTAssertEqual(workspace.board?.projects.first?.id, project.id)
        XCTAssertEqual(workspace.selectedProject?.id, project.id)
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertEqual(note.textView?.string, "pending saved note")
        XCTAssertTrue(note.undoManager!.canUndo)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertTrue(manager.fileExists(atPath: projectURL.path))
        func movePicker(in view: NSView) -> NSPopUpButton? {
            if let picker = view as? NSPopUpButton, picker.accessibilityLabel() == "Move project to column" { return picker }
            return view.subviews.compactMap { movePicker(in: $0) }.first
        }
        XCTAssertTrue(try XCTUnwrap(movePicker(in: body)).itemTitles.contains("Discarded"))
        workspace.refreshBoard()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(tables(in: body).contains { $0.identifier?.rawValue == "Discarded" })
        XCTAssertEqual(workspace.board?.projects.first?.column, .discarded)
        try choose("Show all columns", in: control)
        XCTAssertEqual(tables(in: body).count, 6)
        XCTAssertEqual(control.item(at: 0)?.title, "Columns")
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testPreferencesRestoreUnknownNamesAndAllHiddenRecovery() throws {
        _ = NSApplication.shared
        let suite = "PressCockpit.VisibilityTests.\(UUID())", preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(["discarded", "unknown future column"], forKey: "hiddenProjectColumns")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("visibility-unused-\(UUID())")
        let first = WorkspaceWindowController(draftsRoot: root, preferences: preferences)
        defer { first.close() }
        let firstBody = try XCTUnwrap(first.window?.contentView), firstMenu = try XCTUnwrap(menu(in: firstBody))
        XCTAssertEqual(firstMenu.item(at: 0)?.title, "Columns · 1 column hidden")
        XCTAssertEqual(tables(in: firstBody).count, 5)
        try choose("Ideas", in: firstMenu)
        XCTAssertEqual(firstMenu.item(at: 0)?.title, "Columns · 2 columns hidden")
        let reopened = WorkspaceWindowController(draftsRoot: root, preferences: preferences)
        defer { reopened.close() }
        let body = try XCTUnwrap(reopened.window?.contentView), control = try XCTUnwrap(menu(in: body))
        XCTAssertEqual(tables(in: body).count, 4)
        XCTAssertEqual(control.item(withTitle: "Ideas")?.state, .off)
        XCTAssertEqual(control.item(withTitle: "Discarded")?.state, .off)
        try choose("Show all columns", in: control)
        for column in ProjectColumn.allCases { try choose(column.rawValue, in: control) }
        XCTAssertTrue(tables(in: body).isEmpty)
        XCTAssertEqual(control.item(at: 0)?.title, "Columns · 6 columns hidden")
        XCTAssertTrue(control.isEnabled)
        try choose("Show all columns", in: control)
        XCTAssertEqual(tables(in: body).count, 6)
        XCTAssertEqual(control.item(at: 0)?.title, "Columns")
        XCTAssertNil(preferences.stringArray(forKey: "hiddenProjectColumns"))
    }
}
