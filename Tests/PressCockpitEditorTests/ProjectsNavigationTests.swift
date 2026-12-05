import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class ProjectsNavigationTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("presscockpit-navigation-\(UUID())").resolvingSymlinksInPath()
        let year = Calendar.current.component(.year, from: Date())
        for column in ProjectColumn.allCases {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("\(year)/\(column.folderName)"), withIntermediateDirectories: true)
        }
        for name in ["A project", "B project"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("\(year)/unsorted/\(name)/docs"), withIntermediateDirectories: true)
        }
        return root
    }
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Navigation did not settle")
        throw CocoaError(.fileReadUnknown)
    }
    func testReturnOpensKeyboardSelectedProjectCard() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        defer { workspace.close(); try? FileManager.default.removeItem(at: root) }
        workspace.showPage(.projects)
        workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }

        func projectTable(in view: NSView) -> ProjectCardTableView? {
            if let table = view as? ProjectCardTableView, table.identifier?.rawValue == "Unsorted" { return table }
            return view.subviews.compactMap { projectTable(in: $0) }.first
        }
        let table = try XCTUnwrap(projectTable(in: workspace.window!.contentView!))
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let enter = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: workspace.window!.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))

        table.keyDown(with: enter)

        XCTAssertEqual(workspace.selectedProject?.name, "A project")
        XCTAssertEqual(workspace.displayedPath?.lastPathComponent, "A project")
    }
    func testOneHistoryCrossesPagesAndBranchesWithoutReplacingLiveEditor() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let suite = "PressCockpit.GlobalHistory.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        defer { workspace.activeNote?.close(); workspace.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        workspace.startCapture()
        let note = try XCTUnwrap(workspace.activeNote)
        workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        workspace.showPage(.projects)
        XCTAssertEqual(workspace.window?.title, "Projects · \(Calendar.current.component(.year, from: Date()))")
        XCTAssertNil(workspace.window?.representedURL)
        let back = await workspace.navigateWorkspaceHistory(by: -1)
        XCTAssertTrue(back)
        XCTAssertEqual(workspace.page, .notes)
        let blank = try XCTUnwrap(workspace.activeNote)
        workspace.newNote()
        XCTAssertTrue(workspace.activeNote === blank, "Repeated blank capture is only a focus action")
        let forward = await workspace.navigateWorkspaceHistory(by: 1)
        XCTAssertTrue(forward)
        XCTAssertEqual(workspace.page, .projects)
        workspace.showPage(.docs)
        let fromDocs = await workspace.navigateWorkspaceHistory(by: -1)
        XCTAssertTrue(fromDocs)
        XCTAssertEqual(workspace.page, .projects)
        workspace.selectProject(try XCTUnwrap(workspace.board?.projects.first))
        try await waitFor { workspace.selectedProject != nil && !workspace.canGoForward }
        XCTAssertTrue(workspace.activeNote?.textView === blank.textView)
        XCTAssertFalse(note.isDocumentEdited)
    }
    func testReplacedNoteHistoryRetainsCurrentDocumentAndIndex() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        let first = MarkdownDocument(), second = MarkdownDocument()
        for (note, name) in [(first, "first.md"), (second, "second.md")] {
            let url = root.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            try note.read(from: Data(name.utf8), ofType: MarkdownDocument.markdownType)
            note.fileURL = url; note.fileType = MarkdownDocument.markdownType
            NSDocumentController.shared.addDocument(note)
        }
        defer { workspace.activeNote?.close(); workspace.close(); try? FileManager.default.removeItem(at: root) }
        workspace.attach(first)
        let openedFirst = await withCheckedContinuation { continuation in
            workspace.openNote(first.fileURL!) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(openedFirst)
        let openedSecond = await withCheckedContinuation { continuation in
            workspace.openNote(second.fileURL!) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(openedSecond)
        let firstURL = try XCTUnwrap(first.fileURL)
        try FileManager.default.moveItem(at: firstURL, to: root.appendingPathComponent("removed-first.md"))
        try Data("replacement".utf8).write(to: firstURL)
        let restored = await workspace.navigateWorkspaceHistory(by: -1)
        XCTAssertFalse(restored)
        XCTAssertTrue(workspace.activeNote === second)
        XCTAssertTrue(workspace.canGoBack)
        XCTAssertFalse(workspace.canGoForward)
        XCTAssertEqual(second.textView?.string, "second.md")
    }
    func testHistoryRestoresFoldersBranchesAndRetainsDirtyEditor() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        let note = MarkdownDocument()
        let noteURL = root.appendingPathComponent("original.md")
        try Data("original".utf8).write(to: noteURL)
        try note.read(from: Data("original".utf8), ofType: MarkdownDocument.markdownType)
        note.fileURL = noteURL; note.fileType = MarkdownDocument.markdownType
        NSDocumentController.shared.addDocument(note)
        defer { note.close(); workspace.close(); try? FileManager.default.removeItem(at: root) }
        workspace.attach(note)
        let editor = try XCTUnwrap(note.textView)
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        editor.insertText("pending ", replacementRange: NSRange(location: 0, length: 0))
        note.undoManager!.endUndoGrouping()
        workspace.showPage(.projects)
        workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        let first = try XCTUnwrap(workspace.board?.projects.first { $0.name == "A project" })
        let second = try XCTUnwrap(workspace.board?.projects.first { $0.name == "B project" })
        workspace.selectProject(first)
        try await waitFor { workspace.canGoBack }
        try await workspace.navigateToProjectDirectory(first.url.appendingPathComponent("docs"))
        let selection = editor.selectedRange()
        let wentBack = await workspace.navigateProjectsHistory(by: -1)
        XCTAssertTrue(wentBack)
        XCTAssertEqual(workspace.displayedPath, first.url)
        let wentForward = await workspace.navigateProjectsHistory(by: 1)
        XCTAssertTrue(wentForward)
        XCTAssertEqual(workspace.displayedPath, first.url.appendingPathComponent("docs"))
        _ = await workspace.navigateProjectsHistory(by: -1)
        workspace.selectProject(second)
        try await waitFor { !workspace.canGoForward }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertEqual(editor.string, "pending original")
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertEqual(try String(contentsOf: noteURL, encoding: .utf8), "original")
        note.undoManager!.undo()
        XCTAssertEqual(editor.string, "original")
    }
    func testUnavailableOrReplacedHistoryKeepsCurrentLocation() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        defer { workspace.close(); try? FileManager.default.removeItem(at: root) }
        workspace.showPage(.projects); workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        let first = try XCTUnwrap(workspace.board?.projects.first)
        workspace.selectProject(first)
        try await waitFor { workspace.canGoBack }
        let returned = await workspace.navigateProjectsHistory(by: -1)
        XCTAssertTrue(returned)
        let yearPath = workspace.displayedPath
        try FileManager.default.removeItem(at: first.url)
        try FileManager.default.createDirectory(at: first.url, withIntermediateDirectories: true)
        let openedReplacement = await workspace.navigateProjectsHistory(by: 1)
        XCTAssertFalse(openedReplacement)
        XCTAssertNil(workspace.selectedProject)
        XCTAssertEqual(workspace.displayedPath, yearPath)
        XCTAssertTrue(workspace.canGoForward)
    }
    func testLocationValidationKeepsWorkingWorkspaceAndPreferencesOnFailure() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let suite = "PressCockpit.Navigation.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        defer { workspace.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        workspace.showPage(.projects)
        workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        let project = try XCTUnwrap(workspace.board?.projects.first)
        workspace.selectProject(project)
        try await waitFor { workspace.canGoBack }
        let path = workspace.displayedPath, yearID = workspace.board?.yearID
        do {
            try await workspace.changeProjectsLocation(root.appendingPathComponent("does-not-exist"))
            XCTFail("A missing location must fail before replacing the working board")
        } catch { }
        XCTAssertEqual(workspace.board?.yearID, yearID)
        XCTAssertEqual(workspace.selectedProject?.id, project.id)
        XCTAssertEqual(workspace.displayedPath, path)
        XCTAssertNil(preferences.string(forKey: "projectsRoot"))
        do {
            try await workspace.navigateToProjectDirectory(project.url.appendingPathComponent("missing"))
            XCTFail("A missing directory must keep the previous browser location")
        } catch { }
        XCTAssertEqual(workspace.displayedPath, path)
        let yearURL = try XCTUnwrap(workspace.board?.yearURL)
        try await workspace.changeProjectsLocation(yearURL)
        try await waitFor { workspace.selectedProject == nil && workspace.board?.projects.count == 2 }
        XCTAssertEqual(workspace.displayedPath, yearURL)
        XCTAssertEqual(preferences.string(forKey: "projectsRoot"), yearURL.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: yearURL.appendingPathComponent(yearURL.lastPathComponent).path))
    }
    func testHistoryFollowsSameYearProjectRenameByIdentity() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        defer { workspace.close(); try? FileManager.default.removeItem(at: root) }
        workspace.showPage(.projects); workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        let first = try XCTUnwrap(workspace.board?.projects.first)
        workspace.selectProject(first)
        try await waitFor { workspace.canGoBack }
        try await workspace.navigateToProjectDirectory(first.url.appendingPathComponent("docs"))
        _ = await workspace.navigateProjectsHistory(by: -1)
        _ = await workspace.navigateProjectsHistory(by: -1)
        let renamed = first.url.deletingLastPathComponent().appendingPathComponent("Renamed project")
        try FileManager.default.moveItem(at: first.url, to: renamed)
        _ = await workspace.navigateProjectsHistory(by: 1)
        let restored = await workspace.navigateProjectsHistory(by: 1)
        XCTAssertTrue(restored)
        XCTAssertEqual(workspace.selectedProject?.id, first.id)
        XCTAssertEqual(workspace.displayedPath, renamed.appendingPathComponent("docs"))
    }
    func testBoardLayoutAndPathRemainUsableAtMinimumAndWideSizes() async throws {
        _ = NSApplication.shared
        let root = try fixture()
        let suite = "PressCockpit.Layout.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        defer { workspace.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        workspace.showPage(.projects); workspace.useProjectsRoot(root, remember: false)
        try await waitFor { workspace.board?.projects.count == 2 }
        let window = try XCTUnwrap(workspace.window), content = try XCTUnwrap(window.contentView)
        func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(type, in: $0) }
        }
        for width in [1080.0, 1380.0] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(NSSize(width: width, height: 820))
                content.layoutSubtreeIfNeeded()
                XCTAssertEqual(content.frame.width, width, accuracy: 1)
                let path = try XCTUnwrap(descendants(NSPathControl.self, in: content).first)
                XCTAssertGreaterThan(path.frame.width, 400)
                XCTAssertEqual(path.url, workspace.board?.yearURL)
                for table in descendants(NSTableView.self, in: content)
                    where ProjectColumn(rawValue: table.identifier?.rawValue ?? "") != nil {
                    XCTAssertGreaterThan(table.enclosingScrollView?.contentSize.height ?? 0, 120)
                    let column = try XCTUnwrap(ProjectColumn(rawValue: table.identifier!.rawValue))
                    XCTAssertEqual(table.numberOfRows, workspace.board?.projects.filter { $0.column == column }.count)
                }
                for button in descendants(NSButton.self, in: content) where !button.isHiddenOrHasHiddenAncestor {
                    let rect = button.convert(button.bounds, to: content)
                    XCTAssertGreaterThanOrEqual(rect.minX, -1, button.title)
                    XCTAssertLessThanOrEqual(rect.maxX, content.bounds.maxX + 1, button.title)
                }
                if ProcessInfo.processInfo.environment["PRESSCOCKPIT_LAYOUT_CAPTURE"] == "1", width == 1380 {
                    workspace.present()
                    window.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(200))
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-l", String(window.windowNumber),
                                         "/private/tmp/presscockpit-board-\(appearance.rawValue).png"]
                    try capture.run()
                    capture.waitUntilExit()
                    XCTAssertEqual(capture.terminationStatus, 0, "Native window capture failed")
                }
            }
        }
    }
}
