import Foundation
import Darwin

struct NoteAssignment: Codable, Equatable, Sendable {
    let project: String
    let path: String
}

struct QuickNote: Identifiable, Sendable {
    let id: String
    let url: URL
    let modified: Date
    var assignments: [NoteAssignment]
    var isFiled = false
    var projectName: String?
    var availabilityIssue: String?
    var filedProject: ProjectFolder?
    var isUnassigned: Bool { assignments.isEmpty && projectName == nil }
}

struct QuickNotesList: Sendable {
    let root: URL
    let notes: [QuickNote]
    let historyIssue: String?
}

actor QuickNotesStore {
    func identity(of url: URL) throws -> String { try note(url).id }

    func canonicalFileURL(_ url: URL) -> URL {
        // Foundation can expose /var and /private/var differently when enumerating the same folder.
        guard let path = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }
    private struct Filing: Codable {
        var assignment: NoteAssignment
        var projectPath: String
        let projectID: String
        let date: Date
        var sourcePath: String?
        var sourceID: String?
    }
    private struct History: Codable {
        var version = 1
        var records: [String: [NoteAssignment]] = [:]
        var filed: [String: Filing]?
    }
    private let manager = FileManager.default

    private func error(_ message: String) -> NSError {
        NSError(domain: "PressCockpit.Notes", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func directory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey])
        guard url.isFileURL, values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true else {
            throw error("Choose a real notes folder. Links and aliases are not followed.")
        }
    }

    private func note(_ url: URL) throws -> QuickNote {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .volumeUUIDStringKey, .contentModificationDateKey])
        let attrs = try manager.attributesOfItem(atPath: url.path)
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.isAliasFile != true,
              ["md", "markdown"].contains(url.pathExtension.lowercased()),
              let volume = values.volumeUUIDString, let number = attrs[.systemFileNumber] as? NSNumber,
              let created = attrs[.creationDate] as? Date else { throw error("This is not a regular Markdown note.") }
        return QuickNote(id: "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)", url: url,
                         modified: values.contentModificationDate ?? .distantPast, assignments: [])
    }

    private func historyURL(_ root: URL) -> URL { root.appendingPathComponent(".presscockpit-notes.json") }

    private func read(_ root: URL) throws -> History {
        do {
            let url = historyURL(root)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) < 2_000_000 else {
                throw error("Assignment history must be a regular file smaller than 2 MB. It was not changed.")
            }
            let history = try JSONDecoder().decode(History.self, from: Data(contentsOf: url))
            guard [1, 2].contains(history.version), history.version != 1 || history.filed == nil else { throw error("This assignment history version is unsupported. It was not changed.") }
            return history
        } catch let problem as CocoaError where problem.code == .fileReadNoSuchFile { return History() }
    }

    private func update(_ root: URL, operation: (inout History) throws -> Bool) throws {
        var coordinationError: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: root, options: .forMerging, error: &coordinationError) { _ in
            result = Result {
                try directory(root)
                var history = try read(root)
                if try operation(&history) {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(history).write(to: historyURL(root), options: .atomic)
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw error("The notes operation did not run.") }
        try result.get()
    }

    func load(_ root: URL) throws -> QuickNotesList {
        try directory(root)
        let root = canonicalFileURL(root)
        var history = History(), issue: String?
        do { history = try read(root) }
        catch { issue = "Assignment history unavailable: \(error.localizedDescription)" }
        let files = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey], options: .skipsHiddenFiles)
        var notes: [QuickNote] = []
        for url in files {
            try Task.checkCancellation()
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true,
                  ["md", "markdown"].contains(url.pathExtension.lowercased()) else { continue }
            var item = try note(url)
            item.assignments = history.records[item.id] ?? []
            notes.append(item)
        }
        for (key, filing) in history.filed ?? [:] {
            try Task.checkCancellation()
            if let source = filing.sourcePath, (try? note(URL(fileURLWithPath: source)).id) == filing.sourceID { continue }
            let url = URL(fileURLWithPath: filing.assignment.path)
            var item: QuickNote
            var filedProject: ProjectFolder?
            do {
                let project = ProjectFolder(id: filing.projectID, url: URL(fileURLWithPath: filing.projectPath), name: filing.assignment.project, column: .unsorted)
                try ProjectStore().validate(project)
                filedProject = project
                let docs = project.url.appendingPathComponent("docs")
                try directory(docs)
                guard url.deletingLastPathComponent().standardizedFileURL == docs.standardizedFileURL else {
                    throw error("A filed note reference points outside its project docs folder.")
                }
                item = try note(url)
                if let expected = filing.sourceID, item.id != expected {
                    throw error("The interrupted filing could not be verified. The referenced file was not opened.")
                }
            } catch {
                item = QuickNote(id: "filed:" + key, url: url, modified: filing.date, assignments: [], availabilityIssue: error.localizedDescription)
            }
            item.assignments = [filing.assignment]
            item.isFiled = true
            item.filedProject = filedProject
            notes.removeAll { $0.url.standardizedFileURL == item.url.standardizedFileURL }
            notes.append(item)
        }
        notes.sort { $0.modified == $1.modified ? $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending : $0.modified > $1.modified }
        return QuickNotesList(root: root, notes: notes, historyIssue: issue)
    }

    func loadRecursively(
        in requestedRoot: URL,
        metadataRoots: [URL] = [],
        projects: [ProjectFolder] = [],
        progress: (@MainActor @Sendable (QuickNotesList) -> Void)? = nil
    ) async throws -> QuickNotesList {
        try directory(requestedRoot)
        let root = canonicalFileURL(requestedRoot)
        let projectStore = ProjectStore()
        let validProjects = projects.filter { project in
            canonicalFileURL(project.yearURL).standardizedFileURL.path == root.standardizedFileURL.path
                && (try? projectStore.validate(project)) != nil
        }
        func classify(_ note: inout QuickNote) {
            note.projectName = validProjects.first { isInside(note.url, root: $0.url) }?.name
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
        var notes: [QuickNote] = [], issues: [String] = []
        func snapshot() -> QuickNotesList {
            let sorted = notes.sorted {
                $0.modified == $1.modified
                    ? $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
                    : $0.modified > $1.modified
            }
            return QuickNotesList(root: root, notes: sorted,
                                  historyIssue: issues.isEmpty ? nil : issues.joined(separator: " · "))
        }

        // Traverse one directory at a time. Foundation's recursive URL enumerator can
        // stall in provider-backed folders; shallow listings let us publish prior work.
        var folders = [root]
        var visited = Set<URL>()
        var folderIndex = 0
        while folderIndex < folders.count {
            try Task.checkCancellation()
            let folder = folders[folderIndex]
            folderIndex += 1
            let folderID = canonicalFileURL(folder).standardizedFileURL
            guard visited.insert(folderID).inserted else { continue }

            do {
                let loaded = try load(folder)
                for var note in loaded.notes where isInside(note.url, root: root) {
                    classify(&note)
                    notes.append(note)
                }
                if let issue = loaded.historyIssue { issues.append(issue) }
            } catch { issues.append("Could not read a Quick Notes folder: \(error.localizedDescription)") }
            await progress?(snapshot())

            let children: [URL]
            do {
                children = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                           options: [.skipsHiddenFiles])
            }
            catch {
                issues.append("Could not inspect a Quick Notes folder: \(error.localizedDescription)")
                await progress?(snapshot())
                continue
            }

            let directories = children.filter { child in
                guard let values = try? child.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink != true,
                      values.isAliasFile != true, child.lastPathComponent != "unassigned_docs" else { return false }
                return true
            }.sorted {
                if $0.lastPathComponent == "unassigned_notes" { return true }
                if $1.lastPathComponent == "unassigned_notes" { return false }
                return $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            folders.append(contentsOf: directories)
        }

        if let history = try? read(root) {
            for index in notes.indices {
                for assignment in history.records[notes[index].id] ?? [] where !notes[index].assignments.contains(assignment) {
                    notes[index].assignments.append(assignment)
                }
            }
        }

        for metadataRoot in Set(metadataRoots.map(\.standardizedFileURL)) where !isInside(metadataRoot, root: root) {
            try Task.checkCancellation()
            guard let history = try? read(metadataRoot) else { continue }
            for index in notes.indices {
                for assignment in history.records[notes[index].id] ?? [] where !notes[index].assignments.contains(assignment) {
                    notes[index].assignments.append(assignment)
                }
            }
            if let filedNotes = try? load(metadataRoot).notes {
                for var note in filedNotes where note.isFiled && isInside(note.url, root: root) {
                    classify(&note)
                    notes.append(note)
                }
            }
        }

        var unique: [URL: QuickNote] = [:]
        for note in notes {
            let key = canonicalFileURL(note.url).standardizedFileURL
            if unique[key]?.isFiled != true { unique[key] = note }
        }
        let sorted = unique.values.sorted {
            $0.modified == $1.modified
                ? $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
                : $0.modified > $1.modified
        }
        let result = QuickNotesList(root: root, notes: sorted, historyIssue: issues.isEmpty ? nil : issues.joined(separator: " · "))
        await progress?(result)
        return result
    }

    private func isInside(_ candidate: URL, root: URL) -> Bool {
        guard let child = canonicalPathIncludingMissingDescendant(candidate),
              let parent = canonicalPathIncludingMissingDescendant(root) else { return false }
        return child == parent || child.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
    }

    private func canonicalPathIncludingMissingDescendant(_ url: URL) -> String? {
        var existing = url.standardizedFileURL
        var missingComponents: [String] = []
        while true {
            if let resolved = realpath(existing.path, nil) {
                defer { free(resolved) }
                var path = existing.resolvingSymlinksInPath().standardizedFileURL
                for component in missingComponents.reversed() { path.appendPathComponent(component) }
                return path.standardizedFileURL.path
            }

            var info = stat()
            guard lstat(existing.path, &info) != 0, errno == ENOENT,
                  existing.path != "/" else { return nil }
            missingComponents.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
    }

    func prepareDraftDirectory(_ root: URL, parentMustExist: Bool = false) throws {
        do { try directory(root) }
        catch let problem as CocoaError where problem.code == .fileReadNoSuchFile {
            if parentMustExist { try directory(root.deletingLastPathComponent()) }
            try manager.createDirectory(at: root, withIntermediateDirectories: !parentMustExist)
            try directory(root)
        }
    }

    func loadDrafts(_ root: URL) throws -> QuickNotesList {
        do { return try load(root) }
        catch let problem as CocoaError where problem.code == .fileReadNoSuchFile {
            return QuickNotesList(root: root, notes: [], historyIssue: nil)
        }
    }

    func create(in root: URL) throws -> QuickNote {
        try directory(root)
        let root = canonicalFileURL(root)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = "Note " + formatter.string(from: Date())
        for number in 1...1000 {
            let suffix = number == 1 ? "" : " \(number)"
            let url = root.appendingPathComponent(base + suffix + ".md")
            do {
                try Data().write(to: url, options: .withoutOverwriting)
                return try note(url)
            } catch let problem as CocoaError where problem.code == .fileWriteFileExists { continue }
        }
        throw error("Could not create a unique note filename.")
    }

    func discardEmptyDraft(_ draft: QuickNote) throws {
        var coordinationError: NSError?
        var failure: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: draft.url, options: .forDeleting, error: &coordinationError) { url in
            do {
                guard try note(url).id == draft.id,
                      try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0 else { return }
                try manager.removeItem(at: url)
            } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
    }

    func moveToTrash(_ selectedNote: QuickNote, allowedRoots: [URL]) throws {
        let url = selectedNote.url
        guard selectedNote.isUnassigned, !selectedNote.isFiled,
              let root = allowedRoots.first(where: { isInside(url, root: $0) }),
              url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL
                || (url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL
                    && url.deletingLastPathComponent().lastPathComponent.caseInsensitiveCompare("unassigned_notes") == .orderedSame) else {
            throw error("Only notes in the configured Quick Notes folders can be moved to Trash.")
        }
        let original = try note(url)
        guard original.id == selectedNote.id else { throw error("The note changed before it could be moved to Trash.") }
        var coordinationError: NSError?
        var operationError: (any Error)?
        var resultingURL: NSURL?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { coordinatedURL in
            do {
                guard try note(coordinatedURL).id == selectedNote.id else { throw error("The note changed before it could be moved to Trash.") }
                let history = try read(canonicalFileURL(root))
                guard history.records[selectedNote.id, default: []].isEmpty,
                      !(history.filed ?? [:]).values.contains(where: {
                          $0.sourceID == selectedNote.id || canonicalFileURL(URL(fileURLWithPath: $0.assignment.path)) == canonicalFileURL(url)
                      }) else {
                    throw error("Assigned notes cannot be moved to Trash from Quick Notes.")
                }
                try manager.trashItem(at: coordinatedURL, resultingItemURL: &resultingURL)
            } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    func prepareFiling(in root: URL, source: URL, project: ProjectFolder, destination: URL) throws -> String {
        try directory(root)
        guard canonicalFileURL(source.deletingLastPathComponent()) == canonicalFileURL(root) else {
            throw error("Only a note in the app's Drafts folder can be filed this way.")
        }
        try ProjectStore().validate(project)
        guard destination.deletingLastPathComponent().standardizedFileURL == project.url.appendingPathComponent("docs").standardizedFileURL else {
            throw error("Choose this project's docs folder.")
        }
        let original = try note(source)
        let key = UUID().uuidString
        try update(root) { history in
            history.version = 2
            history.filed = history.filed ?? [:]
            history.filed?[key] = Filing(assignment: NoteAssignment(project: project.name, path: destination.path),
                                         projectPath: project.url.path, projectID: project.id, date: Date(),
                                         sourcePath: source.path, sourceID: original.id)
            return true
        }
        return key
    }

    func completeFiling(in root: URL, key: String) throws {
        try update(root) { history in
            guard var filing = history.filed?[key],
                  let source = filing.sourcePath, (try? note(URL(fileURLWithPath: source)).id) != filing.sourceID,
                  try note(URL(fileURLWithPath: filing.assignment.path)).id == filing.sourceID else {
                throw error("Could not verify the filed note. Its reference was retained for recovery.")
            }
            filing.sourcePath = nil
            filing.sourceID = nil
            history.filed?[key] = filing
            return true
        }
    }

    func cancelFiling(in root: URL, key: String) throws {
        try update(root) { history in
            guard let filing = history.filed?[key], let source = filing.sourcePath,
                  (try? note(URL(fileURLWithPath: source)).id) == filing.sourceID else { return false }
            history.filed?.removeValue(forKey: key)
            return true
        }
    }

    func recordAssignment(in root: URL, source: URL, project: String, destination: URL) throws {
        try directory(root)
        let root = canonicalFileURL(root)
        guard isInside(source, root: root) else { return }
        try update(root) { history in
            let id = try note(source).id
            let assignment = NoteAssignment(project: project, path: destination.path)
            if !(history.records[id] ?? []).contains(assignment) { history.records[id, default: []].append(assignment) }
            return true
        }
    }

    func reconcileProjects(in root: URL, board: ProjectBoard) throws {
        guard manager.fileExists(atPath: root.path) else { return }
        try update(root) { history in
            var changed = false
            for key in Array(history.filed?.keys ?? Dictionary<String, Filing>().keys) {
                guard var filing = history.filed?[key],
                      let project = board.projects.first(where: { $0.id == filing.projectID }) else { continue }
                let previous = URL(fileURLWithPath: filing.projectPath)
                let note = URL(fileURLWithPath: filing.assignment.path)
                // Resolve the surviving year, since the old folder cannot resolve /var aliases after a rename.
                let previousYear = canonicalFileURL(ProjectFolder.yearURL(containing: previous))
                let oldProject = canonicalFileURL(previous.deletingLastPathComponent()).appendingPathComponent(previous.lastPathComponent)
                let noteProject = note.deletingLastPathComponent().deletingLastPathComponent()
                guard oldProject.path != canonicalFileURL(project.url).path,
                      previousYear.path == canonicalFileURL(board.yearURL).path,
                      note.deletingLastPathComponent().lastPathComponent == "docs",
                      canonicalFileURL(noteProject.deletingLastPathComponent()).appendingPathComponent(noteProject.lastPathComponent).path == oldProject.path else { continue }
                try ProjectStore().validate(project)
                filing.projectPath = project.url.path
                filing.assignment = NoteAssignment(project: project.name,
                    path: project.url.appendingPathComponent("docs").appendingPathComponent(note.lastPathComponent).path)
                history.filed?[key] = filing
                changed = true
            }
            return changed
        }
    }

    func reconcileRename(in root: URL, from source: URL, to destination: URL) throws {
        let oldPath = canonicalFileURL(source.deletingLastPathComponent()).appendingPathComponent(source.lastPathComponent).path
        try update(root) { history in
            var changed = false
            for id in Array(history.records.keys) {
                history.records[id] = history.records[id]?.map { assignment in
                    let url = URL(fileURLWithPath: assignment.path)
                    let path = canonicalFileURL(url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent).path
                    guard path == oldPath else { return assignment }
                    changed = true
                    return NoteAssignment(project: assignment.project, path: destination.path)
                }
            }
            for key in Array(history.filed?.keys ?? Dictionary<String, Filing>().keys) {
                guard var filing = history.filed?[key] else { continue }
                let url = URL(fileURLWithPath: filing.assignment.path)
                let path = canonicalFileURL(url.deletingLastPathComponent()).appendingPathComponent(url.lastPathComponent).path
                if path == oldPath {
                    filing.assignment = NoteAssignment(project: filing.assignment.project, path: destination.path)
                    history.filed?[key] = filing
                    changed = true
                }
            }
            return changed
        }
    }

    func reconcileSave(in root: URL, previous: QuickNote?, savedURL: URL) throws {
        if previous?.isFiled == true {
            try update(root) { history in
                var changed = false
                for key in Array(history.filed?.keys ?? Dictionary<String, Filing>().keys) {
                    guard var filing = history.filed?[key], filing.sourceID != nil,
                          canonicalFileURL(URL(fileURLWithPath: filing.assignment.path)) == canonicalFileURL(savedURL) else { continue }
                    filing.sourcePath = nil; filing.sourceID = nil
                    history.filed?[key] = filing
                    changed = true
                }
                return changed
            }
            return
        }
        guard let previous, canonicalFileURL(previous.url) == canonicalFileURL(savedURL),
              canonicalFileURL(savedURL.deletingLastPathComponent()) == canonicalFileURL(root) else { return }
        let newID = try note(savedURL).id
        guard previous.id != newID else { return }
        try update(root) { history in
            let assignments = history.records.removeValue(forKey: previous.id) ?? previous.assignments
            guard !assignments.isEmpty else { return false }
            for assignment in assignments where !(history.records[newID] ?? []).contains(assignment) {
                history.records[newID, default: []].append(assignment)
            }
            return true
        }
    }
}
