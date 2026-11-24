import AppKit
import Darwin
import XCTest
@testable import PressCockpitEditor

@MainActor
final class EditorPerformanceTests: XCTestCase {
    func testReleaseEditorEvidence() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PRESSCOCKPIT_MEASURE"] == "1",
                          "Opt-in measurement: PRESSCOCKPIT_MEASURE=1 scripts/swiftpm.sh test -c release --filter EditorPerformanceTests")
        _ = NSApplication.shared
        var report: [[String: Any]] = []
        func memory() -> Int {
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }
            XCTAssertEqual(result, KERN_SUCCESS)
            return Int(info.resident_size)
        }
        for size in [16 * 1024, 1024 * 1024] {
            let url = URL(fileURLWithPath: "/private/tmp/presscockpit-rebuild/fixtures/\(size).md")
            let data = try Data(contentsOf: url)
            XCTAssertEqual(data.count, size)
            var warmOpen: [Double] = []
            var paste: [Double] = []
            var typing: [Double] = []
            var scrolling: [Double] = []
            let peakBefore = memory()
            for cycle in 0..<20 {
                try autoreleasepool {
                    let start = ProcessInfo.processInfo.systemUptime
                    let document = MarkdownDocument()
                    try document.read(from: data, ofType: MarkdownDocument.markdownType)
                    document.makeWindowControllers()
                    document.windowForSheet?.contentView?.layoutSubtreeIfNeeded()
                    if cycle < 5 { warmOpen.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
                    let editor = document.textView!
                    editor.undoManager?.beginUndoGrouping()
                    let pasteStart = ProcessInfo.processInfo.systemUptime
                    editor.insertText(String(repeating: "Pasted text é.\n", count: 8192), replacementRange: editor.selectedRange())
                    document.windowForSheet?.contentView?.layoutSubtreeIfNeeded()
                    if cycle < 5 { paste.append((ProcessInfo.processInfo.systemUptime - pasteStart) * 1000) }
                    for _ in 0..<20 {
                        let typeStart = ProcessInfo.processInfo.systemUptime
                        editor.insertText("x", replacementRange: editor.selectedRange())
                        document.windowForSheet?.contentView?.layoutSubtreeIfNeeded()
                        if cycle < 5 { typing.append((ProcessInfo.processInfo.systemUptime - typeStart) * 1000) }
                    }
                    let scrollStart = ProcessInfo.processInfo.systemUptime
                    editor.scrollRangeToVisible(NSRange(location: editor.string.utf16.count, length: 0))
                    document.windowForSheet?.contentView?.layoutSubtreeIfNeeded()
                    if cycle < 5 { scrolling.append((ProcessInfo.processInfo.systemUptime - scrollStart) * 1000) }
                    editor.breakUndoCoalescing()
                    editor.undoManager?.endUndoGrouping()
                    document.close()
                }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            report.append(["bytes": size, "warm_open_and_layout_ms": warmOpen,
                           "paste_131072_bytes_and_layout_ms": paste,
                           "insert_and_layout_ms": typing,
                           "scroll_to_end_and_layout_ms": scrolling,
                           "harness_rss_before_bytes": peakBefore,
                           "harness_rss_after_20_cycles_bytes": memory()])
        }
        let json = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        print("EDITOR_PERFORMANCE_JSON=\(String(decoding: json, as: UTF8.self))")
    }
}
