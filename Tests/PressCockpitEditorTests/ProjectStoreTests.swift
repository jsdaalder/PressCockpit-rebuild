import XCTest
@testable import PressCockpitEditor

final class ProjectStoreTests: XCTestCase, @unchecked Sendable {
    private let manager = FileManager.default
    private let year = Calendar.current.component(.year, from: Date())

    private func fixture() throws -> URL {
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-board-test-\(UUID())")
        try manager.createDirectory(at: root.appendingPathComponent("\(year)/Plain folder"), withIntermediateDirectories: true)
        return root
    }

    private func rejects(_ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await operation(); XCTFail("Expected a protected operation to fail", file: file, line: line) }
        catch { }
    }

    func testDiscoveryIsShallowAndSkipsHiddenFilesAndLinks() async throws {
        let root = try fixture()
        defer { try? manager.removeItem(at: root) }
        let folder = root.appendingPathComponent(String(year))
        try manager.createDirectory(at: folder.appendingPathComponent(".hidden"), withIntermediateDirectories: false)
        try manager.createDirectory(at: folder.appendingPathComponent("Plain folder/nested"), withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent("file.md"))
        try manager.createSymbolicLink(at: folder.appendingPathComponent("Linked project"), withDestinationURL: folder.appendingPathComponent("Plain folder"))
        try manager.createDirectory(at: root.appendingPathComponent(String(year - 1)), withIntermediateDirectories: false)
        let board = try await ProjectStore().load(projectsRoot: root, year: year)
        XCTAssertEqual(board.projects.map(\.name), ["Plain folder"])
        XCTAssertEqual(board.projects.first?.column, .unsorted)
        XCTAssertEqual(board.years, [year, year - 1])
        XCTAssertNil(board.metadataIssue)
        XCTAssertFalse(manager.fileExists(atPath: folder.appendingPathComponent(".presscockpit-board.json").path))
        await rejects { _ = try await ProjectStore().load(projectsRoot: root, year: self.year + 1) }
    }

    func testColumnsPersistAcrossRenameButNotReplacementOrYearMove() async throws {
        let root = try fixture()
        defer { try? manager.removeItem(at: root) }
        let store = ProjectStore()
        let initial = try await store.load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(initial.projects.first)
        for column in ProjectColumn.allCases {
            try await store.setColumn(column, for: project)
            let reloaded = try await ProjectStore().load(projectsRoot: root, year: year)
            XCTAssertEqual(reloaded.projects.first?.column, column)
            XCTAssertTrue(manager.fileExists(atPath: project.url.path))
        }
        let renamed = project.url.deletingLastPathComponent().appendingPathComponent("Renamed in Finder")
        try manager.moveItem(at: project.url, to: renamed)
        let afterRename = try await store.load(projectsRoot: root, year: year)
        XCTAssertEqual(afterRename.projects.first?.id, project.id)
        XCTAssertEqual(afterRename.projects.first?.column, .discarded)
        let previousYear = root.appendingPathComponent(String(year - 1))
        try manager.createDirectory(at: previousYear, withIntermediateDirectories: false)
        let moved = previousYear.appendingPathComponent(renamed.lastPathComponent)
        try manager.moveItem(at: renamed, to: moved)
        let otherYear = try await store.load(projectsRoot: root, year: year - 1)
        XCTAssertEqual(otherYear.projects.first?.column, .unsorted)
        try manager.moveItem(at: moved, to: renamed)
        let movedBack = try await store.load(projectsRoot: root, year: year)
        XCTAssertEqual(movedBack.projects.first?.column, .discarded)
        try manager.removeItem(at: renamed)
        try manager.createDirectory(at: project.url, withIntermediateDirectories: false)
        let replacement = try await store.load(projectsRoot: root, year: year)
        XCTAssertNotEqual(replacement.projects.first?.id, project.id)
        XCTAssertEqual(replacement.projects.first?.column, .unsorted)
        await rejects { try await store.setColumn(.done, for: project) }
        await rejects { _ = try await store.copyNote(Data("draft".utf8), named: "note.md", to: project) }
    }

    func testMalformedUnsupportedAndLinkedMetadataAreNeverOverwritten() async throws {
        let root = try fixture()
        defer { try? manager.removeItem(at: root) }
        let store = ProjectStore()
        let initial = try await store.load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(initial.projects.first)
        let metadata = initial.yearURL.appendingPathComponent(".presscockpit-board.json")
        for text in ["not JSON", "{\"version\":2,\"projects\":{}}", "{\"version\":1,\"projects\":{\"id\":\"unknown column\"}}"] {
            let bytes = Data(text.utf8)
            try bytes.write(to: metadata)
            let board = try await store.load(projectsRoot: root, year: year)
            XCTAssertNotNil(board.metadataIssue)
            XCTAssertEqual(board.projects.count, 1)
            await rejects { try await store.setColumn(.ideas, for: project) }
            XCTAssertEqual(try Data(contentsOf: metadata), bytes)
        }
        let original = root.appendingPathComponent("outside.json")
        try Data("{\"version\":1,\"projects\":{}}".utf8).write(to: original)
        try manager.removeItem(at: metadata)
        try manager.createSymbolicLink(at: metadata, withDestinationURL: original)
        await rejects { try await store.setColumn(.ideas, for: project) }
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "{\"version\":1,\"projects\":{}}")
    }

    func testCopyUsesSnapshotCreatesDocsAndDoesNotOverwriteCollisions() async throws {
        let root = try fixture()
        defer { try? manager.removeItem(at: root) }
        let store = ProjectStore()
        let board = try await store.load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(board.projects.first)
        let original = root.appendingPathComponent("original.md")
        let disk = Data("original on disk\r\n".utf8)
        let draft = Data("\u{FEFF}  current unsaved draft\r\n\r\n[[unknown]]  ".utf8)
        try disk.write(to: original)
        let empty = try await store.notes(in: project)
        XCTAssertEqual(empty, [])
        let first = try await store.copyNote(draft, named: original.lastPathComponent, to: project)
        let second = try await store.copyNote(Data("second".utf8), named: original.lastPathComponent, to: project)
        XCTAssertEqual(first.lastPathComponent, "original.md")
        XCTAssertEqual(second.lastPathComponent, "original 2.md")
        XCTAssertEqual(try Data(contentsOf: first), draft)
        XCTAssertEqual(try Data(contentsOf: second), Data("second".utf8))
        XCTAssertEqual(try Data(contentsOf: original), disk)
        let docs = first.deletingLastPathComponent()
        try Data("ignored".utf8).write(to: docs.appendingPathComponent("ignored.txt"))
        try manager.createDirectory(at: docs.appendingPathComponent("nested"), withIntermediateDirectories: false)
        try Data("nested".utf8).write(to: docs.appendingPathComponent("nested/note.md"))
        try manager.createSymbolicLink(at: docs.appendingPathComponent("linked.md"), withDestinationURL: original)
        let notes = try await store.notes(in: project)
        XCTAssertEqual(Set(notes), Set([first, second]))
        let visible = try await store.copyNote(draft, named: "../../.draft.md", to: project)
        XCTAssertEqual(visible.lastPathComponent, "draft.md")
        XCTAssertEqual(visible.deletingLastPathComponent(), docs)
        let longName = try await store.copyNote(draft, named: String(repeating: "é", count: 200) + ".md", to: project)
        XCTAssertLessThanOrEqual(longName.lastPathComponent.utf8.count, 240)
        XCTAssertEqual(try Data(contentsOf: longName), draft)
        XCTAssertFalse(try manager.contentsOfDirectory(atPath: docs.path).contains { $0.hasPrefix(".presscockpit-") })
    }

    func testCopyRejectsSymlinkAndFailedDestinationThenRetries() async throws {
        let root = try fixture()
        defer { try? manager.removeItem(at: root) }
        let store = ProjectStore()
        let board = try await store.load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(board.projects.first)
        let docs = project.url.appendingPathComponent("docs")
        let outside = root.appendingPathComponent("outside")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: docs, withDestinationURL: outside)
        await rejects { _ = try await store.copyNote(Data("draft".utf8), named: "note.md", to: project) }
        await rejects { _ = try await store.notes(in: project) }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: outside.path), [])
        try manager.removeItem(at: docs)
        try manager.createDirectory(at: docs, withIntermediateDirectories: false)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: docs.path)
        await rejects { _ = try await store.copyNote(Data("draft".utf8), named: "note.md", to: project) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs.path)
        let saved = try await store.copyNote(Data("retry".utf8), named: "note.md", to: project)
        XCTAssertEqual(try Data(contentsOf: saved), Data("retry".utf8))
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: board.yearURL.path)
        await rejects { try await store.setColumn(.research, for: project) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: board.yearURL.path)
        try await store.setColumn(.research, for: project)
        let retried = try await store.load(projectsRoot: root, year: year)
        XCTAssertEqual(retried.projects.first?.column, .research)
    }
}
