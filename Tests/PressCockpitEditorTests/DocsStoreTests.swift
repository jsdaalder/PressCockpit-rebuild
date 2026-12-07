import XCTest
@testable import PressCockpitEditor

final class DocsStoreTests: XCTestCase, @unchecked Sendable {
    private func fixture() async throws -> (URL, URL, ProjectFolder) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-docs-\(UUID())")
            .resolvingSymlinksInPath()
        let year = root.appendingPathComponent("2026", isDirectory: true)
        let projectURL = year.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let board = try await ProjectStore().load(projectsRoot: root, year: 2026)
        return (root, year, try XCTUnwrap(board.projects.first))
    }

    func testLoadIsShallowDoesNotCreateInboxAndImportsArbitraryRegularFilesAsCopies() async throws {
        let (root, year, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("archive.odd-extension")
        try Data([0, 1, 2, 255]).write(to: source)
        let store = DocsStore()

        var collection = try await store.load(yearURL: year, projects: [])
        XCTAssertTrue(collection.unassigned.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: year.appendingPathComponent("unassigned_docs").path))

        let imported = try await store.importFile(source, into: year)
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: imported))
        XCTAssertEqual(imported.lastPathComponent, source.lastPathComponent)
        collection = try await store.load(yearURL: year, projects: [])
        XCTAssertEqual(collection.unassigned.map(\.name), ["archive.odd-extension"])

        do {
            _ = try await store.importFile(source, into: year)
            XCTFail("A same-name intake must not overwrite.")
        } catch { XCTAssertEqual((error as NSError).code, CocoaError.fileWriteFileExists.rawValue) }
    }

    func testRejectsDirectoriesAndLinksWithoutFollowingThem() async throws {
        let (root, year, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("folder")
        let target = root.appendingPathComponent("target.bin")
        let link = root.appendingPathComponent("link.bin")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = DocsStore()
        for invalid in [directory, link] {
            do { _ = try await store.importFile(invalid, into: year); XCTFail("Accepted \(invalid.lastPathComponent)") }
            catch { }
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "keep")
        XCTAssertFalse(FileManager.default.fileExists(atPath: year.appendingPathComponent("unassigned_docs").path))
    }

    func testAssignmentMovesIntoDocsAndReferenceFollowsProjectRename() async throws {
        let (root, year, project) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.dat")
        try Data("opaque document bytes".utf8).write(to: source)
        let store = DocsStore()
        let intake = try await store.importFile(source, into: year)
        let intakeState = try await store.load(yearURL: year, projects: [project])
        let item = try XCTUnwrap(intakeState.unassigned.first)

        let assigned = try await store.assign(item, to: project, in: year, keepBoth: false)
        XCTAssertEqual(assigned.resolvingSymlinksInPath().standardizedFileURL,
                       project.url.appendingPathComponent("docs/source.dat").resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: intake.path))
        XCTAssertEqual(try String(contentsOf: assigned, encoding: .utf8), "opaque document bytes")

        let renamed = year.appendingPathComponent("Renamed Project", isDirectory: true)
        try FileManager.default.moveItem(at: project.url, to: renamed)
        let board = try await ProjectStore().load(projectsRoot: root, year: 2026)
        let updatedProject = try XCTUnwrap(board.projects.first)
        XCTAssertEqual(updatedProject.id, project.id)
        let loaded = try await store.load(yearURL: year, projects: [updatedProject])
        XCTAssertEqual(loaded.assigned.map { $0.url.resolvingSymlinksInPath().standardizedFileURL },
                       [renamed.appendingPathComponent("docs/source.dat").resolvingSymlinksInPath().standardizedFileURL])
        XCTAssertTrue(loaded.unassigned.isEmpty)
    }

    func testMissingAssignedFileIsHiddenButReferenceRestoresWhenSameFileReturns() async throws {
        let (root, year, project) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.bin")
        try Data("bytes".utf8).write(to: source)
        let store = DocsStore()
        _ = try await store.importFile(source, into: year)
        let collection = try await store.load(yearURL: year, projects: [project])
        let assigned = try await store.assign(try XCTUnwrap(collection.unassigned.first), to: project,
                                              in: year, keepBoth: false)
        let parked = root.appendingPathComponent("parked.bin")
        try FileManager.default.moveItem(at: assigned, to: parked)
        let missing = try await store.load(yearURL: year, projects: [project])
        XCTAssertTrue(missing.assigned.isEmpty)
        try FileManager.default.moveItem(at: parked, to: assigned)
        let restored = try await store.load(yearURL: year, projects: [project])
        XCTAssertEqual(restored.assigned.count, 1)
    }

    func testLegacySingularAssignmentReferenceRemainsReadable() async throws {
        let (root, year, project) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("legacy.pdf")
        try Data("bytes".utf8).write(to: source)
        let store = DocsStore()
        _ = try await store.importFile(source, into: year)
        let collection = try await store.load(yearURL: year, projects: [project])
        let assigned = try await store.assign(try XCTUnwrap(collection.unassigned.first), to: project,
                                              in: year, keepBoth: false)
        let history = year.appendingPathComponent(".presscockpit-docs.json")
        let text = try String(contentsOf: history, encoding: .utf8)
        try text.replacingOccurrences(of: "docs/legacy.pdf", with: "doc/legacy.pdf")
            .write(to: history, atomically: true, encoding: .utf8)

        let loaded = try await store.load(yearURL: year, projects: [project])
        XCTAssertEqual(loaded.assigned.map(\.url), [assigned])
    }

    func testAssignmentRefusesUnusableDocDestinationAndUnwritableHistory() async throws {
        let (root, year, project) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocsStore()
        let source = root.appendingPathComponent("source.bin")
        try Data("bytes".utf8).write(to: source)
        _ = try await store.importFile(source, into: year)
        let loaded = try await store.load(yearURL: year, projects: [project])
        let item = try XCTUnwrap(loaded.unassigned.first)

        try Data("not a folder".utf8).write(to: project.url.appendingPathComponent("docs"))
        do { _ = try await store.assign(item, to: project, in: year, keepBoth: false); XCTFail("Accepted a file as doc folder") }
        catch { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("docs"))

        try FileManager.default.createDirectory(at: year.appendingPathComponent(".presscockpit-docs.json"),
                                                withIntermediateDirectories: false)
        do { _ = try await store.assign(item, to: project, in: year, keepBoth: false); XCTFail("Replaced invalid history") }
        catch { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
    }

    func testAssignmentCollisionCanCancelOrKeepBothWithoutOverwriting() async throws {
        let (root, year, project) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocsStore()
        let source = root.appendingPathComponent("report.pdf")
        try Data("incoming".utf8).write(to: source)
        _ = try await store.importFile(source, into: year)
        let collection = try await store.load(yearURL: year, projects: [project])
        let item = try XCTUnwrap(collection.unassigned.first)
        let doc = project.url.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: doc, withIntermediateDirectories: false)
        let existing = doc.appendingPathComponent("report.pdf")
        try Data("existing".utf8).write(to: existing)

        do { _ = try await store.assign(item, to: project, in: year, keepBoth: false); XCTFail("Expected collision") }
        catch { XCTAssertEqual((error as NSError).code, CocoaError.fileWriteFileExists.rawValue) }
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))

        let kept = try await store.assign(item, to: project, in: year, keepBoth: true)
        XCTAssertEqual(kept.lastPathComponent, "report (2).pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "incoming")
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.url.path))
    }

    func testLegacyFilesCanMoveToCanonicalInboxWithNonOverwritingSuffix() async throws {
        let (root, year, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let oldInbox = year.appendingPathComponent("unassigned_notes/unassigned_docs", isDirectory: true)
        let newInbox = year.appendingPathComponent("unassigned_docs", isDirectory: true)
        try FileManager.default.createDirectory(at: oldInbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newInbox, withIntermediateDirectories: true)
        let legacy = oldInbox.appendingPathComponent("scan.bin")
        try Data("old".utf8).write(to: legacy)
        try Data("new".utf8).write(to: newInbox.appendingPathComponent("scan.bin"))
        let store = DocsStore()
        let legacyItems = try await store.legacyFiles(in: year)
        let item = try XCTUnwrap(legacyItems.first)

        do { _ = try await store.moveLegacy(item, into: year, keepBoth: false); XCTFail("Overwrote canonical file") }
        catch { XCTAssertEqual((error as NSError).code, CocoaError.fileWriteFileExists.rawValue) }
        let moved = try await store.moveLegacy(item, into: year, keepBoth: true)
        XCTAssertEqual(moved.lastPathComponent, "scan (2).bin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try String(contentsOf: newInbox.appendingPathComponent("scan.bin"), encoding: .utf8), "new")
    }
}
