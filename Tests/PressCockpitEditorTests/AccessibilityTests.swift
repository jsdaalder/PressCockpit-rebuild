import AppKit
import XCTest
@testable import PressCockpitEditor

@MainActor
final class AccessibilityTests: XCTestCase {
    private func find<T: NSView>(_ type: T.Type, label: String, in view: NSView) -> T? {
        if let match = view as? T, match.accessibilityLabel() == label { return match }
        return view.subviews.compactMap { find(type, label: label, in: $0) }.first
    }

    func testQuickNotesKeyboardSearchAndControlLabels() async throws {
        _ = NSApplication.shared
        let suite = "PressCockpit.Accessibility.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        preferences.set(true, forKey: "quickNotesListHidden")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("presscockpit-accessibility-\(UUID())")
        let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("drafts"), preferences: preferences)
        defer {
            workspace.close()
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        workspace.present()
        try await Task.sleep(for: .milliseconds(30))
        workspace.focusNoteSearch()
        let window = try XCTUnwrap(workspace.window)
        let body = try XCTUnwrap(window.contentView)
        let search = try XCTUnwrap(find(NSSearchField.self, label: "Search Quick Notes by filename or folder", in: body))
        let list = try XCTUnwrap(find(NSTableView.self, label: "Quick Notes list", in: body))
        let filter = try XCTUnwrap(find(NSSegmentedControl.self, label: "Quick Notes list filter", in: body))
        let split = try XCTUnwrap(find(NSSplitView.self, label: "Quick Notes list and editor", in: body))
        _ = try XCTUnwrap(find(NSButton.self, label: "More Quick Notes actions", in: body))

        XCTAssertEqual(workspace.page, .notes)
        XCTAssertTrue(search.currentEditor() === window.firstResponder)
        XCTAssertGreaterThan(split.arrangedSubviews.first?.frame.width ?? 0, 0)
        XCTAssertEqual(list.accessibilityLabel(), "Quick Notes list")
        XCTAssertEqual(filter.accessibilityLabel(), "Quick Notes list filter")
    }

    func testFindNotesMenuUsesCommandFAndProjectsColumnsHaveALabel() throws {
        _ = NSApplication.shared
        makeMenus()
        let editMenu = try XCTUnwrap(NSApp.mainMenu?.items.first { $0.title == "Edit" }?.submenu)
        let findNotes = try XCTUnwrap(editMenu.items.first { $0.title == "Find Notes" })
        XCTAssertEqual(findNotes.keyEquivalent, "f")
        XCTAssertEqual(findNotes.keyEquivalentModifierMask, .command)

        let suite = "PressCockpit.Accessibility.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        let workspace = WorkspaceWindowController(draftsRoot: FileManager.default.temporaryDirectory
            .appendingPathComponent("presscockpit-accessibility-\(UUID())/drafts"), preferences: preferences)
        defer {
            workspace.close()
            preferences.removePersistentDomain(forName: suite)
        }
        workspace.showPage(.projects)
        let columns = try XCTUnwrap(find(NSPopUpButton.self, label: "Visible project columns", in: workspace.window!.contentView!))
        XCTAssertEqual(columns.accessibilityLabel(), "Visible project columns")
    }
}
