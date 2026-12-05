import AppKit

// NSDocument reads and serializes on background threads; the view stays on the main actor.
private final class NoteText: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""

    var text: String {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@MainActor
private final class NoteSaveDecision: NSObject {
    var completion: ((Bool) -> Void)?
    @objc func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        completion?(didSave)
    }
}

@objc(PressCockpitMarkdownDocument)
@MainActor
class MarkdownDocument: NSDocument, NSTextViewDelegate, @MainActor NSTextStorageDelegate {
    static var windowHost: ((MarkdownDocument) -> Bool)?
    nonisolated static let markdownType = "net.daringfireball.markdown"
    private nonisolated let contents = NoteText()
    private(set) var textView: NSTextView?
    private var statusLabel: NSTextField?
    private var editorBody: NSView?
    private var editorBottom: NSLayoutConstraint?
    var onFileSaved: (() -> Void)?
    var onFileWillSave: (() -> Void)?
    var onFirstEdit: (() -> Void)?
    var onSaveStateChanged: (() -> Void)?
    private let draftsStore = QuickNotesStore()
    private var renameTask: Task<Void, any Error>?
    private var draftDelay: Task<Void, Never>?
    private var draftSave: (id: UUID, task: Task<Bool, Never>)?
    private(set) var draftDirectory: URL?
    private var draftParentMustExist = false
    var isQuickDraft: Bool { draftDirectory != nil }
    private var savesInProgress = 0
    private var editVersion: UInt64 = 0
    var hasTextEdits: Bool { editVersion != 0 }
    private var protectedDraftVersion: UInt64 = 0
    private var needsDraftSave: Bool { editVersion != protectedDraftVersion || isDocumentEdited }
    private(set) var lastSaveError: (any Error)?

    override nonisolated class var readableTypes: [String] { [markdownType] }
    override nonisolated class var writableTypes: [String] { [markdownType] }
    override nonisolated class var autosavesInPlace: Bool { false }
    override nonisolated class var autosavesDrafts: Bool { false }
    override nonisolated class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }

    override nonisolated init() {
        // AppKit creates concurrently readable documents off-main despite the SDK's init annotation.
        super.init()
    }

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        // Validate without Foundation's BOM stripping or lossy replacement of invalid UTF-8.
        let text = String(decoding: data, as: UTF8.self)
        guard text.utf8.elementsEqual(data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadInapplicableStringEncodingError,
                          userInfo: [NSLocalizedDescriptionKey: "This note is not valid UTF-8. The file has not been changed."])
        }
        contents.text = text
    }

    override nonisolated func data(ofType typeName: String) throws -> Data {
        Data(contents.text.utf8)
    }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String,
                                        for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    override func makeWindowControllers() {
        if Self.windowHost?(self) == true { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 480, height: 320)
        window.center()
        window.setFrameAutosaveName("NoteEditor")
        window.isRestorable = true
        window.contentView = makeEditorView()
        addWindowController(NSWindowController(window: window))
        window.initialFirstResponder = textView
        window.makeFirstResponder(textView)
    }

    func makeEditorView(showsSaveStatus: Bool? = nil) -> NSView {
        if let editorBody {
            if let showsSaveStatus {
                statusLabel?.isHidden = !showsSaveStatus
                editorBottom?.constant = showsSaveStatus ? -30 : 0
            }
            return editorBody
        }
        let showsSaveStatus = showsSaveStatus ?? true
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isEditable = true
        editor.isSelectable = true
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = NSSize(width: 0, height: 700)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = NSSize(width: 936, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 32, height: 28)
        editor.font = WorkspaceAppearance.Typography.editor
        editor.textColor = .textColor
        editor.backgroundColor = .textBackgroundColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        editor.defaultParagraphStyle = paragraph
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.setAccessibilityLabel("Markdown note")
        editor.string = contents.text
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.delegate = self
        editor.textStorage?.delegate = self
        scroll.documentView = editor
        textView = editor

        let status = NSTextField(labelWithString: "Saved")
        status.translatesAutoresizingMaskIntoConstraints = false
        status.font = WorkspaceAppearance.Typography.metadata
        status.textColor = .secondaryLabelColor
        status.setAccessibilityLabel("Save status")
        statusLabel = status
        let body = NSView()
        body.addSubview(scroll)
        body.addSubview(status)
        status.isHidden = !showsSaveStatus
        let bottom = scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: showsSaveStatus ? -30 : 0)
        editorBottom = bottom
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: body.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            bottom
        ])
        NSLayoutConstraint.activate([
                status.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 24),
                status.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -24),
                status.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -10)
        ])
        editorBody = body
        updateStatus()
        return body
    }

    func configureDraft(at url: URL, parentMustExist: Bool = false) {
        fileURL = url
        fileType = Self.markdownType
        draftDirectory = url.deletingLastPathComponent()
        draftParentMustExist = parentMustExist
        updateStatus()
    }

    private func scheduleDraftSave() {
        guard isQuickDraft, draftDelay == nil else { return }
        draftDelay = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.draftDelay = nil
            _ = await self?.protectDraft()
        }
    }

    func protectDraft() async -> Bool {
        if let renameTask {
            do { try await renameTask.value } catch { return false }
        }
        return await protectDraftContents()
    }

    private func protectDraftContents() async -> Bool {
        draftDelay?.cancel()
        draftDelay = nil
        if let pending = draftSave {
            let saved = await pending.task.value
            if draftSave?.id == pending.id { draftSave = nil }
            return saved ? await protectDraftContents() : false
        }
        guard let directory = draftDirectory, needsDraftSave else { return true }
        if !isDocumentEdited { updateChangeCount(.changeDone) }
        let work = Task { [self] in
            do {
                try await draftsStore.prepareDraftDirectory(directory, parentMustExist: draftParentMustExist)
                while draftDirectory == directory, needsDraftSave, let destination = fileURL {
                    if fileModificationDate != nil {
                        // Typora can edit protected drafts too; retain native conflict choices after first save.
                        if !(await nativeSave()) { return false }
                    } else {
                        let error: (any Error)? = await withCheckedContinuation { continuation in
                            save(to: destination, ofType: Self.markdownType, for: .saveOperation) {
                                continuation.resume(returning: $0)
                            }
                        }
                        if error != nil { return false }
                    }
                }
                return true
            } catch {
                lastSaveError = error
                updateStatus()
                return false
            }
        }
        let id = UUID()
        draftSave = (id, work)
        let saved = await work.value
        if draftSave?.id == id { draftSave = nil }
        if saved, isQuickDraft, needsDraftSave { return await protectDraftContents() }
        return saved
    }

    func saveForFileAction() async -> Bool {
        if let renameTask {
            do { try await renameTask.value } catch { return false }
        }
        return await saveCurrentContents()
    }

    private func saveCurrentContents() async -> Bool {
        if isQuickDraft { return await protectDraftContents() }
        guard isDocumentEdited else { return true }
        guard fileURL != nil else { return false }
        while isDocumentEdited {
            if !(await nativeSave()) { return false }
        }
        return true
    }

    private func nativeSave() async -> Bool {
        let decision = NoteSaveDecision()
        let saved: Bool = await withCheckedContinuation { continuation in
            decision.completion = { continuation.resume(returning: $0) }
            save(withDelegate: decision, didSave: #selector(NoteSaveDecision.document(_:didSave:contextInfo:)), contextInfo: nil)
        }
        withExtendedLifetime(decision) {}
        if !saved, lastSaveError == nil {
            lastSaveError = CocoaError(.userCancelled)
            updateStatus()
        }
        return saved
    }

    func renameFile(to filename: String) async throws {
        let name = try NoteFilename.validated(filename)
        guard let source = fileURL else { throw CocoaError(.fileNoSuchFile) }
        try await relocateFile(to: source.deletingLastPathComponent().appendingPathComponent(name))
    }

    func fileDraft(to destination: URL, validate: @escaping @Sendable () throws -> Void,
                   prepare: @escaping @MainActor (URL) async throws -> Void,
                   didMove: @escaping @MainActor (URL) async throws -> Void) async throws {
        guard isQuickDraft else { throw CocoaError(.fileWriteInvalidFileName) }
        try await relocateFile(to: destination, validate: validate, prepare: prepare, didMove: didMove)
    }

    private func relocateFile(to destination: URL,
                              validate: @escaping @Sendable () throws -> Void = {},
                              prepare: @escaping @MainActor (URL) async throws -> Void = { _ in },
                              didMove: @escaping @MainActor (URL) async throws -> Void = { _ in }) async throws {
        _ = try NoteFilename.validated(destination.lastPathComponent)
        guard renameTask == nil else { throw CocoaError(.fileWriteUnknown) }
        let task = Task { [self] in
            guard await saveCurrentContents(), let source = fileURL else {
                throw lastSaveError ?? CocoaError(.fileWriteUnknown)
            }
            let savedDate = fileModificationDate
            try await prepare(source)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                performAsynchronousFileAccess { [self] finish in
                    MainActor.assumeIsolated {
                        let operation = NoteFileRename(source: source, destination: destination, presenter: self) {
                            try validate()
                            let currentDate = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                            guard savedDate == nil || currentDate == savedDate else {
                                throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "The note changed on disk before filing. It has not been moved; reopen or resolve the change and retry."])
                            }
                        }
                        Task { @MainActor in
                            let result = await Task.detached { try operation.run() }.result
                            if case .success(let moved) = result {
                                fileURL = moved
                                if let directory = draftDirectory,
                                   directory.standardizedFileURL != moved.deletingLastPathComponent().standardizedFileURL {
                                    draftDirectory = nil
                                    draftDelay?.cancel()
                                    updateStatus()
                                }
                            }
                            finish()
                            if case .success(let moved) = result {
                                // A same-location native move refreshes AppKit's saved-location bookkeeping.
                                move(to: moved) { error in
                                    if let error { continuation.resume(throwing: error) }
                                    else { continuation.resume() }
                                }
                            } else { continuation.resume(with: result.map { _ in () }) }
                        }
                    }
                }
            }
            try await didMove(destination)
        }
        renameTask = task
        defer { renameTask = nil }
        try await task.value
    }

    override func save(_ sender: Any?) {
        if isQuickDraft { Task { _ = await protectDraft() } }
        else if let renameTask {
            Task { do { try await renameTask.value; super.save(sender) } catch { NSApp.presentError(error) } }
        } else { super.save(sender) }
    }

    override func saveAs(_ sender: Any?) {
        guard let renameTask else { super.saveAs(sender); return }
        Task { do { try await renameTask.value; super.saveAs(sender) } catch { NSApp.presentError(error) } }
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
                           contextInfo: UnsafeMutableRawPointer?) {
        guard isQuickDraft || renameTask != nil else {
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        Task {
            _ = await protectDraft()
            // A failed draft write stays dirty and receives native Save/Discard/Cancel protection.
            super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
    }

    override func close() {
        draftDelay?.cancel()
        super.close()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        // Storage notifications include Undo/Redo, which need not send textDidChange.
        contents.text = textStorage.string
        editVersion &+= 1
        if editVersion == 1 { onFirstEdit?() }
        lastSaveError = nil
        scheduleDraftSave()
        Task { @MainActor [weak self] in self?.updateStatus() }
    }

    func textDidChange(_ notification: Notification) {
        updateStatus()
        Task { @MainActor [weak self] in self?.updateStatus() }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Preserve the source's newline convention for newly typed paragraph breaks.
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let text = contents.text
            if let first = text.firstIndex(where: { $0 == "\r\n" || $0 == "\r" || $0 == "\n" }),
               text[first] != "\n" {
                textView.insertText(String(text[first]), replacementRange: textView.selectedRange())
                return true
            }
        }
        return false
    }

    override func save(to url: URL, ofType typeName: String,
                       for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping ((any Error)?) -> Void) {
        savesInProgress += 1
        if saveOperation == .saveOperation || saveOperation == .saveAsOperation { onFileWillSave?() }
        let savingVersion = editVersion
        lastSaveError = nil
        updateStatus()
        super.save(to: url, ofType: typeName, for: saveOperation) { [self] error in
            savesInProgress -= 1
            lastSaveError = error
            // Keep edits made after the snapshot dirty even if AppKit clears its change count.
            if error == nil, savingVersion != editVersion, !isDocumentEdited {
                updateChangeCount(.changeDone)
            }
            if error == nil, isQuickDraft, saveOperation == .saveOperation {
                protectedDraftVersion = savingVersion
            }
            if error == nil, saveOperation == .saveAsOperation, let directory = draftDirectory,
               url.deletingLastPathComponent().standardizedFileURL != directory.standardizedFileURL {
                draftDirectory = nil
                draftDelay?.cancel()
            }
            updateStatus()
            if error == nil, saveOperation == .saveOperation || saveOperation == .saveAsOperation {
                onFileSaved?()
            }
            completionHandler(error)
        }
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        textView?.string = contents.text
        protectedDraftVersion = editVersion
        lastSaveError = nil
        updateStatus()
    }

    var saveState: DocumentSaveState {
        if let error = lastSaveError { return .failed(error.localizedDescription) }
        if savesInProgress > 0 { return .saving }
        if isQuickDraft { return needsDraftSave ? .protecting : (hasTextEdits ? .saved : .untouched) }
        return isDocumentEdited ? .modified : .saved
    }
    private func updateStatus() {
        if lastSaveError != nil {
            statusLabel?.stringValue = isQuickDraft
                ? "Could not protect draft — text is still here. Retry ⌘S or use Save As…"
                : "Could not save — your text is still here. Retry Save or use Save As…"
        } else if saveState == .untouched {
            statusLabel?.stringValue = saveState.title
        } else if savesInProgress > 0 {
            statusLabel?.stringValue = "Saving…"
        } else {
            statusLabel?.stringValue = isQuickDraft
                ? (needsDraftSave ? "Protecting draft…" : "Saved automatically · Assign to project… to file this note")
                : (isDocumentEdited ? "Modified — ⌘S to save" : "Saved")
        }
        onSaveStateChanged?()
    }
}
