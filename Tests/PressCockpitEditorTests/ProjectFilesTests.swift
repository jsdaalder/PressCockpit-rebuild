import XCTest
@testable import PressCockpitEditor

final class ProjectFilesTests: XCTestCase, @unchecked Sendable {
    func testBrowseActualHierarchyWithoutReadingOrFollowingLinks() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-files-test-\(UUID())").resolvingSymlinksInPath()
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        let directory = root.appendingPathComponent("\(year)/Project")
        let nested = directory.appendingPathComponent("research/interviews")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("# Readme".utf8).write(to: directory.appendingPathComponent("README.md"))
        try Data([0xff, 0xfe]).write(to: directory.appendingPathComponent("binary.pdf"))
        let note = nested.appendingPathComponent("interview.markdown")
        try Data("# Questions".utf8).write(to: note)
        let store = ProjectStore(), board = try await store.load(projectsRoot: root, year: year)
        let project = try XCTUnwrap(board.projects.first)
        var entries = try await store.files(in: project)
        XCTAssertEqual(entries.map(\.name), ["research", "binary.pdf", "README.md"])
        entries = try await store.files(in: project, directory: nested)
        XCTAssertEqual(entries.map(\.name), ["interview.markdown"])
        let actual = try await store.markdownFile(note, in: project)
        XCTAssertEqual(actual, note)
        try manager.createSymbolicLink(at: directory.appendingPathComponent("escape"), withDestinationURL: root)
        try manager.createSymbolicLink(at: directory.appendingPathComponent("linked.md"), withDestinationURL: note)
        entries = try await store.files(in: project)
        XCTAssertFalse(entries.contains { $0.name == "escape" || $0.name == "linked.md" })
        do { _ = try await store.files(in: project, directory: directory.appendingPathComponent("escape")); XCTFail("Followed a linked directory") } catch { }
        do { _ = try await store.files(in: project, directory: root); XCTFail("Left the project") } catch { }
        do { _ = try await store.markdownFile(directory.appendingPathComponent("linked.md"), in: project); XCTFail("Opened a linked note") } catch { }
        try manager.removeItem(at: nested)
        do { _ = try await store.files(in: project, directory: nested); XCTFail("Missing folder reported success") } catch { }
    }
}
