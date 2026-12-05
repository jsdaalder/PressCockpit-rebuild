import AppKit

@MainActor
enum WorkspaceAppearance {
    static let orange = NSColor(srgbRed: 1, green: 0.341, blue: 0.145, alpha: 1)
    static let paper = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.141, green: 0.133, blue: 0.122, alpha: 1)
            : NSColor(srgbRed: 0.961, green: 0.945, blue: 0.929, alpha: 1)
    }
}

@MainActor
final class WorkspaceSurface: NSView {
    let color: NSColor
    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        updateColor()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }
    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = color.cgColor }
    }
}

@MainActor
final class WorkspaceNavigationButton: NSButton {
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 5, yRadius: 5).fill()
            WorkspaceAppearance.orange.setFill()
            NSRect(x: 5, y: 9, width: 3, height: max(0, bounds.height - 18)).fill()
        }
        super.draw(dirtyRect)
    }
}

@MainActor
final class ProjectCardCell: NSTableCellView {
    var isValidProjectDropTarget = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = NSTextField(wrappingLabelWithString: "")
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.maximumNumberOfLines = 3
        title.lineBreakMode = .byWordWrapping
        textField = title
        let folder = NSImageView(image: NSImage(systemSymbolName: "folder", accessibilityDescription: nil)!)
        folder.contentTintColor = .secondaryLabelColor
        for view in [folder, title] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            folder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            folder.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            folder.widthAnchor.constraint(equalToConstant: 16),
            folder.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            title.topAnchor.constraint(equalTo: folder.bottomAnchor, constant: 4),
            title.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 4), xRadius: 5, yRadius: 5)
        (isValidProjectDropTarget ? WorkspaceAppearance.orange.withAlphaComponent(0.15) : WorkspaceAppearance.paper).setFill()
        shape.fill()
        (isValidProjectDropTarget ? WorkspaceAppearance.orange : NSColor.separatorColor).setStroke()
        shape.lineWidth = 0.5
        shape.stroke()
        super.draw(dirtyRect)
    }
}

@MainActor
final class KanbanScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
}
