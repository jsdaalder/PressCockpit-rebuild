import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
private final class ProjectDrop: NSObject, NSDraggingInfo {
    var draggingSource: Any?
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) { }
    override nonisolated func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() { }
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) { }
}

@MainActor
final class ProjectDragTests: XCTestCase {
    func testLocalRowDragPersistsColumnAndRejectsExternalOrStaleSources() async throws {
        try await checkDrag(organised: false)
    }
    func testLocalRowDragMovesTheProjectBetweenCategoryFolders() async throws {
        try await checkDrag(organised: true)
    }
    private func checkDrag(organised: Bool) async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-drag-test-\(UUID())")
        let year = Calendar.current.component(.year, from: Date())
        try manager.createDirectory(at: root.appendingPathComponent("\(year)/Plain folder"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        if organised {
            let store = ProjectStore(), preview = try await store.load(projectsRoot: root, year: year)
            try await store.organise(preview)
        }
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
        workspace.showPage(.projects)
        workspace.useProjectsRoot(root, remember: false)
        defer { workspace.close() }
        for _ in 0..<100 where workspace.board == nil { try await Task.sleep(for: .milliseconds(10)) }
        func table(_ column: String, in view: NSView) -> NSTableView? {
            if let found = view as? NSTableView, found.identifier?.rawValue == column { return found }
            return view.subviews.compactMap { table(column, in: $0) }.first
        }
        let body = try XCTUnwrap(workspace.window?.contentView)
        let source = try XCTUnwrap(table("Unsorted", in: body))
        let target = try XCTUnwrap(table("Research", in: body))
        let drop = ProjectDrop()
        defer { drop.draggingPasteboard.releaseGlobally() }
        let writer = try XCTUnwrap(workspace.tableView(source, pasteboardWriterForRow: 0))
        XCTAssertTrue(drop.draggingPasteboard.writeObjects([writer]))
        XCTAssertEqual(workspace.tableView(target, validateDrop: drop, proposedRow: -1, proposedDropOperation: .on), [])
        drop.draggingSource = source
        source.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertNil(workspace.selectedProject, "Selecting a row to begin dragging must not open its folder")
        XCTAssertEqual(workspace.tableView(target, validateDrop: drop, proposedRow: -1, proposedDropOperation: .on), .move)
        XCTAssertTrue(workspace.tableView(target, acceptDrop: drop, row: -1, dropOperation: .on))
        for _ in 0..<100 where workspace.board?.projects.first?.column != .research { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(workspace.board?.projects.first?.column, .research)
        let location = organised ? "research/Plain folder" : "Plain folder"
        XCTAssertTrue(manager.fileExists(atPath: root.appendingPathComponent("\(year)/\(location)").path))
        if organised { XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("\(year)/unsorted/Plain folder").path)) }
        XCTAssertEqual(workspace.tableView(target, validateDrop: drop, proposedRow: -1, proposedDropOperation: .on), [], "Old table rows must be rejected after refresh")
        let reloaded = try await ProjectStore().load(projectsRoot: root, year: year)
        XCTAssertEqual(reloaded.projects.first?.column, .research)
    }
}
