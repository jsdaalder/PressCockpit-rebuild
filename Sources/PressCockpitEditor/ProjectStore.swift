import Foundation
import AppKit
import Darwin

enum ProjectColumn: String, Codable, CaseIterable, Sendable {
    case unsorted = "Unsorted", ideas = "Ideas", research = "Research"
    case editing = "Editing", done = "Done", discarded = "Discarded"
    var folderName: String { rawValue.lowercased() }
    init?(folderName: String) {
        guard let column = Self.allCases.first(where: { $0.folderName == folderName.lowercased() }) else { return nil }
        self = column
    }
}

struct ProjectFolder: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let name: String
    var column: ProjectColumn
    var yearURL: URL { Self.yearURL(containing: url) }
    static func yearURL(containing project: URL) -> URL {
        let parent = project.deletingLastPathComponent(), above = parent.deletingLastPathComponent()
        if ProjectColumn(folderName: parent.lastPathComponent) != nil,
           above.lastPathComponent.count == 4, let year = Int(above.lastPathComponent), (1000...9999).contains(year) {
            return above
        }
        return parent
    }
}

struct ProjectBoard: Sendable {
    let yearURL: URL
    let yearID: String
    let years: [Int]
    let projects: [ProjectFolder]
    let metadataIssue: String?
    let columnFolders: [ProjectColumn: URL]
    var isOrganised: Bool { !columnFolders.isEmpty }
    var looseProjects: [ProjectFolder] {
        projects.filter { $0.url.deletingLastPathComponent().standardizedFileURL == yearURL.standardizedFileURL }
    }
    var needsOrganisation: Bool { columnFolders.count != ProjectColumn.allCases.count || !looseProjects.isEmpty }
}

struct ProjectFile: Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
}

actor ProjectStore {
    private nonisolated static let noteStorageFolders: Set<String> = ["unassigned_docs", "unassigned_notes"]
    private struct State: Codable {
        var version = 1
        var projects: [String: ProjectColumn] = [:]
    }

    private let manager = FileManager.default
    private let directoryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]

    private nonisolated func problem(_ description: String) -> NSError {
        NSError(domain: "PressCockpit.Files", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }

    private nonisolated func requireDirectory(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: directoryKeys)
        guard url.isFileURL, info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else {
            throw problem("Choose a real folder. Alias and symbolic-link folders are not followed.")
        }
    }

    private nonisolated func identity(_ url: URL) throws -> String {
        let volume = try url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let volume, let number = attributes[.systemFileNumber] as? NSNumber,
              let created = attributes[.creationDate] as? Date else {
            throw problem("This folder does not provide a stable filesystem identity.")
        }
        // Birth time distinguishes a replacement folder even when its inode is reused.
        return "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)"
    }

    private nonisolated func validatedProjectName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !name.isEmpty else { throw problem("Enter a project name.") }
        guard !name.hasPrefix("."), !name.contains(where: { "/:\\".contains($0) }),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw problem("Use a project name without a leading dot, slashes, colons, or line breaks.")
        }
        guard (name + ".docx").decomposedStringWithCanonicalMapping.utf8.count <= 240 else {
            throw problem("This project name is too long. Use a shorter name.")
        }
        return name
    }

    nonisolated func validate(_ project: ProjectFolder) throws {
        try requireDirectory(project.yearURL.deletingLastPathComponent())
        try requireDirectory(project.yearURL)
        try requireDirectory(project.url.deletingLastPathComponent())
        try requireDirectory(project.url)
        guard try identity(project.url) == project.id else {
            throw problem("The project folder changed. Refresh the board before writing to it.")
        }
    }

    private func stateURL(_ year: URL) -> URL { year.appendingPathComponent(".presscockpit-board.json") }

    private func readState(_ year: URL) throws -> State {
        let url = stateURL(year)
        do {
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true, (info.fileSize ?? 0) <= 2_000_000 else {
                throw problem("Board metadata must be a regular file smaller than 2 MB. It has not been changed.")
            }
            let state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            guard state.version == 1 else { throw problem("This board metadata version is unsupported. It has not been changed.") }
            return state
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return State()
        }
    }

    func load(projectsRoot: URL, year: Int) throws -> ProjectBoard {
        try requireDirectory(projectsRoot)
        let children = try manager.contentsOfDirectory(at: projectsRoot, includingPropertiesForKeys: Array(directoryKeys),
                                                       options: [.skipsHiddenFiles])
        var years = Set([Calendar.current.component(.year, from: Date()), year])
        for child in children {
            let info = try child.resourceValues(forKeys: directoryKeys)
            if info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true,
               child.lastPathComponent.count == 4, let value = Int(child.lastPathComponent), (1000...9999).contains(value) {
                years.insert(value)
            }
        }
        let yearURL = projectsRoot.appendingPathComponent(String(year), isDirectory: true)
        try requireDirectory(yearURL)
        let yearID = try identity(yearURL)
        let folders = try manager.contentsOfDirectory(at: yearURL, includingPropertiesForKeys: Array(directoryKeys),
                                                     options: [.skipsHiddenFiles])
        var columnFolders: [ProjectColumn: URL] = [:]
        for folder in folders {
            if Self.noteStorageFolders.contains(folder.lastPathComponent.lowercased()) { continue }
            guard let column = ProjectColumn(folderName: folder.lastPathComponent) else { continue }
            try requireDirectory(folder)
            guard columnFolders[column] == nil else { throw problem("More than one folder represents \(column.rawValue). Resolve the duplicate folders in Finder first.") }
            columnFolders[column] = folder
        }
        var state = State(), issue: String?
        if columnFolders.isEmpty {
            do { state = try readState(yearURL) }
            catch { issue = "Board status is read-only: \(error.localizedDescription)" }
        }
        var projects: [ProjectFolder] = []
        for (directory, column) in [(yearURL, ProjectColumn.unsorted)] + columnFolders.map({ ($0.value, $0.key) }) {
            let entries = directory == yearURL ? folders : try manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
            for folder in entries {
                try Task.checkCancellation()
                if directory == yearURL, Self.noteStorageFolders.contains(folder.lastPathComponent.lowercased()) { continue }
                if directory == yearURL, ProjectColumn(folderName: folder.lastPathComponent) != nil { continue }
                let info = try folder.resourceValues(forKeys: directoryKeys)
                guard info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else { continue }
                let id = try identity(folder)
                projects.append(ProjectFolder(id: id, url: folder, name: folder.lastPathComponent,
                    column: columnFolders.isEmpty ? state.projects[id] ?? .unsorted : column))
            }
        }
        projects.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
        return ProjectBoard(yearURL: yearURL, yearID: yearID, years: years.sorted(by: >), projects: projects,
                            metadataIssue: issue, columnFolders: columnFolders)
    }

    func createProject(named input: String, in board: ProjectBoard) throws -> ProjectFolder {
        let name = try validatedProjectName(input)
        func validateYear() throws {
            try requireDirectory(board.yearURL.deletingLastPathComponent())
            try requireDirectory(board.yearURL)
            guard try identity(board.yearURL) == board.yearID else {
                throw problem("The year folder changed. Refresh the board before creating a project.")
            }
        }
        try validateYear()
        if board.isOrganised, board.columnFolders[.unsorted] == nil {
            throw problem("The unsorted folder is missing. Use Organise folders before creating a project.")
        }
        let draft = NSAttributedString(string: name + "\n\n", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let word = try draft.data(from: NSRange(location: 0, length: draft.length),
                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        let parent = board.isOrganised ? board.columnFolders[.unsorted] ?? board.yearURL.appendingPathComponent("unsorted") : board.yearURL
        try requireDirectory(parent)
        let destination = parent.appendingPathComponent(name, isDirectory: true)
        var coordinationError: NSError?
        var result: Result<ProjectFolder, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: board.yearURL, options: .forMerging, error: &coordinationError) { _ in
            result = Result {
                try validateYear()
                try requireDirectory(parent)
                let staging = parent.appendingPathComponent(".presscockpit-new-\(UUID())", isDirectory: true)
                try manager.createDirectory(at: staging, withIntermediateDirectories: false)
                let stagingID: String
                do { stagingID = try identity(staging) }
                catch { throw problem("Could not inspect the new temporary folder at \(staging.path). It has been left untouched: \(error.localizedDescription)") }
                do {
                    try manager.createDirectory(at: staging.appendingPathComponent("docs"), withIntermediateDirectories: false)
                    try Data(("# " + name + "\n\n").utf8).write(to: staging.appendingPathComponent("readme.md"), options: .withoutOverwriting)
                    try word.write(to: staging.appendingPathComponent(name + ".docx"), options: .withoutOverwriting)
                    try validateYear()
                    // Same-year rename publishes a complete folder and refuses an existing destination.
                    try manager.moveItem(at: staging, to: destination)
                    return ProjectFolder(id: stagingID, url: destination, name: name, column: .unsorted)
                } catch {
                    let creationError = error
                    do {
                        guard try identity(staging) == stagingID else {
                            throw problem("The temporary folder changed; it has been left untouched.")
                        }
                        try manager.removeItem(at: staging)
                    } catch {
                        throw problem("Could not create project: \(creationError.localizedDescription) Temporary files could not be removed at \(staging.path): \(error.localizedDescription)")
                    }
                    if (creationError as? CocoaError)?.code == .fileWriteFileExists {
                        throw problem("A project or file named ‘\(name)’ already exists. Choose another name.")
                    }
                    throw creationError
                }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw problem("Project creation did not run.") }
        return try result.get()
    }

    @discardableResult
    func setColumn(_ column: ProjectColumn, for project: ProjectFolder) throws -> ProjectFolder {
        let year = project.yearURL
        let board = try load(projectsRoot: year.deletingLastPathComponent(), year: Int(year.lastPathComponent) ?? 0)
        if board.isOrganised {
            guard let folder = board.columnFolders[column] else {
                throw problem("The \(column.folderName) folder is missing. Use Organise folders first.")
            }
            return try moveProject(project, to: folder.appendingPathComponent(project.name), yearID: board.yearID)
        }
        var coordinationError: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: year, options: .forMerging, error: &coordinationError) { _ in
            result = Result {
                try validate(project)
                var state = try readState(year)
                state.projects[project.id] = column
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(state).write(to: stateURL(year), options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw problem("The board update did not run.") }
        try result.get()
        return ProjectFolder(id: project.id, url: project.url, name: project.name, column: column)
    }

    func renameProject(_ project: ProjectFolder, to input: String) throws -> ProjectFolder {
        let name = try validatedProjectName(input)
        guard name != project.name else { return project }
        let destination = project.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        return try moveProject(project, to: destination, yearID: try identity(project.yearURL))
    }

    private nonisolated func moveProject(_ project: ProjectFolder, to destination: URL, yearID: String) throws -> ProjectFolder {
        try validate(project)
        if project.url.lastPathComponent == destination.lastPathComponent,
           project.url.deletingLastPathComponent().standardizedFileURL == destination.deletingLastPathComponent().standardizedFileURL { return project }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?, result: Result<Void, any Error>?
        coordinator.coordinate(writingItemAt: project.url, options: .forMoving,
            writingItemAt: destination, options: .forReplacing, error: &coordinationError) { source, target in
            result = Result {
                try validate(project)
                guard try identity(project.yearURL) == yearID,
                      ProjectFolder.yearURL(containing: target).standardizedFileURL == project.yearURL.standardizedFileURL else {
                    throw problem("The project year changed. Refresh before moving it.")
                }
                try requireDirectory(target.deletingLastPathComponent())
                coordinator.item(at: source, willMoveTo: target)
                guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                    let code = errno
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey:
                        "Could not move \(source.path) to \(target.path): \(String(cString: strerror(code))). No existing destination was replaced."])
                }
                coordinator.item(at: source, didMoveTo: target)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw problem("The project move did not run.") }
        try result.get()
        return ProjectFolder(id: project.id, url: destination, name: destination.lastPathComponent,
            column: ProjectColumn(folderName: destination.deletingLastPathComponent().lastPathComponent) ?? project.column)
    }

    func organise(_ preview: ProjectBoard) throws {
        try requireDirectory(preview.yearURL.deletingLastPathComponent())
        try requireDirectory(preview.yearURL)
        let current = try load(projectsRoot: preview.yearURL.deletingLastPathComponent(), year: Int(preview.yearURL.lastPathComponent) ?? 0)
        guard current.yearID == preview.yearID, current.projects == preview.projects,
              current.columnFolders == preview.columnFolders else {
            throw problem("The year changed after the preview. Review it again before organising.")
        }
        let unsorted = current.columnFolders[.unsorted] ?? current.yearURL.appendingPathComponent("unsorted", isDirectory: true)
        for project in current.looseProjects {
            let target = unsorted.appendingPathComponent(project.name)
            if (try? manager.attributesOfItem(atPath: target.path)) != nil {
                throw problem("A project already exists at \(target.path). Resolve the collision in Finder; no folders were moved.")
            }
        }
        var completed: [String] = []
        do {
            for column in ProjectColumn.allCases where current.columnFolders[column] == nil {
                guard try identity(current.yearURL) == current.yearID else { throw problem("The year changed before organisation.") }
                try manager.createDirectory(at: current.yearURL.appendingPathComponent(column.folderName), withIntermediateDirectories: false)
            }
            for project in current.looseProjects {
                _ = try moveProject(project, to: unsorted.appendingPathComponent(project.name), yearID: current.yearID)
                completed.append(project.name)
            }
        } catch {
            throw problem("Organisation stopped. Moved \(completed.count) of \(current.looseProjects.count) projects into \(unsorted.path). Completed: \(completed.joined(separator: ", ")). Remaining projects stay at their original paths. Refresh and review before retrying. \(error.localizedDescription)")
        }
    }

    func notes(in project: ProjectFolder) throws -> [URL] {
        try validate(project)
        let docs = project.url.appendingPathComponent("docs", isDirectory: true)
        do { try requireDirectory(docs) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        return try manager.contentsOfDirectory(at: docs,
                                              includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                              options: [.skipsHiddenFiles]).filter { url in
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return info.isRegularFile == true && info.isSymbolicLink != true
                && ["md", "markdown"].contains(url.pathExtension.lowercased())
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func files(in project: ProjectFolder, directory: URL? = nil) throws -> [ProjectFile] {
        try validate(project)
        let root = project.url.standardizedFileURL
        let target = (directory ?? root).standardizedFileURL
        guard target == root || target.path.hasPrefix(root.path + "/") else {
            throw problem("The folder is outside the selected project.")
        }
        var ancestor = root
        for component in target.pathComponents.dropFirst(root.pathComponents.count) {
            ancestor.appendPathComponent(component, isDirectory: true)
            try requireDirectory(ancestor)
        }
        let urls = try manager.contentsOfDirectory(at: target,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey], options: .skipsHiddenFiles)
        var entries: [ProjectFile] = []
        for url in urls {
            try Task.checkCancellation()
            let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
            guard info.isSymbolicLink != true, info.isAliasFile != true,
                  info.isDirectory == true || info.isRegularFile == true else { continue }
            entries.append(ProjectFile(url: url, name: url.lastPathComponent, isDirectory: info.isDirectory == true))
        }
        return entries.sorted {
            $0.isDirectory == $1.isDirectory ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.isDirectory
        }
    }

    func markdownFile(_ url: URL, in project: ProjectFolder) throws -> URL {
        let entries = try files(in: project, directory: url.deletingLastPathComponent())
        guard entries.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL && !$0.isDirectory }),
              ["md", "markdown"].contains(url.pathExtension.lowercased()) else { throw problem("Choose a regular Markdown file.") }
        return url
    }

    func renameNote(_ url: URL, to filename: String, in project: ProjectFolder) throws -> URL {
        let source = try markdownFile(url, in: project)
        return try NoteFileRename(source: source, filename: filename).run()
    }

    func filingDestination(named filename: String, to project: ProjectFolder) throws -> URL {
        try validate(project)
        let name = try NoteFilename.validated(filename)
        let docs = project.url.appendingPathComponent("docs", isDirectory: true)
        do { try requireDirectory(docs) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            try manager.createDirectory(at: docs, withIntermediateDirectories: false)
        }
        let ext = (name as NSString).pathExtension
        var stem = (name as NSString).deletingPathExtension
        for number in 1...1000 {
            let suffix = number == 1 ? "" : " \(number)"
            while (stem + suffix + "." + ext).decomposedStringWithCanonicalMapping.utf8.count > 240 { stem.removeLast() }
            let destination = docs.appendingPathComponent(stem + suffix + "." + ext)
            do { _ = try destination.resourceValues(forKeys: [.isRegularFileKey]) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return destination }
        }
        throw problem("There are too many notes with that filename in this project.")
    }

    func copyNote(_ data: Data, named filename: String, to project: ProjectFolder) throws -> URL {
        var coordinationError: NSError?
        var result: Result<URL, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: project.url, options: .forMerging, error: &coordinationError) { _ in
            result = Result {
                try validate(project)
                let docs = project.url.appendingPathComponent("docs", isDirectory: true)
                do { try requireDirectory(docs) }
                catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                    try manager.createDirectory(at: docs, withIntermediateDirectories: false)
                }
                let leaf = (filename as NSString).lastPathComponent
                let ext = ["md", "markdown"].contains((leaf as NSString).pathExtension.lowercased())
                    ? (leaf as NSString).pathExtension : "md"
                var base = (leaf as NSString).deletingPathExtension
                while base.first == "." { base.removeFirst() }
                if base.isEmpty { base = "Note" }
                let temporary = docs.appendingPathComponent(".presscockpit-\(UUID()).tmp")
                defer { try? manager.removeItem(at: temporary) }
                try data.write(to: temporary, options: .atomic)
                for number in 1...1000 {
                    let suffix = number == 1 ? "" : " \(number)"
                    while (base + suffix + "." + ext).decomposedStringWithCanonicalMapping.utf8.count > 240 { base.removeLast() }
                    let destination = docs.appendingPathComponent(base + suffix + "." + ext)
                    do {
                        try manager.moveItem(at: temporary, to: destination)
                        return destination
                    } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
                }
                throw problem("There are too many notes with that name. Rename the source note before copying.")
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw problem("The note copy did not run.") }
        return try result.get()
    }
}
