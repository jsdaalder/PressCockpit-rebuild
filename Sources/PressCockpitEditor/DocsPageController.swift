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
    private let addButton = NSButton(title: "Add Files…", target: nil, action: nil)
    private let refreshButton = NSButton(title: "Refresh", target: nil, action: nil)
    private let moreButton = NSButton(title: "More ▾", target: nil, action: nil)
    private let filter = NSSegmentedControl(labels: ["Unassigned", "Assigned"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let search = NSSearchField()
    private let table = DocsTableView()
    private let scroll = NSScrollView()
    private let emptyState = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "Select a file to see its location")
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
    var onStatus: ((String) -> Void)?
    var onVisitChanged: (() -> Void)?

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        super.init()
        buildView()
    }

    private func buildView() {
        addButton.target = self; addButton.action = #selector(addFiles)
        addButton.bezelColor = WorkspaceAppearance.orange
        WorkspaceComponents.setTitle(addButton.title, on: addButton, role: .primary)
        addButton.setAccessibilityLabel("Add files to Docs")
        refreshButton.target = self; refreshButton.action = #selector(refresh)
        refreshButton.setAccessibilityLabel("Refresh Docs")
        moreButton.target = self; moreButton.action = #selector(showMore(_:))
        moreButton.setAccessibilityLabel("More Docs actions")
        filter.selectedSegment = 0
        filter.target = self; filter.action = #selector(filterChanged)
        filter.setAccessibilityLabel("Docs list filter")
        search.placeholderString = "Search files"
        search.setAccessibilityLabel("Search Docs by filename")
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
        emptyState.font = WorkspaceAppearance.Typography.body
        detail.font = WorkspaceAppearance.Typography.metadata
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        detail.setAccessibilityLabel("Selected Docs file location")
        assignButton.target = self; assignButton.action = #selector(assignSelected)
        assignButton.setAccessibilityLabel("Assign selected file to project")
        openButton.target = self; openButton.action = #selector(openSelected)
        finderButton.target = self; finderButton.action = #selector(revealSelected)

        let toolbar = NSStackView(views: [NSTextField(labelWithString: "Docs"), NSView(), refreshButton, moreButton, addButton])
        (toolbar.arrangedSubviews.first as? NSTextField)?.font = WorkspaceAppearance.Typography.heading
        toolbar.spacing = 8
        let list = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(scroll)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(emptyState)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: list.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            emptyState.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: list.centerYAnchor),
            emptyState.leadingAnchor.constraint(greaterThanOrEqualTo: list.leadingAnchor, constant: 12),
            emptyState.trailingAnchor.constraint(lessThanOrEqualTo: list.trailingAnchor, constant: -12),
        ])
        let listColumn = NSStackView(views: [filter, search, list])
        listColumn.orientation = .vertical
        listColumn.alignment = .leading
        listColumn.spacing = 10
        for item in [filter, search, list] { item.widthAnchor.constraint(equalTo: listColumn.widthAnchor).isActive = true }
        listColumn.setCustomSpacing(2, after: search)
        listColumn.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        let actions = NSStackView(views: [assignButton, openButton, finderButton])
        actions.spacing = 8
        let content = NSStackView(views: [toolbar, listColumn, detail, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        toolbar.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        listColumn.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        listColumn.heightAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        detail.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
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
    }

    func setContext(yearURL: URL?, projects: [ProjectFolder]) {
        let changedYear = self.yearURL?.standardizedFileURL != yearURL?.standardizedFileURL
        self.yearURL = yearURL?.standardizedFileURL
        self.projects = projects
        if changedYear { selectedID = nil }
    }

    var visitState: (id: String?, filter: Int) { (selectedID, filter.selectedSegment) }

    func restoreVisit(id: String?, filterIndex: Int) {
        filter.selectedSegment = min(1, max(0, filterIndex))
        selectedID = id
        render()
    }

    func focus() { view.window?.makeFirstResponder(table) }
    var selectedURL: URL? { item(at: table.selectedRow)?.url }
    var canPaste: Bool { yearURL != nil && !isWorking }
    func pasteFromMenu() { pasteFromClipboard() }

    @objc func refresh() {
        guard let yearURL else {
            collection = nil
            render()
            return
        }
        generation += 1
        let current = generation
        Task { [weak self, store] in
            do {
                let result = try await store.load(yearURL: yearURL, projects: self?.projects ?? [])
                guard let self, current == generation else { return }
                collection = result
                render()
                maybeOfferLegacyMove()
            } catch {
                guard let self, current == generation else { return }
                onStatus?("Could not load Docs: \(error.localizedDescription)")
            }
        }
    }

    private func items() -> [DocsItem] {
        let source = filter.selectedSegment == 0 ? collection?.unassigned ?? [] : collection?.assigned ?? []
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return source }
        return source.filter { $0.name.localizedCaseInsensitiveContains(query) || ($0.projectName?.localizedCaseInsensitiveContains(query) ?? false) }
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
        let isUnassigned = filter.selectedSegment == 0
        emptyState.stringValue = yearURL == nil ? "Choose a Projects folder to use Docs."
            : filteredItems.isEmpty ? (search.stringValue.isEmpty
                ? (isUnassigned ? "No unassigned files. Add files, paste an image or URL, or drop files here." : "No assigned files in this year.")
                : "No files match this search.") : ""
        emptyState.isHidden = !filteredItems.isEmpty
        updateSelectionControls()
    }

    private func updateSelectionControls() {
        let selected = item(at: table.selectedRow)
        assignButton.isHidden = filter.selectedSegment != 0
        assignButton.isEnabled = selected != nil && !isWorking && !projects.isEmpty
        openButton.isEnabled = selected != nil && !isWorking
        finderButton.isEnabled = selected != nil && !isWorking
        detail.stringValue = selected.map { "\($0.location == .assigned ? "Assigned to \($0.projectName ?? "project") · " : "")\($0.url.path)" }
            ?? "Select a file to see its location"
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
        subtitle.stringValue = item.location == .assigned ? "Assigned · \(item.projectName ?? "Project")"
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

    @objc private func filterChanged() { selectedID = nil; render(); onVisitChanged?() }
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
            item.isEnabled = title != "Move legacy files…" || (collection?.unassigned.contains { $0.location == .legacy } == true)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    private func pasteFromClipboard() {
        guard yearURL != nil else { onStatus?("Choose a Projects folder before adding files."); return }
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
        isWorking = true; updateSelectionControls()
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
        isWorking = false
        if !added.isEmpty { onStatus?("Added \(added.count) file\(added.count == 1 ? "" : "s") to Docs.") }
        if !failures.isEmpty { onStatus?(failures.joined(separator: "\n")) }
        refresh()
    }

    private func importGenerated(_ data: Data, preferredName: String) async {
        guard let yearURL, !isWorking else { return }
        isWorking = true; updateSelectionControls()
        do {
            do { _ = try await store.writeGeneratedFile(data, named: preferredName, into: yearURL) }
            catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                guard await confirmKeepBoth(preferredName) else { isWorking = false; updateSelectionControls(); return }
                _ = try await store.writeGeneratedFile(data, named: preferredName, into: yearURL, keepBoth: true)
            }
            onStatus?("Added \(preferredName) to Docs.")
            refresh()
        } catch { onStatus?("Could not add pasted image: \(error.localizedDescription)") }
        isWorking = false; updateSelectionControls()
    }

    private func importWebPage(_ url: URL) async {
        guard let yearURL, !isWorking else { return }
        isWorking = true; updateSelectionControls()
        let capture = WebPagePDFCapture()
        let captured: (data: Data, title: String)
        do {
            captured = try await capture.capture(url)
        } catch {
            do {
                let name = Self.safeBaseName(url.host ?? "Web page", fallback: "Web page") + ".webloc"
                let linkURL = try await writeGenerated(Self.webloc(for: url), name: name, in: yearURL)
                onStatus?("Saved the source link to \(linkURL.lastPathComponent); PDF capture failed: \(error.localizedDescription)")
            } catch { onStatus?("Could not save this URL to Docs: \(error.localizedDescription)") }
            isWorking = false; updateSelectionControls(); refresh()
            return
        }
        let basename = Self.safeBaseName(captured.title, fallback: url.host ?? "Web page")
        let linkURL: URL
        do { linkURL = try await writeGenerated(Self.webloc(for: url), name: basename + ".webloc", in: yearURL) }
        catch {
            onStatus?("Could not save the source link for this page: \(error.localizedDescription)")
            isWorking = false; updateSelectionControls(); refresh()
            return
        }
        do {
            let pdfURL = try await writeGenerated(captured.data, name: basename + ".pdf", in: yearURL)
            onStatus?("Saved webpage as \(pdfURL.lastPathComponent) and source link \(linkURL.lastPathComponent).")
        } catch { onStatus?("Saved the source link to \(linkURL.lastPathComponent), but could not save the PDF: \(error.localizedDescription)") }
        isWorking = false; updateSelectionControls(); refresh()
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
        isWorking = true; updateSelectionControls()
        do {
            do { _ = try await store.assign(item, to: project, in: yearURL, keepBoth: keepBoth) }
            catch where (error as NSError).code == CocoaError.fileWriteFileExists.rawValue {
                guard await confirmKeepBoth(item.name) else { isWorking = false; updateSelectionControls(); return }
                _ = try await store.assign(item, to: project, in: yearURL, keepBoth: true)
            }
            onStatus?("Assigned \(item.name) to \(project.name)/doc.")
        } catch { onStatus?("Could not assign \(item.name): \(error.localizedDescription)") }
        isWorking = false; updateSelectionControls(); refresh()
    }

    @objc private func openSelected() {
        guard let item = item(at: table.selectedRow) else { return }
        if !NSWorkspace.shared.open(item.url) { onStatus?("No app could open \(item.name). It remains available in Docs.") }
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
            } catch { self?.onStatus?("Could not preview legacy Docs files: \(error.localizedDescription)") }
        }
    }

    private func moveLegacy(_ items: [DocsItem], in yearURL: URL) async {
        isWorking = true; updateSelectionControls()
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
        onStatus?("Moved \(moved) legacy file\(moved == 1 ? "" : "s")." + (failed.isEmpty ? "" : "\n" + failed.joined(separator: "\n")))
        isWorking = false; refresh()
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
