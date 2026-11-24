import AppKit
import Darwin
import XCTest
@testable import PressCockpitEditor

@MainActor
final class WorkspacePerformanceTests: XCTestCase {
    func testReleaseBoardEvidence() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PRESSCOCKPIT_MEASURE"] == "1",
                          "Opt-in release measurement: PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release --filter WorkspacePerformanceTests")
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("presscockpit-board-measure-\(UUID())")
        defer { try? manager.removeItem(at: root) }
        let year = Calendar.current.component(.year, from: Date())
        var report: [[String: Any]] = []
        for count in [100, 1000] {
            let projectsRoot = root.appendingPathComponent(String(count))
            for number in 0..<count {
                try manager.createDirectory(at: projectsRoot.appendingPathComponent("\(year)/Project \(number)"),
                                            withIntermediateDirectories: true)
            }
            let store = ProjectStore()
            var scanTimes: [Double] = []
            var layoutTimes: [Double] = []
            for _ in 0..<5 {
                var start = ProcessInfo.processInfo.systemUptime
                let board = try await store.load(projectsRoot: projectsRoot, year: year)
                scanTimes.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                XCTAssertEqual(board.projects.count, count)
                let workspace = WorkspaceWindowController(draftsRoot: root.appendingPathComponent("isolated-drafts"))
                workspace.showPage(.projects)
                start = ProcessInfo.processInfo.systemUptime
                workspace.useProjectsRoot(projectsRoot, remember: false)
                while workspace.board == nil, ProcessInfo.processInfo.systemUptime - start < 30 {
                    try await Task.sleep(for: .milliseconds(1))
                }
                XCTAssertEqual(workspace.board?.projects.count, count)
                workspace.window?.contentView?.layoutSubtreeIfNeeded()
                layoutTimes.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                workspace.close()
            }
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            report.append(["project_folders": count, "scan_ms": scanTimes,
                           "scan_render_layout_ms": layoutTimes,
                           "harness_peak_rss_bytes": usage.ru_maxrss])
        }
        let json = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("WORKSPACE_PERFORMANCE_JSON=\(String(decoding: json, as: UTF8.self))")
    }
}
