import AppKit
import UniformTypeIdentifiers

@MainActor
private final class DocsTableView: NSTableView {
    var pasteAction: (() -> Void)?
    var dropAction: ((NSPasteboard) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" {
            pasteAction?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pasteboard = sender.draggingPasteboard
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || NSImage(pasteboard: pasteboard) != nil ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropAction?(sender.draggingPasteboard) ?? false
    }
}

@MainActor
final class DocsPageController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    private let store = DocsStore()
    private let preferences: UserDefaults
    private let addButton = NSButton(title: "Add files to Docs", target: nil, action: nil)
    private let emptyAddButton = NSButton(title: "Add files to Docs", target: nil, action: nil)
    private let moreButton = NSButton(title: "More ▾", target: nil, action: nil)
    private let search = NSSearchField()
    private let table = DocsTableView()
    private let scroll = NSScrollView()
    private let emptyState = NSTextField(labelWithString: "")
    private let emptyDetail = NSTextField(wrappingLabelWithString: "")
    private let feedback = WorkspaceFeedbackView()
    private let splitView = NSSplitView()
    private let detailName = WorkspaceComponents.label("Select a file")
    private let detailStatus = WorkspaceComponents.label("Select a file to see its status", metadata: true)
    private let detailLocation = NSTextField(wrappingLabelWithString: "")
    private let assignButton = NSButton(title: "Assign to project…", target: nil, action: nil)
    private let openButton = NSButton(title: "Open", target: nil, action: nil)
    private let finderButton = NSButton(title: "Reveal in Finder", target: nil, action: nil)
    private var yearURL: URL?
    private var projects: [ProjectFolder] = []
    private var collection: DocsCollection?
    private var filteredItems: [DocsItem] = []
    private var selectedID: String?
    private var generation = 0
    private var isWorking = false
    private var workingMessage: String?
    private var outcomeMessage: String?
    private var outcomeIsFailure = false
    private var loadState: WorkspaceLoadState = .loaded(count: 0)
    var onVisitChanged: (() -> Void)?

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        super.init()
        buildView()
    }

    private func buildView() {
        addButton.target = self; addButton.action = #selector(addFiles)
        emptyAddButton.target = self; emptyAddButton.action = #selector(addFiles)
        emptyAddButton.isHidden = true
        addButton.bezelColor = WorkspaceAppearance.orange
        WorkspaceComponents.setTitle(addButton.title, on: addButton, role: .primary)
        addButton.setAccessibilityLabel("Add files to Docs")
        emptyAddButton.bezelColor = WorkspaceAppearance.orange
        WorkspaceComponents.setTitle(emptyAddButton.title, on: emptyAddButton, role: .primary)
        emptyAddButton.setAccessibilityLabel("Add files to Docs")
        emptyAddButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        moreButton.target = self; moreButton.action = #selector(showMore(_:))
        moreButton.setAccessibilityLabel("More Docs actions")
        updateSearchScope()
        search.target = self; search.action = #selector(searchChanged)
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("docs-item")))
        table.headerView = nil
        table.rowHeight = 54
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel("Docs files")
        table.registerForDraggedTypes([NSPasteboard.PasteboardType(UTType.fileURL.identifier),
                                       NSPasteboard.PasteboardType(UTType.png.identifier),
                                       NSPasteboard.PasteboardType(UTType.tiff.identifier)])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.pasteAction = { [weak self] in self?.pasteFromClipboard() }
        table.dropAction = { [weak self] in self?.importPasteboard($0) ?? false }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        emptyState.alignment = .center
        emptyState.textColor = .secondaryLabelColor
        emptyState.font = WorkspaceAppearance.Typography.item
        emptyDetail.font = WorkspaceAppearance.Typography.body
        emptyDetail.textColor = .secondaryLabelColor
        emptyDetail.alignment = .center
        emptyDetail.maximumNumberOfLines = 3
        detailName.font = WorkspaceAppearance.Typography.item
        detailName.setAccessibilityLabel("Selected Docs filename")
        detailLocation.font = WorkspaceAppearance.Typography.metadata
        detailLocation.textColor = .secondaryLabelColor
        detailLocation.lineBreakMode = .byTruncatingMiddle
        detailLocation.setAccessibilityLabel("Selected Docs storage location")
        feedback.action.target = self; feedback.action.action = #selector(refresh)
        assignButton.target = self; assignButton.action = #selector(assignSelected)
        assignButton.setAccessibilityLabel("Assign selected file to project")
        openButton.target = self; openButton.action = #selector(openSelected)
        finderButton.target = self; finderButton.action = #selector(revealSelected)

        let pageHeading = WorkspaceComponents.label("Documents to file")
        pageHeading.font = WorkspaceAppearance.Typography.heading
        let pageSummary = WorkspaceComponents.label("Add a copy, then assign it to a project. Reopen filed documents from Projects.", metadata: true)
        let heading = WorkspaceComponents.stack([pageHeading, pageSummary], vertical: true)
        let toolbar = WorkspaceComponents.stack([heading, NSView(), addButton, moreButton])
        toolbar.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        let list = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(scroll)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        let emptyContent = NSStackView(views: [emptyState, emptyDetail, emptyAddButton])
        emptyContent.orientation = .vertical
        emptyContent.alignment = .centerX
        emptyContent.spacing = WorkspaceAppearance.Metrics.gap
        emptyContent.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(emptyContent)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: list.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            emptyContent.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            emptyContent.centerYAnchor.constraint(equalTo: list.centerYAnchor),
            emptyContent.leadingAnchor.constraint(greaterThanOrEqualTo: list.leadingAnchor, constant: 24),
            emptyContent.trailingAnchor.constraint(lessThanOrEqualTo: list.trailingAnchor, constant: -24),
        ])
        emptyState.alignment = .center
        emptyDetail.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true
        let listColumn = NSStackView(views: [search, feedback, list])
        listColumn.orientation = .vertical
        listColumn.alignment = .leading
        listColumn.spacing = WorkspaceAppearance.Metrics.gap
        search.widthAnchor.constraint(equalTo: listColumn.widthAnchor).isActive = true
        list.widthAnchor.constraint(equalTo: listColumn.widthAnchor).isActive = true
        listColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 390).isActive = true
        let actions = WorkspaceComponents.stack([assignButton, openButton, finderButton])
        actions.spacing = 8
        let inspector = WorkspaceComponents.stack([
            detailName, detailStatus, detailLocation, NSView(), actions,
        ], vertical: true, spacing: WorkspaceAppearance.Metrics.section)
        inspector.alignment = .leading
        inspector.widthAnchor.constraint(greaterThanOrEqualToConstant: 350).isActive = true
        detailLocation.widthAnchor.constraint(equalTo: inspector.widthAnchor).isActive = true
        actions.widthAnchor.constraint(equalTo: inspector.widthAnchor).isActive = true
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.setAccessibilityLabel("Docs files and selected file details")
        splitView.addArrangedSubview(listColumn)
        splitView.addArrangedSubview(inspector)
        let content = NSStackView(views: [toolbar, splitView])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = WorkspaceAppearance.Metrics.section
        toolbar.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        splitView.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        splitView.heightAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        table.reloadData()
        updateSelectionControls()
        updateFeedback()
    }

    func setContext(yearURL: URL?, projects: [ProjectFolder]) {
        let changedYear = self.yearURL?.standardizedFileURL != yearURL?.standardizedFileURL
        self.yearURL = yearURL?.standardizedFileURL
        self.projects = projects
        if changedYear {
            selectedID = nil
            collection = nil
            outcomeMessage = nil
            loadState = .loaded(count: 0)
        }
    }

    var visitState: String? { selectedID }

    func restoreVisit(id: String?) {
        selectedID = id
        render()
    }

    func focus() { view.window?.makeFirstResponder(table) }
    var selectedURL: URL? { item(at: table.selectedRow)?.url }
    var canPaste: Bool { yearURL != nil && !isWorking }
    func pasteFromMenu() { pasteFromClipboard() }

    @objc func refresh() {
        generation += 1
        let current = generation
        guard let yearURL else {
            collection = nil
            loadState = .loaded(count: 0)
            render()
            return
        }
        loadState = .loading(visibleCount: itemCount)
        render()
        Task { [weak self, store] in
            do {
                let result = try await store.load(yearURL: yearURL, projects: self?.projects ?? [])
                guard let self, current == generation else { return }
                collection = result
                loadState = result.issue.map { .failed($0, visibleCount: result.unassigned.count + result.assigned.count) }
                    ?? .loaded(count: result.unassigned.count + result.assigned.count)
                render()
                maybeOfferLegacyMove()
            } catch {
                guard let self, current == generation else { return }
                let message = "Could not load Docs: \(error.localizedDescription)"
                loadState = .failed(message, visibleCount: itemCount)
                render()
            }
        }
    }

    private var itemCount: Int { collection?.unassigned.count ?? 0 }

    private func items() -> [DocsItem] {
        let source = collection?.unassigned ?? []
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return source }
        return source.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func render() {
        filteredItems = items()
        table.reloadData()
        if let selectedID, let index = filteredItems.firstIndex(where: { $0.id == selectedID }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else if selectedID != nil {
            selectedID = nil
            table.deselectAll(nil)
        }
        let isLoaded: Bool = { if case .loaded = loadState { true } else { false } }()
        let hasQuery = !search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyQueue = isLoaded && filteredItems.isEmpty && !hasQuery && yearURL != nil
        let emptySearch = isLoaded && filteredItems.isEmpty && hasQuery
        emptyState.stringValue = yearURL == nil ? "Choose a Projects folder to use Docs."
            : emptyQueue ? "Your intake queue is clear."
            : emptySearch ? "No files match this search." : ""
        emptyDetail.stringValue = emptyQueue
            ? "Add a copy of a document or image here. After you assign it, reopen it from the project folder."
            : ""
        emptyAddButton.isHidden = !emptyQueue
        emptyDetail.isHidden = !emptyQueue
        emptyState.isHidden = !(yearURL == nil || emptyQueue || emptySearch)
        addButton.isHidden = emptyQueue
        updateSelectionControls()
        updateFeedback()
    }

    private func updateSelectionControls() {
        let selected = item(at: table.selectedRow)
        assignButton.isEnabled = selected != nil && !isWorking && !projects.isEmpty
        openButton.isEnabled = selected != nil && !isWorking
        finderButton.isEnabled = selected != nil && !isWorking
        detailName.stringValue = selected?.name ?? "Select a file"
        detailName.toolTip = selected?.name
        detailStatus.stringValue = selected.map { item in
            switch item.location {
            case .assigned: "Assigned to \(item.projectName ?? "project")"
            case .legacy: "Legacy intake · awaiting move"
            case .inbox: "To file · added \(item.date.formatted(date: .abbreviated, time: .shortened))"
            }
        } ?? "Select a file to see its status"
        detailLocation.stringValue = selected.map { item in
            switch item.location {
            case .assigned: "\(item.projectName ?? "Project") / docs"
            case .legacy: "unassigned_notes / unassigned_docs"
            case .inbox: "\(yearURL?.lastPathComponent ?? "Year") / unassigned_docs"
            }
        } ?? ""
        detailLocation.toolTip = selected?.url.path
        detailLocation.isHidden = selected == nil
        addButton.isEnabled = yearURL != nil && !isWorking
        emptyAddButton.isEnabled = yearURL != nil && !isWorking
        moreButton.isEnabled = !isWorking
        updateFeedback()
    }

    private func updateFeedback() {
        guard yearURL != nil else { feedback.isHidden = true; return }
        if let workingMessage {
            feedback.showActivity(workingMessage)
            return
        }
        switch loadState {
        case .loading:
            feedback.update(loadState, noun: "Docs")
            feedback.isHidden = false
        case .failed:
            feedback.update(loadState, noun: "Docs")
            feedback.isHidden = false
        case .loaded:
            if let outcomeMessage {
                feedback.showMessage(outcomeMessage, isFailure: outcomeIsFailure)
            } else { feedback.isHidden = true }
        }
    }

    private func beginWork(_ message: String) {
        isWorking = true
        workingMessage = message
        outcomeMessage = nil
        updateSelectionControls()
    }

    private func endWork() {
        isWorking = false
        workingMessage = nil
        updateSelectionControls()
    }

    private func setOutcome(_ message: String, isFailure: Bool = false) {
        outcomeMessage = message
        outcomeIsFailure = isFailure
        updateFeedback()
    }

    private func updateSearchScope() {
        search.placeholderString = "Search files to assign"
        search.setAccessibilityLabel("Search Docs to file by filename")
    }

    private func item(at row: Int) -> DocsItem? { filteredItems.indices.contains(row) ? filteredItems[row] : nil }

    func numberOfRows(in tableView: NSTableView) -> Int { filteredItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let item = item(at: row) else { return nil }
        let reuse = NSUserInterfaceItemIdentifier("docs-row")
        let cell = tableView.makeView(withIdentifier: reuse, owner: self) as? NSTableCellView ?? NSTableCellView()
        cell.identifier = reuse
        let icon: NSImageView
        let title: NSTextField
        let subtitle: NSTextField
        if let existingIcon = cell.subviews.first(where: { $0.identifier?.rawValue == "docs-icon" }) as? NSImageView,
           let existingTitle = cell.subviews.first(where: { $0.identifier?.rawValue == "docs-title" }) as? NSTextField,
           let existingSubtitle = cell.subviews.first(where: { $0.identifier?.rawValue == "docs-subtitle" }) as? NSTextField {
            icon = existingIcon; title = existingTitle; subtitle = existingSubtitle
        } else {
            icon = NSImageView()
            icon.identifier = NSUserInterfaceItemIdentifier("docs-icon")
            icon.imageScaling = .scaleProportionallyDown
            title = NSTextField(labelWithString: "")
            title.identifier = NSUserInterfaceItemIdentifier("docs-title")
            title.lineBreakMode = .byTruncatingMiddle
            subtitle = NSTextField(labelWithString: "")
            subtitle.identifier = NSUserInterfaceItemIdentifier("docs-subtitle")
            subtitle.font = WorkspaceAppearance.Typography.caption
            subtitle.textColor = .secondaryLabelColor
            subtitle.lineBreakMode = .byTruncatingMiddle
            for subview in [icon, title, subtitle] { subview.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(subview) }
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 28), icon.heightAnchor.constraint(equalToConstant: 36),
                title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
                title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 7),
                subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor),
                subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            ])
        }
        icon.image = NSWorkspace.shared.icon(forFile: item.url.path)
        title.stringValue = item.name
        subtitle.stringValue = item.location == .assigned ? "Filed · \(item.projectName ?? "Project")"
            : item.location == .legacy ? "Legacy intake · \(item.url.path)" : "Added \(item.date.formatted(date: .abbreviated, time: .shortened))"
        cell.setAccessibilityLabel(item.name)
        cell.toolTip = item.url.path
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectedID = item(at: table.selectedRow)?.id
        updateSelectionControls()
        onVisitChanged?()
    }

    @objc private func searchChanged() { render() }

    @objc private func addFiles() {
        guard yearURL != nil, !isWorking else { return }
        let panel = NSOpenPanel()
        panel.title = "Add files to Docs"
        panel.message = "A copy of each file will be saved in this year’s unassigned Docs folder."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: view.window!) { [weak self] response in
            guard response == .OK, let self else { return }
            Task { await self.importFiles(panel.urls) }
        }
    }

    @objc private func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, action) in [("Move legacy files…", #selector(moveLegacyAction)),
                                ("Open selected file", #selector(openSelected)),
                                ("Reveal selected file in Finder", #selector(revealSelected))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if title == "Move legacy files…" {
                item.isEnabled = collection?.unassigned.contains { $0.location == .legacy } == true
            } else { item.isEnabled = selectedURL != nil }
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    private func pasteFromClipboard() {
        guard yearURL != nil else { setOutcome("Choose a Projects folder before adding files.", isFailure: true); return }
        _ = importPasteboard(NSPasteboard.general)
    }

    @discardableResult
    private func importPasteboard(_ pasteboard: NSPasteboard) -> Bool {
        guard yearURL != nil, !isWorking else { return false }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            Task { await importFiles(urls) }
            return true
        }
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
            Task { await importGenerated(png, preferredName: Self.pastedImageName()) }
            return true
        }
        let urlType = NSPasteboard.PasteboardType(UTType.url.identifier)
        let rawURL = pasteboard.string(forType: urlType) ?? pasteboard.string(forType: .string)
        guard let rawURL, let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
        Task { await importWebPage(url) }
        return true
    }

    private func importFiles(_ urls: [URL]) async {
        guard let yearURL, !isWorking else { return }
        beginWork("Adding \(urls.count) file\(urls.count == 1 ? "" : "s")…")
        var added: [URL] = [], failures: [String] = []
        for source in urls {
            do {
                do { added.append(try await store.importFile(source, into: yearURL)) }
                catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                    guard await confirmKeepBoth(source.lastPathComponent) else { continue }
                    added.append(try await store.importFile(source, into: yearURL, keepBoth: true))
                }
            } catch { failures.append("\(source.lastPathComponent): \(error.localizedDescription)") }
        }
        endWork()
        let result = [
            added.isEmpty ? nil : "Added \(added.count) file\(added.count == 1 ? "" : "s") to Docs.",
            failures.isEmpty ? nil : failures.joined(separator: "\n"),
            added.isEmpty && failures.isEmpty ? "No files were added." : nil,
        ].compactMap { $0 }.joined(separator: "\n")
        setOutcome(result, isFailure: !failures.isEmpty)
        refresh()
    }

    private func importGenerated(_ data: Data, preferredName: String) async {
        guard let yearURL, !isWorking else { return }
        beginWork("Adding pasted image…")
        do {
            do { _ = try await store.writeGeneratedFile(data, named: preferredName, into: yearURL) }
            catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                guard await confirmKeepBoth(preferredName) else {
                    endWork(); setOutcome("Adding the pasted image was canceled."); return
                }
                _ = try await store.writeGeneratedFile(data, named: preferredName, into: yearURL, keepBoth: true)
            }
            endWork()
            setOutcome("Added \(preferredName) to Docs.")
            refresh()
        } catch {
            endWork()
            setOutcome("Could not add pasted image: \(error.localizedDescription)", isFailure: true)
            refresh()
        }
    }

    private func importWebPage(_ url: URL) async {
        guard let yearURL, !isWorking else { return }
        beginWork("Capturing web page…")
        let capture = WebPagePDFCapture()
        let captured: (data: Data, title: String)
        do {
            captured = try await capture.capture(url)
        } catch {
            do {
                let name = Self.safeBaseName(url.host ?? "Web page", fallback: "Web page") + ".webloc"
                let linkURL = try await writeGenerated(Self.webloc(for: url), name: name, in: yearURL)
                endWork()
                setOutcome("Saved the source link to \(linkURL.lastPathComponent); PDF capture failed: \(error.localizedDescription)", isFailure: true)
            } catch {
                endWork()
                setOutcome("Could not save this URL to Docs: \(error.localizedDescription)", isFailure: true)
            }
            refresh()
            return
        }
        let basename = Self.safeBaseName(captured.title, fallback: url.host ?? "Web page")
        let linkURL: URL
        do { linkURL = try await writeGenerated(Self.webloc(for: url), name: basename + ".webloc", in: yearURL) }
        catch {
            endWork()
            setOutcome("Could not save the source link for this page: \(error.localizedDescription)", isFailure: true)
            refresh()
            return
        }
        do {
            let pdfURL = try await writeGenerated(captured.data, name: basename + ".pdf", in: yearURL)
            endWork()
            setOutcome("Saved webpage as \(pdfURL.lastPathComponent) and source link \(linkURL.lastPathComponent).")
        } catch {
            endWork()
            setOutcome("Saved the source link to \(linkURL.lastPathComponent), but could not save the PDF: \(error.localizedDescription)", isFailure: true)
        }
        refresh()
    }

    private func writeGenerated(_ data: Data, name: String, in yearURL: URL) async throws -> URL {
        do { return try await store.writeGeneratedFile(data, named: name, into: yearURL) }
        catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
            guard await confirmKeepBoth(name) else { throw CocoaError(.userCancelled) }
            return try await store.writeGeneratedFile(data, named: name, into: yearURL, keepBoth: true)
        }
    }

    private func confirmKeepBoth(_ name: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let alert = NSAlert()
            alert.messageText = "A file named \(name) already exists."
            alert.informativeText = "Keep both files by adding a number to the new copy, or cancel this file."
            alert.addButton(withTitle: "Keep Both")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: view.window!) { response in
                continuation.resume(returning: response == .alertFirstButtonReturn)
            }
        }
    }

    @objc private func assignSelected() {
        guard item(at: table.selectedRow) != nil, !projects.isEmpty, !isWorking else { return }
        let menu = NSMenu()
        for project in projects.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let choice = NSMenuItem(title: project.name, action: #selector(assignToProject(_:)), keyEquivalent: "")
            choice.target = self; choice.representedObject = project.id
            menu.addItem(choice)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: assignButton.bounds.height), in: assignButton)
    }

    @objc private func assignToProject(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let project = projects.first(where: { $0.id == id }),
              let item = item(at: table.selectedRow), let yearURL, !isWorking else { return }
        Task { await assign(item, to: project, in: yearURL, keepBoth: false) }
    }

    private func assign(_ item: DocsItem, to project: ProjectFolder, in yearURL: URL, keepBoth: Bool) async {
        beginWork("Assigning \(item.name)…")
        do {
            do { _ = try await store.assign(item, to: project, in: yearURL, keepBoth: keepBoth) }
            catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                guard await confirmKeepBoth(item.name) else {
                    endWork(); setOutcome("Assignment canceled. The file remains in Docs."); return
                }
                _ = try await store.assign(item, to: project, in: yearURL, keepBoth: true)
            }
            endWork()
            setOutcome("Filed \(item.name) in \(project.name)/docs. Reopen or reveal it from Projects.")
        } catch {
            endWork()
            setOutcome("Could not assign \(item.name): \(error.localizedDescription)", isFailure: true)
        }
        refresh()
    }

    @objc private func openSelected() {
        guard let item = item(at: table.selectedRow) else { return }
        if !NSWorkspace.shared.open(item.url) {
            setOutcome("No app could open \(item.name). It remains available in Docs.", isFailure: true)
        }
    }

    @objc private func revealSelected() {
        guard let item = item(at: table.selectedRow) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    @objc private func moveLegacyAction() { showLegacyPreview(force: true) }

    private func maybeOfferLegacyMove() {
        guard let yearURL, collection?.unassigned.contains(where: { $0.location == .legacy }) == true else { return }
        let key = "docsLegacyPreviewed:\(yearURL.standardizedFileURL.path)"
        guard !preferences.bool(forKey: key) else { return }
        preferences.set(true, forKey: key)
        showLegacyPreview(force: false)
    }

    private func showLegacyPreview(force: Bool) {
        guard let yearURL else { return }
        Task { [weak self, store] in
            do {
                let items = try await store.legacyFiles(in: yearURL)
                guard let self, !items.isEmpty else { return }
                let alert = NSAlert()
                alert.messageText = "Move existing Docs files into the selected year?"
                alert.informativeText = "These files will move from unassigned_notes/unassigned_docs to unassigned_docs. No files move until you choose Move files."
                alert.addButton(withTitle: "Move files")
                alert.addButton(withTitle: "Not now")
                let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
                text.isEditable = false
                text.string = items.map { $0.url.path }.joined(separator: "\n")
                let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
                scroller.documentView = text
                scroller.hasVerticalScroller = true
                alert.accessoryView = scroller
                alert.beginSheetModal(for: view.window!) { [weak self] response in
                    guard response == .alertFirstButtonReturn else { return }
                    Task { await self?.moveLegacy(items, in: yearURL) }
                }
            } catch { self?.setOutcome("Could not preview legacy Docs files: \(error.localizedDescription)", isFailure: true) }
        }
    }

    private func moveLegacy(_ items: [DocsItem], in yearURL: URL) async {
        beginWork("Moving legacy files…")
        var moved = 0, failed: [String] = []
        for item in items {
            do {
                do { _ = try await store.moveLegacy(item, into: yearURL, keepBoth: false); moved += 1 }
                catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                    if await confirmKeepBoth(item.name) {
                        _ = try await store.moveLegacy(item, into: yearURL, keepBoth: true); moved += 1
                    }
                }
            } catch { failed.append("\(item.name): \(error.localizedDescription)") }
        }
        endWork()
        setOutcome("Moved \(moved) legacy file\(moved == 1 ? "" : "s")." + (failed.isEmpty ? "" : "\n" + failed.joined(separator: "\n")),
                   isFailure: !failed.isEmpty)
        refresh()
    }

    private static func pastedImageName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Pasted Image \(formatter.string(from: Date())).png"
    }

    private static func safeBaseName(_ input: String, fallback: String) -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .filter { character in
                guard let scalar = character.unicodeScalars.first else { return true }
                return !CharacterSet.controlCharacters.contains(scalar)
            }
        let name = String(value.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "." || name == ".." ? fallback : name
    }

    private static func webloc(for url: URL) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString], format: .xml, options: 0)
    }
}
