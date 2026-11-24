import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class ProjectCreationTests: XCTestCase {
    private let manager = FileManager.default
    private let year = Calendar.current.component(.year, from: Date())
    private func root() throws -> URL {
        _ = NSApplication.shared
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-create-\(UUID())")
        try manager.createDirectory(at: root.appendingPathComponent("\(year)/Existing project"), withIntermediateDirectories: true)
        return root
    }
    private func rejects(_ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await operation(); XCTFail("Expected creation to fail safely", file: file, line: line) } catch { }
    }
    private func noStaging(in year: URL) throws {
        XCTAssertFalse(try manager.contentsOfDirectory(atPath: year.path).contains { $0.hasPrefix(".presscockpit-new-") })
    }

    func testCreatesCompleteProjectAndReadableWordFileInSelectedYear() async throws {
        let root = try root(); defer { try? manager.removeItem(at: root) }
        let previous = year - 1
        try manager.createDirectory(at: root.appendingPathComponent(String(previous)), withIntermediateDirectories: false)
        let store = ProjectStore()
        let current = try await store.load(projectsRoot: root, year: year)
        try await store.setColumn(.research, for: current.projects[0])
        let metadata = current.yearURL.appendingPathComponent(".presscockpit-board.json")
        let before = try Data(contentsOf: metadata)
        let target = try await store.load(projectsRoot: root, year: previous)
        let project = try await store.createProject(named: "  Council Café & Budget  ", in: target)
        XCTAssertEqual(project.name, "Council Café & Budget")
        XCTAssertEqual(project.column, .unsorted)
        XCTAssertEqual(project.url.deletingLastPathComponent().standardizedFileURL, target.yearURL.standardizedFileURL)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: project.url.path)), ["readme.md", "Council Café & Budget.docx", "docs"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: project.url.appendingPathComponent("docs").path), [])
        XCTAssertEqual(try String(contentsOf: project.url.appendingPathComponent("readme.md"), encoding: .utf8), "# Council Café & Budget\n\n")
        let wordURL = project.url.appendingPathComponent("Council Café & Budget.docx")
        XCTAssertTrue(try Data(contentsOf: wordURL).starts(with: [0x50, 0x4b]))
        let word = try NSAttributedString(url: wordURL, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        XCTAssertEqual(word.string.trimmingCharacters(in: .whitespacesAndNewlines), project.name)
        let reloaded = try await ProjectStore().load(projectsRoot: root, year: previous)
        XCTAssertEqual(reloaded.projects.first?.id, project.id)
        XCTAssertEqual(reloaded.projects.first?.column, .unsorted)
        XCTAssertEqual(try Data(contentsOf: metadata), before)
        XCTAssertFalse(manager.fileExists(atPath: target.yearURL.appendingPathComponent(".presscockpit-board.json").path))
        try noStaging(in: target.yearURL)
    }

    func testInvalidNamesCannotCreateHiddenOrEscapingProjects() async throws {
        let root = try root(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), board = try await store.load(projectsRoot: root, year: year)
        let before = try manager.contentsOfDirectory(atPath: board.yearURL.path)
        for name in ["", "   ", ".", "..", ".hidden", "../escape", "a/b", "a\\b", "a:b", "a\nb", "a\u{0}b", String(repeating: "é", count: 120)] {
            await rejects { _ = try await store.createProject(named: name, in: board) }
        }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: board.yearURL.path), before)
        XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("escape").path))
        try noStaging(in: board.yearURL)
    }

    func testCollisionsPreserveFoldersFilesLinksAndCleanPreparedProject() async throws {
        let root = try root(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), board = try await store.load(projectsRoot: root, year: year)
        let keeper = board.yearURL.appendingPathComponent("Existing project/keep.txt")
        try Data("keep folder contents".utf8).write(to: keeper)
        let file = board.yearURL.appendingPathComponent("Existing file")
        try Data("keep file".utf8).write(to: file)
        let outside = root.appendingPathComponent("outside")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: board.yearURL.appendingPathComponent("Existing link"), withDestinationURL: outside)
        for name in ["Existing project", "Existing file", "Existing link"] {
            do { _ = try await store.createProject(named: name, in: board); XCTFail("Must not replace an existing path") }
            catch { XCTAssertTrue(error.localizedDescription.contains("already exists")) }
            try noStaging(in: board.yearURL)
        }
        XCTAssertEqual(try String(contentsOf: keeper, encoding: .utf8), "keep folder contents")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep file")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: outside.path), [])
        let created = try await store.createProject(named: "Café", in: board)
        await rejects { _ = try await store.createProject(named: "Cafe\u{301}", in: board) }
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: created.url.path)), ["readme.md", "Café.docx", "docs"])
        try noStaging(in: board.yearURL)
    }

    func testPermissionFailureCanRetryAndChangedOrLinkedYearCannotBeWritten() async throws {
        let root = try root(); defer { try? manager.removeItem(at: root) }
        let store = ProjectStore(), board = try await store.load(projectsRoot: root, year: year)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: board.yearURL.path)
        await rejects { _ = try await store.createProject(named: "Retry", in: board) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: board.yearURL.path)
        _ = try await store.createProject(named: "Retry", in: board)
        try noStaging(in: board.yearURL)
        let archived = root.appendingPathComponent("saved-year")
        try manager.moveItem(at: board.yearURL, to: archived)
        await rejects { _ = try await store.createProject(named: "Missing year", in: board) }
        XCTAssertFalse(manager.fileExists(atPath: board.yearURL.path))
        let outside = root.appendingPathComponent("outside")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: board.yearURL, withDestinationURL: outside)
        await rejects { _ = try await store.createProject(named: "Linked year", in: board) }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: outside.path), [])
        try manager.removeItem(at: board.yearURL)
        try manager.createDirectory(at: board.yearURL, withIntermediateDirectories: false)
        await rejects { _ = try await store.createProject(named: "Replaced year", in: board) }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: board.yearURL.path), [])
    }

    func testConcurrentCreationPublishesOnlyOneCompleteProject() async throws {
        let root = try root(); defer { try? manager.removeItem(at: root) }
        let board = try await ProjectStore().load(projectsRoot: root, year: year)
        func attempt(_ store: ProjectStore) async -> Bool {
            do { _ = try await store.createProject(named: "Concurrent", in: board); return true } catch { return false }
        }
        async let first = attempt(ProjectStore())
        async let second = attempt(ProjectStore())
        let results = await [first, second]
        XCTAssertEqual(results.filter { $0 }.count, 1)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: board.yearURL.appendingPathComponent("Concurrent").path)), ["readme.md", "Concurrent.docx", "docs"])
        try noStaging(in: board.yearURL)
    }
}
