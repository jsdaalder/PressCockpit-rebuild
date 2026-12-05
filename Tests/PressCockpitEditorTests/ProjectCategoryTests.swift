import AppKit
import XCTest
@testable import PressCockpitEditor

final class ProjectCategoryTests: XCTestCase, @unchecked Sendable {
    private let manager = FileManager.default
    private func root(_ name: String = UUID().uuidString) throws -> URL {
        let url = manager.temporaryDirectory.appendingPathComponent("presscockpit-categories-\(name)")
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    private func project(_ name: String, in category: URL) throws -> URL {
        let url = category.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: url.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try Data("# \(name)".utf8).write(to: url.appendingPathComponent("readme.md"))
        return url
    }
    private func categories(_ names: [String] = ProjectColumn.allCases.map(\.rawValue)) -> [ProjectColumn] {
        ProjectCategorySettings.validated(names).columns
    }

    func testCategorySettingsAreRootScopedAndKeepOrderSeparateFromVisibility() throws {
        let first = try root(), second = try root()
        defer { try? manager.removeItem(at: first); try? manager.removeItem(at: second) }
        let suite = "ProjectCategoryTests-\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        var saved = ProjectCategorySettings.defaults
        saved.names.append("Field Work")
        saved.names.swapAt(1, saved.names.count - 1)
        saved.save(for: first, preferences: preferences)
        XCTAssertEqual(ProjectCategorySettings.load(for: first, preferences: preferences), saved)
        XCTAssertEqual(ProjectCategorySettings.load(for: second, preferences: preferences), .defaults)
        preferences.set(["field work"], forKey: "hiddenProjectColumns")
        XCTAssertEqual(preferences.stringArray(forKey: "hiddenProjectColumns"), ["field work"])
        XCTAssertEqual(ProjectCategorySettings.load(for: first, preferences: preferences), saved)
        saved.names.removeAll { $0 == "Ideas" }
        XCTAssertFalse(ProjectCategorySettings.validated(saved.names).names.contains("Ideas"))
        XCTAssertEqual(ProjectCategorySettings.validated(["Field Work"]).names, ["Unsorted", "Field Work"])
        let replacementPath = first.path
        try manager.removeItem(at: first)
        try manager.createDirectory(atPath: replacementPath, withIntermediateDirectories: false)
        XCTAssertEqual(ProjectCategorySettings.load(for: URL(fileURLWithPath: replacementPath), preferences: preferences), .defaults)
        XCTAssertNil(ProjectCategorySettings.validName("unassigned_docs"))
        XCTAssertNil(ProjectCategorySettings.validName("../Ideas"))
    }

    func testRegisteredCustomFolderIsSharedAndUnregisteredFolderStaysInReview() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let yearURL = root.appendingPathComponent(String(year))
        try manager.createDirectory(at: yearURL.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        let researchURL = yearURL.appendingPathComponent("research")
        try manager.createDirectory(at: researchURL, withIntermediateDirectories: true)
        let customURL = yearURL.appendingPathComponent("Field Work")
        try manager.createDirectory(at: customURL, withIntermediateDirectories: true)
        let projectURL = try project("Field notes", in: customURL)
        let renamedCategory = yearURL.appendingPathComponent("Old label")
        try manager.createDirectory(at: renamedCategory, withIntermediateDirectories: true)
        _ = try project("Still here", in: renamedCategory)

        let registered = categories(ProjectColumn.allCases.map(\.rawValue) + ["Field Work"])
        let store = ProjectStore()
        let board = try await store.load(projectsRoot: root, year: year, categories: registered)
        XCTAssertEqual(board.categoryOrder.map(\.rawValue), ProjectColumn.allCases.map(\.rawValue) + ["Field Work"])
        XCTAssertEqual(board.projects.first(where: { $0.name == "Field notes" })?.column.rawValue, "Field Work")
        XCTAssertEqual(board.unregisteredCategories.first(where: { $0.url.lastPathComponent == renamedCategory.lastPathComponent })?.projectNames, ["Still here"])
        XCTAssertFalse(board.projects.contains(where: { $0.name == "Old label" }))

        let looseProject = yearURL.appendingPathComponent("Loose project")
        try manager.createDirectory(at: looseProject.appendingPathComponent("docs"), withIntermediateDirectories: true)
        let refreshed = try await store.load(projectsRoot: root, year: year, categories: registered)
        XCTAssertFalse(refreshed.unregisteredCategories.contains(where: { $0.url == looseProject }))

        let fieldProject = try XCTUnwrap(board.projects.first(where: { $0.name == "Field notes" }))
        let moved = try await store.setColumn(.init(rawValue: "Research")!, for: fieldProject, categories: registered)
        XCTAssertEqual(moved.id, fieldProject.id)
        XCTAssertEqual(moved.url.deletingLastPathComponent().lastPathComponent, researchURL.lastPathComponent)
        XCTAssertTrue(manager.fileExists(atPath: moved.url.appendingPathComponent("readme.md").path))
        XCTAssertFalse(manager.fileExists(atPath: projectURL.appendingPathComponent("readme.md").path))
    }

    func testRegistrationPreviewRejectsReplacementAndChangedContents() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let yearURL = root.appendingPathComponent(String(year))
        try manager.createDirectory(at: yearURL.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        try manager.createDirectory(at: yearURL.appendingPathComponent("research"), withIntermediateDirectories: true)
        let candidateURL = yearURL.appendingPathComponent("Field Work")
        try manager.createDirectory(at: candidateURL, withIntermediateDirectories: false)
        _ = try project("One", in: candidateURL)
        let store = ProjectStore()
        let board = try await store.load(projectsRoot: root, year: year)
        let candidate = try XCTUnwrap(board.unregisteredCategories.first { $0.url.standardizedFileURL == candidateURL.standardizedFileURL })

        try manager.removeItem(at: candidateURL)
        try manager.createDirectory(at: candidateURL, withIntermediateDirectories: false)
        _ = try project("One", in: candidateURL)
        do {
            try await store.validateCategoryCandidate(candidate, in: board)
            XCTFail("A replacement folder must not pass the preview identity check.")
        } catch { }

        let refreshed = try await store.load(projectsRoot: root, year: year)
        let updatedCandidate = try XCTUnwrap(refreshed.unregisteredCategories.first { $0.url.standardizedFileURL == candidateURL.standardizedFileURL })
        _ = try project("Two", in: candidateURL)
        do {
            try await store.validateCategoryCandidate(updatedCandidate, in: refreshed)
            XCTFail("Changed candidate contents must require a fresh preview.")
        } catch { }
    }

    func testCategoryRenamePreviewsEveryYearAndRefusesAnyCollision() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let firstYear = root.appendingPathComponent(String(year))
        let secondYear = root.appendingPathComponent(String(year - 1))
        let first = firstYear.appendingPathComponent("Field Work")
        let second = secondYear.appendingPathComponent("field work")
        try manager.createDirectory(at: firstYear.appendingPathComponent("research"), withIntermediateDirectories: true)
        try manager.createDirectory(at: secondYear.appendingPathComponent("research"), withIntermediateDirectories: true)
        let firstProject = try project("First", in: first)
        let secondProject = try project("Second", in: second)
        let store = ProjectStore()
        let sourceIDs = try await store.load(projectsRoot: root, year: year,
            categories: categories(ProjectColumn.allCases.map(\.rawValue) + ["Field Work"])).projects.map(\.id).sorted()
        let blockedPreview = try await store.categoryRenamePreview(root: root, oldName: "Field Work", newName: "Research")
        XCTAssertEqual(blockedPreview.years.count, 2)
        XCTAssertTrue(blockedPreview.years.allSatisfy(\.destinationExists))
        do { try await store.renameCategory(blockedPreview); XCTFail("A collision in any year must block the full rename.") } catch { }
        XCTAssertTrue(manager.fileExists(atPath: first.path))
        XCTAssertTrue(manager.fileExists(atPath: second.path))

        let unrelatedYear = root.appendingPathComponent(String(year - 2))
        let unpairedDestination = unrelatedYear.appendingPathComponent("Archive")
        try manager.createDirectory(at: unpairedDestination, withIntermediateDirectories: true)
        let unpairedPreview = try await store.categoryRenamePreview(root: root, oldName: "Field Work", newName: "Archive")
        XCTAssertEqual(unpairedPreview.destinationConflicts.count, 1)
        do { try await store.renameCategory(unpairedPreview); XCTFail("An unpaired destination must not be adopted or merged.") } catch { }
        XCTAssertTrue(manager.fileExists(atPath: unpairedDestination.path))
        try manager.removeItem(at: unrelatedYear)

        try manager.removeItem(at: firstYear.appendingPathComponent("research"))
        try manager.removeItem(at: secondYear.appendingPathComponent("research"))
        let preview = try await store.categoryRenamePreview(root: root, oldName: "Field Work", newName: "Archive")
        XCTAssertEqual(preview.years.map(\.projectNames).sorted { ($0.first ?? "") < ($1.first ?? "") }, [["First"], ["Second"]])
        try await store.renameCategory(preview)
        let renamedFirst = firstYear.appendingPathComponent("Archive/First")
        let renamedSecond = secondYear.appendingPathComponent("Archive/Second")
        XCTAssertTrue(manager.fileExists(atPath: renamedFirst.path))
        XCTAssertTrue(manager.fileExists(atPath: renamedSecond.path))
        let renamedBoard = try await store.load(projectsRoot: root, year: year,
            categories: categories(ProjectColumn.allCases.map(\.rawValue) + ["Archive"]))
        let newIDs = renamedBoard.projects.map(\.id).sorted()
        XCTAssertEqual(newIDs, sourceIDs)
        XCTAssertFalse(manager.fileExists(atPath: firstProject.appendingPathComponent("readme.md").path))
        XCTAssertFalse(manager.fileExists(atPath: secondProject.appendingPathComponent("readme.md").path))
    }

    func testCategoryRemovalListsProjectsAndMissingRegisteredFoldersStayMissing() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let current = root.appendingPathComponent(String(year))
        let prior = root.appendingPathComponent(String(year - 1))
        try manager.createDirectory(at: current.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        try manager.createDirectory(at: prior.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        let field = current.appendingPathComponent("Field Work")
        _ = try project("Open item", in: field)
        try manager.createDirectory(at: prior, withIntermediateDirectories: true)
        let store = ProjectStore()
        let blockers = try await store.categoryRemovalBlockers(root: root, name: "field work")
        XCTAssertEqual(blockers.map(\.year), [year])
        XCTAssertEqual(blockers.first?.projects, ["Open item"])
        try manager.removeItem(at: field)
        let remainingBlockers = try await store.categoryRemovalBlockers(root: root, name: "Field Work")
        XCTAssertTrue(remainingBlockers.isEmpty)
        let board = try await store.load(projectsRoot: root, year: year, categories: categories(ProjectColumn.allCases.map(\.rawValue) + ["Field Work"]))
        XCTAssertNil(board.columnFolders[ProjectColumn(rawValue: "Field Work")!])
        XCTAssertEqual(board.categoryOrder.last?.rawValue, "Field Work")
    }

    func testRemovedBuiltInCategoryDoesNotReappearInOrganisationPreview() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let yearURL = root.appendingPathComponent(String(year))
        let names = ProjectColumn.allCases.map(\.rawValue).filter { $0 != ProjectColumn.ideas.rawValue }
        for name in names {
            try manager.createDirectory(at: yearURL.appendingPathComponent(name.lowercased()), withIntermediateDirectories: true)
        }
        let board = try await ProjectStore().load(projectsRoot: root, year: year, categories: categories(names))
        XCTAssertTrue(board.isOrganised)
        XCTAssertFalse(board.needsOrganisation)
        XCTAssertNil(board.columnFolders[.ideas])
        XCTAssertFalse(manager.fileExists(atPath: yearURL.appendingPathComponent("ideas").path))
    }

    func testCreatingCategoryFolderTouchesOnlyTheSelectedOrganisedYearAndRefusesCollision() async throws {
        let root = try root()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let current = root.appendingPathComponent(String(year))
        let prior = root.appendingPathComponent(String(year - 1))
        try manager.createDirectory(at: current.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        try manager.createDirectory(at: prior.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        let store = ProjectStore()
        let board = try await store.load(projectsRoot: root, year: year)
        let created = try await store.createCategoryFolder(in: board, named: "field work")
        XCTAssertTrue(manager.fileExists(atPath: created.path))
        XCTAssertFalse(manager.fileExists(atPath: prior.appendingPathComponent("field work").path))
        try Data("keep".utf8).write(to: created.appendingPathComponent("marker.txt"))
        do { _ = try await store.createCategoryFolder(in: board, named: "Field Work"); XCTFail("Existing categories must not be replaced.") } catch { }
        XCTAssertEqual(try String(contentsOf: created.appendingPathComponent("marker.txt"), encoding: .utf8), "keep")
    }
}

@MainActor
final class ProjectCategoryWorkspaceTests: XCTestCase {
    private func insert(_ text: String, in note: MarkdownDocument) {
        note.undoManager!.groupsByEvent = false
        note.undoManager!.beginUndoGrouping()
        note.textView!.insertText(text, replacementRange: note.textView!.selectedRange())
        note.textView!.breakUndoCoalescing()
        note.undoManager!.endUndoGrouping()
    }

    func testCategoryRenameKeepsFiledEditorUndoSaveAndRecentIdentity() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-category-workspace-\(UUID())")
        let suite = "ProjectCategoryWorkspaceTests.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let drafts = root.appendingPathComponent("drafts")
        let year = Calendar.current.component(.year, from: Date())
        let docs = root.appendingPathComponent("\(year)/research/Example/docs")
        try manager.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { preferences.removePersistentDomain(forName: suite); try? manager.removeItem(at: root) }

        let board = try await ProjectStore().load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(board.projects.first)
        let notesStore = QuickNotesStore()
        let workspace = WorkspaceWindowController(draftsRoot: drafts, preferences: preferences)
        defer { workspace.activeNote?.close(); workspace.close() }
        workspace.startCapture()
        workspace.useProjectsRoot(root, remember: false)
        for _ in 0..<200 where workspace.board == nil { try await Task.sleep(for: .milliseconds(10)) }
        let note = try XCTUnwrap(workspace.activeNote)
        insert("Filed category note", in: note)
        workspace.assignCurrentNote(to: project)
        for _ in 0..<300 where workspace.quickNotes.first?.isFiled != true { try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0..<300 where note.fileURL?.path.contains("/research/Example/docs/") != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        let destination = try XCTUnwrap(note.fileURL)
        for _ in 0..<200 where !workspace.quickNotes.contains(where: { $0.url.standardizedFileURL == destination.standardizedFileURL }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let editor = try XCTUnwrap(note.textView)
        insert(" pending", in: note)
        let selection = editor.selectedRange()

        let store = ProjectStore()
        let preview = try await store.categoryRenamePreview(root: root, oldName: "research", newName: "Archive")
        try await store.renameCategory(preview)
        var settings = ProjectCategorySettings.load(for: root, preferences: preferences)
        settings.names[settings.names.firstIndex(of: "Research")!] = "Archive"
        settings.save(for: root, preferences: preferences)
        workspace.refreshBoard()
        for _ in 0..<300 where note.fileURL?.path.contains("/Archive/") != true {
            try await Task.sleep(for: .milliseconds(10))
        }

        let moved = try XCTUnwrap(note.fileURL)
        XCTAssertTrue(moved.path.contains("/Archive/"))
        XCTAssertTrue(workspace.activeNote === note)
        XCTAssertTrue(note.textView === editor)
        XCTAssertEqual(editor.string, "Filed category note pending")
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertTrue(note.isDocumentEdited)
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "Filed category note")
        let recent = try await notesStore.load(drafts)
        XCTAssertNil(recent.notes.first?.availabilityIssue)
        XCTAssertEqual(recent.notes.first?.url.standardizedFileURL, moved.standardizedFileURL)

        let saved = await note.saveForFileAction()
        XCTAssertTrue(saved)
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "Filed category note pending")
        note.undoManager?.undo()
        XCTAssertEqual(editor.string, "Filed category note")
    }
}
