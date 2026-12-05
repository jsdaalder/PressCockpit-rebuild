import AppKit

// In-memory fixture only. This executable never constructs the app's stores or documents.
private enum Scene: String, CaseIterable {
    case capture = "Fresh capture", note = "Reopened note", projectNote = "Project note"
    case board = "Projects board", project = "Project root", folder = "Project docs", interviews = "Nested folder"
    case emptyNotes = "Empty notes", noMatches = "No search matches", loadingNotes = "Partial note scan", failedNotes = "Note access failure"
    case emptyBoard = "Empty board", loadingBoard = "Loading projects", failedBoard = "Project access failure"
    case saveFailure = "Save failure", moveFeedback = "Project move feedback"
    var isProjects: Bool { [.board, .project, .folder, .interviews, .emptyBoard, .loadingBoard, .failedBoard, .moveFeedback].contains(self) }
    var isFolder: Bool { [.project, .folder, .interviews].contains(self) }
    var isCapture: Bool { [.capture, .emptyNotes, .loadingNotes].contains(self) }
}

private struct NoteFixture {
    let name: String
    let location: String
    let modified: String
}
private struct FileFixture {
    let name: String
    let kind: String
    var markdown: Bool { kind == "Markdown" }
}

@MainActor
private final class BoardScroll: NSScrollView {
    var lanes: [NSView] = []
    override func layout() {
        super.layout()
        guard let documentView else { return }
        let gap = WorkspaceAppearance.Metrics.gap
        let width = max(contentSize.width, CGFloat(lanes.count) * 155 + CGFloat(max(0, lanes.count - 1)) * gap)
        documentView.setFrameSize(NSSize(width: width, height: contentSize.height))
        let laneWidth = (width - CGFloat(max(0, lanes.count - 1)) * gap) / CGFloat(max(1, lanes.count))
        for (index, lane) in lanes.enumerated() {
            lane.frame = NSRect(x: CGFloat(index) * (laneWidth + gap), y: 0, width: laneWidth, height: contentSize.height)
            lane.layoutSubtreeIfNeeded()
        }
    }
}

@MainActor
private final class DesignPreview: NSObject, NSApplicationDelegate, NSToolbarDelegate, NSToolbarItemValidation,
    NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate {
    private(set) var scene: Scene = .capture
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 860),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    private let shell = NSSplitViewController()
    private let sidebar = NSViewController()
    private let page = NSViewController()
    private let navigation = NSTableView()
    private let body = NSView()
    private let path = NSPathControl()
    private lazy var locationButton = WorkspaceComponents.button("Change location…", target: self, action: #selector(locationHelp))
    private let toolbar = NSToolbar(identifier: "DesignPreviewToolbar")
    private let header = WorkspaceDocumentHeader()
    private let editor = NSTextView()
    private let noteList = NSTableView()
    private let search = NSSearchField()
    private let listEmptyState = WorkspaceComponents.label("", metadata: true)
    private var availableNotes: [NoteFixture] = []
    private var unassignedOnly = false
    private var visibleNotes: [NoteFixture] = []
    private var visibleFiles: [FileFixture] = []
    private var projectTables: [NSTableView: [String]] = [:]
    private var history: [Scene] = []
    private var position = -1
    private var isRendering = false
    private var saveState: DocumentSaveState = .untouched
    private var listPane: NSView?
    private var noteSplit: NSSplitView?
    private var listWidthConstraints: [NSLayoutConstraint] = []
    private let notes = [
        NoteFixture(name: "Groundwater survey.md", location: "Riverside flood barrier · docs", modified: "Today, 14:32"),
        NoteFixture(name: "Interview follow-up.md", location: "Unassigned", modified: "Today, 11:08"),
        NoteFixture(name: "readme.md", location: "Public land sales · project root", modified: "Yesterday"),
        NoteFixture(name: "readme.md", location: "School meals · project root", modified: "Yesterday"),
        NoteFixture(name: "Council briefing.md", location: "Riverside flood barrier · docs", modified: "3 Dec"),
        NoteFixture(name: "Questions for the next records request.md", location: "Unassigned", modified: "2 Dec"),
        NoteFixture(name: "Source register.md", location: "Hospital parking · reporting", modified: "1 Dec"),
        NoteFixture(name: "Initial observations.md", location: "Unassigned", modified: "30 Nov"),
    ]
    private let categories = ["Unsorted", "Ideas", "Research", "Editing", "Done", "Discarded"]
    private let projects = [
        ["Neighbourhood tip", "Procurement lead"], ["River water quality", "School meals"],
        ["Riverside flood barrier", "Housing permits"], ["Hospital parking", "Bus route changes"],
        ["Library hours", "Cycle lanes"], ["Duplicate energy lead", "Stadium rumour"],
    ]
    private var documentName: String {
        [.projectNote, .saveFailure].contains(scene) ? "Groundwater survey.md" : "Interview follow-up.md"
    }
    private var projectName: String? { [.projectNote, .saveFailure].contains(scene) ? "Riverside flood barrier" : nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUp()
        if let index = CommandLine.arguments.firstIndex(of: "--scene"), CommandLine.arguments.indices.contains(index + 1),
           let requested = Scene.allCases.first(where: { $0.rawValue == CommandLine.arguments[index + 1] }) {
            show(requested)
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func setUp() {
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 1080, height: 640)
        window.subtitle = "Design preview · Synthetic content"
        window.toolbarStyle = .unified
        window.contentViewController = shell
        sidebar.view = NSVisualEffectView()
        if let effect = sidebar.view as? NSVisualEffectView { effect.material = .sidebar; effect.blendingMode = .behindWindow }
        let appName = WorkspaceComponents.label("PressCockpit")
        appName.font = WorkspaceAppearance.Typography.item
        navigation.tag = 1
        configure(navigation, height: 36)
        navigation.style = .sourceList
        navigation.backgroundColor = .clear
        let navScroll = scroll(navigation)
        navScroll.drawsBackground = false
        let nav = WorkspaceComponents.stack([appName, navScroll], vertical: true, spacing: WorkspaceAppearance.Metrics.section)
        fillWidths(nav)
        WorkspaceComponents.pin(nav, in: sidebar.view, inset: WorkspaceAppearance.Metrics.inset)
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 150
        sidebarItem.maximumThickness = 260
        sidebarItem.preferredThicknessFraction = 0.14
        sidebarItem.canCollapse = true
        shell.addSplitViewItem(sidebarItem)
        page.view = NSView()
        let footer = WorkspaceComponents.stack([path, locationButton])
        path.pathStyle = .standard
        path.isEditable = false
        path.setAccessibilityLabel("Current folder path")
        path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footer.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let pageStack = WorkspaceComponents.stack([body, footer], vertical: true, spacing: 0)
        fillWidths(pageStack)
        WorkspaceComponents.pin(pageStack, in: page.view)
        shell.addSplitViewItem(NSSplitViewItem(viewController: page))
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        toolbar.sizeMode = .small
        window.toolbar = toolbar
        editor.font = WorkspaceAppearance.Typography.editor
        editor.textColor = .textColor
        editor.backgroundColor = .textBackgroundColor
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: WorkspaceAppearance.Metrics.page, height: WorkspaceAppearance.Metrics.page)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 5
        editor.defaultParagraphStyle = paragraph
        editor.delegate = self
        editor.setAccessibilityLabel("Markdown note")
        noteList.tag = 2
        configure(noteList, height: WorkspaceAppearance.Metrics.noteRow)
        search.placeholderString = "Search filenames or folders"
        search.setAccessibilityLabel("Search Quick Notes in 2026")
        search.target = self; search.action = #selector(searchChanged)
        header.assign.target = self; header.assign.action = #selector(assignNote)
        header.project.target = self; header.project.action = #selector(openProject)
        header.rename.target = self; header.rename.action = #selector(renameNote)
        header.retry.target = self; header.retry.action = #selector(saveNote)
        header.saveAs.target = self; header.saveAs.action = #selector(previewHelp)
        menu()
        show(.capture)
        window.setContentSize(NSSize(width: 1380, height: 860))
        shell.splitView.setPosition(180, ofDividerAt: 0)
    }
    private func configure(_ table: NSTableView, height: CGFloat) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.rowHeight = height
        table.dataSource = self; table.delegate = self
        table.target = self; table.action = #selector(tableClicked(_:))
    }
    private func scroll(_ view: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }
    private func fillWidths(_ stack: NSStackView) {
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }
    private func menu() {
        let root = NSMenu()
        func add(_ name: String, _ items: [NSMenuItem]) {
            let parent = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            parent.submenu = NSMenu(title: name)
            items.forEach { parent.submenu?.addItem($0) }
            root.addItem(parent)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key); item.target = self; return item
        }
        add("PressCockpit Design", [item("About this preview", #selector(previewHelp)), item("Quit", #selector(quit), "q")])
        add("File", [item("New note", #selector(newNote), "n"), item("Save", #selector(saveNote), "s"), item("Change location…", #selector(locationHelp))])
        add("Edit", [NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
                     NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
                     NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
                     NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
                     NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
                     item("Find Notes", #selector(findNotes), "f")])
        add("View", [item("Toggle Sidebar", #selector(toggleSidebar)), item("Show/Hide Note List", #selector(toggleList)),
                     item("Light appearance", #selector(light)), item("Dark appearance", #selector(dark)),
                     item("Minimum window", #selector(narrow)), item("Wide window", #selector(wide))])
        add("Review", Scene.allCases.map { scene in
            let item = item(scene.rawValue, #selector(reviewScene(_:))); item.representedObject = scene.rawValue; return item
        })
        NSApp.mainMenu = root
    }
    private func show(_ requested: Scene, record: Bool = true) {
        if record, history.last != requested || position + 1 != history.count {
            history = Array(history.prefix(position + 1)); history.append(requested); position = history.count - 1
        }
        scene = requested
        isRendering = true
        defer { isRendering = false }
        body.subviews.forEach { $0.removeFromSuperview() }
        projectTables = [:]
        let content: NSView
        if scene.isProjects { content = scene.isFolder ? folderPage() : boardPage() }
        else { content = notesPage() }
        WorkspaceComponents.pin(content, in: body, inset: WorkspaceAppearance.Metrics.page)
        navigation.reloadData()
        navigation.selectRowIndexes(IndexSet(integer: scene.isProjects ? 0 : 1), byExtendingSelection: false)
        window.title = scene.isProjects ? (scene.isFolder ? "Riverside flood barrier" : "Projects · 2026") : (scene.isCapture ? "New note" : documentName)
        let base = URL(fileURLWithPath: "/private/tmp/presscockpit-design-reference/Projects/2026")
        let folderSuffix = scene == .project ? "" : (scene == .interviews ? "/docs/Interviews" : "/docs")
        path.url = scene.isCapture ? nil : (scene.isProjects ? base.appendingPathComponent(scene.isFolder ? "research/Riverside flood barrier\(folderSuffix)" : "") : base.appendingPathComponent(projectName == nil ? "unassigned_notes/\(documentName)" : "research/Riverside flood barrier/docs/\(documentName)"))
        path.placeholderString = ""
        locationButton.isHidden = !scene.isProjects
        for item in toolbar.items {
            if item.itemIdentifier.rawValue == "back" { item.isEnabled = position > 0 }
            if item.itemIdentifier.rawValue == "forward" { item.isEnabled = position + 1 < history.count }
            if item.itemIdentifier.rawValue == "new" {
                if let button = item.view as? NSButton { WorkspaceComponents.setTitle(scene.isProjects ? "New project…" : "New note", on: button, role: .primary) }
                item.label = scene.isProjects ? "New project…" : "New note"
            }
            if item.itemIdentifier.rawValue == "refresh" { item.isEnabled = ![.loadingNotes, .loadingBoard].contains(scene) }
            if let more = item as? NSMenuToolbarItem { more.menu = moreMenu() }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        if !scene.isProjects { window.makeFirstResponder(editor) }
    }
    private func notesPage() -> NSView {
        availableNotes = [.emptyNotes, .failedNotes].contains(scene) ? [] : (scene == .loadingNotes ? Array(notes.prefix(3)) : notes)
        search.stringValue = scene == .noMatches ? "No matching filename" : ""
        unassignedOnly = false
        let filter = NSSegmentedControl(labels: ["Recent", "Unassigned"], trackingMode: .selectOne, target: self, action: #selector(filterChanged(_:)))
        filter.selectedSegment = 0
        filter.setAccessibilityLabel("Quick Notes list filter")
        let listContent = NSView()
        WorkspaceComponents.pin(scroll(noteList), in: listContent)
        listEmptyState.translatesAutoresizingMaskIntoConstraints = false
        listEmptyState.alignment = .center
        listContent.addSubview(listEmptyState)
        NSLayoutConstraint.activate([
            listEmptyState.centerXAnchor.constraint(equalTo: listContent.centerXAnchor),
            listEmptyState.centerYAnchor.constraint(equalTo: listContent.centerYAnchor),
            listEmptyState.leadingAnchor.constraint(greaterThanOrEqualTo: listContent.leadingAnchor, constant: WorkspaceAppearance.Metrics.gap),
            listEmptyState.trailingAnchor.constraint(lessThanOrEqualTo: listContent.trailingAnchor, constant: -WorkspaceAppearance.Metrics.gap),
        ])
        let list = WorkspaceComponents.stack([WorkspaceComponents.label("Notes in 2026", metadata: true), filter, search, listContent], vertical: true)
        fillWidths(list)
        renderNoteList()
        if scene == .failedNotes || scene == .loadingNotes {
            let feedback = WorkspaceFeedbackView()
            feedback.update(scene == .failedNotes ? .failed("Notes folder is unavailable.", visibleCount: 0) : .loading(visibleCount: visibleNotes.count), noun: "notes")
            feedback.action.target = self; feedback.action.action = #selector(refresh)
            list.insertArrangedSubview(feedback, at: 3)
            feedback.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        editor.string = scene.isCapture ? "" : "# \(projectName == nil ? "Interview follow-up" : "Groundwater survey")\n\nFictional material for reviewing the writing surface.\n\nThe next records request should clarify how the council reached its decision.\n\n- Compare the published figures.\n- Confirm the timeline with a second source.\n- Note what remains uncertain.\n\nCafé é — ordinary Markdown remains editable."
        saveState = scene.isCapture ? .untouched : (scene == .saveFailure ? .failed("The destination is unavailable.") : .saved)
        header.update(filename: scene.isCapture ? nil : documentName, projectName: projectName, state: saveState)
        let editorScroll = scroll(editor)
        editorScroll.borderType = .noBorder
        let insetHeader = NSView()
        insetHeader.heightAnchor.constraint(equalToConstant: WorkspaceAppearance.Metrics.documentHeader).isActive = true
        header.translatesAutoresizingMaskIntoConstraints = false
        insetHeader.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: insetHeader.leadingAnchor, constant: WorkspaceAppearance.Metrics.page),
            header.trailingAnchor.constraint(equalTo: insetHeader.trailingAnchor, constant: -WorkspaceAppearance.Metrics.page),
            header.topAnchor.constraint(equalTo: insetHeader.topAnchor), header.bottomAnchor.constraint(equalTo: insetHeader.bottomAnchor),
        ])
        let writing = WorkspaceComponents.stack([insetHeader, editorScroll], vertical: true, spacing: WorkspaceAppearance.Metrics.section)
        fillWidths(writing)
        let listColumn = NSView()
        list.translatesAutoresizingMaskIntoConstraints = false
        listColumn.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: listColumn.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: listColumn.trailingAnchor, constant: -WorkspaceAppearance.Metrics.section),
            list.topAnchor.constraint(equalTo: listColumn.topAnchor), list.bottomAnchor.constraint(equalTo: listColumn.bottomAnchor),
        ])
        let split = NSSplitView()
        split.isVertical = true; split.dividerStyle = .thin
        split.addArrangedSubview(listColumn); split.addArrangedSubview(writing)
        let minimumWidth = listColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 280)
        minimumWidth.isActive = true
        let preferredWidth = listColumn.widthAnchor.constraint(equalToConstant: 320)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
        listWidthConstraints = [minimumWidth, preferredWidth]
        writing.widthAnchor.constraint(greaterThanOrEqualToConstant: 420).isActive = true
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        listPane = listColumn; noteSplit = split
        return split
    }
    private func boardPage() -> NSView {
        let year = NSPopUpButton(); year.addItems(withTitles: ["2026", "2025"])
        year.setAccessibilityLabel("Project year")
        let columns = NSPopUpButton(frame: .zero, pullsDown: true)
        columns.addItems(withTitles: ["Columns", "Unsorted", "Ideas", "Research", "Editing", "Done", "Discarded"])
        let count = [.emptyBoard, .loadingBoard, .failedBoard].contains(scene) ? 0 : 12
        let controls = WorkspaceComponents.stack([WorkspaceComponents.label("Projects in 2026", metadata: true), NSView(), year, columns,
                                                 WorkspaceComponents.button("Categories…", target: self, action: #selector(previewHelp))])
        let board = BoardScroll()
        board.hasHorizontalScroller = true; board.autohidesScrollers = true
        board.drawsBackground = false
        board.documentView = NSView()
        board.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        for (index, category) in categories.enumerated() {
            let count = [.emptyBoard, .loadingBoard, .failedBoard].contains(scene) ? 0 : projects[index].count
            let name = WorkspaceComponents.label(category); name.font = WorkspaceAppearance.Typography.item
            let heading = WorkspaceComponents.stack([name, WorkspaceComponents.label(String(count), metadata: true), NSView()])
            let rule = NSBox(); rule.boxType = .separator
            let table = NSTableView(); configure(table, height: WorkspaceAppearance.Metrics.card)
            table.backgroundColor = .clear
            table.setAccessibilityLabel("\(category) projects")
            projectTables[table] = count == 0 ? [] : projects[index]
            let scroller = scroll(table); scroller.drawsBackground = false
            let lane = WorkspaceComponents.stack([heading, rule, scroller], vertical: true, spacing: WorkspaceAppearance.Metrics.inset)
            lane.translatesAutoresizingMaskIntoConstraints = true
            fillWidths(lane)
            board.lanes.append(lane)
            board.documentView?.addSubview(lane)
            table.reloadData()
        }
        let feedback = WorkspaceFeedbackView()
        let state: WorkspaceLoadState
        if scene == .failedBoard { state = .failed("Projects folder is unavailable. Choose a location or retry.", visibleCount: 0) }
        else if scene == .loadingBoard { state = .loading(visibleCount: 0) }
        else { state = .loaded(count: count) }
        feedback.update(state, noun: "projects")
        feedback.action.target = self; feedback.action.action = #selector(refresh)
        if scene == .moveFeedback {
            feedback.label.stringValue = "Moved Riverside flood barrier to Research."
            feedback.action.title = "Undo move"; feedback.action.isHidden = false
            feedback.action.action = #selector(undoMove)
        }
        let children: [NSView] = scene == .emptyBoard
            ? [controls, feedback, WorkspaceComponents.label("No projects in 2026. Add a folder in Finder or choose New project.", metadata: true), board]
            : [controls, feedback, board]
        let result = WorkspaceComponents.stack(children, vertical: true, spacing: WorkspaceAppearance.Metrics.section)
        fillWidths(result)
        return result
    }
    private func folderPage() -> NSView {
        let title = WorkspaceComponents.label(scene == .project ? "Project files" : (scene == .folder ? "docs" : "Interviews")); title.font = WorkspaceAppearance.Typography.heading
        let status = NSPopUpButton(); status.addItems(withTitles: categories); status.selectItem(withTitle: "Research")
        status.setAccessibilityLabel("Move project to column")
        let controls = WorkspaceComponents.stack([status, WorkspaceComponents.button("Rename…", target: self, action: #selector(previewHelp)), NSView(), WorkspaceComponents.button("Open in Finder", target: self, action: #selector(previewHelp))])
        let relative = scene == .project ? "Project root" : (scene == .folder ? "docs" : "docs / Interviews")
        let navigation = WorkspaceComponents.stack([WorkspaceComponents.button("Project overview", target: self, action: #selector(openBoard)), WorkspaceComponents.button("Up", target: self, action: #selector(up)), WorkspaceComponents.label(relative, metadata: true)])
        visibleFiles = scene == .project
            ? [FileFixture(name: "docs", kind: "Folder"), FileFixture(name: "references", kind: "Folder"), FileFixture(name: "Riverside flood barrier.docx", kind: "Document"), FileFixture(name: "readme.md", kind: "Markdown")]
            : [FileFixture(name: "Interviews", kind: "Folder"), FileFixture(name: "Groundwater survey.md", kind: "Markdown"), FileFixture(name: "Council briefing.md", kind: "Markdown"), FileFixture(name: "Tender timeline.pdf", kind: "PDF"), FileFixture(name: "Source register.csv", kind: "Spreadsheet")]
        let files = NSTableView(); files.tag = 3; configure(files, height: WorkspaceAppearance.Metrics.fileRow)
        files.headerView = NSTableHeaderView()
        files.tableColumns[0].title = "Name"
        files.tableColumns[0].width = 550
        for (id, name, width) in [("kind", "Kind", 120.0), ("action", "", 175.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id)); column.title = name; column.width = width
            column.minWidth = width; column.maxWidth = width; column.resizingMask = []
            files.addTableColumn(column)
        }
        files.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        files.setAccessibilityLabel("Project folder contents")
        let result = WorkspaceComponents.stack([title, WorkspaceComponents.label("Project folder · Research", metadata: true), controls, navigation, scroll(files)], vertical: true, spacing: WorkspaceAppearance.Metrics.section)
        fillWidths(result)
        return result
    }
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === navigation { return 3 }
        if tableView === noteList { return visibleNotes.count }
        if tableView.tag == 3 { return visibleFiles.count }
        return projectTables[tableView]?.count ?? 0
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if tableView === noteList { return WorkspaceNoteRowView() }
        return projectTables[tableView] == nil ? nil : WorkspaceProjectRowView()
    }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        if tableView === navigation {
            let label = WorkspaceComponents.label(["Projects", "Quick Notes", "Docs"][row])
            let icon = NSImageView(image: NSImage(systemSymbolName: ["rectangle.split.3x1", "square.and.pencil", "doc.on.doc"][row], accessibilityDescription: nil)!)
            icon.imageScaling = .scaleProportionallyDown
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
            let cell = NSTableCellView(); cell.textField = label; cell.imageView = icon
            WorkspaceComponents.pin(WorkspaceComponents.stack([icon, label]), in: cell, inset: WorkspaceAppearance.Metrics.small)
            return cell
        }
        if tableView === noteList {
            let item = visibleNotes[row]
            let title = WorkspaceComponents.label(item.name); title.font = WorkspaceAppearance.Typography.item
            let metadata = WorkspaceComponents.label(item.location, metadata: true)
            let date = WorkspaceComponents.label(item.modified, metadata: true); date.font = WorkspaceAppearance.Typography.caption
            date.setContentCompressionResistancePriority(.required, for: .horizontal)
            metadata.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let detail = WorkspaceComponents.stack([metadata, NSView(), date], spacing: WorkspaceAppearance.Metrics.small)
            let labels = WorkspaceComponents.stack([title, detail], vertical: true, spacing: WorkspaceAppearance.Metrics.small)
            fillWidths(labels)
            let cell = NSTableCellView(); cell.textField = title; cell.toolTip = "\(item.location)/\(item.name)"
            WorkspaceComponents.pin(labels, in: cell, inset: WorkspaceAppearance.Metrics.gap)
            return cell
        }
        if tableView.tag == 3 {
            let file = visibleFiles[row]
            if column?.identifier.rawValue == "kind" { return WorkspaceComponents.tableLabel(file.kind, metadata: true) }
            if column?.identifier.rawValue == "action" {
                guard file.markdown else { return nil }
                return WorkspaceComponents.button("Open in Quick Notes", role: .link, target: self, action: #selector(openNote))
            }
            let icon = NSImageView(image: NSImage(systemSymbolName: file.kind == "Folder" ? "folder.fill" : "doc", accessibilityDescription: file.kind)!)
            icon.contentTintColor = file.kind == "Folder" ? .controlAccentColor : .secondaryLabelColor
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
            let title = WorkspaceComponents.label(file.name)
            title.setContentHuggingPriority(.defaultLow, for: .horizontal)
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let cell = NSTableCellView(); cell.textField = title; cell.imageView = icon
            WorkspaceComponents.pin(WorkspaceComponents.stack([icon, title], spacing: WorkspaceAppearance.Metrics.inset), in: cell, inset: WorkspaceAppearance.Metrics.gap)
            return cell
        }
        if let name = projectTables[tableView]?[row] {
            let text = NSTextField(wrappingLabelWithString: name)
            text.font = WorkspaceAppearance.Typography.item
            text.maximumNumberOfLines = 3
            let cell = NSTableCellView(); cell.textField = text; cell.toolTip = name
            WorkspaceComponents.pin(text, in: cell, inset: WorkspaceAppearance.Metrics.inset)
            return cell
        }
        return nil
    }
    @objc private func tableClicked(_ sender: NSTableView) {
        guard !isRendering, sender.selectedRow >= 0 else { return }
        if sender === navigation {
            if sender.selectedRow == 2 { previewHelp(); navigation.selectRowIndexes(IndexSet(integer: scene.isProjects ? 0 : 1), byExtendingSelection: false) }
            else { show(sender.selectedRow == 0 ? .board : .capture) }
        }
        else if sender === noteList { show(sender.selectedRow == 0 ? .projectNote : .note) }
        else if sender.tag == 3 {
            let file = visibleFiles[sender.selectedRow]
            if file.kind == "Folder" { show(scene == .project ? .folder : .interviews) }
            else if file.markdown { show(.projectNote) }
        } else if projectTables[sender] != nil { show(.project) }
    }
    func textDidChange(_ notification: Notification) {
        guard !isRendering else { return }
        saveState = scene.isCapture ? .protecting : .modified
        header.update(filename: scene.isCapture ? "Untitled.md" : documentName, projectName: projectName, state: saveState)
    }
    @objc private func filterChanged(_ sender: NSSegmentedControl) {
        unassignedOnly = sender.selectedSegment == 1
        renderNoteList()
    }
    @objc private func searchChanged() {
        renderNoteList()
    }
    private func renderNoteList() {
        visibleNotes = availableNotes.filter {
            (!unassignedOnly || $0.location == "Unassigned") &&
                (search.stringValue.isEmpty || "\($0.name) \($0.location)".localizedCaseInsensitiveContains(search.stringValue))
        }
        noteList.reloadData()
        noteList.deselectAll(nil)
        if !scene.isCapture, let selected = visibleNotes.firstIndex(where: { $0.name == documentName }) {
            noteList.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        }
        listEmptyState.stringValue = !search.stringValue.isEmpty ? "No notes match this search." : (unassignedOnly ? "No unassigned notes." : "No notes yet. Start typing.")
        listEmptyState.isHidden = !visibleNotes.isEmpty || [.failedNotes, .loadingNotes].contains(scene)
    }
    @objc private func reviewScene(_ sender: NSMenuItem) { if let name = sender.representedObject as? String, let value = Scene(rawValue: name) { show(value) } }
    @objc private func newNote() { show(.capture) }
    @objc private func openNote() { show(.projectNote) }
    @objc private func openProject() { show(.folder) }
    @objc private func openBoard() { show(.board) }
    @objc private func up() { show(scene == .interviews ? .folder : .project) }
    @objc private func assignNote() { show(.projectNote) }
    @objc private func renameNote() { header.filename.selectText(nil) }
    @objc private func saveNote() { saveState = .saved; header.update(filename: documentName, projectName: projectName, state: saveState) }
    @objc private func undoMove() { show(.board) }
    @objc private func refresh() { show(scene.isProjects ? .board : .note) }
    @objc private func back() { guard position > 0 else { return }; position -= 1; show(history[position], record: false) }
    @objc private func forward() { guard position + 1 < history.count else { return }; position += 1; show(history[position], record: false) }
    @objc private func toggleSidebar() { shell.toggleSidebar(nil) }
    @objc private func toggleList() {
        guard let listPane else { return }
        listPane.isHidden.toggle()
        listWidthConstraints.forEach { $0.isActive = !listPane.isHidden }
        noteSplit?.adjustSubviews()
        for case let more as NSMenuToolbarItem in toolbar.items { more.menu = moreMenu() }
    }
    @objc private func findNotes() {
        if scene.isProjects { show(.capture) }
        if listPane?.isHidden == true { toggleList() }
        window.makeFirstResponder(search)
    }
    @objc private func light() { window.appearance = NSAppearance(named: .aqua) }
    @objc private func dark() { window.appearance = NSAppearance(named: .darkAqua) }
    @objc private func narrow() { window.setContentSize(NSSize(width: 1080, height: 640)) }
    @objc private func wide() { window.setContentSize(NSSize(width: 1380, height: 860)) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func locationHelp() { previewHelp() }
    @objc private func previewHelp() {
        let alert = NSAlert(); alert.messageText = "Native design reference"
        alert.informativeText = "All names and text are fictional. Editing stays in memory; no working app notes, projects, preferences or other app data are read or written. Use Review for sample states and View for appearance and window sizes. File operations and Docs contents are outside this reference."
        alert.beginSheetModal(for: window)
    }
    private func moreMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self
            menu.addItem(item)
        }
        if scene.isProjects {
            add("Categories…", #selector(previewHelp))
            add("Change location…", #selector(locationHelp))
        } else {
            add(listPane?.isHidden == true ? "Show note list" : "Hide note list", #selector(toggleList))
            add("Find Notes", #selector(findNotes))
            if !scene.isCapture {
                menu.addItem(.separator())
                add("Open in Finder", #selector(previewHelp))
                add("Open in external editor", #selector(previewHelp))
            }
        }
        return menu
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier.rawValue {
        case "back": position > 0
        case "forward": position + 1 < history.count
        case "refresh": ![.loadingNotes, .loadingBoard].contains(scene)
        default: true
        }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .init("back"), .init("forward"), .flexibleSpace, .init("refresh"), .init("more"), .init("new")]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id); item.target = self
        switch id.rawValue {
        case "back": item.label = "Back"; item.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back"); item.action = #selector(back)
        case "forward": item.label = "Forward"; item.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward"); item.action = #selector(forward)
        case "refresh": item.label = "Refresh"; item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh"); item.action = #selector(refresh)
        case "more":
            let more = NSMenuToolbarItem(itemIdentifier: id)
            more.label = "More"
            more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More actions")
            more.menu = moreMenu()
            return more
        case "new":
            item.label = "New note"
            item.view = WorkspaceComponents.button("New note", role: .primary, target: self, action: #selector(primaryAction))
            if #available(macOS 26.0, *) {
                item.style = .prominent
                item.backgroundTintColor = WorkspaceAppearance.orange
            }
        case NSToolbarItem.Identifier.toggleSidebar.rawValue:
            item.label = "Toggle Sidebar"; item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar"); item.action = #selector(toggleSidebar)
        default: return nil
        }
        return item
    }
    @objc private func primaryAction() { if scene.isProjects { previewHelp() } else { newNote() } }

    private enum CheckError: Error { case failed(String) }
    func runChecks() throws { setUp(); try check() }
    private func require(_ value: Bool, _ message: String) throws { if !value { throw CheckError.failed(message) } }
    private func check() throws {
        try require(DocumentSaveState.untouched.title != DocumentSaveState.saved.title, "Untouched capture must not say saved")
        try require(WorkspaceLoadState.loading(visibleCount: 3).title(for: "notes").contains("still loading"), "Partial results must be identified")
        try require(WorkspaceLoadState.failed("Unavailable", visibleCount: 3).title(for: "notes").contains("remain available"), "Failures must retain partial-result context")
        for width in [1080.0, 1380.0] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                window.appearance = NSAppearance(named: appearance)
                window.setContentSize(NSSize(width: width, height: 820))
                for value in Scene.allCases {
                    show(value)
                    window.contentView?.layoutSubtreeIfNeeded()
                    try require(abs(window.contentView!.bounds.width - width) < 1, "A layout must not fix the window width")
                    if !value.isProjects {
                        try require(abs(header.frame.height - WorkspaceAppearance.Metrics.documentHeader) < 1, "Document header height")
                        try require(header.filename.isHidden == value.isCapture, "Fresh capture has no editable filename")
                        if !value.isCapture {
                            try require(header.filename.frame.width >= 120 && header.filename.frame.height >= 20,
                                        "Document identity must remain visible: \(header.filename.frame)")
                        }
                        try require(noteList.selectedRow == -1 || !value.isCapture, "Fresh capture has no selected row")
                        if value == .noMatches { try require(visibleNotes.isEmpty && !listEmptyState.isHidden, "Search has its own empty state") }
                        let before = editor.enclosingScrollView!.frame
                        header.update(filename: "Untitled.md", projectName: nil, state: .protecting)
                        window.contentView?.layoutSubtreeIfNeeded()
                        try require(before == editor.enclosingScrollView!.frame, "First edit must not move writing")
                    } else if !value.isFolder {
                        for table in projectTables.keys {
                            try require((table.enclosingScrollView?.contentSize.height ?? 0) >= 120,
                                        "Board viewport too small: \(String(describing: table.enclosingScrollView?.frame)), body \(body.frame)")
                        }
                    }
                }
            }
        }
        history = []; position = -1
        show(.capture); show(.board); show(.project); show(.folder); show(.projectNote)
        back(); try require(scene == .folder, "Back crosses from note to project folder")
        forward(); try require(scene == .projectNote, "Forward restores the visited note")
        back(); show(.note); try require(position + 1 == history.count, "New visit clears Forward")
        show(.folder)
        window.contentView?.layoutSubtreeIfNeeded()
        func fileTable(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.tag == 3 { return table }
            return view.subviews.compactMap { fileTable(in: $0) }.first
        }
        if let table = fileTable(in: body),
           let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView,
           let text = cell.textField {
            cell.layoutSubtreeIfNeeded()
            let frame = text.convert(text.bounds, to: cell)
            try require(frame.minX >= 20 && frame.minX <= 50, "File names must align next to their icons")
            try require(abs(frame.midY - cell.bounds.midY) <= 2, "File labels must be vertically centered")
        } else { throw CheckError.failed("A visible file cell must be rendered") }
        show(.projectNote)
        toggleList(); try require(listPane?.isHidden == true && moreMenu().items.first?.title == "Show note list", "Hidden-list action offers restoration")
        findNotes(); try require(listPane?.isHidden == false && search.currentEditor() === window.firstResponder, "Find restores and focuses search")
    }
}

@main
private enum PreviewMain {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = DesignPreview()
        application.delegate = delegate
        if CommandLine.arguments.contains("--check") {
            do { try delegate.runChecks(); print("PASS: native preview roles, states, layout, navigation and isolation checks"); exit(0) }
            catch { print("FAIL: \(error)"); exit(1) }
        }
        withExtendedLifetime(delegate) { application.run() }
    }
}
