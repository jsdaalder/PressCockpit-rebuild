import AppKit

@MainActor
enum WorkspaceAppearance {
    static let orange = NSColor(srgbRed: 1, green: 87.0 / 255, blue: 37.0 / 255, alpha: 1)
    static let paper = NSColor(name: nil) { appearance in
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            return .windowBackgroundColor
        }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 36.0 / 255, green: 34.0 / 255, blue: 31.0 / 255, alpha: 1)
            : NSColor(srgbRed: 245.0 / 255, green: 241.0 / 255, blue: 237.0 / 255, alpha: 1)
    }
    static let brandForeground = NSColor(srgbRed: 0.13, green: 0.07, blue: 0.04, alpha: 1)

    // Shared roles adapt to appearance and accessibility settings; system controls retain the user's accent.
    @MainActor enum Typography {
        static let heading = NSFont.systemFont(ofSize: 22, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        static let item = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        static let metadata = NSFont.systemFont(ofSize: 12)
        static let caption = NSFont.systemFont(ofSize: 11)
        static let editor = NSFont.systemFont(ofSize: 18)
    }

    enum Metrics {
        static let small: CGFloat = 4
        static let gap: CGFloat = 8
        static let inset: CGFloat = 12
        static let section: CGFloat = 16
        static let page: CGFloat = 24
        static let control: CGFloat = 28
        static let documentHeader: CGFloat = 64
        static let noteRow: CGFloat = 58
        static let fileRow: CGFloat = 44
        static let card: CGFloat = 80
        static let radius: CGFloat = 6
    }
}
