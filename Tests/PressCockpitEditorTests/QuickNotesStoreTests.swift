import XCTest
@testable import PressCockpitEditor

final class QuickNotesStoreTests: XCTestCase, @unchecked Sendable {
    private final class ProgressRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [[String]] = []
        @MainActor func record(_ list: QuickNotesList) {
            lock.lock(); defer { lock.unlock() }
            entries.append(list.notes.map { $0.url.lastPathComponent }.sorted())
        }
        func snapshot() -> [[String]] {
            lock.lock(); defer { lock.unlock() }
            return entries
        }
    }
    private let manager = FileManager.default
    private func folder() throws -> URL {
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-notes-test-\(UUID())")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func rejects(_ work: () async throws -> Void) async {
        do { try await work(); XCTFail("Expected operation to fail") } catch { }
    }
    func testCreateDoesNotOverwriteAndDiscoveryIsShallowAndSorted() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let store = QuickNotesStore()
        var created: [QuickNote] = []
        for _ in 0..<15 { created.append(try await store.create(in: root)) }
        XCTAssertEqual(Set(created.map(\.url)).count, 15)
        try Data("first".utf8).write(to: created[0].url)
        try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: created[0].url.path)
        try manager.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: false)
        try Data().write(to: root.appendingPathComponent("nested/ignore.md"))
        try Data().write(to: root.appendingPathComponent(".hidden.md"))
        try Data().write(to: root.appendingPathComponent("ignore.pdf"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("linked.md"), withDestinationURL: created[0].url)
        let loaded = try await store.load(root)
        XCTAssertEqual(loaded.notes.count, 15)
        XCTAssertEqual(loaded.notes.last?.url, created[0].url)
        XCTAssertNil(loaded.historyIssue)
        XCTAssertTrue(loaded.notes.allSatisfy { $0.assignments.isEmpty })
        XCTAssertEqual(try Data(contentsOf: created[0].url), Data("first".utf8))
    }
    func testRecursiveDiscoveryIncludesNestedMarkdownButSkipsDocumentsAndLinks() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let nested = root.appendingPathComponent("project/docs/nested/deeper")
        let documents = root.appendingPathComponent("unassigned_notes/unassigned_docs")
        let outside = try folder(); defer { try? manager.removeItem(at: outside) }
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try manager.createDirectory(at: documents, withIntermediateDirectories: true)
        try Data("root".utf8).write(to: root.appendingPathComponent("root.md"))
        let nestedNote = nested.appendingPathComponent("nested.md")
        try Data("nested".utf8).write(to: nestedNote)
        try Data("document".utf8).write(to: documents.appendingPathComponent("document.md"))
        try Data("hidden".utf8).write(to: nested.appendingPathComponent(".hidden.md"))
        try Data("outside".utf8).write(to: outside.appendingPathComponent("outside.md"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: outside)

        let store = QuickNotesStore()
        try await store.recordAssignment(in: root, source: nestedNote, project: "Project", destination: root.appendingPathComponent("project/docs/copy.md"))
        let progress = ProgressRecorder()
        let loaded = try await store.loadRecursively(in: root) { progress.record($0) }
        XCTAssertEqual(Set(loaded.notes.map { $0.url.lastPathComponent }), Set(["root.md", "nested.md"]))
        XCTAssertEqual(loaded.notes.first(where: { $0.url.lastPathComponent == "nested.md" })?.assignments.map(\.project), ["Project"])
        XCTAssertEqual(progress.snapshot().first, ["root.md"])
    }
    func testProjectNotesStayRecentButAreNotUnassignedWithoutFilenameInference() async throws {
        let projectsRoot = try folder(); defer { try? manager.removeItem(at: projectsRoot) }
        let yearRoot = projectsRoot.appendingPathComponent("2026")
        let projectNote = yearRoot.appendingPathComponent("unsorted/Actual Project/docs/source-note.md")
        let looseNote = yearRoot.appendingPathComponent("Loose Project/notes/ordinary.md")
        let rootNote = yearRoot.appendingPathComponent("Actual Project.md")
        let unassignedNote = yearRoot.appendingPathComponent("unassigned_notes/capture.md")
        try manager.createDirectory(at: projectNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createDirectory(at: looseNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createDirectory(at: unassignedNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        for url in [projectNote, looseNote, rootNote, unassignedNote] { try Data("synthetic".utf8).write(to: url) }

        let assignment = NoteAssignment(project: "Historical assignment", path: yearRoot.appendingPathComponent("copy.md").path)
        let store = QuickNotesStore()
        try await store.recordAssignment(in: yearRoot, source: projectNote, project: assignment.project,
                                         destination: URL(fileURLWithPath: assignment.path))
        let board = try await ProjectStore().load(projectsRoot: projectsRoot, year: 2026)
        XCTAssertEqual(board.projects.count, 2)
        for project in board.projects { XCTAssertNoThrow(try ProjectStore().validate(project)) }
        let loaded = try await store.loadRecursively(in: yearRoot, projects: board.projects)
        let byName = Dictionary(uniqueKeysWithValues: loaded.notes.map { ($0.url.lastPathComponent, $0) })

        XCTAssertEqual(byName["source-note.md"]?.projectName, "Actual Project")
        XCTAssertEqual(byName["ordinary.md"]?.projectName, "Loose Project")
        XCTAssertNil(byName["Actual Project.md"]?.projectName)
        XCTAssertNil(byName["capture.md"]?.projectName)
        XCTAssertFalse(try XCTUnwrap(byName["ordinary.md"]).isUnassigned)
        XCTAssertTrue(try XCTUnwrap(byName["Actual Project.md"]).isUnassigned)
        XCTAssertEqual(byName["source-note.md"]?.assignments, [assignment])
        XCTAssertEqual(Set(byName.keys), Set(["source-note.md", "ordinary.md", "Actual Project.md", "capture.md"]))
    }
    func testLooseFinderProjectWithNotesSubfolderIsNotHiddenAsCategory() async throws {
        let projectsRoot = try folder(); defer { try? manager.removeItem(at: projectsRoot) }
        let yearRoot = projectsRoot.appendingPathComponent("2026")
        let looseNote = yearRoot.appendingPathComponent("Loose Project/notes/ordinary.md")
        try manager.createDirectory(at: yearRoot.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        try manager.createDirectory(at: looseNote.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("ordinary".utf8).write(to: looseNote)

        let board = try await ProjectStore().load(projectsRoot: projectsRoot, year: 2026)
        let looseProject = try XCTUnwrap(board.projects.first { $0.name == "Loose Project" })
        XCTAssertEqual(looseProject.column, .unsorted)
        let loaded = try await QuickNotesStore().loadRecursively(in: yearRoot, projects: board.projects)
        XCTAssertEqual(loaded.notes.first?.projectName, "Loose Project")
        XCTAssertFalse(try XCTUnwrap(loaded.notes.first).isUnassigned)
    }
    func testOrdinaryFinderProjectsStayVisibleAcrossEmptyAndAmbiguousLayouts() async throws {
        let projectsRoot = try folder(); defer { try? manager.removeItem(at: projectsRoot) }
        let yearRoot = projectsRoot.appendingPathComponent("2026")
        let layouts: [(String, String?)] = [
            ("Empty Project", nil),
            ("Notes Project", "notes/ordinary.md"),
            ("Ambiguous Readme", "notes/README.md"),
            ("Nested Briefing", "reference/Reference.docx")
        ]
        try manager.createDirectory(at: yearRoot.appendingPathComponent("unsorted"), withIntermediateDirectories: true)
        for (name, relativeNote) in layouts {
            let project = yearRoot.appendingPathComponent(name, isDirectory: true)
            try manager.createDirectory(at: project, withIntermediateDirectories: true)
            if let relativeNote {
                let note = project.appendingPathComponent(relativeNote)
                try manager.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("ordinary".utf8).write(to: note)
            }
        }

        let board = try await ProjectStore().load(projectsRoot: projectsRoot, year: 2026)
        XCTAssertEqual(Set(board.projects.map(\.name)), Set(layouts.map(\.0)))
        let loaded = try await QuickNotesStore().loadRecursively(in: yearRoot, projects: board.projects)
        for note in loaded.notes {
            XCTAssertNotNil(note.projectName, "\(note.url.path) should retain project ownership")
            XCTAssertFalse(note.isUnassigned)
        }
    }
    func testAssignmentSurvivesRelaunchRenameAndReplacementReconciliation() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let store = QuickNotesStore(), draft = try await store.create(in: root)
        let destination = root.appendingPathComponent("destination.md")
        try await store.recordAssignment(in: root, source: draft.url, project: "Project", destination: destination)
        let initial = try await QuickNotesStore().load(root)
        let before = try XCTUnwrap(initial.notes.first)
        XCTAssertEqual(before.assignments.map(\.project), ["Project"])
        try Data("edited".utf8).write(to: draft.url, options: .atomic)
        try await store.reconcileSave(in: root, previous: before, savedURL: draft.url)
        var reloaded = try await store.load(root)
        XCTAssertEqual(reloaded.notes.first?.assignments, before.assignments)
        // A second rapid save can finish before the UI reloads its previous identity.
        try Data("newer".utf8).write(to: draft.url, options: .atomic)
        try await store.reconcileSave(in: root, previous: before, savedURL: draft.url)
        let renamed = root.appendingPathComponent("renamed.md")
        try manager.moveItem(at: draft.url, to: renamed)
        reloaded = try await QuickNotesStore().load(root)
        XCTAssertEqual(reloaded.notes.first?.assignments, before.assignments)
        try manager.removeItem(at: renamed)
        try Data("replacement".utf8).write(to: renamed)
        reloaded = try await store.load(root)
        XCTAssertEqual(reloaded.notes.first?.assignments, [])
    }
    func testTrashRejectsProjectNotesAndAssignedOriginals() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let projectDocs = root.appendingPathComponent("Projects/2026/unsorted/Example/docs")
        try manager.createDirectory(at: projectDocs, withIntermediateDirectories: true)
        let projectURL = projectDocs.appendingPathComponent("project.md")
        try Data("keep project note".utf8).write(to: projectURL)
        let store = QuickNotesStore()
        var projectNote = QuickNote(id: try await store.identity(of: projectURL), url: projectURL,
                                    modified: .distantPast, assignments: [])
        projectNote.projectName = "Example"
        await rejects { try await store.moveToTrash(projectNote, allowedRoots: [root]) }
        XCTAssertEqual(try Data(contentsOf: projectURL), Data("keep project note".utf8))

        let drafts = root.appendingPathComponent("Drafts")
        try manager.createDirectory(at: drafts, withIntermediateDirectories: false)
        let draftURL = drafts.appendingPathComponent("assigned.md")
        try Data("keep assigned original".utf8).write(to: draftURL)
        try await store.recordAssignment(in: drafts, source: draftURL, project: "Example", destination: projectURL)
        let assignedNote = QuickNote(id: try await store.identity(of: draftURL), url: draftURL,
                                     modified: .distantPast, assignments: [])
        await rejects { try await store.moveToTrash(assignedNote, allowedRoots: [drafts]) }
        XCTAssertEqual(try Data(contentsOf: draftURL), Data("keep assigned original".utf8))
    }
    func testMalformedUnsupportedAndLinkedHistoryIsPreserved() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let store = QuickNotesStore(), draft = try await store.create(in: root)
        let metadata = root.appendingPathComponent(".presscockpit-notes.json")
        for text in ["broken", "{\"version\":99,\"records\":{}}"] {
            try Data(text.utf8).write(to: metadata)
            let loaded = try await store.load(root)
            XCTAssertNotNil(loaded.historyIssue)
            XCTAssertEqual(loaded.notes.count, 1)
            await rejects { try await store.recordAssignment(in: root, source: draft.url, project: "Project", destination: draft.url) }
            XCTAssertEqual(try String(contentsOf: metadata, encoding: .utf8), text)
        }
        let other = root.appendingPathComponent("outside.json")
        try Data("{\"version\":1,\"records\":{}}".utf8).write(to: other)
        try manager.removeItem(at: metadata)
        try manager.createSymbolicLink(at: metadata, withDestinationURL: other)
        await rejects { try await store.recordAssignment(in: root, source: draft.url, project: "Project", destination: draft.url) }
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "{\"version\":1,\"records\":{}}")
    }
    func testPermissionFailureRetryAndEmptyDraftCleanupGuards() async throws {
        let root = try folder(); defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path); try? manager.removeItem(at: root) }
        let store = QuickNotesStore(), draft = try await store.create(in: root)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        await rejects { _ = try await store.create(in: root) }
        await rejects { try await store.recordAssignment(in: root, source: draft.url, project: "Project", destination: draft.url) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try await store.recordAssignment(in: root, source: draft.url, project: "Project", destination: draft.url)
        let other = try await store.create(in: root)
        try await store.discardEmptyDraft(other)
        XCTAssertFalse(manager.fileExists(atPath: other.url.path))
        try Data("keep".utf8).write(to: draft.url)
        try await store.discardEmptyDraft(draft)
        XCTAssertEqual(try Data(contentsOf: draft.url), Data("keep".utf8))
    }
    func testSaveAsAndExternalFilesDoNotInheritAssignment() async throws {
        let root = try folder(); defer { try? manager.removeItem(at: root) }
        let outside = try folder(); defer { try? manager.removeItem(at: outside) }
        let store = QuickNotesStore(), first = try await store.create(in: root)
        try await store.recordAssignment(in: root, source: first.url, project: "A", destination: outside)
        let loaded = try await store.load(root), other = try await store.create(in: root)
        try await store.reconcileSave(in: root, previous: loaded.notes.first, savedURL: other.url)
        let after = try await store.load(root)
        XCTAssertEqual(after.notes.first(where: { $0.url == other.url })?.assignments, [])
        let external = try await store.create(in: outside)
        try await store.recordAssignment(in: root, source: external.url, project: "B", destination: root)
        let externalList = try await store.load(outside)
        XCTAssertEqual(externalList.notes.first?.assignments, [])
    }
}
