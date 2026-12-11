import AppKit

enum DocumentSaveState: Equatable {
    case untouched, protecting, saving, saved, modified
    case failed(String)

    var title: String {
        switch self {
        case .untouched: "Start typing · saves automatically"
        case .protecting: "Protecting draft…"
        case .saving: "Saving…"
        case .saved: "Saved"
        case .modified: "Modified · ⌘S to save"
        case .failed: "Could not save"
        }
    }
}

enum WorkspaceLoadState: Equatable {
    case loading(visibleCount: Int)
    case loaded(count: Int)
    case failed(String, visibleCount: Int)

    func title(for noun: String) -> String {
        switch self {
        case .loading(let count):
            count == 0 ? "Loading \(noun)…" : "\(count) \(noun) · still loading…"
        case .loaded(let count): "\(count) \(noun)"
        case .failed(let reason, let count):
            count == 0 ? reason : "\(reason) · \(count) \(noun) remain available"
        }
    }
}

@MainActor
enum WorkspaceComponents {
    enum ButtonRole { case primary, secondary, link }

    static func label(_ text: String, metadata: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = metadata ? WorkspaceAppearance.Typography.metadata : WorkspaceAppearance.Typography.body
        label.textColor = metadata ? .secondaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    static func button(_ title: String, role: ButtonRole = .secondary,
                       target: AnyObject? = nil, action: Selector? = nil) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.font = WorkspaceAppearance.Typography.body
        button.controlSize = .regular
        button.bezelStyle = .rounded
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: WorkspaceAppearance.Metrics.control).isActive = true
        if role == .primary {
            button.bezelColor = WorkspaceAppearance.orange
        } else if role == .link {
            button.isBordered = false
            button.contentTintColor = .linkColor
        }
        setTitle(title, on: button, role: role)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    static func setTitle(_ title: String, on button: NSButton, role: ButtonRole = .secondary) {
        button.title = title
        if role == .primary {
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: WorkspaceAppearance.brandForeground, .font: WorkspaceAppearance.Typography.body,
            ])
        }
    }

    static func tableLabel(_ text: String, metadata: Bool = false) -> NSTableCellView {
        let cell = NSTableCellView()
        let title = label(text, metadata: metadata)
        cell.textField = title
        title.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(title)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    static func stack(_ views: [NSView], vertical: Bool = false,
                      spacing: CGFloat = WorkspaceAppearance.Metrics.gap) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .leading : .centerY
        stack.spacing = spacing
        stack.distribution = .fill
        return stack
    }

    static func pin(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
        ])
    }
}

@MainActor
final class WorkspaceNoteRowView: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2),
                     xRadius: WorkspaceAppearance.Metrics.radius, yRadius: WorkspaceAppearance.Metrics.radius).fill()
    }
}

@MainActor
final class WorkspaceProjectRowView: NSTableRowView {
    private var card: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: WorkspaceAppearance.Metrics.small),
                     xRadius: WorkspaceAppearance.Metrics.radius, yRadius: WorkspaceAppearance.Metrics.radius)
    }
    override func drawBackground(in dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        card.fill()
        NSColor.separatorColor.setStroke()
        card.lineWidth = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 1 : 0.5
        card.stroke()
    }
    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        card.fill()
    }
}

@MainActor
final class WorkspaceDocumentHeader: NSView {
    let filename = NSTextField()
    let rename = WorkspaceComponents.button("Rename")
    let assign = WorkspaceComponents.button("Assign to project…")
    let project = WorkspaceComponents.button("Open project", role: .link)
    let retry = WorkspaceComponents.button("Retry Save")
    let saveAs = WorkspaceComponents.button("Save As…")
    private let newTitle = WorkspaceComponents.label("New note")
    private let status = WorkspaceComponents.label("", metadata: true)
    private let hint = WorkspaceComponents.label("", metadata: true)
    private let failure = WorkspaceComponents.label("", metadata: true)
    private let actions = NSStackView()
    private let recovery = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = NSUserInterfaceItemIdentifier("note-control-area")
        filename.identifier = NSUserInterfaceItemIdentifier("note-filename")
        rename.identifier = NSUserInterfaceItemIdentifier("rename-note")
        assign.identifier = NSUserInterfaceItemIdentifier("assign-note")
        filename.font = WorkspaceAppearance.Typography.item
        filename.isBezeled = false
        filename.drawsBackground = false
        filename.setAccessibilityLabel("Note filename")
        filename.heightAnchor.constraint(equalToConstant: WorkspaceAppearance.Metrics.control).isActive = true
        filename.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filename.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setAccessibilityLabel("Save status")
        newTitle.font = WorkspaceAppearance.Typography.item
        project.lineBreakMode = .byTruncatingMiddle
        project.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        failure.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let identity = WorkspaceComponents.stack([newTitle, filename, rename, status])
        for view in [assign, project, NSView()] { actions.addArrangedSubview(view) }
        for view in [failure, retry, saveAs] { recovery.addArrangedSubview(view) }
        actions.spacing = WorkspaceAppearance.Metrics.gap
        recovery.spacing = WorkspaceAppearance.Metrics.gap
        let lower = NSView()
        for view in [actions, recovery, hint] { WorkspaceComponents.pin(view, in: lower) }
        for view in [identity, lower] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
            view.heightAnchor.constraint(equalToConstant: WorkspaceAppearance.Metrics.control).isActive = true
        }
        identity.topAnchor.constraint(equalTo: topAnchor).isActive = true
        lower.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        heightAnchor.constraint(equalToConstant: WorkspaceAppearance.Metrics.documentHeader).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(filename name: String?, projectName: String?, state: DocumentSaveState) {
        let untouched = state == .untouched
        if filename.currentEditor() == nil { filename.stringValue = name ?? "" }
        filename.toolTip = name
        filename.isHidden = untouched
        filename.isEnabled = !untouched
        rename.isHidden = untouched
        rename.isEnabled = !untouched
        assign.isHidden = untouched
        assign.isEnabled = !untouched
        newTitle.isHidden = !untouched
        hint.stringValue = untouched ? state.title : ""
        hint.isHidden = !untouched
        status.stringValue = untouched ? "" : state.title
        status.textColor = .secondaryLabelColor
        actions.isHidden = untouched
        recovery.isHidden = true
        project.isHidden = projectName == nil
        project.title = projectName.map { "Open project · \($0)" } ?? "Open project"
        if case .failed(let reason) = state {
            status.textColor = .systemRed
            failure.stringValue = "\(reason) Text is still here."
            failure.toolTip = failure.stringValue
            actions.isHidden = true
            recovery.isHidden = false
        }
    }
}

@MainActor
final class WorkspaceFeedbackView: NSView {
    let label = WorkspaceComponents.label("", metadata: true)
    let action = WorkspaceComponents.button("Retry")
    private let progress = NSProgressIndicator()
    private let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        progress.style = .spinning
        progress.controlSize = .small
        progress.setAccessibilityLabel("Loading")
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Warning")
        icon.contentTintColor = .secondaryLabelColor
        label.setAccessibilityLabel("Collection status")
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = WorkspaceComponents.stack([progress, icon, label, NSView(), action])
        WorkspaceComponents.pin(row, in: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: WorkspaceAppearance.Metrics.control).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ state: WorkspaceLoadState, noun: String) {
        label.stringValue = state.title(for: noun)
        label.toolTip = label.stringValue
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Warning")
        icon.isHidden = true
        progress.isHidden = true
        progress.stopAnimation(nil)
        action.isHidden = true
        switch state {
        case .loading:
            progress.isHidden = false
            progress.startAnimation(nil)
        case .failed:
            icon.isHidden = false
            action.isHidden = false
        case .loaded: break
        }
    }

    func showActivity(_ message: String) {
        label.stringValue = message
        label.toolTip = message
        icon.isHidden = true
        progress.isHidden = false
        progress.startAnimation(nil)
        action.isHidden = true
        isHidden = false
    }

    func showMessage(_ message: String, isFailure: Bool) {
        label.stringValue = message
        label.toolTip = message
        progress.isHidden = true
        progress.stopAnimation(nil)
        icon.image = NSImage(systemSymbolName: isFailure ? "exclamationmark.triangle" : "checkmark.circle",
                             accessibilityDescription: isFailure ? "Warning" : "Completed")
        icon.isHidden = false
        action.isHidden = true
        isHidden = false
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
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func accessibilityDisplayOptionsChanged(_ notification: Notification) { updateColor() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }
    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = color.cgColor }
    }
}

@MainActor
final class ProjectCardCell: NSTableCellView {
    var isValidProjectDropTarget = false { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let title = NSTextField(wrappingLabelWithString: "")
        title.font = WorkspaceAppearance.Typography.item
        title.maximumNumberOfLines = 3
        title.lineBreakMode = .byWordWrapping
        textField = title
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceAppearance.Metrics.inset),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -WorkspaceAppearance.Metrics.inset),
            title.topAnchor.constraint(equalTo: topAnchor, constant: WorkspaceAppearance.Metrics.inset),
            title.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -WorkspaceAppearance.Metrics.inset)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        if isValidProjectDropTarget {
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 4), xRadius: WorkspaceAppearance.Metrics.radius, yRadius: WorkspaceAppearance.Metrics.radius)
            NSColor.keyboardFocusIndicatorColor.setStroke(); shape.lineWidth = 2; shape.stroke()
        }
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
