import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class FinderObservationTests: XCTestCase {
    private let manager = FileManager.default
    private var year: Int { Calendar.current.component(.year, from: Date()) }
    private func fixture() throws -> URL {
        _ = NSApplication.shared
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-finder-\(UUID())").resolvingSymlinksInPath()
        try manager.createDirectory(at: root.appendingPathComponent("Projects/\(year)"), withIntermediateDirectories: true)
        return root
    }
    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Finder update did not arrive within five seconds", file: file, line: line)
        throw CocoaError(.fileReadUnknown)
    }
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }

    func testNativeEventsCoalesceStayIdleAndStop() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects"), selected = projects.appendingPathComponent(String(year))
        let observer = ProjectFolderObserver()
        defer { observer.stop() }
        var updates = 0
        observer.observe(root: projects, year: year) { issue in XCTAssertNil(issue); updates += 1 }
        try await waitUntil { updates == 1 }
        for index in 0..<40 {
            try manager.createDirectory(at: selected.appendingPathComponent("Burst \(index)"), withIntermediateDirectories: false)
        }
        try await waitUntil { updates > 1 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertLessThanOrEqual(updates, 3, "Burst should coalesce rather than scan for every folder")
        let settled = updates
        let note = selected.appendingPathComponent("Burst 0/note.md")
        for _ in 0..<20 { try Data("typing".utf8).write(to: note, options: .atomic) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(updates, settled, "No recursive observation or idle polling")
        observer.stop()
        try await Task.sleep(for: .milliseconds(50))
        try manager.createDirectory(at: selected.appendingPathComponent("After stop"), withIntermediateDirectories: false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(updates, settled)
        print("FINDER burst=40 callbacks=\(settled - 1); nested writes=20 callbacks=0; idle=500ms callbacks=0")
    }

    func testLiveBoardCreateRenameRemoveAndRootRecoveryPreserveDraft() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects"), selected = projects.appendingPathComponent(String(year))
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        workspace.startCapture()
        defer { workspace.activeNote?.close(); workspace.close() }
        let note = try XCTUnwrap(workspace.activeNote)
        insert("Keep my phone notes", in: note)
        let editor = note.textView!, selection = editor.selectedRange()
        workspace.useProjectsRoot(projects, remember: false)
        try await waitUntil { workspace.board != nil }
        try await Task.sleep(for: .milliseconds(200))
        var timings: [Double] = []
        for index in 0..<5 {
            let clock = ContinuousClock(), start = clock.now
            try manager.createDirectory(at: selected.appendingPathComponent("Trial \(index)"), withIntermediateDirectories: false)
            try await waitUntil { workspace.board?.projects.count == index + 1 }
            timings.append(Double(start.duration(to: clock.now).components.attoseconds) / 1e15)
        }
        print("FINDER create-to-board milliseconds (5 trials): \(timings)")
        let original = try XCTUnwrap(workspace.board?.projects.first)
        try await ProjectStore().setColumn(.research, for: original)
        try await waitUntil { workspace.board?.projects.first(where: { $0.id == original.id })?.column == .research }
        workspace.selectProject(original)
        try await Task.sleep(for: .milliseconds(250))
        let renamed = selected.appendingPathComponent("Renamed")
        try manager.moveItem(at: original.url, to: renamed)
        try await waitUntil { workspace.selectedProject?.name == "Renamed" }
        XCTAssertEqual(workspace.selectedProject?.id, original.id)
        XCTAssertEqual(workspace.selectedProject?.column, .research)
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: renamed.path).isEmpty, "Discovery must not scaffold folders")
        try manager.removeItem(at: renamed)
        try await waitUntil { workspace.board?.projects.count == 4 && workspace.selectedProject == nil }
        // Replacing the selected year rebinds observation without silently selecting another year.
        try manager.moveItem(at: selected, to: projects.appendingPathComponent("Archived"))
        try await waitUntil { workspace.board == nil }
        try manager.createDirectory(at: selected.appendingPathComponent("Restored year"), withIntermediateDirectories: true)
        try await waitUntil { workspace.board?.projects.first?.name == "Restored year" }
        // A missing Projects root is reported; its parent detects recreation at the chosen path.
        try manager.moveItem(at: projects, to: root.appendingPathComponent("Old Projects"))
        try await waitUntil { workspace.board == nil }
        try manager.createDirectory(at: selected.appendingPathComponent("Restored root"), withIntermediateDirectories: true)
        try await waitUntil { workspace.board?.projects.first?.name == "Restored root" }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertEqual(editor.string, "Keep my phone notes")
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertTrue(note.undoManager!.canUndo)
        let protected = await note.protectDraft(); XCTAssertTrue(protected)
        XCTAssertEqual(try String(contentsOf: note.fileURL!, encoding: .utf8), editor.string)
    }

    func testProjectRenameRebindsRecentAndDirtyDocumentThenSaveAndUndo() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects"), selected = projects.appendingPathComponent(String(year))
        try manager.createDirectory(at: selected.appendingPathComponent("Original/docs"), withIntermediateDirectories: true)
        let drafts = root.appendingPathComponent("drafts"), store = ProjectStore()
        let project = try await store.load(projectsRoot: projects, year: year).projects[0]
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        workspace.startCapture()
        defer { workspace.activeNote?.close(); workspace.close() }
        let note = try XCTUnwrap(workspace.activeNote)
        insert("A filed note", in: note)
        workspace.assignCurrentNote(to: project)
        try await waitUntil { note.fileURL?.deletingLastPathComponent() == project.url.appendingPathComponent("docs") }
        workspace.useProjectsRoot(projects, remember: false)
        try await waitUntil { workspace.quickNotes.first?.isFiled == true && workspace.board != nil }
        try await Task.sleep(for: .milliseconds(250))
        insert(" plus unsaved text", in: note)
        let editor = note.textView!, selection = editor.selectedRange()
        let movedProject = selected.appendingPathComponent("Renamed project")
        try manager.moveItem(at: project.url, to: movedProject)
        let movedNote = movedProject.appendingPathComponent("docs/A filed note.md")
        try await waitUntil { workspace.quickNotes.first?.url.standardizedFileURL == movedNote.standardizedFileURL }
        try await waitUntil { note.fileURL?.standardizedFileURL == movedNote.standardizedFileURL }
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(editor.string, "A filed note plus unsaved text")
        XCTAssertEqual(try String(contentsOf: movedNote, encoding: .utf8), "A filed note")
        var saved: Bool?
        let save = Task { saved = await note.saveForFileAction() }
        try await waitUntil { saved != nil || workspace.window?.sheets.isEmpty == false }
        XCTAssertTrue(workspace.window?.sheets.isEmpty == true, "A known folder rename must not require an overwrite prompt")
        if workspace.window?.sheets.isEmpty == false {
            save.cancel()
            throw CocoaError(.userCancelled)
        }
        await save.value
        XCTAssertEqual(saved, true)
        XCTAssertEqual(try String(contentsOf: movedNote, encoding: .utf8), editor.string)
        note.undoManager!.undo()
        XCTAssertEqual(editor.string, "A filed note")
        XCTAssertTrue(note.isDocumentEdited)
        let reopened = try await QuickNotesStore().load(drafts)
        XCTAssertEqual(reopened.notes.first?.url.standardizedFileURL, movedNote.standardizedFileURL)
        XCTAssertEqual(reopened.notes.first?.assignments.first?.project, "Renamed project")
        XCTAssertNil(reopened.notes.first?.availabilityIssue)
        try manager.removeItem(at: movedProject)
        try await waitUntil { workspace.quickNotes.first?.availabilityIssue != nil }
        // A different folder at the same path must never adopt the old reference or column.
        try manager.createDirectory(at: movedNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("replacement".utf8).write(to: movedNote)
        try await waitUntil { workspace.board?.projects.count == 1 && workspace.board?.projects.first?.id != project.id }
        XCTAssertNotEqual(workspace.board?.projects.first?.id, project.id)
        XCTAssertEqual(workspace.board?.projects.first?.column, .unsorted)
        XCTAssertNotNil(workspace.quickNotes.first?.availabilityIssue)
        XCTAssertEqual(editor.string, "A filed note")
    }

    func testMissingFiledRecentSurvivesDeletionAcrossVarAliases() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects"), yearRoot = projects.appendingPathComponent(String(year))
        let drafts = root.appendingPathComponent("drafts"), projectURL = yearRoot.appendingPathComponent("Deleted project")
        try manager.createDirectory(at: projectURL.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try manager.createDirectory(at: drafts, withIntermediateDirectories: true)
        let source = drafts.appendingPathComponent("Recent note.md")
        try Data("synthetic note".utf8).write(to: source)

        let store = QuickNotesStore(), project = try await ProjectStore().load(projectsRoot: projects, year: year).projects[0]
        let destination = project.url.appendingPathComponent("docs/Recent note.md")
        let filing = try await store.prepareFiling(in: drafts, source: source, project: project, destination: destination)
        try manager.moveItem(at: source, to: destination)
        try await store.completeFiling(in: drafts, key: filing)

        let canonicalYear = yearRoot.resolvingSymlinksInPath().path
        let aliasYear: String
        if canonicalYear.hasPrefix("/private/var/") {
            aliasYear = canonicalYear.replacingOccurrences(of: "/private/var/", with: "/var/", range: canonicalYear.range(of: "/private/var/"))
        } else if canonicalYear.hasPrefix("/var/") {
            aliasYear = canonicalYear.replacingOccurrences(of: "/var/", with: "/private/var/", range: canonicalYear.range(of: "/var/"))
        } else {
            throw XCTSkip("Temporary folder is not under the macOS /var alias pair")
        }
        XCTAssertEqual(URL(fileURLWithPath: aliasYear).resolvingSymlinksInPath().path, canonicalYear)

        let historyURL = drafts.appendingPathComponent(".presscockpit-notes.json")
        var history = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: historyURL)) as? [String: Any])
        var filed = try XCTUnwrap(history["filed"] as? [String: [String: Any]])
        let original = try XCTUnwrap(filed[filing])
        let aliased = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: original), encoding: .utf8))
            .replacingOccurrences(of: canonicalYear, with: aliasYear)
        filed[filing] = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(aliased.utf8)) as? [String: Any])

        var outside = try XCTUnwrap(filed[filing])
        var assignment = try XCTUnwrap(outside["assignment"] as? [String: Any])
        assignment["project"] = "Outside boundary"
        assignment["path"] = aliasYear + "-sibling/Deleted project/docs/Recent note.md"
        outside["assignment"] = assignment
        outside["projectPath"] = aliasYear + "-sibling/Deleted project"
        outside["projectID"] = "synthetic-outside-project"
        filed["outside-boundary"] = outside
        history["filed"] = filed
        try JSONSerialization.data(withJSONObject: history, options: [.prettyPrinted, .sortedKeys]).write(to: historyURL)
        try manager.removeItem(at: projectURL)

        let result = try await store.loadRecursively(in: yearRoot, metadataRoots: [drafts])
        let recent = try XCTUnwrap(result.notes.first { $0.isFiled })
        XCTAssertTrue(recent.url.path.hasPrefix("/var/") || recent.url.path.hasPrefix("/private/var/"))
        XCTAssertNotNil(recent.availabilityIssue)
        XCTAssertEqual(recent.assignments.first?.project, "Deleted project")
        XCTAssertFalse(result.notes.contains { $0.assignments.contains(where: { $0.project == "Outside boundary" }) },
                       "A sibling with the same textual prefix must not count as inside the year root")
    }

    func testRootAndYearSwitchRejectOldEventsAndRefreshRemainsAvailable() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let first = root.appendingPathComponent("Projects"), second = root.appendingPathComponent("Other")
        try manager.createDirectory(at: second.appendingPathComponent("\(year)/Other project"), withIntermediateDirectories: true)
        try manager.createDirectory(at: second.appendingPathComponent("\(year - 1)/Older project"), withIntermediateDirectories: true)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        defer { workspace.close() }
        workspace.useProjectsRoot(first, remember: false)
        workspace.useProjectsRoot(second, remember: false)
        try await waitUntil { workspace.board?.projects.first?.name == "Other project" }
        func picker(in view: NSView) -> NSPopUpButton? {
            if let picker = view as? NSPopUpButton, picker.itemTitles.contains(String(year - 1)) { return picker }
            return view.subviews.compactMap { picker(in: $0) }.first
        }
        let years = try XCTUnwrap(picker(in: workspace.window!.contentView!))
        years.selectItem(withTitle: String(year - 1))
        years.sendAction(years.action!, to: years.target)
        try await waitUntil { workspace.board?.projects.first?.name == "Older project" }
        try manager.createDirectory(at: first.appendingPathComponent("\(year)/Stale"), withIntermediateDirectories: false)
        try manager.createDirectory(at: second.appendingPathComponent("\(year)/Wrong year"), withIntermediateDirectories: false)
        try manager.createDirectory(at: second.appendingPathComponent("\(year - 1)/Right year"), withIntermediateDirectories: false)
        try await waitUntil { workspace.board?.projects.count == 2 }
        XCTAssertEqual(workspace.board?.yearURL.lastPathComponent, String(year - 1))
        XCTAssertEqual(Set(workspace.board!.projects.map(\.name)), ["Older project", "Right year"])
        workspace.refreshBoard()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(workspace.board?.projects.count, 2)
    }

    func testOfflineRenameReconcilesOnceAndPreservesMalformedHistory() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects"), drafts = root.appendingPathComponent("drafts")
        let original = projects.appendingPathComponent("\(year)/Original")
        try manager.createDirectory(at: original.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try manager.createDirectory(at: drafts, withIntermediateDirectories: false)
        let source = drafts.appendingPathComponent("Note.md"), destination = original.appendingPathComponent("docs/Note.md")
        try Data("offline reference".utf8).write(to: source)
        let notes = QuickNotesStore(), project = try await ProjectStore().load(projectsRoot: projects, year: year).projects[0]
        let key = try await notes.prepareFiling(in: drafts, source: source, project: project, destination: destination)
        try manager.moveItem(at: source, to: destination)
        try await notes.completeFiling(in: drafts, key: key)
        let renamed = projects.appendingPathComponent("\(year)/Renamed offline")
        try manager.moveItem(at: original, to: renamed)
        let workspace = WorkspaceWindowController(draftsRoot: drafts)
        defer { workspace.close() }
        workspace.useProjectsRoot(projects, remember: false)
        try await waitUntil { workspace.quickNotes.first?.assignments.first?.project == "Renamed offline" }
        XCTAssertNil(workspace.quickNotes.first?.availabilityIssue)
        let history = drafts.appendingPathComponent(".presscockpit-notes.json")
        let before = try manager.attributesOfItem(atPath: history.path)[.modificationDate] as? Date
        let board = try XCTUnwrap(workspace.board)
        try await notes.reconcileProjects(in: drafts, board: board)
        XCTAssertEqual(try manager.attributesOfItem(atPath: history.path)[.modificationDate] as? Date, before)
        let malformed = Data("{\"version\":99}".utf8)
        try malformed.write(to: history)
        workspace.refreshBoard()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(workspace.board?.projects.first?.name, "Renamed offline")
        XCTAssertEqual(try Data(contentsOf: history), malformed)
        XCTAssertEqual(try String(contentsOf: renamed.appendingPathComponent("docs/Note.md"), encoding: .utf8), "offline reference")
    }

    func testSelectingYearFolderLoadsItsProjectsAndObservesTheCorrectYear() async throws {
        let root = try fixture(); defer { try? manager.removeItem(at: root) }
        let projects = root.appendingPathComponent("Projects")
        let current = projects.appendingPathComponent(String(year))
        let older = projects.appendingPathComponent(String(year - 1))
        try manager.createDirectory(at: current.appendingPathComponent("Current project"), withIntermediateDirectories: false)
        try manager.createDirectory(at: older.appendingPathComponent("Older project"), withIntermediateDirectories: true)
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"))
        defer { workspace.close() }
        workspace.useProjectsRoot(current, remember: false)
        try await waitUntil { workspace.board?.projects.first?.name == "Current project" }
        XCTAssertEqual(workspace.board?.yearURL.standardizedFileURL, current.standardizedFileURL)
        XCTAssertEqual(workspace.board?.projects.first?.column, .unsorted)
        workspace.useProjectsRoot(older, remember: false)
        try await waitUntil { workspace.board?.projects.first?.name == "Older project" }
        try manager.createDirectory(at: older.appendingPathComponent("Finder addition"), withIntermediateDirectories: false)
        try await waitUntil { workspace.board?.projects.count == 2 }
        XCTAssertEqual(workspace.board?.yearURL.standardizedFileURL, older.standardizedFileURL)
        XCTAssertTrue(workspace.board!.projects.allSatisfy { $0.column == .unsorted })
        // The original parent selection and year picker still address the same board.
        workspace.useProjectsRoot(projects, remember: false)
        try await waitUntil { workspace.board?.projects.count == 2 }
        XCTAssertEqual(workspace.board?.yearURL.standardizedFileURL, older.standardizedFileURL)
        XCTAssertFalse(manager.fileExists(atPath: older.appendingPathComponent(String(year - 1)).path))
    }
}
