import AppKit
import UniformTypeIdentifiers

@MainActor
private final class CloseDecision: NSObject {
    let completion: (Bool) -> Void
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }
    @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        completion(shouldClose)
    }
}

@MainActor
final class ProjectCardTableView: NSTableView {
    var isValidProjectDropTarget = false {
        didSet {
            guard oldValue != isValidProjectDropTarget else { return }
            backgroundColor = isValidProjectDropTarget ? WorkspaceAppearance.orange.withAlphaComponent(0.10) : .clear
            reloadData()
        }
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), selectedRow >= 0,
           let action {
            _ = NSApp.sendAction(action, to: target, from: self)
        } else {
            super.keyDown(with: event)
        }
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        isValidProjectDropTarget = false
    }
}

@MainActor
final class WorkspaceWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate, NSSplitViewDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSMenuItemValidation {
    enum Page { case notes, projects, docs }
    private static let projectDrag = NSPasteboard.PasteboardType("nl.presscockpit.project")
    let draftsRoot: URL
    private let previousDraftsRoot: URL?
    private let store = ProjectStore()
    private let notesStore = QuickNotesStore()
    private let preferences: UserDefaults
    private var hiddenColumns: Set<ProjectColumn>
    private(set) var page: Page = .notes
    private(set) var board: ProjectBoard?
    private(set) var selectedProject: ProjectFolder?
    private(set) var noteURLs: [URL] = []
    private var displayedNoteURLs: [URL] = []
    private(set) var quickNotes: [QuickNote] = []
    private var notesTreeOverride: URL?
    private var sourceProject: ProjectFolder?
    private var activeQuickEntry: QuickNote?
    private var savingQuickEntry: QuickNote?
    private var root: URL?
    private var year = Calendar.current.component(.year, from: Date())
    private var currentDirectory: URL?
    private var files: [ProjectFile] = []
    private var historyIssue: String?
    private var loadTask: Task<Void, Never>?
    private var notesTask: Task<Void, Never>?
    private var filesTask: Task<Void, Never>?
    private var loadGeneration = 0
    private let folderObserver = ProjectFolderObserver()
    private var observationGeneration = 0
    private var observationIssue: String?
    private var isObservingProjects = false
    private var notesGeneration = 0
    private var filesGeneration = 0
    private var closeDecision: CloseDecision?
    private var isOpening = false
    private var isSwitchingDocument = false
    private weak var newCapture: MarkdownDocument?
    private var isUntouchedCapture: Bool {
        guard let note = activeNote else { return false }
        return note === newCapture && !note.hasTextEdits && !note.isDocumentEdited
    }
    private var pendingFilename: String?
    private var isCopying = false
    private var isCreatingProject = false
    private var isOrganising = false
    private var isProjectChangeInProgress = false
    private enum ProjectChangeKind: Equatable { case move, rename }
    private struct ProjectChange {
        let yearID: String
        let kind: ProjectChangeKind
        var before: ProjectFolder
        var after: ProjectFolder
        var isUndone = false
    }
    private var projectChange: ProjectChange?
    private var pendingProjectMoveFeedback: String?
    private var offerOrganisation = false
    private var organisationIssue: String?
    private var pendingProjectName = ""
    private var isRendering = false
    private let message = NSTextField(wrappingLabelWithString: "")
    private let projectMoveUndoButton = NSButton(title: "Undo move", target: nil, action: nil)
    private let notesPage = NSView(), projectsPage = NSView()
    private let docsPage = NSView()
    private let shell = NSSplitViewController()
    private let navigation = NSTableView()
    private let toolbar = NSToolbar(identifier: "PressCockpitWorkspace")
    private let documentHeader = WorkspaceDocumentHeader()
    private var copyButton: NSButton { documentHeader.assign }
    private var returnButton: NSButton { documentHeader.project }
    private var filenameField: NSTextField { documentHeader.filename }
    private var renameButton: NSButton { documentHeader.rename }
    private let notesScope = WorkspaceComponents.label("Notes", metadata: true)
    private let notesFeedback = WorkspaceFeedbackView()
    private let projectsFeedback = WorkspaceFeedbackView()
    private var notesLoadingRoot: URL?
    private var notesLoadState: WorkspaceLoadState = .loaded(count: 0)
    private var projectsLoadState: WorkspaceLoadState = .loaded(count: 0)
    private var docsController: DocsPageController!
    private let notesSplitView = NSSplitView()
    private var noteListIsVisible = true
    private var noteListWidth: CGFloat = 280
    private var isRestoringNoteLayout = true
    private let breadcrumb = NSTextField(labelWithString: "Quick Notes")
    private let pathControl = NSPathControl()
    private let changeLocationButton = NSButton(title: "Change location…", target: nil, action: nil)
    private let projectsHeading = NSTextField(labelWithString: "Projects")
    private let projectsSubtitle = NSTextField(labelWithString: "Choose a Projects folder to get started")
    private let boardActions = NSStackView()
    private struct ProjectLocation: Equatable {
        let root: URL
        let year: Int
        let yearID: String
        let project: ProjectFolder?
        let directory: URL?
    }
    private struct WorkspaceVisit {
        let page: Page
        let noteURL: URL?
        var noteIdentity: String?
        let isFreshCapture: Bool
        let projectHistoryIndex: Int?
        let docsItemID: String?
        var noteProject: ProjectFolder? = nil
    }
    private var projectHistory: [ProjectLocation] = []
    private var projectHistoryIndex = -1
    private var isNavigatingProjects = false
    private var workspaceHistory: [WorkspaceVisit] = []
    private var workspaceHistoryIndex = -1
    private var isNavigatingWorkspace = false
    private var activeNoteIdentity: String?
    private var locationGeneration = 0
    var canGoBack: Bool {
        (workspaceHistoryIndex > 0)
            && !isNavigatingWorkspace && !isNavigatingProjects
    }
    var canGoForward: Bool {
        (workspaceHistoryIndex + 1 < workspaceHistory.count)
            && !isNavigatingWorkspace && !isNavigatingProjects
    }
    private func projectChangeIsApplicable(redo: Bool) -> Bool {
        guard let change = projectChange, change.isUndone == redo,
              board?.yearID == change.yearID,
              let current = board?.projects.first(where: { $0.id == (redo ? change.before.id : change.after.id) }) else { return false }
        let expected = redo ? change.before : change.after
        return current.name == expected.name && current.column == expected.column
    }
    var canUndoProjectChange: Bool {
        page == .projects && !isProjectChangeInProgress && projectChangeIsApplicable(redo: false)
    }
    var projectStatusMessage: String { message.stringValue }
    var showsProjectMoveUndo: Bool { !projectMoveUndoButton.isHidden }
    var canRedoProjectChange: Bool {
        page == .projects && !isProjectChangeInProgress && projectChangeIsApplicable(redo: true)
    }
    private var canUndoProjectMove: Bool { projectChange?.kind == .move && canUndoProjectChange }
    var canUndoActiveNote: Bool { activeNote?.undoManager?.canUndo ?? false }
    var canRedoActiveNote: Bool { activeNote?.undoManager?.canRedo ?? false }
    var displayedPath: URL? { pathControl.url }
    private let newButton = NSButton(title: "New note", target: nil, action: nil)
    private let noteSearchField = NSSearchField()
    private let noteListEmptyState = NSTextField(labelWithString: "")
    private let notesTable = NSTableView()
    private let editorContainer = NSView()
    private let yearPicker = NSPopUpButton()
    private let columnsMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let categorySettingsButton = NSButton(title: "Categories…", target: nil, action: nil)
    private let newProjectButton = NSButton(title: "New project…", target: nil, action: nil)
    private let organiseButton = NSButton(title: "Organise folders…", target: nil, action: nil)
    private let boardColumns = NSStackView(), boardScroll = KanbanScrollView()
    private var columnWidths: [NSLayoutConstraint] = []
    private let columnPicker = NSPopUpButton()
    private let renameProjectButton = NSButton(title: "Rename…", target: nil, action: nil)
    private let finderButton = NSButton(title: "Open in Finder", target: nil, action: nil)
    private let projectContext = NSStackView(), folderToolbar = NSStackView()
    private let folderLabel = NSTextField(labelWithString: "")
    private let upButton = NSButton(title: "Up", target: nil, action: nil)
    private let filesTable = NSTableView(), filesScroll = NSScrollView()
    private var projectTables: [NSTableView: [ProjectFolder]] = [:]
    var activeNote: MarkdownDocument? { document as? MarkdownDocument }
    init(draftsRoot requestedDraftsRoot: URL? = nil,
         preferences: UserDefaults = .standard) {
        let fileManager = FileManager.default
        let cloudStorage = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let mounts = (try? fileManager.contentsOfDirectory(
            at: cloudStorage, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let driveMounts = mounts
            .filter { $0.lastPathComponent.hasPrefix("GoogleDrive-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let preferredMount = preferences.string(forKey: "projectsRoot").flatMap { projectPath in
            driveMounts.first { projectPath.hasPrefix($0.path + "/") }
        }
        let driveMount = preferredMount ?? driveMounts.first(where: {
            fileManager.fileExists(atPath: $0.appendingPathComponent("My Drive/coding_projects/Projects/2026").path)
        }) ?? driveMounts.first ?? cloudStorage.appendingPathComponent("GoogleDrive", isDirectory: true)
        let driveNotes = driveMount.appendingPathComponent(
            "My Drive/coding_projects/Projects/2026/unassigned_notes", isDirectory: true)
        self.draftsRoot = (requestedDraftsRoot ?? driveNotes).standardizedFileURL
        self.previousDraftsRoot = requestedDraftsRoot == nil
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/PressCockpit Rebuild/Drafts").standardizedFileURL
            : nil
        self.preferences = preferences
        self.docsController = DocsPageController(preferences: preferences)
        noteListIsVisible = !preferences.bool(forKey: "quickNotesListHidden")
        if preferences.double(forKey: "quickNotesListWidth") > 0 {
            noteListWidth = CGFloat(preferences.double(forKey: "quickNotesListWidth"))
        }
        hiddenColumns = Set((preferences.stringArray(forKey: "hiddenProjectColumns") ?? []).compactMap { ProjectColumn(folderName: $0) })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1380, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "PressCockpit"
        window.minSize = NSSize(width: 1080, height: 640)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()
        window.setFrameAutosaveName("PressCockpitTwoPages")
        super.init(window: window)
        docsController.onVisitChanged = { [weak self] in self?.recordWorkspaceVisit() }
        buildInterface()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.contentView?.layoutSubtreeIfNeeded()
            self.notesSplitView.setPosition(self.noteListIsVisible ? self.noteListWidth : 0, ofDividerAt: 0)
            self.isRestoringNoteLayout = false
        }
        NotificationCenter.default.addObserver(self, selector: #selector(workspaceClosed),
            name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(reconcileFinder),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func windowTitle(forDocumentDisplayName name: String) -> String {
        switch page {
        case .notes: return isUntouchedCapture ? "New note" : name
        case .projects: return selectedProject?.name ?? "Projects · \(year)"
        case .docs: return "Docs · \(year)"
        }
    }
    private func selectNavigationRow() {
        let rendering = isRendering; isRendering = true
        navigation.selectRowIndexes(IndexSet(integer: page == .projects ? 0 : (page == .notes ? 1 : 2)), byExtendingSelection: false)
        isRendering = rendering
    }
    private func updateDocumentHeader() {
        let context = activeNoteProjectContext()
        documentHeader.update(filename: pendingFilename ?? activeNote?.fileURL?.lastPathComponent,
                              projectName: context?.0.name,
                              state: isUntouchedCapture ? .untouched : (activeNote?.saveState ?? .untouched))
        copyButton.isEnabled = activeNote != nil && !isUntouchedCapture && !isCopying && !isOpening
        filenameField.isEnabled = activeNote != nil && !isUntouchedCapture && !isOpening
        renameButton.isEnabled = filenameField.isEnabled
        returnButton.toolTip = context?.0.url.path
        notesScope.stringValue = "Notes waiting for assignment · \(year)"
    }
    private func button(_ title: String, _ action: Selector) -> NSButton {
        WorkspaceComponents.button(title, target: self, action: action)
    }
    private func stack(_ views: [NSView], vertical: Bool = false) -> NSStackView {
        let result = NSStackView(views: views)
        result.orientation = vertical ? .vertical : .horizontal
        result.alignment = vertical ? .leading : .centerY
        result.spacing = WorkspaceAppearance.Metrics.gap
        result.distribution = .fill
        return result
    }
    private func fillWidths(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
    private func pin(_ view: NSView, in parent: NSView, inset: CGFloat = 0) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
            view.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
        ])
    }
    private func configure(_ table: NSTableView, label: String, rowHeight: CGFloat) {
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier(label)))
        table.headerView = nil
        table.rowHeight = rowHeight
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(label)
    }
    private func scroll(_ table: NSTableView) -> NSScrollView {
        let view = NSScrollView()
        view.documentView = table
        view.hasVerticalScroller = true
        view.autohidesScrollers = true
        return view
    }
    private func buildInterface() {
        window?.contentViewController = shell
        window?.toolbarStyle = .unified
        let sidebar = NSViewController()
        let material = NSVisualEffectView()
        material.material = .sidebar; material.blendingMode = .behindWindow
        sidebar.view = material
        configure(navigation, label: "Main pages", rowHeight: 36)
        navigation.style = .sourceList
        navigation.backgroundColor = .clear
        let brand = WorkspaceComponents.label("PressCockpit")
        brand.font = WorkspaceAppearance.Typography.item
        let navScroll = scroll(navigation); navScroll.drawsBackground = false
        let nav = stack([brand, navScroll], vertical: true)
        nav.spacing = WorkspaceAppearance.Metrics.section
        fillWidths(nav)
        pin(nav, in: material, inset: WorkspaceAppearance.Metrics.inset)
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 150; sidebarItem.maximumThickness = 260
        sidebarItem.canCollapse = true
        shell.addSplitViewItem(sidebarItem)
        let pages = NSView()
        pin(notesPage, in: pages); pin(projectsPage, in: pages); pin(docsPage, in: pages)
        pin(docsController.view, in: docsPage)
        let pageContainer = NSView()
        pin(pages, in: pageContainer, inset: WorkspaceAppearance.Metrics.page)
        pathControl.pathStyle = .standard; pathControl.isEditable = false
        pathControl.target = self; pathControl.action = #selector(pathClicked)
        pathControl.setAccessibilityLabel("Current folder path")
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        changeLocationButton.target = self; changeLocationButton.action = #selector(chooseRoot)
        let footer = stack([pathControl, changeLocationButton])
        footer.heightAnchor.constraint(equalToConstant: 40).isActive = true
        message.font = WorkspaceAppearance.Typography.metadata
        message.textColor = .secondaryLabelColor
        message.setAccessibilityLabel("Workspace status")
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let statusContainer = NSView(); pin(message, in: statusContainer, inset: WorkspaceAppearance.Metrics.gap)
        let right = stack([pageContainer, statusContainer, footer], vertical: true)
        right.spacing = 0; fillWidths(right)
        let contentRoot = WorkspaceSurface(WorkspaceAppearance.paper)
        let brandRule = WorkspaceSurface(WorkspaceAppearance.orange)
        let content = NSViewController(); content.view = contentRoot
        right.translatesAutoresizingMaskIntoConstraints = false
        brandRule.translatesAutoresizingMaskIntoConstraints = false
        contentRoot.addSubview(right)
        contentRoot.addSubview(brandRule)
        NSLayoutConstraint.activate([
            brandRule.leadingAnchor.constraint(equalTo: contentRoot.leadingAnchor),
            brandRule.trailingAnchor.constraint(equalTo: contentRoot.trailingAnchor),
            brandRule.topAnchor.constraint(equalTo: contentRoot.topAnchor),
            brandRule.heightAnchor.constraint(equalToConstant: 2),
            right.leadingAnchor.constraint(equalTo: contentRoot.leadingAnchor),
            right.trailingAnchor.constraint(equalTo: contentRoot.trailingAnchor),
            right.topAnchor.constraint(equalTo: brandRule.bottomAnchor),
            right.bottomAnchor.constraint(equalTo: contentRoot.bottomAnchor),
        ])
        shell.addSplitViewItem(NSSplitViewItem(viewController: content))
        shell.splitView.setPosition(180, ofDividerAt: 0)
        toolbar.delegate = self; toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly; toolbar.sizeMode = .small
        window?.toolbar = toolbar
        for control in [newButton, newProjectButton, changeLocationButton, organiseButton,
                        categorySettingsButton, renameProjectButton, finderButton, upButton,
                        projectMoveUndoButton, yearPicker, columnPicker, columnsMenu] {
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: WorkspaceAppearance.Metrics.control).isActive = true
        }
        for control in [newButton, newProjectButton] {
            control.bezelStyle = .rounded; control.bezelColor = WorkspaceAppearance.orange
            WorkspaceComponents.setTitle(control.title, on: control, role: .primary)
        }
        newButton.target = self; newButton.action = #selector(newNote)
        newProjectButton.target = self; newProjectButton.action = #selector(newProjectClicked)
        noteSearchField.placeholderString = "Search notes waiting for assignment"
        noteSearchField.setAccessibilityLabel("Search pending Quick Notes by filename or folder")
        noteSearchField.target = self; noteSearchField.action = #selector(searchNotesChanged)
        noteSearchField.delegate = self
        configure(notesTable, label: "Quick Notes list", rowHeight: WorkspaceAppearance.Metrics.noteRow)
        let noteListContent = NSView(); pin(scroll(notesTable), in: noteListContent)
        noteListEmptyState.alignment = .center; noteListEmptyState.textColor = .secondaryLabelColor
        noteListEmptyState.font = WorkspaceAppearance.Typography.body
        noteListEmptyState.isHidden = true; noteListEmptyState.translatesAutoresizingMaskIntoConstraints = false
        noteListContent.addSubview(noteListEmptyState)
        NSLayoutConstraint.activate([
            noteListEmptyState.centerXAnchor.constraint(equalTo: noteListContent.centerXAnchor),
            noteListEmptyState.centerYAnchor.constraint(equalTo: noteListContent.centerYAnchor),
            noteListEmptyState.leadingAnchor.constraint(greaterThanOrEqualTo: noteListContent.leadingAnchor, constant: 12),
            noteListEmptyState.trailingAnchor.constraint(lessThanOrEqualTo: noteListContent.trailingAnchor, constant: -12)
        ])
        notesFeedback.action.target = self; notesFeedback.action.action = #selector(refreshNotesClicked)
        let list = stack([notesScope, noteSearchField, notesFeedback, noteListContent], vertical: true)
        fillWidths(list)
        copyButton.target = self; copyButton.action = #selector(copyCurrentNote)
        returnButton.target = self; returnButton.action = #selector(returnToProject)
        filenameField.delegate = self; filenameField.target = self; filenameField.action = #selector(renameCurrentNote)
        renameButton.target = self; renameButton.action = #selector(renameCurrentNote)
        documentHeader.retry.target = self; documentHeader.retry.action = #selector(retrySave)
        documentHeader.saveAs.target = self; documentHeader.saveAs.action = #selector(saveNoteAs)
        let headerContainer = NSView()
        documentHeader.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(documentHeader)
        NSLayoutConstraint.activate([
            documentHeader.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: WorkspaceAppearance.Metrics.page),
            documentHeader.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -WorkspaceAppearance.Metrics.page),
            documentHeader.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            documentHeader.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor)
        ])
        let writing = stack([headerContainer, editorContainer], vertical: true)
        fillWidths(writing)
        notesSplitView.isVertical = true; notesSplitView.dividerStyle = .thin; notesSplitView.delegate = self
        notesSplitView.setAccessibilityLabel("Quick Notes list and editor")
        notesSplitView.addArrangedSubview(list); notesSplitView.addArrangedSubview(writing)
        notesSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        pin(notesSplitView, in: notesPage)
        yearPicker.addItem(withTitle: String(year)); yearPicker.target = self; yearPicker.action = #selector(changeYear)
        yearPicker.setAccessibilityLabel("Project year")
        organiseButton.target = self; organiseButton.action = #selector(showOrganisationPreview)
        categorySettingsButton.target = self; categorySettingsButton.action = #selector(showCategorySettings(_:))
        categorySettingsButton.setAccessibilityLabel("Manage project categories and column order")
        columnsMenu.identifier = NSUserInterfaceItemIdentifier("project-column-visibility")
        columnsMenu.setAccessibilityLabel("Visible project columns")
        projectsHeading.font = WorkspaceAppearance.Typography.heading
        projectsHeading.lineBreakMode = .byTruncatingMiddle
        projectsHeading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        projectsSubtitle.font = WorkspaceAppearance.Typography.metadata; projectsSubtitle.textColor = .secondaryLabelColor
        let heading = stack([projectsHeading, projectsSubtitle], vertical: true)
        for view in [yearPicker, organiseButton, categorySettingsButton, columnsMenu] { boardActions.addArrangedSubview(view) }
        boardActions.spacing = WorkspaceAppearance.Metrics.gap
        let boardHeader = stack([heading, NSView(), boardActions])
        projectsFeedback.action.target = self; projectsFeedback.action.action = #selector(refreshClicked)
        projectMoveUndoButton.target = self; projectMoveUndoButton.action = #selector(undoProjectChangeAction)
        projectMoveUndoButton.isHidden = true
        let feedback = stack([projectsFeedback, projectMoveUndoButton])
        boardColumns.orientation = .horizontal; boardColumns.alignment = .top
        boardColumns.spacing = WorkspaceAppearance.Metrics.gap
        boardColumns.translatesAutoresizingMaskIntoConstraints = false
        boardScroll.documentView = boardColumns; boardScroll.hasHorizontalScroller = true
        boardScroll.autohidesScrollers = true; boardScroll.drawsBackground = false
        boardScroll.onLayout = { [weak self] in self?.resizeBoardColumns() }
        boardColumns.heightAnchor.constraint(equalTo: boardScroll.contentView.heightAnchor, constant: -2).isActive = true
        columnPicker.addItems(withTitles: ProjectColumn.allCases.map(\.rawValue))
        columnPicker.target = self; columnPicker.action = #selector(moveProject)
        columnPicker.setAccessibilityLabel("Move project to column")
        finderButton.target = self; finderButton.action = #selector(openProjectInFinder)
        renameProjectButton.target = self; renameProjectButton.action = #selector(renameSelectedProject)
        for view in [columnPicker, renameProjectButton, NSView(), finderButton] { projectContext.addArrangedSubview(view) }
        projectContext.spacing = WorkspaceAppearance.Metrics.gap
        upButton.target = self; upButton.action = #selector(upFolder)
        folderLabel.font = WorkspaceAppearance.Typography.metadata
        folderLabel.textColor = .secondaryLabelColor; folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [button("Project overview", #selector(backToBoard)), upButton, folderLabel] { folderToolbar.addArrangedSubview(view) }
        folderToolbar.spacing = WorkspaceAppearance.Metrics.gap
        configure(filesTable, label: "Project folder contents", rowHeight: WorkspaceAppearance.Metrics.fileRow)
        filesTable.tableColumns[0].title = "Name"
        filesTable.tableColumns[0].resizingMask = .autoresizingMask
        let kind = NSTableColumn(identifier: .init("kind")); kind.title = "Kind"; kind.width = 120
        let open = NSTableColumn(identifier: .init("open")); open.title = ""; open.width = 190
        filesTable.addTableColumn(kind); filesTable.addTableColumn(open)
        filesTable.headerView = NSTableHeaderView()
        filesTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let fileMenu = NSMenu()
        let rename = NSMenuItem(title: "Rename selected Markdown…", action: #selector(renameSelectedMarkdown), keyEquivalent: "")
        rename.target = self; fileMenu.addItem(rename); filesTable.menu = fileMenu
        filesScroll.documentView = filesTable; filesScroll.hasVerticalScroller = true; filesScroll.autohidesScrollers = true
        let projectsContent = stack([boardHeader, feedback, boardScroll, projectContext, folderToolbar, filesScroll], vertical: true)
        fillWidths(projectsContent); pin(projectsContent, in: projectsPage)
        updateContext(); renderBoard(); showPage(.notes)
    }
    @objc private func retrySave() { activeNote?.save(nil) }
    @objc private func saveNoteAs() { activeNote?.saveAs(nil) }
    @objc func toggleSidebar() { shell.toggleSidebar(nil) }
    @objc func changeLocation() { chooseRoot() }
    @objc func newProjectFromMenu() { showPage(.projects); newProjectClicked() }
    @objc private func refreshWorkspace() {
        switch page {
        case .notes: if notesTask == nil { refreshNotes() }
        case .projects: if loadTask == nil { refreshClicked() }
        case .docs: docsController.refresh()
        }
    }
    @objc private func renameSelectedMarkdown() {
        let row = filesTable.clickedRow >= 0 ? filesTable.clickedRow : filesTable.selectedRow
        let sender = NSButton(); sender.tag = row; renameProjectFile(sender)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(renameSelectedMarkdown) {
            let row = filesTable.clickedRow >= 0 ? filesTable.clickedRow : filesTable.selectedRow
            return page == .projects && files.indices.contains(row) && !files[row].isDirectory
                && ["md", "markdown"].contains(files[row].url.pathExtension.lowercased())
        }
        return true
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .init("back"), .init("forward"), .flexibleSpace, .init("refresh"), .init("more"), .init("new")]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id); item.target = self
        switch id.rawValue {
        case "back": item.label = "Back"; item.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back"); item.action = #selector(goBack)
        case "forward": item.label = "Forward"; item.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward"); item.action = #selector(goForward)
        case "refresh": item.label = "Refresh"; item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh"); item.action = #selector(refreshWorkspace)
        case "more":
            let more = NSMenuToolbarItem(itemIdentifier: id)
            more.label = "More"; more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More actions")
            more.menu = quickNotesMenu(); return more
        case "new":
            let control = page == .projects ? newProjectButton : newButton
            item.label = control.title; item.view = control
            if #available(macOS 26.0, *) { item.style = .prominent; item.backgroundTintColor = WorkspaceAppearance.orange }
        case NSToolbarItem.Identifier.toggleSidebar.rawValue:
            item.label = "Sidebar"; item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Sidebar"); item.action = #selector(toggleSidebar)
        default: return nil
        }
        return item
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier.rawValue {
        case "back": canGoBack
        case "forward": canGoForward
        case "refresh": page == .projects ? loadTask == nil : (page == .notes ? notesTask == nil : true)
        case "new": page == .projects
            ? board != nil && loadTask == nil && !isCreatingProject && !isOrganising : !isOpening
        default: true
        }
    }
    func showPage(_ value: Page) {
        let previousPage = page
        let returningToProjects = value == .projects && page != .projects
        page = value
        notesPage.isHidden = value != .notes
        projectsPage.isHidden = value != .projects
        docsPage.isHidden = value != .docs
        selectNavigationRow()
        if value == .notes {
            selectActiveRow()
            window?.makeFirstResponder(activeNote?.textView)
        }
        if returningToProjects { refreshBoard() }
        if value == .docs {
            docsController.setContext(yearURL: root?.appendingPathComponent(String(year), isDirectory: true),
                                      projects: board?.projects ?? [])
            docsController.refresh()
            docsController.focus()
        }
        updateContext()
        if !isNavigatingWorkspace && !isSwitchingDocument {
            if value == .projects { recordProjectLocation() }
            else if previousPage != value { recordWorkspaceVisit() }
        }
    }
    @objc private func notesClicked() {
        if isOpening { showPage(page) }
        else { newNote() }
    }
    @objc private func projectsClicked() {
        if selectedProject != nil {
            selectedProject = nil
            currentDirectory = nil
            updateContext()
            if page == .projects { loadFiles() }
        }
        showPage(.projects)
    }
    @objc private func docsClicked() { showPage(.docs) }
    func present() {
        if !isObservingProjects { observeProjects() }
        if activeNote == nil {
            for view in editorContainer.subviews { view.removeFromSuperview() }
            window?.isRestorable = false
            window?.title = "PressCockpit"
            window?.representedURL = nil
            activeQuickEntry = nil
            sourceProject = nil
            updateContext()
            renderNotes()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
    func useNotesTree(_ url: URL) {
        notesTreeOverride = url.standardizedFileURL
        refreshNotes()
    }
    var notesCollectionRoot: URL {
        if let notesTreeOverride { return notesTreeOverride }
        if let root { return root.appendingPathComponent(String(year), isDirectory: true).standardizedFileURL }
        return draftsRoot.deletingLastPathComponent().standardizedFileURL
    }
    private func emptyDraft() -> MarkdownDocument {
        let note = MarkdownDocument()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Draft " + formatter.string(from: Date()) + " " + UUID().uuidString + ".md"
        note.configureDraft(at: draftsRoot.appendingPathComponent(name), parentMustExist: previousDraftsRoot != nil)
        NSDocumentController.shared.addDocument(note)
        newCapture = note
        return note
    }
    private var quickDraftRoots: [URL] { [draftsRoot] + [previousDraftsRoot].compactMap { $0 } }
    private func quickDraftRoot(for url: URL?) -> URL? {
        guard let url else { return nil }
        return quickDraftRoots.first { $0.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL }
    }
    private var selectedTrashNote: QuickNote? {
        guard displayedNoteURLs.indices.contains(notesTable.selectedRow) else { return nil }
        let url = displayedNoteURLs[notesTable.selectedRow]
        guard let note = quickNotes.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }),
              note.isUnassigned, !note.isFiled else { return nil }
        let parent = url.deletingLastPathComponent().standardizedFileURL
        let inDrafts = quickDraftRoots.contains { $0.standardizedFileURL == parent }
        let inUnassignedCollection = parent == notesCollectionRoot.standardizedFileURL
            || (parent.deletingLastPathComponent().standardizedFileURL == notesCollectionRoot.standardizedFileURL
                && parent.lastPathComponent.caseInsensitiveCompare("unassigned_notes") == .orderedSame)
        guard inDrafts || inUnassignedCollection else { return nil }
        return note
    }
    func startCapture() {
        guard activeNote == nil, !isOpening else { return }
        attach(emptyDraft())
        recordWorkspaceVisit()
        if root == nil { refreshNotes() }
    }
    func focusNoteSearch() {
        showPage(.notes)
        if !noteListIsVisible { toggleNoteList() }
        window?.makeFirstResponder(noteSearchField)
    }
    @objc func newNote() {
        createFreshCapture { _ in }
    }
    private func createFreshCapture(completion: @escaping (Bool) -> Void) {
        guard !isOpening else { completion(false); return }
        if isUntouchedCapture && page == .notes { showPage(.notes); completion(true); return }
        present()
        isOpening = true
        switchDocument(emptyDraft(), alreadyOpen: false, project: nil, identity: nil, completion: completion)
    }
    @objc private func searchNotesChanged() { renderNotes() }
    @objc private func refreshNotesClicked() { refreshNotes() }
    func quickNotesMenu() -> NSMenu {
        let menu = NSMenu()
        let refresh = NSMenuItem(title: "Refresh notes", action: #selector(refreshNotesClicked), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
        menu.addItem(.separator())
        let trash = NSMenuItem(title: "Move selected note to Trash…", action: #selector(deleteSelectedNote), keyEquivalent: "")
        trash.target = self
        trash.isEnabled = selectedTrashNote != nil && !isOpening
        menu.addItem(trash)
        menu.addItem(.separator())
        let toggleList = NSMenuItem(
            title: noteListIsVisible ? "Hide note list" : "Show note list",
            action: #selector(toggleNoteList), keyEquivalent: "")
        toggleList.target = self
        menu.addItem(toggleList)
        if activeNote != nil && !isUntouchedCapture {
            menu.addItem(.separator())
            for (title, action) in [("Open in external editor", #selector(openExternalEditor)),
                                    ("Open in Finder", #selector(revealNote))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.isEnabled = !isOpening
                menu.addItem(item)
            }
        }
        return menu
    }
    @objc private func toggleNoteList() {
        if noteListIsVisible {
            if let pane = notesSplitView.arrangedSubviews.first, pane.frame.width > 0 {
                noteListWidth = pane.frame.width
            }
            noteListIsVisible = false
            preferences.set(true, forKey: "quickNotesListHidden")
            notesSplitView.setPosition(0, ofDividerAt: 0)
        } else {
            noteListIsVisible = true
            preferences.set(false, forKey: "quickNotesListHidden")
            notesSplitView.setPosition(noteListWidth, ofDividerAt: 0)
        }
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        guard splitView === notesSplitView, dividerIndex == 0 else { return proposedMinimumPosition }
        return noteListIsVisible ? 190 : 0
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        guard splitView === notesSplitView, dividerIndex == 0 else { return proposedMaximumPosition }
        return min(proposedMaximumPosition, splitView.bounds.width - 420)
    }
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        splitView === notesSplitView && subview === notesSplitView.arrangedSubviews.first
    }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !isRestoringNoteLayout else { return }
        guard let splitView = notification.object as? NSSplitView,
              splitView === notesSplitView, noteListIsVisible,
              let pane = notesSplitView.arrangedSubviews.first, pane.frame.width > 0 else { return }
        noteListWidth = pane.frame.width
        preferences.set(Double(noteListWidth), forKey: "quickNotesListWidth")
    }
    var canPasteIntoDocs: Bool { docsController.canPaste }
    func pasteIntoDocs() { docsController.pasteFromMenu() }

    @objc private func deleteSelectedNote() {
        guard let selectedNote = selectedTrashNote, !isOpening else { return }
        let url = selectedNote.url
        let alert = NSAlert()
        alert.messageText = "Move note to Trash?"
        alert.informativeText = "\(url.lastPathComponent) will be moved to macOS Trash. You can restore it from Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let roots = quickDraftRoots + [notesCollectionRoot]
            let remove: () -> Void = { [weak self, notesStore, selectedNote] in
                guard let self else { return }
                Task { [weak self, notesStore, selectedNote, roots] in
                    do {
                        try await notesStore.moveToTrash(selectedNote, allowedRoots: roots)
                        self?.message.stringValue = "Moved \(selectedNote.url.lastPathComponent) to Trash."
                        self?.refreshNotes()
                    } catch { self?.message.stringValue = "Could not move note to Trash: \(error.localizedDescription)" }
                }
            }
            guard self.activeNote?.fileURL?.standardizedFileURL == url.standardizedFileURL,
                  let note = self.activeNote else { remove(); return }
            self.closeDecision = CloseDecision { [weak self] shouldClose in
                guard let self else { return }
                self.closeDecision = nil
                guard shouldClose else { return }
                self.attach(self.emptyDraft())
                remove()
            }
            note.canClose(withDelegate: self.closeDecision!,
                          shouldClose: #selector(CloseDecision.document(_:shouldClose:contextInfo:)), contextInfo: nil)
        }
    }
    func refreshNotes() {
        notesTask?.cancel()
        notesGeneration += 1
        let generation = notesGeneration
        let draftRoots = quickDraftRoots
        let collectionRoot = notesCollectionRoot
        let projects = board?.yearURL.standardizedFileURL.path == collectionRoot.standardizedFileURL.path
            ? board?.projects ?? [] : []
        if notesLoadingRoot != collectionRoot { quickNotes = []; notesLoadingRoot = collectionRoot }
        notesLoadState = .loading(visibleCount: quickNotes.count)
        renderNotes()
        notesTask = Task { [weak self, notesStore, draftRoots, collectionRoot, projects] in
            var issues: [String] = []
            let loaded: QuickNotesList
            do {
                loaded = try await notesStore.loadRecursively(in: collectionRoot, metadataRoots: draftRoots, projects: projects) { [weak self] partial in
                    guard let self, generation == notesGeneration, !Task.isCancelled else { return }
                    if quickNotes.map(\.url) != partial.notes.map(\.url) {
                        quickNotes = partial.notes
                        notesLoadState = .loading(visibleCount: quickNotes.count)
                        renderNotes()
                    }
                    if let issue = partial.historyIssue { historyIssue = issue }
                }
            }
            catch {
                issues.append("Could not read \(collectionRoot.path): \(error.localizedDescription)")
                loaded = QuickNotesList(root: collectionRoot, notes: self?.quickNotes ?? [], historyIssue: nil)
            }
            if let issue = loaded.historyIssue { issues.append(issue) }
            guard !Task.isCancelled, let self, generation == notesGeneration else { return }
            quickNotes = loaded.notes
            historyIssue = issues.isEmpty ? nil : issues.joined(separator: " · ")
            if let issue = historyIssue {
                message.stringValue = issue
            }
            notesTask = nil
            activeQuickEntry = quickNotes.first {
                $0.url.standardizedFileURL == activeNote?.fileURL?.standardizedFileURL
            }
            notesLoadState = historyIssue.map { .failed($0, visibleCount: quickNotes.count) } ?? .loaded(count: quickNotes.count)
            renderNotes()
            updateNavigationChrome()
        }
        updateNavigationChrome()
    }
    private func renderNotes() {
        isRendering = true
        // This is an action queue. Do not list filed project notes, even when one is open.
        // If assignment history is unavailable, the pending classification is not trustworthy.
        noteURLs = historyIssue == nil ? quickNotes.filter(\.isUnassigned).map(\.url) : []
        if historyIssue == nil, !isUntouchedCapture,
           let active = activeNote, active.isQuickDraft, let activeURL = active.fileURL,
           !noteURLs.contains(where: { $0.standardizedFileURL == activeURL.standardizedFileURL }) {
            // Show the just-edited capture immediately, before its first protected save scan completes.
            noteURLs.insert(activeURL, at: 0)
        }
        let query = noteSearchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        displayedNoteURLs = query.isEmpty
            ? noteURLs
            : noteURLs.filter { $0.path.localizedCaseInsensitiveContains(query) }
        notesFeedback.update(notesLoadState, noun: "notes")
        if case .loaded = notesLoadState { notesFeedback.isHidden = true } else { notesFeedback.isHidden = false }
        noteListEmptyState.stringValue = query.isEmpty
            ? "Nothing to assign."
            : "No matching notes."
        if case .loaded = notesLoadState { noteListEmptyState.isHidden = !displayedNoteURLs.isEmpty }
        else { noteListEmptyState.isHidden = true }
        notesTable.reloadData()
        isRendering = false
        selectActiveRow()
    }
    private func selectActiveRow() {
        isRendering = true
        defer { isRendering = false }
        if let url = activeNote?.fileURL, !isUntouchedCapture,
            let row = displayedNoteURLs.firstIndex(where: { $0.standardizedFileURL == url.standardizedFileURL })
        {
            notesTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            notesTable.scrollRowToVisible(row)
        } else {
            notesTable.deselectAll(nil)
        }
    }
    func useProjectsRoot(_ url: URL, remember: Bool = true) {
        locationGeneration += 1
        offerOrganisation = remember
        organisationIssue = nil
        if url.lastPathComponent.count == 4, let selectedYear = Int(url.lastPathComponent),
           (1000...9999).contains(selectedYear) {
            root = url.deletingLastPathComponent().standardizedFileURL
            year = selectedYear
        } else {
            root = url.standardizedFileURL
        }
        selectedProject = nil
        currentDirectory = nil
        if remember { preferences.set(url.path, forKey: "projectsRoot") }
        updateNavigationChrome()
        observeProjects()
        refreshBoard()
    }
    private func observeProjects() {
        observationGeneration += 1
        let generation = observationGeneration
        observationIssue = nil
        guard let root else { return }
        isObservingProjects = true
        let categories = ProjectCategorySettings.load(for: root, preferences: preferences).columns
        folderObserver.observe(root: root, year: year, categories: categories) { [weak self] issue in
            guard let self, generation == observationGeneration else { return }
            observationIssue = issue
            refreshBoard(automatically: true)
        }
    }
    @objc private func workspaceClosed() {
        locationGeneration += 1
        isObservingProjects = false
        observationGeneration += 1
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        folderObserver.stop()
    }
    @objc private func reconcileFinder() {
        guard window?.isVisible == true else { return }
        observeProjects()
        refreshBoard()
    }
    func restoreProjectsRoot() {
        if let path = preferences.string(forKey: "projectsRoot") {
            useProjectsRoot(URL(fileURLWithPath: path))
        }
    }
    @objc private func chooseRoot() {
        pickProjectsFolder(startingAt: nil)
    }
    private func pickProjectsFolder(startingAt directory: URL?) {
        let panel = NSOpenPanel()
        panel.title = "Choose Projects or a year folder"
        panel.message = "Select Projects to browse its years, or select a year folder to show the projects inside it."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = directory ?? board?.yearURL ?? root
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { [weak self] in
                do { try await self?.changeProjectsLocation(url) }
                catch { self?.message.stringValue = "Could not change location: \(error.localizedDescription)" }
            }
        }
    }
    // Validate off-main before replacing a working workspace or remembering its path.
    func changeProjectsLocation(_ url: URL) async throws {
        guard !isNavigatingProjects, !isOrganising, !isCreatingProject else { throw CocoaError(.userCancelled) }
        locationGeneration += 1
        let generation = locationGeneration
        let selectedYear = url.lastPathComponent.count == 4 ? Int(url.lastPathComponent) : nil
        let isYear = selectedYear.map { (1000...9999).contains($0) } ?? false
        let candidateRoot = isYear ? url.deletingLastPathComponent() : url
        _ = try await store.load(projectsRoot: candidateRoot, year: isYear ? selectedYear! : year,
                                 categories: ProjectCategorySettings.load(for: candidateRoot, preferences: preferences).columns)
        guard generation == locationGeneration else { throw CancellationError() }
        useProjectsRoot(url)
    }
    @objc private func newProjectClicked() {
        guard let board, loadTask == nil, !isCreatingProject else { return }
        let alert = NSAlert()
        alert.messageText = "New project"
        alert.informativeText = "Create in \(board.yearURL.lastPathComponent) with readme.md, a Word document, and a docs folder."
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        name.placeholderString = "Project name"
        name.stringValue = pendingProjectName
        name.setAccessibilityLabel("Project name")
        alert.accessoryView = name
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window!) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.createProject(named: name.stringValue, in: board) }
        }
    }
    func createProject(named name: String, in target: ProjectBoard) {
        guard !isCreatingProject else { return }
        pendingProjectName = name
        isCreatingProject = true
        updateContext()
        Task { [weak self, store] in
            do {
                let created = try await store.createProject(named: name, in: target)
                guard let self else { return }
                pendingProjectName = ""
                message.stringValue = "Created \(created.name) in \(target.yearURL.lastPathComponent)."
                if root?.standardizedFileURL.path == target.yearURL.deletingLastPathComponent().standardizedFileURL.path,
                   String(year) == target.yearURL.lastPathComponent {
                    selectedProject = nil
                    currentDirectory = nil
                    refreshBoard()
                }
            } catch { self?.message.stringValue = "Could not create project: \(error.localizedDescription)" }
            self?.isCreatingProject = false
            self?.updateContext()
        }
    }
    @objc private func changeYear() {
        guard !isNavigatingProjects else { yearPicker.selectItem(withTitle: String(year)); return }
        guard let value = Int(yearPicker.titleOfSelectedItem ?? "") else { return }
        year = value
        offerOrganisation = true
        organisationIssue = nil
        selectedProject = nil
        currentDirectory = nil
        observeProjects()
        refreshBoard()
    }
    @objc private func refreshClicked() {
        observeProjects()
        refreshBoard()
    }
    func refreshBoard(automatically: Bool = false) {
        guard let root, !isNavigatingProjects else { return }
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let year = year
        let categories = ProjectCategorySettings.load(for: root, preferences: preferences).columns
        let historyRoots = Set(quickDraftRoots + [notesCollectionRoot])
        newProjectButton.isEnabled = false
        projectsLoadState = .loading(visibleCount: board?.projects.count ?? 0)
        projectsFeedback.update(projectsLoadState, noun: "projects")
        loadTask = Task { [weak self, store, notesStore, historyRoots] in
            do {
                let loaded = try await store.load(projectsRoot: root, year: year, categories: categories)
                guard !Task.isCancelled, let self, generation == loadGeneration else { return }
                loadTask = nil
                let changed = board?.projects != loaded.projects || board?.yearID != loaded.yearID || board?.years != loaded.years
                board = loaded
                projectsLoadState = loaded.metadataIssue.map { .failed($0, visibleCount: loaded.projects.count) } ?? .loaded(count: loaded.projects.count)
                for index in projectHistory.indices where projectHistory[index].yearID == loaded.yearID {
                    guard let previous = projectHistory[index].project,
                          let updated = loaded.projects.first(where: { $0.id == previous.id }) else { continue }
                    let oldDirectory = projectHistory[index].directory
                    projectHistory[index] = ProjectLocation(root: projectHistory[index].root,
                        year: projectHistory[index].year, yearID: loaded.yearID, project: updated,
                        directory: oldDirectory.flatMap { relocated($0, from: previous.url, to: updated.url) })
                }
                yearPicker.removeAllItems()
                yearPicker.addItems(withTitles: loaded.years.map(String.init))
                yearPicker.selectItem(withTitle: String(year))
                let previous = selectedProject
                selectedProject = loaded.projects.first { $0.id == previous?.id }
                if let previous, let selectedProject, let currentDirectory,
                   previous.url != selectedProject.url {
                    self.currentDirectory = relocated(currentDirectory, from: previous.url, to: selectedProject.url)
                } else if selectedProject == nil { currentDirectory = nil }
                if let previous = sourceProject,
                   let updated = loaded.projects.first(where: { $0.id == previous.id }) {
                    if previous.url != updated.url, let note = activeNote, let url = note.fileURL,
                       let moved = relocated(url, from: previous.url, to: updated.url) {
                        note.presentedItemDidMove(to: moved)
                    }
                    sourceProject = updated
                }
                if let feedback = pendingProjectMoveFeedback {
                    message.stringValue = feedback
                    pendingProjectMoveFeedback = nil
                } else if !automatically || changed || organisationIssue != nil || observationIssue != nil || loaded.metadataIssue != nil {
                    message.stringValue =
                        organisationIssue ?? observationIssue ?? loaded.metadataIssue ?? ""
                }
                renderBoard()
                updateContext()
                loadFiles()
                docsController.setContext(yearURL: root.appendingPathComponent(String(year), isDirectory: true),
                                          projects: loaded.projects)
                if page == .docs { docsController.refresh() }
                Task { [weak self, notesStore, historyRoots, loaded] in
                    var referenceIssue: String?
                    for notes in historyRoots {
                        do { try await notesStore.reconcileProjects(in: notes, board: loaded) }
                        catch { referenceIssue = "Recent references could not be updated: \(error.localizedDescription)" }
                    }
                    guard let self, generation == loadGeneration else { return }
                    if let referenceIssue { message.stringValue = referenceIssue }
                    refreshNotes()
                }
                if offerOrganisation, page == .projects, window?.isVisible == true {
                    if loaded.needsOrganisation && !organisationPromptWasDismissed(for: loaded.yearID) {
                        showOrganisationPreview()
                    }
                    else { offerOrganisation = false }
                }
            } catch is CancellationError {} catch {
                guard let self, generation == loadGeneration else { return }
                loadTask = nil
                pendingProjectMoveFeedback = nil
                projectsLoadState = .failed("Projects unavailable: \(error.localizedDescription)", visibleCount: 0)
                board = nil
                selectedProject = nil
                currentDirectory = nil
                message.stringValue = "Could not load projects at \(root.appendingPathComponent(String(year)).path): \(error.localizedDescription)"
                renderBoard()
                updateContext()
                loadFiles()
                docsController.setContext(yearURL: root.appendingPathComponent(String(year), isDirectory: true), projects: [])
                if page == .docs { docsController.refresh() }
                refreshNotes()
            }
        }
    }
    private func relocated(_ url: URL, from source: URL, to destination: URL) -> URL? {
        let path = url.standardizedFileURL.path, prefix = source.standardizedFileURL.path + "/"
        if url.standardizedFileURL == source.standardizedFileURL { return destination }
        guard path.hasPrefix(prefix) else { return nil }
        return destination.appendingPathComponent(String(path.dropFirst(prefix.count)))
    }
    private func organisationPromptWasDismissed(for yearID: String) -> Bool {
        (preferences.stringArray(forKey: "dismissedOrganisationPrompts") ?? []).contains(yearID)
    }

    @objc private func showCategorySettings(_ sender: NSButton) {
        guard let board, let root else { return }
        let settings = ProjectCategorySettings.load(for: root, preferences: preferences)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let add = NSMenuItem(title: "Add category…", action: #selector(addProjectCategory), keyEquivalent: "")
        add.target = self
        menu.addItem(add)
        let candidates = board.unregisteredCategories
        let register = NSMenuItem(title: candidates.isEmpty ? "Register folder…" : "Register folder", action: nil, keyEquivalent: "")
        let registerMenu = NSMenu()
        registerMenu.autoenablesItems = false
        if candidates.isEmpty {
            let empty = NSMenuItem(title: "No unregistered category folders", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            registerMenu.addItem(empty)
        } else {
            for candidate in candidates {
                let count = candidate.projectNames.count
                let item = NSMenuItem(title: "\(candidate.url.lastPathComponent) · \(count) \(count == 1 ? "project" : "projects")…",
                                      action: #selector(registerProjectCategoryFolder(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = candidate.url.path
                registerMenu.addItem(item)
            }
        }
        register.submenu = registerMenu
        menu.addItem(register)
        menu.addItem(.separator())
        for (index, name) in settings.names.enumerated() {
            let category = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            let actions = NSMenu()
            actions.autoenablesItems = false
            let up = NSMenuItem(title: "Move Earlier", action: #selector(moveCategoryOrder(_:)), keyEquivalent: "")
            up.target = self; up.tag = -1; up.representedObject = name; up.isEnabled = index > 0
            actions.addItem(up)
            let down = NSMenuItem(title: "Move Later", action: #selector(moveCategoryOrder(_:)), keyEquivalent: "")
            down.target = self; down.tag = 1; down.representedObject = name; down.isEnabled = index < settings.names.count - 1
            actions.addItem(down)
            actions.addItem(.separator())
            let rename = NSMenuItem(title: "Rename…", action: #selector(renameProjectCategory(_:)), keyEquivalent: "")
            rename.target = self; rename.representedObject = name; rename.isEnabled = name.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) != .orderedSame
            actions.addItem(rename)
            let remove = NSMenuItem(title: "Remove from columns…", action: #selector(removeProjectCategory(_:)), keyEquivalent: "")
            remove.target = self; remove.representedObject = name; remove.isEnabled = name.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) != .orderedSame
            actions.addItem(remove)
            category.submenu = actions
            menu.addItem(category)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    private func saveCategoryNames(_ names: [String]) {
        let settings = ProjectCategorySettings.validated(names)
        settings.save(for: root, preferences: preferences)
        observeProjects()
        refreshBoard()
    }

    @objc private func addProjectCategory() {
        guard let board else { return }
        let alert = NSAlert()
        alert.messageText = "Add category"
        alert.informativeText = "Add a column to this Projects root. It will be shared across the root’s years; missing year folders stay missing until you create one explicitly."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "Category name"
        field.setAccessibilityLabel("Category name")
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            guard let name = ProjectCategorySettings.validName(field.stringValue) else {
                message.stringValue = "Choose a valid category name. Reserved note-storage folders cannot be categories."
                return
            }
            var settings = ProjectCategorySettings.load(for: root, preferences: preferences)
            if settings.names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                message.stringValue = "‘\(name)’ is already registered."
                return
            }
            if let candidate = board.unregisteredCategories.first(where: { $0.url.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) {
                register(candidate)
                return
            }
            settings.names.append(name)
            settings.save(for: root, preferences: preferences)
            observeProjects(); refreshBoard()
            guard board.isOrganised else { return }
            let pathName = name.lowercased()
            let confirm = NSAlert()
            confirm.messageText = "Create an empty category folder?"
            confirm.informativeText = "Create \(board.yearURL.appendingPathComponent(pathName).path) now? No project folders will be moved. Other years are unchanged."
            confirm.addButton(withTitle: "Create folder")
            confirm.addButton(withTitle: "Leave missing")
            confirm.beginSheetModal(for: window!) { [weak self] answer in
                guard answer == .alertFirstButtonReturn, let self else { return }
                Task { [weak self, store] in
                    do {
                        let destination = try await store.createCategoryFolder(in: board, named: pathName)
                        self?.message.stringValue = "Created empty category folder at \(destination.path)."
                        self?.refreshBoard()
                    } catch { self?.message.stringValue = "Could not create category folder: \(error.localizedDescription)" }
                }
            }
        }
    }

    @objc private func registerProjectCategoryFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String,
              let candidate = board?.unregisteredCategories.first(where: { $0.url.path == path }) else { return }
        register(candidate)
    }

    private func register(_ candidate: ProjectCategoryCandidate) {
        guard let root else { return }
        let alert = NSAlert()
        alert.messageText = "Register category folder?"
        alert.informativeText = "This adds the existing folder as a Projects column. Nothing will be moved, renamed, created, or deleted."
        let detail = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 180))
        detail.isEditable = false
        detail.isRichText = false
        detail.string = "\(candidate.url.path)\n\nDirect child project folders (\(candidate.projectNames.count)):\n" +
            (candidate.projectNames.isEmpty ? "(none)" : candidate.projectNames.joined(separator: "\n"))
        let scroll = NSScrollView(frame: detail.frame)
        scroll.documentView = detail; scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Register folder")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            guard let board, board.unregisteredCategories.contains(candidate) else { return }
            Task { [weak self, store] in
                do {
                    try await store.validateCategoryCandidate(candidate, in: board)
                    guard let self, self.root?.standardizedFileURL == root.standardizedFileURL else { return }
                    var settings = ProjectCategorySettings.load(for: root, preferences: preferences)
                    guard !settings.names.contains(where: { $0.caseInsensitiveCompare(candidate.url.lastPathComponent) == .orderedSame }) else { return }
                    settings.names.append(candidate.url.lastPathComponent)
                    saveCategoryNames(settings.names)
                } catch { self?.message.stringValue = "Could not register category: \(error.localizedDescription)" }
            }
        }
    }

    @objc private func moveCategoryOrder(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let root else { return }
        var settings = ProjectCategorySettings.load(for: root, preferences: preferences)
        guard
              let index = settings.names.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        let destination = index + sender.tag
        guard settings.names.indices.contains(destination) else { return }
        settings.names.swapAt(index, destination)
        saveCategoryNames(settings.names)
    }

    @objc private func renameProjectCategory(_ sender: NSMenuItem) {
        guard let oldName = sender.representedObject as? String, oldName.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) != .orderedSame,
              let root else { return }
        let input = NSAlert()
        input.messageText = "Rename category folder"
        input.informativeText = "This physically renames the matching folder in every year under this Projects root. Review the complete preview before continuing."
        let field = NSTextField(string: oldName)
        field.frame = NSRect(x: 0, y: 0, width: 340, height: 24)
        field.setAccessibilityLabel("New category name")
        input.accessoryView = field
        input.addButton(withTitle: "Preview…"); input.addButton(withTitle: "Cancel")
        input.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self,
                  let newName = ProjectCategorySettings.validName(field.stringValue), newName.caseInsensitiveCompare(oldName) != .orderedSame else { return }
            Task { [weak self, store] in
                do {
                    let preview = try await store.categoryRenamePreview(root: root, oldName: oldName, newName: newName)
                    guard let self else { return }
                    guard !preview.years.isEmpty else { throw CocoaError(.fileNoSuchFile) }
                    let confirmation = NSAlert()
                    confirmation.messageText = "Rename ‘\(oldName)’ to ‘\(newName)’?"
                    let collisions = preview.years.filter(\.destinationExists)
                    let blocked = !collisions.isEmpty || !preview.destinationConflicts.isEmpty
                    let detail = preview.years.map { item in
                        "\(item.yearURL.path)\n\(item.categoryURL.path) → \(item.yearURL.appendingPathComponent(newName).path)\nProjects: \(item.projectNames.isEmpty ? "(none)" : item.projectNames.joined(separator: ", "))\(item.destinationExists ? "\nCOLLISION: destination exists" : "")"
                    }.joined(separator: "\n\n")
                    let unpaired = preview.destinationConflicts.map(\.path).joined(separator: "\n")
                    confirmation.informativeText = blocked ? "A destination already exists. Resolve the collision in Finder; no folders can be renamed.\n\n\(detail)\(unpaired.isEmpty ? "" : "\n\nUnpaired destination folders:\n\(unpaired)")" : "Every matching folder and its direct projects are listed. No project content or metadata is rewritten.\n\n\(detail)"
                    confirmation.addButton(withTitle: blocked ? "OK" : "Rename folders")
                    if !blocked { confirmation.addButton(withTitle: "Cancel") }
                    confirmation.beginSheetModal(for: self.window!) { [weak self] answer in
                        guard !blocked, answer == .alertFirstButtonReturn, let self else { return }
                        Task { [weak self, store] in
                            do {
                                try await store.renameCategory(preview)
                                guard let self else { return }
                                var settings = ProjectCategorySettings.load(for: root, preferences: preferences)
                                if let index = settings.names.firstIndex(where: { $0.caseInsensitiveCompare(oldName) == .orderedSame }) {
                                    settings.names[index] = newName
                                    settings.save(for: root, preferences: preferences)
                                }
                                self.message.stringValue = "Renamed ‘\(oldName)’ in \(preview.years.count) year(s)."
                                observeProjects(); refreshBoard()
                            } catch { self?.message.stringValue = "Could not rename category: \(error.localizedDescription)" }
                        }
                    }
                } catch { self?.message.stringValue = "Could not preview category rename: \(error.localizedDescription)" }
            }
        }
    }

    @objc private func removeProjectCategory(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let root else { return }
        Task { [weak self, store] in
            do {
                let blockers = try await store.categoryRemovalBlockers(root: root, name: name)
                guard let self else { return }
                if !blockers.isEmpty {
                    let detail = blockers.map { "\(root.appendingPathComponent(String($0.year)).appendingPathComponent(name).path): \($0.projects.joined(separator: ", "))" }.joined(separator: "\n")
                    message.stringValue = "Move projects out of ‘\(name)’ with the existing Move to actions before removing it. \(detail)"
                    return
                }
                let alert = NSAlert()
                alert.messageText = "Remove ‘\(name)’ from columns?"
                alert.informativeText = "No projects are inside this category. The category will be unregistered; any empty Finder folders will remain in place."
                alert.addButton(withTitle: "Remove from columns")
                alert.addButton(withTitle: "Cancel")
                alert.beginSheetModal(for: window!) { [weak self] response in
                    guard response == .alertFirstButtonReturn else { return }
                    guard let self else { return }
                    var settings = ProjectCategorySettings.load(for: root, preferences: self.preferences)
                    settings.names.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
                    self.saveCategoryNames(settings.names)
                }
            } catch { self?.message.stringValue = "Could not inspect category folders: \(error.localizedDescription)" }
        }
    }
    @objc private func showOrganisationPreview() {
        guard let board, board.needsOrganisation, let window, window.sheets.isEmpty,
              !isOrganising, !isCopying, !isOpening, !isCreatingProject else { return }
        offerOrganisation = false
        let missing = board.categoryOrder.filter { board.columnFolders[$0] == nil }.map(\.folderName)
        let unsorted = board.columnFolders[.unsorted] ?? board.yearURL.appendingPathComponent("unsorted")
        let alert = NSAlert()
        alert.messageText = "Organise this year into kanban folders?"
        alert.informativeText = "\(board.yearURL.path)\n\nCreate: \(missing.isEmpty ? "no missing folders" : missing.joined(separator: ", ")).\nMove \(board.looseProjects.count) project folders into \(unsorted.path). Their board status becomes Unsorted.\n\nAlready categorised projects, loose files and hidden items stay in place. Existing destinations are never merged or replaced."
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 180))
        text.isEditable = false
        text.isRichText = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.font = WorkspaceAppearance.Typography.metadata
        text.string = board.looseProjects.isEmpty ? "No project folders need moving." : board.looseProjects.map {
            "\($0.url.path) → \(unsorted.appendingPathComponent($0.name).path)"
        }.joined(separator: "\n\n")
        text.setAccessibilityLabel("Project folder moves to confirm")
        let scroll = NSScrollView(frame: text.frame)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        let remember = NSButton(checkboxWithTitle: "Remember this choice for this year", target: nil, action: nil)
        remember.setAccessibilityLabel("Remember declining organisation for this year")
        let accessory = NSStackView(views: [scroll, remember])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 8
        accessory.setFrameSize(NSSize(width: 500, height: 210))
        scroll.setFrameSize(NSSize(width: 500, height: 180))
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Organise folders")
        alert.addButton(withTitle: "Not now")
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                organiseProjects(in: board)
            } else if remember.state == .on {
                var dismissed = Set(preferences.stringArray(forKey: "dismissedOrganisationPrompts") ?? [])
                dismissed.insert(board.yearID)
                preferences.set(dismissed.sorted(), forKey: "dismissedOrganisationPrompts")
            }
        }
    }
    func organiseProjects(in target: ProjectBoard) {
        guard !isOrganising else { return }
        var dismissed = Set(preferences.stringArray(forKey: "dismissedOrganisationPrompts") ?? [])
        dismissed.remove(target.yearID)
        preferences.set(dismissed.sorted(), forKey: "dismissedOrganisationPrompts")
        isOrganising = true
        organisationIssue = nil
        updateContext()
        Task { [weak self, store] in
            do { try await store.organise(target) }
            catch { self?.organisationIssue = error.localizedDescription }
            guard let self else { return }
            isOrganising = false
            updateContext()
            refreshBoard()
        }
    }
    @objc private func toggleColumnVisibility(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let column = ProjectColumn(folderName: name) else { return }
        if hiddenColumns.contains(column) { hiddenColumns.remove(column) }
        else { hiddenColumns.insert(column) }
        preferences.set(hiddenColumns.map(\.rawValue).sorted(), forKey: "hiddenProjectColumns")
        renderBoard()
    }
    @objc private func showAllColumns() {
        hiddenColumns.removeAll()
        preferences.removeObject(forKey: "hiddenProjectColumns")
        renderBoard()
    }
    private func renderBoard() {
        let columns = board?.categoryOrder ?? ProjectColumn.allCases
        columnsMenu.removeAllItems()
        let count = columns.filter(hiddenColumns.contains).count
        columnsMenu.addItem(withTitle: count == 0 ? "Columns" : "Columns · \(count) \(count == 1 ? "column" : "columns") hidden")
        columnsMenu.menu?.autoenablesItems = false
        for column in columns {
            let item = NSMenuItem(title: column.rawValue, action: #selector(toggleColumnVisibility(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.folderName
            item.state = hiddenColumns.contains(column) ? .off : .on
            columnsMenu.menu?.addItem(item)
        }
        columnsMenu.menu?.addItem(.separator())
        let showAll = NSMenuItem(title: "Show all columns", action: #selector(showAllColumns), keyEquivalent: "")
        showAll.target = self
        showAll.isEnabled = count > 0
        columnsMenu.menu?.addItem(showAll)
        isRendering = true
        defer { isRendering = false }
        for view in boardColumns.arrangedSubviews {
            boardColumns.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        projectTables = [:]
        columnWidths = []
        if columns.allSatisfy(hiddenColumns.contains) {
            boardColumns.addArrangedSubview(NSTextField(labelWithString: "All columns are hidden. Choose Columns to show them."))
        }
        for column in columns where !hiddenColumns.contains(column) {
            let projects = board?.projects.filter { $0.column == column } ?? []
            let missing = board?.isOrganised == true && board?.columnFolders[column] == nil
            let title = NSTextField(labelWithString: column.rawValue)
            title.font = WorkspaceAppearance.Typography.item
            let count = WorkspaceComponents.label(missing ? "missing" : String(projects.count), metadata: true)
            let laneHeading = stack([title, count])
            let cards = ProjectCardTableView()
            configure(cards, label: "\(column.rawValue) projects", rowHeight: WorkspaceAppearance.Metrics.card)
            cards.backgroundColor = .clear
            cards.intercellSpacing = NSSize(width: 0, height: 4)
            cards.selectionHighlightStyle = .regular
            // Open on the completed click, so selecting a row can still begin a drag.
            cards.target = self
            cards.action = #selector(projectCardClicked(_:))
            cards.doubleAction = #selector(projectCardClicked(_:))
            cards.identifier = NSUserInterfaceItemIdentifier(column.rawValue)
            cards.registerForDraggedTypes([Self.projectDrag])
            cards.setDraggingSourceOperationMask(.move, forLocal: true)
            projectTables[cards] = projects
            cards.reloadData()
            let menu = NSMenu()
            let open = NSMenuItem(title: "Open project", action: #selector(openCard(_:)), keyEquivalent: "")
            open.target = self
            open.representedObject = column.rawValue
            menu.addItem(open)
            let item = NSMenuItem(
                title: "Open in Finder", action: #selector(openCardInFinder(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.rawValue
            menu.addItem(item)
            let moves = NSMenu()
            for destination in columns {
                let action = NSMenuItem(title: destination.rawValue, action: #selector(moveCard(_:)), keyEquivalent: "")
                action.target = self
                action.representedObject = [column.rawValue, destination.rawValue]
                moves.addItem(action)
            }
            let moveItem = NSMenuItem(title: "Move to", action: nil, keyEquivalent: "")
            moveItem.submenu = moves
            menu.addItem(moveItem)
            cards.menu = menu
            let scroller = scroll(cards)
            scroller.drawsBackground = false
            let lane = stack([laneHeading], vertical: true)
            let rule = WorkspaceSurface(.separatorColor)
            rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
            lane.addArrangedSubview(rule)
            rule.widthAnchor.constraint(equalTo: lane.widthAnchor).isActive = true
            lane.addArrangedSubview(scroller)
            boardColumns.addArrangedSubview(lane)
            let width = lane.widthAnchor.constraint(equalToConstant: 155)
            width.isActive = true
            columnWidths.append(width)
            lane.heightAnchor.constraint(equalTo: boardColumns.heightAnchor).isActive = true
            scroller.widthAnchor.constraint(equalTo: lane.widthAnchor).isActive = true
        }
        resizeBoardColumns()
    }
    private func resizeBoardColumns() {
        guard !columnWidths.isEmpty else { return }
        // Keep document sizing out of the clip-view constraint graph; linking them fixes the window width.
        let gaps = boardColumns.spacing * CGFloat(columnWidths.count - 1)
        let width = max(155, (boardScroll.contentSize.width - gaps) / CGFloat(columnWidths.count))
        for constraint in columnWidths where abs(constraint.constant - width) > 0.5 {
            constraint.constant = width
        }
    }
    func selectProject(_ project: ProjectFolder) {
        guard !isNavigatingProjects else { return }
        selectedProject = project
        currentDirectory = project.url
        showPage(.projects)
        updateContext()
        loadFiles()
    }
    @objc private func projectCardClicked(_ sender: NSTableView) {
        if let projects = projectTables[sender], projects.indices.contains(sender.selectedRow) {
            selectProject(projects[sender.selectedRow])
        }
    }
    @objc private func backToBoard() {
        guard !isNavigatingProjects else { return }
        selectedProject = nil
        currentDirectory = nil
        updateContext()
        loadFiles()
    }
    @objc private func upFolder() {
        guard let selectedProject, let directory = currentDirectory,
            directory.standardizedFileURL != selectedProject.url.standardizedFileURL
        else { return }
        browseDirectory(directory.deletingLastPathComponent())
    }
    @objc private func returnToProject() {
        guard let (project, directory) = activeNoteProjectContext() else { return }
        selectedProject = project
        currentDirectory = directory ?? project.url
        sourceProject = project
        showPage(.projects)
        updateContext()
        loadFiles()
    }
    private func activeNoteProjectContext() -> (ProjectFolder, URL?)? {
        guard let noteURL = activeNote?.fileURL?.standardizedFileURL,
              let projects = board?.projects else { return nil }
        let entry = quickNotes.first { $0.id == activeNoteIdentity }
            ?? quickNotes.first { $0.url.standardizedFileURL == noteURL }
        for project in projects {
            if sourceProject?.id == project.id || entry?.filedProject?.id == project.id {
                let directory = path(noteURL, isInside: project.url) ? noteURL.deletingLastPathComponent() : nil
                return (project, directory)
            }
            if let assignment = entry?.assignments.first(where: {
                path(URL(fileURLWithPath: $0.path).standardizedFileURL, isInside: project.url)
            }) {
                return (project, URL(fileURLWithPath: assignment.path).deletingLastPathComponent())
            }
            if path(noteURL, isInside: project.url) {
                return (project, noteURL.deletingLastPathComponent())
            }
        }
        return nil
    }
    private func path(_ url: URL, isInside directory: URL) -> Bool {
        let child = url.standardizedFileURL.path
        let parent = directory.standardizedFileURL.path
        return child == parent || child.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
    }
    private func loadFiles() {
        filesTask?.cancel()
        filesGeneration += 1
        let generation = filesGeneration
        files = []
        filesTable.reloadData()
        updateNavigationChrome()
        guard let project = selectedProject else {
            recordProjectLocation()
            return
        }
        let directory = currentDirectory ?? project.url
        folderLabel.stringValue = directory == project.url ? "Project root" : String(directory.path.dropFirst(project.url.path.count + 1))
        upButton.isEnabled = directory.standardizedFileURL != project.url.standardizedFileURL
        filesTask = Task { [weak self, store] in
            do {
                let loaded = try await store.files(in: project, directory: directory)
                guard !Task.isCancelled, let self, generation == filesGeneration else { return }
                files = loaded
                filesTable.reloadData()
                recordProjectLocation()
                updateNavigationChrome()
            } catch {
                guard !Task.isCancelled, let self, generation == filesGeneration else { return }
                message.stringValue = "Could not browse folder: \(error.localizedDescription)"
            }
        }
    }
    private func updateContext() {
        window?.isRestorable = activeNote != nil && !isUntouchedCapture
        newProjectButton.isEnabled = board != nil && loadTask == nil && !isCreatingProject && !isOrganising
        organiseButton.isHidden = board?.needsOrganisation != true
        organiseButton.isEnabled = board != nil && loadTask == nil && !isOrganising && !isCopying && !isCreatingProject && !isOpening
        if let note = activeNote { window?.title = windowTitle(forDocumentDisplayName: note.displayName ?? "Note") }
        projectsHeading.stringValue = selectedProject == nil ? "Projects in \(year)" : "Project files"
        projectsHeading.font = selectedProject == nil ? WorkspaceAppearance.Typography.metadata : WorkspaceAppearance.Typography.heading
        projectsHeading.toolTip = selectedProject?.name
        projectsSubtitle.stringValue = selectedProject.map { "Project folder · " + $0.column.rawValue }
            ?? board.map { "\($0.projects.count) projects · \($0.yearURL.lastPathComponent)" }
            ?? "Choose a Projects folder to get started"
        projectsSubtitle.isHidden = selectedProject == nil && board != nil
        boardActions.isHidden = selectedProject != nil
        let moveColumns = board?.categoryOrder ?? ProjectColumn.allCases
        if columnPicker.itemTitles != moveColumns.map(\.rawValue) {
            columnPicker.removeAllItems()
            columnPicker.addItems(withTitles: moveColumns.map(\.rawValue))
        }
        columnPicker.selectItem(withTitle: (selectedProject?.column ?? .unsorted).rawValue)
        columnPicker.isEnabled = selectedProject != nil && board?.metadataIssue == nil && !isOrganising && !isProjectChangeInProgress
        projectMoveUndoButton.isHidden = !canUndoProjectMove
        projectsFeedback.update(projectsLoadState, noun: "projects")
        if canUndoProjectMove { projectsFeedback.label.stringValue = message.stringValue }
        projectsFeedback.isHidden = selectedProject != nil
        renameProjectButton.isEnabled = selectedProject != nil && !isProjectChangeInProgress && !isOrganising
        finderButton.isEnabled = selectedProject != nil
        boardScroll.isHidden = selectedProject != nil
        projectContext.isHidden = selectedProject == nil
        folderToolbar.isHidden = selectedProject == nil
        filesScroll.isHidden = selectedProject == nil
        updateDocumentHeader()
        updateNavigationChrome()
        refreshCurrentNoteVisit()
    }
    private func refreshCurrentNoteVisit() {
        guard !isOpening, !isSwitchingDocument, !isNavigatingWorkspace,
              page == .notes, workspaceHistory.indices.contains(workspaceHistoryIndex),
              workspaceHistory[workspaceHistoryIndex].page == .notes,
              let url = activeNote?.fileURL?.standardizedFileURL else { return }
        workspaceHistory[workspaceHistoryIndex] = WorkspaceVisit(
            page: .notes, noteURL: url, noteIdentity: activeNoteIdentity,
            isFreshCapture: activeNote === newCapture,
            projectHistoryIndex: sourceProject == nil ? nil : projectHistoryIndex,
            docsItemID: nil, noteProject: sourceProject)
    }
    private func updateNavigationChrome() {
        toolbar.validateVisibleItems()
        let desired = page == .docs ? [] : ["more", "new"]
        for name in ["more", "new"] {
            if let index = toolbar.items.firstIndex(where: { $0.itemIdentifier.rawValue == name }) {
                let expected = page == .projects ? newProjectButton : newButton
                if !desired.contains(name) || (name == "new" && toolbar.items[index].view !== expected) {
                    toolbar.removeItem(at: index)
                }
            }
        }
        for name in desired where !toolbar.items.contains(where: { $0.itemIdentifier.rawValue == name }) {
            toolbar.insertItem(withItemIdentifier: .init(name), at: toolbar.items.count)
        }
        if let more = toolbar.items.first(where: { $0.itemIdentifier.rawValue == "more" }) as? NSMenuToolbarItem {
            if page == .notes { more.menu = quickNotesMenu() }
            else {
                let menu = NSMenu()
                let location = NSMenuItem(title: "Change location…", action: #selector(changeLocation), keyEquivalent: "")
                location.target = self; menu.addItem(location); more.menu = menu
            }
        }
        toolbar.validateVisibleItems()
        window?.title = windowTitle(forDocumentDisplayName: activeNote?.displayName ?? "New note")
        window?.representedURL = page == .notes && !isUntouchedCapture ? activeNote?.fileURL : nil
        changeLocationButton.isHidden = page != .projects
        changeLocationButton.isEnabled = !isNavigatingProjects && !isOrganising && !isCreatingProject
        if page == .projects {
            pathControl.placeholderString = "Choose a Projects folder"
            pathControl.url = currentDirectory ?? board?.yearURL ?? root?.appendingPathComponent(String(year))
            breadcrumb.stringValue = "Projects / \(year)" + (selectedProject.map { " / " + $0.name } ?? "")
        } else if page == .notes {
            pathControl.url = isUntouchedCapture ? nil : activeNote?.fileURL
            pathControl.placeholderString = ""
            breadcrumb.stringValue = "Quick Notes / To assign"
        } else {
            pathControl.url = docsController.selectedURL ?? root?.appendingPathComponent(String(year), isDirectory: true)
            pathControl.placeholderString = "Choose a Projects folder to use Docs"
            breadcrumb.stringValue = "Docs / \(year) / To file"
        }
        pathControl.toolTip = pathControl.url?.path
    }
    private func recordProjectLocation() {
        guard !isNavigatingProjects, let root, let board,
              board.yearURL == root.appendingPathComponent(String(year)) else { return }
        let location = ProjectLocation(root: root, year: year, yearID: board.yearID,
                                       project: selectedProject, directory: currentDirectory)
        if projectHistory.indices.contains(projectHistoryIndex) {
            let previous = projectHistory[projectHistoryIndex]
            let relative: (ProjectLocation) -> String? = { value in
                guard let folder = value.project, let directory = value.directory else { return nil }
                return String(directory.path.dropFirst(folder.url.path.count))
            }
            if previous.root == root, previous.yearID == board.yearID,
               previous.project?.id == selectedProject?.id, relative(previous) == relative(location) {
                projectHistory[projectHistoryIndex] = location
                recordWorkspaceVisit()
                updateNavigationChrome()
                return
            }
        }
        projectHistory.append(location)
        projectHistoryIndex = projectHistory.count - 1
        recordWorkspaceVisit()
        updateNavigationChrome()
    }
    private func recordWorkspaceVisit() {
        guard !isNavigatingWorkspace else { return }
        var visit: WorkspaceVisit
        switch page {
        case .notes:
            visit = WorkspaceVisit(page: .notes,
                noteURL: activeNote?.fileURL?.standardizedFileURL,
                noteIdentity: activeNoteIdentity,
                isFreshCapture: activeNote === newCapture,
                projectHistoryIndex: sourceProject == nil ? nil : projectHistoryIndex,
                docsItemID: nil)
        case .projects:
            guard projectHistory.indices.contains(projectHistoryIndex) else { return }
            visit = WorkspaceVisit(page: .projects, noteURL: nil, noteIdentity: nil,
                isFreshCapture: false, projectHistoryIndex: projectHistoryIndex,
                docsItemID: nil)
        case .docs:
            visit = WorkspaceVisit(page: .docs, noteURL: nil, noteIdentity: nil,
                isFreshCapture: false, projectHistoryIndex: nil,
                docsItemID: docsController.visitState)
        }
        if page == .notes { visit.noteProject = sourceProject }
        if workspaceHistory.indices.contains(workspaceHistoryIndex) {
            let current = workspaceHistory[workspaceHistoryIndex]
            if current.page == visit.page, current.noteURL == visit.noteURL,
               current.noteIdentity == visit.noteIdentity, current.isFreshCapture == visit.isFreshCapture,
               current.projectHistoryIndex == visit.projectHistoryIndex,
               current.docsItemID == visit.docsItemID {
                workspaceHistory[workspaceHistoryIndex] = visit
                return
            }
        }
        workspaceHistory = Array(workspaceHistory.prefix(workspaceHistoryIndex + 1))
        workspaceHistory.append(visit)
        workspaceHistoryIndex = workspaceHistory.count - 1
        updateNavigationChrome()
    }
    @objc func goBack() {
        Task { await navigateWorkspaceHistory(by: -1) }
    }
    @objc func goForward() {
        Task { await navigateWorkspaceHistory(by: 1) }
    }
    @discardableResult
    func navigateWorkspaceHistory(by offset: Int) async -> Bool {
        let destination = workspaceHistoryIndex + offset
        guard abs(offset) == 1, workspaceHistory.indices.contains(destination),
              !isNavigatingWorkspace, !isNavigatingProjects, !isOpening,
              !isOrganising, !isCreatingProject else { return false }
        isNavigatingWorkspace = true
        defer { isNavigatingWorkspace = false; updateNavigationChrome() }
        let visit = workspaceHistory[destination]
        let restored: Bool
        if visit.page == .projects {
            guard let projectIndex = visit.projectHistoryIndex else { return false }
            restored = await navigateProjectsHistory(to: projectIndex, showProjectsPage: true)
        } else if visit.page == .docs {
            showPage(.docs)
            docsController.restoreVisit(id: visit.docsItemID)
            restored = true
        } else if let originalURL = visit.noteURL {
            var noteURL = originalURL
            var context = visit.noteProject
            if let previous = visit.noteProject {
                do {
                    let yearURL = previous.yearURL
                    guard let visitedYear = Int(yearURL.lastPathComponent) else { throw CocoaError(.fileNoSuchFile) }
                    let parent = yearURL.deletingLastPathComponent()
                    let loaded = try await store.load(projectsRoot: parent, year: visitedYear,
                        categories: ProjectCategorySettings.load(for: parent, preferences: preferences).columns)
                    guard let updated = loaded.projects.first(where: { $0.id == previous.id }),
                          let moved = relocated(originalURL, from: previous.url, to: updated.url) else { throw CocoaError(.fileNoSuchFile) }
                    noteURL = moved; context = updated
                } catch {
                    message.stringValue = "This note's project is missing or unavailable."
                    return false
                }
            }
            if activeNote?.fileURL?.standardizedFileURL == noteURL {
                // The live document owns its pending text and Undo; revisiting it must not reopen it.
                sourceProject = context; showPage(.notes); restored = true
            } else if visit.isFreshCapture && visit.noteIdentity == nil {
                restored = await withCheckedContinuation { continuation in
                    createFreshCapture { continuation.resume(returning: $0) }
                }
            } else if let expectedIdentity = visit.noteIdentity,
                      (try? await notesStore.identity(of: noteURL)) == expectedIdentity {
                restored = await withCheckedContinuation { continuation in
                    openNote(noteURL, project: context) { continuation.resume(returning: $0) }
                }
            } else {
                message.stringValue = "This note is missing or has been replaced since this location was visited."
                restored = false
            }
        } else {
            restored = await withCheckedContinuation { continuation in
                createFreshCapture { continuation.resume(returning: $0) }
            }
        }
        if restored { workspaceHistoryIndex = destination }
        return restored
    }
    @discardableResult
    func navigateProjectsHistory(by offset: Int) async -> Bool {
        guard page == .projects else { return false }
        return await navigateWorkspaceHistory(by: offset)
    }
    private func navigateProjectsHistory(to destination: Int, showProjectsPage: Bool) async -> Bool {
        guard !isNavigatingProjects, !isOrganising, !isCreatingProject,
              projectHistory.indices.contains(destination) else { return false }
        let location = projectHistory[destination]
        isNavigatingProjects = true
        locationGeneration += 1
        let generation = locationGeneration
        filesGeneration += 1; filesTask?.cancel()
        loadGeneration += 1; loadTask?.cancel(); loadTask = nil
        updateNavigationChrome()
        defer { isNavigatingProjects = false; updateNavigationChrome() }
        do {
            let loaded = try await store.load(projectsRoot: location.root, year: location.year,
                categories: ProjectCategorySettings.load(for: location.root, preferences: preferences).columns)
            guard loaded.yearID == location.yearID else { throw CocoaError(.fileNoSuchFile) }
            let project = loaded.projects.first { $0.id == location.project?.id }
            if location.project != nil && project == nil { throw CocoaError(.fileNoSuchFile) }
            let directory: URL?
            let entries: [ProjectFile]
            if let project, let previous = location.project, let oldDirectory = location.directory {
                directory = relocated(oldDirectory, from: previous.url, to: project.url)
                guard let directory else { throw CocoaError(.fileNoSuchFile) }
                entries = try await store.files(in: project, directory: directory)
            } else { directory = nil; entries = [] }
            guard generation == locationGeneration else { throw CancellationError() }
            // Pending scans must not replace the successfully validated history destination.
            loadGeneration += 1; loadTask?.cancel(); loadTask = nil
            filesGeneration += 1; filesTask?.cancel()
            root = location.root; year = location.year; board = loaded
            selectedProject = project; currentDirectory = directory; files = entries
            yearPicker.removeAllItems(); yearPicker.addItems(withTitles: loaded.years.map(String.init))
            yearPicker.selectItem(withTitle: String(year))
            projectHistoryIndex = destination
            if showProjectsPage { page = .projects }
            notesPage.isHidden = page != .notes
            projectsPage.isHidden = page != .projects
            docsPage.isHidden = page != .docs
            selectNavigationRow()
            offerOrganisation = false
            observeProjects(); renderBoard(); filesTable.reloadData(); updateContext()
            docsController.setContext(yearURL: root?.appendingPathComponent(String(year), isDirectory: true),
                                      projects: loaded.projects)
            message.stringValue = loaded.metadataIssue ?? ""
            return true
        } catch {
            message.stringValue = "Could not revisit folder: \(error.localizedDescription)"
            return false
        }
    }
    func navigateToProjectDirectory(_ directory: URL) async throws {
        guard let project = selectedProject, !isNavigatingProjects else { throw CocoaError(.userCancelled) }
        filesGeneration += 1; filesTask?.cancel()
        let generation = filesGeneration
        let entries = try await store.files(in: project, directory: directory)
        guard selectedProject?.id == project.id, generation == filesGeneration,
              !isNavigatingProjects else { throw CancellationError() }
        currentDirectory = directory; files = entries
        filesTable.reloadData(); updateContext(); recordProjectLocation()
    }
    private func browseDirectory(_ directory: URL) {
        Task { [weak self] in
            do { try await self?.navigateToProjectDirectory(directory) }
            catch { self?.message.stringValue = "Could not browse folder: \(error.localizedDescription)" }
        }
    }
    @objc private func pathClicked() {
        guard let url = pathControl.clickedPathItem?.url else { return }
        if page == .notes { revealNote(); return }
        if page == .docs {
            if docsController.selectedURL != nil { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            else { pickProjectsFolder(startingAt: url) }
            return
        }
        if let project = selectedProject,
           url == project.url || url.path.hasPrefix(project.url.path + "/") {
            browseDirectory(url)
        } else if let board, url == board.yearURL || board.columnFolders.values.contains(url) {
            backToBoard()
        } else {
            // Ancestors outside the year are workspace choices, never implicit root changes.
            pickProjectsFolder(startingAt: url)
        }
    }
    @objc private func moveCard(_ sender: NSMenuItem) {
        guard let names = sender.representedObject as? [String], names.count == 2,
              let column = ProjectColumn(rawValue: names[1]),
              let project = projectCardForMenu(inColumn: names[0]) else { return }
        move(project, to: column)
    }
    @objc private func moveProject() {
        if let project = selectedProject,
            let column = ProjectColumn(rawValue: columnPicker.titleOfSelectedItem ?? "")
        {
            move(project, to: column)
        }
    }
    private func move(_ project: ProjectFolder, to column: ProjectColumn) {
        guard !isOrganising, !isProjectChangeInProgress, project.column != column,
              let yearID = board?.yearID else { return }
        columnPicker.isEnabled = false
        isProjectChangeInProgress = true
        updateContext()
        let categories = board?.categoryOrder ?? ProjectColumn.allCases
        Task { [weak self, store] in
            defer { self?.isProjectChangeInProgress = false; self?.updateContext() }
            do {
                let after = try await store.setColumn(column, for: project, categories: categories)
                guard let self else { return }
                self.projectChange = ProjectChange(yearID: yearID, kind: .move, before: project, after: after)
                self.pendingProjectMoveFeedback = "Moved ‘\(project.name)’ to \(after.column.rawValue)."
                self.refreshBoard()
            } catch {
                self?.message.stringValue = "Could not change column: \(error.localizedDescription)"
                self?.updateContext()
            }
        }
    }
    @objc private func renameSelectedProject() {
        guard let project = selectedProject, !isProjectChangeInProgress,
              let yearID = board?.yearID else { return }
        let alert = NSAlert()
        alert.messageText = "Rename project"
        alert.informativeText = "This renames the project folder in place. An existing name will never be replaced."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: project.name)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        isProjectChangeInProgress = true
        updateContext()
        Task { [weak self, store] in
            defer { self?.isProjectChangeInProgress = false; self?.updateContext() }
            do {
                let after = try await store.renameProject(project, to: field.stringValue)
                guard let self else { return }
                self.projectChange = ProjectChange(yearID: yearID, kind: .rename, before: project, after: after)
                self.refreshBoard()
            } catch {
                self?.message.stringValue = "Could not rename project: \(error.localizedDescription)"
                self?.updateContext()
            }
        }
    }
    func undoProjectChange() { applyProjectChange(redo: false) }
    func redoProjectChange() { applyProjectChange(redo: true) }
    private func applyProjectChange(redo: Bool) {
        guard !isProjectChangeInProgress, projectChangeIsApplicable(redo: redo),
              let change = projectChange,
              let current = board?.projects.first(where: { $0.id == (redo ? change.before.id : change.after.id) }) else { return }
        let target = redo ? change.after : change.before
        isProjectChangeInProgress = true
        updateContext()
        let categories = board?.categoryOrder ?? ProjectColumn.allCases
        Task { [weak self, store] in
            defer { self?.isProjectChangeInProgress = false; self?.updateContext() }
            do {
                let restored: ProjectFolder
                if current.column != target.column {
                    restored = try await store.setColumn(target.column, for: current, categories: categories)
                } else if current.name != target.name {
                    restored = try await store.renameProject(current, to: target.name)
                } else { return }
                guard let self else { return }
                var updated = change
                updated.isUndone = !redo
                if redo { updated.after = restored } else { updated.before = restored }
                self.projectChange = updated
                if change.kind == .move {
                    self.pendingProjectMoveFeedback = "Moved ‘\(restored.name)’ to \(restored.column.rawValue)."
                }
                self.refreshBoard()
            } catch {
                self?.message.stringValue = "Could not \(redo ? "redo" : "undo") project change: \(error.localizedDescription)"
                self?.updateContext()
            }
        }
    }
    @objc private func undoProjectChangeAction() { undoProjectChange() }
    @objc private func openProjectInFinder() {
        if let project = selectedProject { NSWorkspace.shared.open(project.url) }
    }
    @objc private func openCard(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? String,
              let project = projectCardForMenu(inColumn: column) else { return }
        selectProject(project)
    }
    @objc private func openCardInFinder(_ sender: NSMenuItem) {
        guard let column = sender.representedObject as? String,
              let project = projectCardForMenu(inColumn: column) else { return }
        NSWorkspace.shared.open(project.url)
    }
    private func projectCardForMenu(inColumn column: String) -> ProjectFolder? {
        guard let table = projectTables.keys.first(where: { $0.identifier?.rawValue == column }),
              let projects = projectTables[table] else { return nil }
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        return projects.indices.contains(row) ? projects[row] : nil
    }
    @objc func chooseNote() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "md")!, UTType(filenameExtension: "markdown")!,
        ]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = panel.url { self?.openNote(url) }
        }
    }
    @objc private func revealNote() { performFileAction(external: false) }
    @objc private func openExternalEditor() { performFileAction(external: true) }
    private func performFileAction(external: Bool) {
        guard let note = activeNote, !isOpening, !isUntouchedCapture else { return }
        isOpening = true; updateContext()
        Task { [self] in
            let ready: Bool
            if external || note.isQuickDraft { ready = await note.saveForFileAction() }
            else { ready = true }
            if ready, let url = note.fileURL {
                if external {
                    if !NSWorkspace.shared.open(url) { message.stringValue = "Could not open the default Markdown editor." }
                } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } else { message.stringValue = "Could not save the note. Text is still here; retry before opening it elsewhere." }
            isOpening = false; updateContext()
        }
    }
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === noteSearchField {
            renderNotes()
        } else if field === filenameField {
            pendingFilename = filenameField.stringValue
        }
    }
    @objc private func renameCurrentNote() {
        guard let note = activeNote, !isOpening else { return }
        let name = filenameField.stringValue
        isOpening = true; updateContext()
        Task { [self] in
            do { try await renameNote(note, to: name) }
            catch { message.stringValue = "Could not rename: \(error.localizedDescription). The original is retained." }
            isOpening = false; updateContext()
        }
    }
    func renameNote(_ note: MarkdownDocument, to filename: String) async throws {
        let source = note.fileURL
        try await note.renameFile(to: filename)
        if activeNote === note, let destination = note.fileURL {
            pendingFilename = nil
            let root = note.isQuickDraft ? quickDraftRoot(for: note.fileURL) : notesCollectionRoot
            if let root, let loaded = try? await notesStore.loadRecursively(in: root, metadataRoots: quickDraftRoots) {
                activeQuickEntry = loaded.notes.first { $0.url.standardizedFileURL == destination.standardizedFileURL }
            }
        }
        if let source, let destination = note.fileURL,
           await reconcileRename(from: source, to: destination) {
            message.stringValue = "Renamed to \(destination.path)."
        }
        updateContext(); refreshNotes(); loadFiles()
    }
    private func reconcileRename(from source: URL, to destination: URL) async -> Bool {
        var complete = true
        for root in Set(quickDraftRoots + [notesCollectionRoot]) {
            do { try await notesStore.reconcileRename(in: root, from: source, to: destination) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { continue }
            catch {
                complete = false
                message.stringValue = "File renamed to \(destination.path), but assignment history could not be updated: \(error.localizedDescription)"
            }
        }
        return complete
    }
    @objc private func renameProjectFile(_ sender: NSButton) {
        guard !isOpening, files.indices.contains(sender.tag), let project = selectedProject else { return }
        let entry = files[sender.tag]
        let alert = NSAlert()
        alert.messageText = "Rename Markdown note"
        alert.informativeText = "The file stays in this project folder. Existing files will not be replaced."
        let field = NSTextField(string: entry.name)
        field.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        field.setAccessibilityLabel("New note filename")
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let name = field.stringValue
            isOpening = true; updateContext()
            Task { [self] in
                do { try await renameProjectNote(entry.url, to: name, in: project) }
                catch { message.stringValue = "Could not rename: \(error.localizedDescription). The original is retained." }
                isOpening = false; updateContext()
            }
        }
    }
    func renameProjectNote(_ source: URL, to filename: String, in project: ProjectFolder) async throws {
        let source = try await store.markdownFile(source, in: project)
        if let note = NSDocumentController.shared.document(for: source) as? MarkdownDocument {
            try await renameNote(note, to: filename)
        } else {
            let destination = try await store.renameNote(source, to: filename, in: project)
            if await reconcileRename(from: source, to: destination) {
                message.stringValue = "Renamed to \(destination.path)."
            }
            loadFiles(); refreshNotes()
        }
    }
    func openNote(_ url: URL, project: ProjectFolder? = nil, completion: @escaping (Bool) -> Void = { _ in })
    {
        guard !isOpening else {
            completion(false)
            return
        }
        present()
        isOpening = true
        Task { [weak self, notesStore, store] in
            if let self, let filed = quickNotes.first(where: { $0.isFiled && $0.url.standardizedFileURL == url.standardizedFileURL }) {
                do {
                    guard let folder = filed.filedProject else { throw CocoaError(.fileNoSuchFile) }
                    _ = try await store.markdownFile(url, in: folder)
                } catch {
                    isOpening = false
                    message.stringValue = "Could not open filed note: \(error.localizedDescription)"
                    completion(false)
                    return
                }
            }
            let canonical = await notesStore.canonicalFileURL(url)
            let identity = try? await notesStore.identity(of: canonical)
            NSDocumentController.shared.openDocument(withContentsOf: canonical, display: false) {
                [weak self] incoming, alreadyOpen, error in
                guard let self else {
                    completion(false)
                    return
                }
                guard let note = incoming as? MarkdownDocument, error == nil else {
                    isOpening = false
                    message.stringValue =
                        "Could not open note: \(error?.localizedDescription ?? "Unsupported document")"
                    completion(false)
                    return
                }
                let context = project ?? quickNotes.first { $0.url.standardizedFileURL == canonical.standardizedFileURL }?.filedProject
                switchDocument(note, alreadyOpen: alreadyOpen, project: context,
                               identity: identity, completion: completion)
            }
        }
    }
    private func switchDocument(_ note: MarkdownDocument, alreadyOpen: Bool, project: ProjectFolder?,
                                identity: String?,
                                completion: @escaping (Bool) -> Void) {
        if note === activeNote {
            isOpening = false
            sourceProject = project
            activeNoteIdentity = identity ?? activeNoteIdentity
            updateContext()
            renderNotes()
            showPage(.notes)
            if !isNavigatingWorkspace { recordWorkspaceVisit() }
            completion(true)
            return
        }
        let finish: (Bool) -> Void = { [weak self] allowed in
            guard let self else { return }
            closeDecision = nil
            isOpening = false
            if allowed {
                isSwitchingDocument = true
                attach(note)
                sourceProject = project
                activeNoteIdentity = identity
                updateContext()
                renderNotes()
                showPage(.notes)
                isSwitchingDocument = false
                if !isNavigatingWorkspace { recordWorkspaceVisit() }
            } else {
                if !alreadyOpen { note.close() }
                showPage(page)
            }
            selectActiveRow()
            completion(allowed)
        }
        if let current = activeNote {
            closeDecision = CloseDecision(finish)
            current.canClose(withDelegate: closeDecision!,
                shouldClose: #selector(CloseDecision.document(_:shouldClose:contextInfo:)), contextInfo: nil)
        } else { finish(true) }
    }
    func attach(_ note: MarkdownDocument) {
        guard note !== activeNote else { return }
        pendingFilename = nil
        if let old = activeNote {
            old.onFileSaved = nil
            old.onFileWillSave = nil
            old.onFirstEdit = nil
            old.onSaveStateChanged = nil
            old.removeWindowController(self)
            old.close()
        }
        for controller in note.windowControllers {
            note.removeWindowController(controller)
            controller.close()
        }
        for view in editorContainer.subviews { view.removeFromSuperview() }
        if let url = note.fileURL, quickDraftRoot(for: url) != nil {
            note.configureDraft(at: url, parentMustExist: url.deletingLastPathComponent().standardizedFileURL == draftsRoot.standardizedFileURL && previousDraftsRoot != nil)
        }
        pin(note.makeEditorView(showsSaveStatus: false), in: editorContainer)
        note.addWindowController(self)
        activeNoteIdentity = nil
        sourceProject = nil
        activeQuickEntry = quickNotes.first {
            $0.url.standardizedFileURL == note.fileURL?.standardizedFileURL
        }
        note.onFirstEdit = { [weak self, weak note] in
            guard let self, activeNote === note else { return }
            updateContext()
            renderNotes()
        }
        note.onSaveStateChanged = { [weak self] in self?.updateDocumentHeader() }
        note.onFileWillSave = { [weak self] in self?.savingQuickEntry = self?.activeQuickEntry }
        note.onFileSaved = { [weak self, weak note] in if let note { self?.didSave(note) } }
        window?.title = windowTitle(forDocumentDisplayName: note.displayName ?? "Note")
        window?.makeFirstResponder(note.textView)
        updateContext()
        renderNotes()
        showPage(.notes)
    }
    private func didSave(_ note: MarkdownDocument) {
        updateContext()
        guard let savedURL = note.fileURL else { return }
        let previous = savingQuickEntry
        let historyRoot = previous?.isFiled == true ? (quickDraftRoot(for: savedURL) ?? draftsRoot)
            : (quickDraftRoot(for: savedURL) ?? notesCollectionRoot)
        Task { [weak self, notesStore] in
            let identity = try? await notesStore.identity(of: savedURL)
            if let self, self.activeNote === note {
                self.activeNoteIdentity = identity
                self.refreshCurrentNoteVisit()
            }
            if let self {
                for index in workspaceHistory.indices where workspaceHistory[index].noteURL == savedURL.standardizedFileURL {
                    workspaceHistory[index].noteIdentity = identity
                }
            }
            do {
                try await notesStore.reconcileSave(in: historyRoot, previous: previous, savedURL: savedURL)
            } catch {
                self?.message.stringValue =
                    "Note saved; assignment history could not be updated: \(error.localizedDescription)"
            }
            self?.refreshNotes()
        }
    }
    @objc private func copyCurrentNote() {
        guard activeNote != nil, !isCopying else { return }
        guard let projects = board?.projects, !projects.isEmpty else {
            showPage(.projects)
            message.stringValue = "Choose a Projects folder, then return to Quick Notes to assign this note."
            return
        }
        let menu = NSMenu()
        for project in projects {
            let item = NSMenuItem(
                title: project.name, action: #selector(assignSelectedProject(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = project.id
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: copyButton.bounds.height), in: copyButton)
    }
    @objc private func assignSelectedProject(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String,
            let project = board?.projects.first(where: { $0.id == id })
        {
            assignCurrentNote(to: project)
        }
    }
    func assignCurrentNote(to project: ProjectFolder) {
        guard let note = activeNote, !isUntouchedCapture, !isCopying, !isOpening else { return }
        let generatedName = note.fileURL.map(NoteFilename.isTemporary) == true
            && filenameField.stringValue == note.fileURL?.lastPathComponent
        let requestedName = (pendingFilename ?? (generatedName ? "" : filenameField.stringValue))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isCopying = true; isOpening = true; updateContext()
        Task { [self] in
            defer {
                isCopying = false; isOpening = false
                updateContext(); refreshNotes()
                if selectedProject?.id == project.id { loadFiles() }
            }
            do {
                guard await note.saveForFileAction() else { throw note.lastSaveError ?? CocoaError(.fileWriteUnknown) }
                let snapshot = try note.data(ofType: MarkdownDocument.markdownType)
                if note.isQuickDraft, let sourceRoot = quickDraftRoot(for: note.fileURL) {
                    let result = try await fileDraft(note, from: sourceRoot, named: requestedName, snapshot: snapshot, to: project)
                    message.stringValue = result.issue ?? "Filed in \(result.url.path)."
                    return
                }
                if note.fileURL?.deletingLastPathComponent().standardizedFileURL == project.url.appendingPathComponent("docs").standardizedFileURL {
                    if !requestedName.isEmpty, requestedName != note.fileURL?.lastPathComponent {
                        try await renameNote(note, to: requestedName)
                    }
                    sourceProject = project
                    message.stringValue = "Already filed in \(note.fileURL!.path). No extra copy was created."
                    return
                }
                if !requestedName.isEmpty, requestedName != note.fileURL?.lastPathComponent {
                    try await renameNote(note, to: requestedName)
                } else if let source = note.fileURL, note.isQuickDraft, NoteFilename.isTemporary(source) {
                    let suggested = NoteFilename.suggested(for: String(decoding: snapshot, as: UTF8.self))
                    for number in 1...1000 {
                        let filename = number == 1 ? suggested : String(suggested.dropLast(3)) + " \(number).md"
                        do { try await renameNote(note, to: filename); break }
                        catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
                            if number == 1000 { throw error }
                        }
                    }
                }
                let source = note.fileURL
                let name = source?.lastPathComponent ?? NoteFilename.suggested(for: String(decoding: snapshot, as: UTF8.self))
                let destination = try await store.copyNote(snapshot, named: name, to: project)
                do {
                    if let root = note.isQuickDraft ? quickDraftRoot(for: source) : notesCollectionRoot, let source {
                        try await notesStore.recordAssignment(in: root, source: source, project: project.name, destination: destination)
                    }
                    message.stringValue = "Saved to \(destination.path). The original remains open; edits to each file are independent."
                } catch {
                    message.stringValue = "Copy saved at \(destination.path), but assignment history could not be recorded: \(error.localizedDescription)"
                }
                refreshNotes()
                if selectedProject?.id == project.id { loadFiles() }
            } catch { message.stringValue = "Could not assign note: \(error.localizedDescription). Text is still here." }
        }
    }
    private func fileDraft(_ note: MarkdownDocument, from draftsRoot: URL, named requestedName: String, snapshot: Data,
                           to project: ProjectFolder) async throws -> (url: URL, issue: String?) {
        guard let source = note.fileURL else { throw CocoaError(.fileNoSuchFile) }
        let name = try NoteFilename.validated(!requestedName.isEmpty ? requestedName
            : (NoteFilename.isTemporary(source) ? NoteFilename.suggested(for: String(decoding: snapshot, as: UTF8.self)) : source.lastPathComponent))
        for _ in 0..<1000 {
            let destination = try await store.filingDestination(named: name, to: project)
            var reference: String?
            do {
                try await note.fileDraft(to: destination, validate: { [store] in try store.validate(project) }, prepare: { [notesStore, draftsRoot] source in
                    reference = try await notesStore.prepareFiling(in: draftsRoot, source: source, project: project, destination: destination)
                }, didMove: { [notesStore, draftsRoot] _ in
                    guard let reference else { throw CocoaError(.fileWriteUnknown) }
                    try await notesStore.completeFiling(in: draftsRoot, key: reference)
                })
            } catch {
                if let reference { try? await notesStore.cancelFiling(in: draftsRoot, key: reference) }
                if note.fileURL?.standardizedFileURL == destination.standardizedFileURL {
                    pendingFilename = nil
                    sourceProject = project
                    currentDirectory = destination.deletingLastPathComponent()
                    if let loaded = try? await notesStore.load(draftsRoot) {
                        activeQuickEntry = loaded.notes.first { $0.url.standardizedFileURL == destination.standardizedFileURL && $0.availabilityIssue == nil }
                    }
                    return (destination, "Note filed at \(destination.path), but filing could not finish: \(error.localizedDescription)")
                }
                if (error as NSError).domain == NSPOSIXErrorDomain, (error as NSError).code == Int(EEXIST) { continue }
                throw error
            }
            pendingFilename = nil
            sourceProject = project
            currentDirectory = destination.deletingLastPathComponent()
            let loaded = try await notesStore.load(draftsRoot)
            activeQuickEntry = loaded.notes.first { $0.url.standardizedFileURL == destination.standardizedFileURL }
            return (destination, nil)
        }
        throw CocoaError(.fileWriteFileExists)
    }
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === navigation { return 3 }
        if tableView === notesTable { return displayedNoteURLs.count }
        if tableView === filesTable { return files.count }
        return projectTables[tableView]?.count ?? 0
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if tableView === notesTable { return WorkspaceNoteRowView() }
        if projectTables[tableView] != nil { return WorkspaceProjectRowView() }
        return nil
    }
    private func fileCell(column: NSTableColumn?, row: Int) -> NSView? {
        let file = files[row]
        let markdown = !file.isDirectory && ["md", "markdown"].contains(file.url.pathExtension.lowercased())
        if column?.identifier.rawValue == "kind" {
            let kind = file.isDirectory ? "Folder" : (markdown ? "Markdown" : file.url.pathExtension.uppercased())
            return WorkspaceComponents.tableLabel(kind, metadata: true)
        }
        if column?.identifier.rawValue == "open" {
            guard markdown else { return nil }
            let cell = NSTableCellView()
            let open = WorkspaceComponents.button("Open in Quick Notes", role: .link, target: self,
                                                  action: #selector(openProjectMarkdown(_:)))
            open.tag = row
            open.setAccessibilityLabel("Open \(file.name) in Quick Notes")
            open.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(open)
            NSLayoutConstraint.activate([
                open.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                open.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
        let cell = NSTableCellView()
        let title = WorkspaceComponents.label(file.name); title.font = WorkspaceAppearance.Typography.item
        cell.textField = title; cell.toolTip = file.url.path
        let icon = NSImageView(image: NSImage(systemSymbolName: file.isDirectory ? "folder.fill" : "doc", accessibilityDescription: nil)!)
        icon.contentTintColor = file.isDirectory ? .controlAccentColor : .secondaryLabelColor
        for view in [icon, title] { view.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(view) }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === navigation {
            let names = ["Projects", "Quick Notes", "Docs"]
            let symbols = ["rectangle.split.3x1", "square.and.pencil", "doc.on.doc"]
            let cell = NSTableCellView()
            let icon = NSImageView(image: NSImage(systemSymbolName: symbols[row], accessibilityDescription: nil)!)
            icon.contentTintColor = .controlAccentColor
            let text = WorkspaceComponents.label(names[row]); cell.textField = text
            let line = stack([icon, text]); pin(line, in: cell, inset: WorkspaceAppearance.Metrics.gap)
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            return cell
        }
        if tableView === filesTable { return fileCell(column: tableColumn, row: row) }
        if let projects = projectTables[tableView] {
            let identifier = NSUserInterfaceItemIdentifier("project-card")
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ProjectCardCell
                ?? ProjectCardCell(frame: .zero)
            cell.identifier = identifier
            cell.textField?.stringValue = projects[row].name
            cell.toolTip = projects[row].name
            cell.textField?.toolTip = projects[row].name
            cell.setAccessibilityLabel(projects[row].name)
            cell.isValidProjectDropTarget = (tableView as? ProjectCardTableView)?.isValidProjectDropTarget == true
            return cell
        }
        let identifier = NSUserInterfaceItemIdentifier(tableView === notesTable ? "note" : "file")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let title = NSTextField(labelWithString: "")
            title.lineBreakMode = .byTruncatingMiddle
            cell.textField = title
            let labels = stack([title], vertical: true)
            if tableView === notesTable {
                let detail = NSTextField(labelWithString: "")
                detail.identifier = NSUserInterfaceItemIdentifier("detail")
                detail.font = WorkspaceAppearance.Typography.metadata
                detail.textColor = .secondaryLabelColor
                detail.lineBreakMode = .byTruncatingMiddle
                labels.addArrangedSubview(detail)
            }
            labels.spacing = 2
            fillWidths(labels)
            title.font = WorkspaceAppearance.Typography.item
            pin(labels, in: cell, inset: WorkspaceAppearance.Metrics.inset)
            labels.distribution = .gravityAreas
        }
        do {
            let url = displayedNoteURLs[row]
            cell.textField?.stringValue = url.lastPathComponent
            cell.toolTip = url.path
            let item = quickNotes.first { $0.url.standardizedFileURL == url.standardizedFileURL }
            let draft = quickDraftRoot(for: url) != nil
            if draft && NoteFilename.isTemporary(url) { cell.textField?.stringValue = "Draft · " + url.lastPathComponent.dropFirst(6).prefix(19) }
            var subtitle =
                item.map {
                    let location = $0.assignments.isEmpty ? ($0.projectName.map { "In \($0)" } ?? "To assign")
                        : ($0.isFiled ? "Filed in " : "Copied to ") + $0.assignments.map(\.project).joined(separator: ", ")
                    return $0.availabilityIssue == nil ? location : "Unavailable · " + location
                } ?? "Open file · \(url.deletingLastPathComponent().lastPathComponent)"
            if item == nil, let sourceProject, url.path.hasPrefix(sourceProject.url.path + "/") {
                subtitle = sourceProject.name + " / " + String(url.path.dropFirst(sourceProject.url.path.count + 1))
            }
            if let project = board?.projects.first(where: { path(url, isInside: $0.url) }) {
                let relative = String(url.deletingLastPathComponent().path.dropFirst(project.url.path.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                subtitle = project.name + " · " + (relative.isEmpty ? "project root" : relative)
            }
            if let item { subtitle += " · " + item.modified.formatted(date: .abbreviated, time: .shortened) }
            cell.setAccessibilityLabel(url.lastPathComponent + ", " + subtitle)
            func detail(in view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.identifier?.rawValue == "detail" { return field }
                return view.subviews.compactMap { detail(in: $0) }.first
            }
            detail(in: cell)?.stringValue = subtitle
        }
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isRendering, let table = notification.object as? NSTableView else { return }
        if table === navigation {
            switch table.selectedRow { case 0: projectsClicked(); case 1: notesClicked(); case 2: docsClicked(); default: break }
            return
        }
        if projectTables[table] != nil { return }
        if table === filesTable {
            guard files.indices.contains(table.selectedRow), let project = selectedProject else { return }
            let entry = files[table.selectedRow]
            if entry.isDirectory {
                browseDirectory(entry.url)
            } else if ["md", "markdown"].contains(entry.url.pathExtension.lowercased()) {
                openProjectMarkdown(entry, in: project)
            }
            return
        }
        let row = notesTable.selectedRow
        if displayedNoteURLs.indices.contains(row) {
            let url = displayedNoteURLs[row]
            if let issue = quickNotes.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL })?.availabilityIssue {
                message.stringValue = "Could not open filed note: " + issue
                selectActiveRow()
                return
            }
            let context =
                activeNote?.fileURL?.standardizedFileURL == displayedNoteURLs[row].standardizedFileURL
                ? sourceProject : nil
            openNote(url, project: context) { [weak self] _ in self?.selectActiveRow() }
        }
    }
    @objc private func openProjectMarkdown(_ sender: NSButton) {
        guard files.indices.contains(sender.tag), let project = selectedProject else { return }
        openProjectMarkdown(files[sender.tag], in: project)
    }
    private func openProjectMarkdown(_ file: ProjectFile, in project: ProjectFolder) {
        Task { [weak self, store] in
            do {
                let url = try await store.markdownFile(file.url, in: project)
                self?.openNote(url, project: project)
            } catch {
                self?.message.stringValue = "Could not open project note: \(error.localizedDescription)"
            }
        }
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let projects = projectTables[tableView], projects.indices.contains(row),
            board?.metadataIssue == nil
        else { return nil }
        let item = NSPasteboardItem()
        item.setString(projects[row].id, forType: Self.projectDrag)
        return item
    }
    private func droppedProject(_ info: any NSDraggingInfo) -> ProjectFolder? {
        guard let source = info.draggingSource as? NSTableView, projectTables[source] != nil,
            board?.metadataIssue == nil, let id = info.draggingPasteboard.string(forType: Self.projectDrag)
        else { return nil }
        return board?.projects.first { $0.id == id }
    }
    func tableView(
        _ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard let target = tableView as? ProjectCardTableView,
              let project = droppedProject(info),
              let column = ProjectColumn(rawValue: tableView.identifier?.rawValue ?? ""),
              project.column != column, !isProjectChangeInProgress, !isOrganising else {
            (tableView as? ProjectCardTableView)?.isValidProjectDropTarget = false
            return []
        }
        tableView.setDropRow(-1, dropOperation: .on)
        target.isValidProjectDropTarget = true
        return .move
    }
    func tableView(
        _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard let project = droppedProject(info),
            let column = ProjectColumn(rawValue: tableView.identifier?.rawValue ?? ""),
            project.column != column, !isProjectChangeInProgress, !isOrganising
        else { return false }
        (tableView as? ProjectCardTableView)?.isValidProjectDropTarget = false
        move(project, to: column)
        return true
    }
}
