import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class ProjectOrganisationTests: XCTestCase {
    private let manager = FileManager.default
    private var year: Int { Calendar.current.component(.year, from: Date()) }
    private func fixture() throws -> URL {
        _ = NSApplication.shared
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-organise-\(UUID())").resolvingSymlinksInPath()
        try manager.createDirectory(at: root.appendingPathComponent("\(year)/Loose project/docs"), withIntermediateDirectories: true)
        try Data("keep exactly\r\n".utf8).write(to: root.appendingPathComponent("\(year)/Loose project/docs/Note.md"))
        return root
    }
    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("State did not settle", file: file, line: line)
        throw CocoaError(.fileReadUnknown)
    }
    private func button(_ title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.compactMap { button(title, in: $0) }.first
    }
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }

    func testExistingCategoryFoldersAreReadWithoutChangingAnything() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let yearURL = root.appendingPathComponent(String(year))
        for column in ProjectColumn.allCases {
            let name = column == .research ? "Research" : column.folderName
            try manager.createDirectory(at: yearURL.appendingPathComponent("\(name)/\(column.rawValue) project/nested"), withIntermediateDirectories: true)
        }
        try Data("old metadata is ignored".utf8).write(to: yearURL.appendingPathComponent(".presscockpit-board.json"))
        let before = try manager.contentsOfDirectory(atPath: yearURL.path).sorted()
        let board = try await ProjectStore().load(projectsRoot: root, year: year)
        XCTAssertTrue(board.isOrganised)
        XCTAssertEqual(board.columnFolders.count, 6)
        XCTAssertEqual(board.projects.count, 7)
        XCTAssertNil(board.metadataIssue)
        for column in ProjectColumn.allCases {
            XCTAssertEqual(board.projects.first(where: { $0.name == column.rawValue + " project" })?.column, column)
        }
        XCTAssertEqual(board.looseProjects.map(\.name), ["Loose project"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: yearURL.path).sorted(), before)
        XCTAssertEqual(try String(contentsOf: yearURL.appendingPathComponent(".presscockpit-board.json"), encoding: .utf8), "old metadata is ignored")
    }

    func testNoteStorageFoldersAreNeverBoardCategoriesOrProjects() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let yearURL = root.appendingPathComponent(String(year))
        let docs = yearURL.appendingPathComponent("unassigned_docs")
        let notes = yearURL.appendingPathComponent("unassigned_notes")
        try manager.createDirectory(at: docs, withIntermediateDirectories: false)
        try manager.createDirectory(at: notes, withIntermediateDirectories: false)
        try Data("preserve document".utf8).write(to: docs.appendingPathComponent("Report.pdf"))
        try Data("preserve note".utf8).write(to: notes.appendingPathComponent("Capture.md"))

        let board = try await ProjectStore().load(projectsRoot: root, year: year)

        XCTAssertEqual(board.projects.map(\.name), ["Loose project"])
        XCTAssertFalse(board.columnFolders.keys.contains { ["unassigned_docs", "unassigned_notes"].contains($0.folderName) })
        XCTAssertEqual(try Data(contentsOf: docs.appendingPathComponent("Report.pdf")), Data("preserve document".utf8))
        XCTAssertEqual(try Data(contentsOf: notes.appendingPathComponent("Capture.md")), Data("preserve note".utf8))
    }

    func testOrganisationMovesOnlyLooseProjectsAndCreationUsesUnsorted() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), original = try await store.load(projectsRoot: root, year: year)
        let project = original.projects[0], yearURL = original.yearURL
        try await store.setColumn(.done, for: project)
        try Data("loose file".utf8).write(to: yearURL.appendingPathComponent("readme.md"))
        try manager.createDirectory(at: yearURL.appendingPathComponent(".hidden"), withIntermediateDirectories: false)
        let preview = try await store.load(projectsRoot: root, year: year)
        XCTAssertEqual(preview.projects[0].column, .done)
        XCTAssertTrue(manager.fileExists(atPath: project.url.path), "Preview must not move anything")
        try await store.organise(preview)
        let board = try await store.load(projectsRoot: root, year: year)
        XCTAssertFalse(board.needsOrganisation)
        XCTAssertEqual(board.projects.first?.column, .unsorted)
        XCTAssertEqual(board.projects.first?.id, project.id)
        XCTAssertFalse(manager.fileExists(atPath: project.url.path))
        XCTAssertEqual(try String(contentsOf: yearURL.appendingPathComponent("unsorted/Loose project/docs/Note.md"), encoding: .utf8), "keep exactly\r\n")
        XCTAssertTrue(manager.fileExists(atPath: yearURL.appendingPathComponent("readme.md").path))
        XCTAssertTrue(manager.fileExists(atPath: yearURL.appendingPathComponent(".hidden").path))
        try await store.organise(board)
        let created = try await store.createProject(named: "Created project", in: board)
        XCTAssertEqual(created.url.deletingLastPathComponent().standardizedFileURL, yearURL.appendingPathComponent("unsorted").standardizedFileURL)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: created.url.path)), ["readme.md", "Created project.docx", "docs"])
    }

    func testStalePreviewCollisionAndLinkedCategoryRefuseChanges() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), before = try await store.load(projectsRoot: root, year: year)
        let yearURL = before.yearURL
        try manager.createDirectory(at: yearURL.appendingPathComponent("New arrival"), withIntermediateDirectories: false)
        do { try await store.organise(before); XCTFail("Stale preview must fail") } catch { }
        XCTAssertFalse(manager.fileExists(atPath: yearURL.appendingPathComponent("unsorted").path))
        let keeper = yearURL.appendingPathComponent("unsorted/Loose project/docs/Note.md")
        try manager.createDirectory(at: keeper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("different project".utf8).write(to: keeper)
        let collision = try await store.load(projectsRoot: root, year: year)
        do { try await store.organise(collision); XCTFail("Duplicate destination must fail") } catch { }
        XCTAssertTrue(manager.fileExists(atPath: before.projects[0].url.path))
        XCTAssertEqual(try String(contentsOf: keeper, encoding: .utf8), "different project")
        XCTAssertFalse(manager.fileExists(atPath: yearURL.appendingPathComponent("ideas").path))
        try manager.createSymbolicLink(at: yearURL.appendingPathComponent("ideas"), withDestinationURL: root)
        do { _ = try await store.load(projectsRoot: root, year: year); XCTFail("Linked category must fail") } catch { }
        XCTAssertTrue(manager.fileExists(atPath: before.projects[0].url.path))
    }

    func testPartialLayoutPermissionFailureAndRetryNeverMergeOrLoseProjects() async throws {
        let root = try fixture(), yearURL = root.appendingPathComponent(String(year))
        let unsorted = yearURL.appendingPathComponent("unsorted")
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unsorted.path); try? manager.removeItem(at: root) }
        try manager.createDirectory(at: yearURL.appendingPathComponent("editing/In progress"), withIntermediateDirectories: true)
        let store = ProjectStore(), incomplete = try await store.load(projectsRoot: root, year: year)
        do { _ = try await store.createProject(named: "Needs unsorted", in: incomplete); XCTFail("Missing unsorted must be explained") }
        catch { XCTAssertTrue(error.localizedDescription.contains("unsorted folder is missing")) }
        XCTAssertFalse(manager.fileExists(atPath: yearURL.appendingPathComponent("Needs unsorted").path))
        try manager.createDirectory(at: unsorted.appendingPathComponent("Already moved"), withIntermediateDirectories: true)
        let preview = try await store.load(projectsRoot: root, year: year)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: unsorted.path)
        do { try await store.organise(preview); XCTFail("Denied move must fail") } catch {
            XCTAssertTrue(error.localizedDescription.contains("Organisation stopped"))
        }
        XCTAssertTrue(manager.fileExists(atPath: yearURL.appendingPathComponent("Loose project/docs/Note.md").path))
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unsorted.path)
        let partial = try await store.load(projectsRoot: root, year: year)
        try await store.organise(partial)
        let completed = try await store.load(projectsRoot: root, year: year)
        XCTAssertFalse(completed.needsOrganisation)
        XCTAssertEqual(completed.projects.count, 3)
        XCTAssertEqual(completed.projects.first(where: { $0.name == "In progress" })?.column, .editing)
        let moved = try XCTUnwrap(completed.projects.first(where: { $0.name == "Loose project" }))
        let collision = yearURL.appendingPathComponent("done/Loose project")
        try manager.createDirectory(at: collision, withIntermediateDirectories: false)
        do { try await store.setColumn(.done, for: moved); XCTFail("A move must not replace another project") } catch { }
        XCTAssertTrue(manager.fileExists(atPath: moved.url.path))
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: collision.path).isEmpty)
        try await store.setColumn(.research, for: moved)
        let after = try await store.load(projectsRoot: root, year: year)
        XCTAssertEqual(after.projects.first(where: { $0.id == moved.id })?.column, .research)
        XCTAssertEqual(after.projects.first(where: { $0.id == moved.id })?.url.deletingLastPathComponent().lastPathComponent, "research")
    }

    func testCategoryFolderObservationAndOfflineFilingReferences() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), flat = try await store.load(projectsRoot: root, year: year)
        try await store.organise(flat)
        let yearURL = flat.yearURL, drafts = root.appendingPathComponent("drafts")
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        defer { workspace.close() }
        workspace.useProjectsRoot(root, remember: false)
        try await waitUntil { workspace.board?.isOrganised == true }
        try await Task.sleep(for: .milliseconds(200))
        let idea = yearURL.appendingPathComponent("ideas/Finder idea")
        try manager.createDirectory(at: idea.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try await waitUntil { workspace.board?.projects.first(where: { $0.name == "Finder idea" })?.column == .ideas }
        let ideaID = try XCTUnwrap(workspace.board?.projects.first(where: { $0.name == "Finder idea" })?.id)
        try manager.moveItem(at: idea, to: yearURL.appendingPathComponent("research/Renamed idea"))
        try await waitUntil { workspace.board?.projects.first(where: { $0.id == ideaID })?.column == .research }
        XCTAssertEqual(workspace.board?.projects.first(where: { $0.id == ideaID })?.name, "Renamed idea")
        try manager.createDirectory(at: drafts, withIntermediateDirectories: true)
        let source = drafts.appendingPathComponent("Filed.md")
        try Data("offline body".utf8).write(to: source)
        let project = try XCTUnwrap(workspace.board?.projects.first(where: { $0.name == "Loose project" }))
        let destination = project.url.appendingPathComponent("docs/Filed.md"), notes = QuickNotesStore()
        let key = try await notes.prepareFiling(in: drafts, source: source, project: project, destination: destination)
        try manager.moveItem(at: source, to: destination)
        try await notes.completeFiling(in: drafts, key: key)
        workspace.close()
        let renamed = yearURL.appendingPathComponent("done/Renamed while closed")
        try manager.moveItem(at: project.url, to: renamed)
        let reopened = WorkspaceWindowController(draftsRoot: drafts)
        defer { reopened.close() }
        reopened.useProjectsRoot(root, remember: false)
        try await waitUntil { reopened.quickNotes.first?.assignments.first?.project == "Renamed while closed" }
        XCTAssertNil(reopened.quickNotes.first?.availabilityIssue)
        XCTAssertEqual(reopened.quickNotes.first?.url.standardizedFileURL, renamed.appendingPathComponent("docs/Filed.md").standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: renamed.appendingPathComponent("docs/Filed.md"), encoding: .utf8), "offline body")
    }

    func testNativePreviewCancelAndConfirmLeaveCaptureUntouched() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture(); workspace.present()
        defer { workspace.activeNote?.close(); workspace.close() }
        let note = try XCTUnwrap(workspace.activeNote)
        insert("Protected phone notes", in: note)
        workspace.useProjectsRoot(root, remember: false)
        workspace.showPage(.projects)
        let body = workspace.window!.contentView!
        try await waitUntil { self.button("Organise folders…", in: body)?.isEnabled == true }
        button("Organise folders…", in: body)!.performClick(nil)
        let sheet = try XCTUnwrap(workspace.window?.sheets.first?.contentView)
        XCTAssertTrue(manager.fileExists(atPath: root.appendingPathComponent("\(year)/Loose project").path))
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("\(year)/unsorted").path))
        button("Not now", in: sheet)!.performClick(nil)
        try await waitUntil { workspace.window!.sheets.isEmpty }
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("\(year)/unsorted").path))
        button("Organise folders…", in: body)!.performClick(nil)
        let confirm = try XCTUnwrap(workspace.window?.sheets.first?.contentView)
        button("Organise folders", in: confirm)!.performClick(nil)
        try await waitUntil { workspace.board?.needsOrganisation == false }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertEqual(note.textView?.string, "Protected phone notes")
        XCTAssertTrue(note.undoManager!.canUndo)
        let saved = await note.protectDraft(); XCTAssertTrue(saved)
    }

    func testRememberedOrganisationDeclineSurvivesWorkspaceRelaunchAndCanBeReopened() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let suiteName = "PressCockpit.FR020.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { preferences.removePersistentDomain(forName: suiteName) }

        let first = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        first.present()
        first.useProjectsRoot(root)
        first.showPage(.projects)
        try await waitUntil { first.window?.sheets.isEmpty == false }
        let firstSheet = try XCTUnwrap(first.window?.sheets.first?.contentView)
        let checkbox = try XCTUnwrap(button("Remember this choice for this year", in: firstSheet))
        checkbox.state = .on
        button("Not now", in: firstSheet)!.performClick(nil)
        try await waitUntil { first.window?.sheets.isEmpty == true }
        XCTAssertEqual(preferences.stringArray(forKey: "dismissedOrganisationPrompts"), [try XCTUnwrap(first.board?.yearID)])
        first.close()

        let relaunched = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        relaunched.present()
        relaunched.useProjectsRoot(root)
        relaunched.showPage(.projects)
        defer { relaunched.close() }
        try await waitUntil { relaunched.board != nil }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(relaunched.window?.sheets.isEmpty == true)
        XCTAssertTrue(button("Organise folders…", in: relaunched.window!.contentView!)?.isEnabled == true,
                       "The manual organisation action remains available after remembering the decline")
        button("Organise folders…", in: relaunched.window!.contentView!)!.performClick(nil)
        try await waitUntil { relaunched.window?.sheets.isEmpty == false }
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("\(year)/unsorted").path))
        button("Organise folders", in: relaunched.window!.sheets.first!.contentView!)!.performClick(nil)
        try await waitUntil { relaunched.board?.needsOrganisation == false }
        XCTAssertFalse(preferences.stringArray(forKey: "dismissedOrganisationPrompts")?.contains(try XCTUnwrap(relaunched.board?.yearID)) == true)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("\(year)/unsorted/Loose project/docs/Note.md"), encoding: .utf8), "keep exactly\r\n")
    }

    func testOrganisationAndColumnMoveKeepDirtyFiledNoteAndRecentWorking() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        defer { workspace.activeNote?.close(); workspace.close() }
        workspace.useProjectsRoot(root, remember: false)
        try await waitUntil { workspace.board != nil }
        let original = try XCTUnwrap(workspace.board?.projects.first), note = try XCTUnwrap(workspace.activeNote)
        insert("Filed capture", in: note)
        workspace.assignCurrentNote(to: original)
        try await waitUntil { workspace.quickNotes.first?.isFiled == true }
        insert(" plus pending", in: note)
        let editor = note.textView!, selection = editor.selectedRange()
        workspace.organiseProjects(in: try XCTUnwrap(workspace.board))
        try await waitUntil { workspace.board?.needsOrganisation == false && workspace.quickNotes.first?.url.path.contains("/unsorted/") == true }
        try await waitUntil { note.fileURL?.path.contains("/unsorted/") == true }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(editor.string, "Filed capture plus pending")
        XCTAssertTrue(note.isDocumentEdited)
        let first = try XCTUnwrap(note.fileURL)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "Filed capture")
        let organised = try XCTUnwrap(workspace.board?.projects.first)
        try await ProjectStore().setColumn(.editing, for: organised)
        try await waitUntil { workspace.board?.projects.first?.column == .editing && workspace.quickNotes.first?.url.path.contains("/editing/") == true }
        try await waitUntil { note.fileURL?.path.contains("/editing/") == true }
        let moved = try XCTUnwrap(note.fileURL)
        XCTAssertTrue(moved.path.contains("/editing/"))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "Filed capture")
        var saved: Bool?
        let save = Task { saved = await note.saveForFileAction() }
        try await waitUntil { saved != nil || workspace.window!.sheets.isEmpty == false }
        XCTAssertTrue(workspace.window!.sheets.isEmpty)
        XCTAssertEqual(saved, true)
        if workspace.window!.sheets.isEmpty == false { save.cancel(); throw CocoaError(.userCancelled) }
        await save.value
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "Filed capture plus pending")
        note.undoManager!.undo()
        XCTAssertEqual(editor.string, "Filed capture")
        let recent = try await QuickNotesStore().load(workspace.draftsRoot)
        XCTAssertNil(recent.notes.first?.availabilityIssue)
        XCTAssertEqual(recent.notes.first?.url.standardizedFileURL, moved.standardizedFileURL)
        XCTAssertFalse(manager.fileExists(atPath: original.url.path))
    }
}
