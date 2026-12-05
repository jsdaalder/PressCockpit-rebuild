import Foundation
import AppKit
import Darwin

struct ProjectColumn: RawRepresentable, Codable, CaseIterable, Hashable, Sendable {
    static let unsorted = Self(rawValue: "Unsorted")!
    static let ideas = Self(rawValue: "Ideas")!
    static let research = Self(rawValue: "Research")!
    static let editing = Self(rawValue: "Editing")!
    static let done = Self(rawValue: "Done")!
    static let discarded = Self(rawValue: "Discarded")!
    static let allCases = [unsorted, ideas, research, editing, done, discarded]
    let rawValue: String
    var folderName: String { Self.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(rawValue) == .orderedSame })?.rawValue.lowercased() ?? rawValue }
    init?(rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        self.rawValue = rawValue
    }
    init?(folderName: String) { self.init(rawValue: folderName) }
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = try? container.decode(String.self), !value.isEmpty else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A category name is required.")
        }
        rawValue = value
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue.caseInsensitiveCompare(rhs.rawValue) == .orderedSame }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue.lowercased()) }
}

struct ProjectCategoryCandidate: Equatable, Sendable {
    let url: URL
    let folderID: String
    let projectNames: [String]
    let isCategoryContainer: Bool
}

struct ProjectCategoryYearPreview: Equatable, Sendable {
    let yearURL: URL
    let yearID: String
    let categoryURL: URL
    let categoryID: String
    let projectNames: [String]
    let destinationExists: Bool
}

struct ProjectCategoryRenamePreview: Equatable, Sendable {
    let rootURL: URL
    let rootID: String
    let oldName: String
    let newName: String
    let years: [ProjectCategoryYearPreview]
    let destinationConflicts: [URL]
}

struct ProjectFolder: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let name: String
    var column: ProjectColumn
    var yearURL: URL { Self.yearURL(containing: url) }
    static func yearURL(containing project: URL) -> URL {
        let parent = project.deletingLastPathComponent(), above = parent.deletingLastPathComponent()
        if above.lastPathComponent.count == 4, let year = Int(above.lastPathComponent), (1000...9999).contains(year) {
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
    let isOrganised: Bool
    let categoryOrder: [ProjectColumn]
    let unregisteredCategories: [ProjectCategoryCandidate]
    var looseProjects: [ProjectFolder] {
        projects.filter { $0.url.deletingLastPathComponent().standardizedFileURL == yearURL.standardizedFileURL }
    }
    var needsOrganisation: Bool { categoryOrder.contains { columnFolders[$0] == nil } || !looseProjects.isEmpty }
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

    private nonisolated func validatedCategoryName(_ input: String) throws -> String {
        guard let name = ProjectCategorySettings.validName(input) else {
            throw problem("Use a category name without a leading dot, reserved note-storage name, path separator, control character, or more than 120 UTF-8 bytes.")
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

    func categoryRenamePreview(root: URL, oldName: String, newName: String) throws -> ProjectCategoryRenamePreview {
        let oldName = try validatedCategoryName(oldName), newName = try validatedCategoryName(newName)
        guard oldName.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) != .orderedSame else { throw problem("Unsorted is required and cannot be renamed.") }
        guard oldName.caseInsensitiveCompare(newName) != .orderedSame else { throw problem("Choose a different category name.") }
        try requireDirectory(root)
        let rootID = try identity(root)
        let entries = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
        var previews: [ProjectCategoryYearPreview] = []
        var unpairedDestinations: [URL] = []
        for yearURL in entries {
            let values = try yearURL.resourceValues(forKeys: directoryKeys)
            guard values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true,
                  yearURL.lastPathComponent.count == 4, let year = Int(yearURL.lastPathComponent), (1000...9999).contains(year) else { continue }
            try requireDirectory(yearURL)
            let yearID = try identity(yearURL)
            let children = try manager.contentsOfDirectory(at: yearURL, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
            let matches = children.filter { $0.lastPathComponent.caseInsensitiveCompare(oldName) == .orderedSame }
            guard matches.count <= 1 else { throw problem("Year \(year) has duplicate folders for ‘\(oldName)’. Resolve them in Finder before renaming.") }
            let source = matches.first
            let destinationMatches = children.filter {
                $0.lastPathComponent.caseInsensitiveCompare(newName) == .orderedSame && $0.standardizedFileURL != source?.standardizedFileURL
            }
            guard let source else {
                if !destinationMatches.isEmpty { unpairedDestinations.append(contentsOf: destinationMatches) }
                continue
            }
            try requireDirectory(source)
            let destination = yearURL.appendingPathComponent(newName, isDirectory: true)
            let collision = !destinationMatches.isEmpty
            let projectNames = try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(directoryKeys), options: []).filter {
                let info = try $0.resourceValues(forKeys: directoryKeys)
                return info.isDirectory == true && info.isSymbolicLink != true && info.isAliasFile != true
            }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            previews.append(ProjectCategoryYearPreview(yearURL: yearURL, yearID: yearID, categoryURL: source,
                categoryID: try identity(source), projectNames: projectNames, destinationExists: collision || (FileManager.default.fileExists(atPath: destination.path) && !matches.contains(where: { $0.standardizedFileURL == destination.standardizedFileURL }))))
        }
        return ProjectCategoryRenamePreview(rootURL: root, rootID: rootID, oldName: oldName, newName: newName,
            years: previews, destinationConflicts: unpairedDestinations)
    }

    func renameCategory(_ preview: ProjectCategoryRenamePreview) throws {
        guard try identity(preview.rootURL) == preview.rootID else { throw problem("The Projects root changed after the preview. Review the rename again.") }
        let current = try categoryRenamePreview(root: preview.rootURL, oldName: preview.oldName, newName: preview.newName)
        guard current == preview, preview.destinationConflicts.isEmpty, !preview.years.contains(where: \.destinationExists) else {
            throw problem("A year or category folder changed after the preview, or a destination now exists. No category folders were renamed; review again.")
        }
        var completed: [String] = []
        for item in preview.years {
            do {
                guard try identity(item.yearURL) == item.yearID, try identity(item.categoryURL) == item.categoryID else {
                    throw problem("A category folder changed after the preview.")
                }
                let destination = item.yearURL.appendingPathComponent(preview.newName, isDirectory: true)
                try moveCategoryFolder(item.categoryURL, to: destination)
                completed.append(item.yearURL.lastPathComponent)
            } catch {
                throw problem("Category rename stopped after years \(completed.joined(separator: ", ")). Nothing was overwritten. Refresh and review the remaining folders before retrying. \(error.localizedDescription)")
            }
        }
    }

    private nonisolated func moveCategoryFolder(_ source: URL, to destination: URL) throws {
        try requireDirectory(source.deletingLastPathComponent())
        try requireDirectory(source)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?, result: Result<Void, any Error>?
        coordinator.coordinate(writingItemAt: source, options: .forMoving,
            writingItemAt: destination, options: .forReplacing, error: &coordinationError) { coordinatedSource, coordinatedDestination in
            result = Result {
                try requireDirectory(coordinatedSource.deletingLastPathComponent())
                try requireDirectory(coordinatedSource)
                coordinator.item(at: coordinatedSource, willMoveTo: coordinatedDestination)
                guard renamex_np(coordinatedSource.path, coordinatedDestination.path, UInt32(RENAME_EXCL)) == 0 else {
                    let code = errno
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey:
                        "Could not rename category folder without replacing content: \(String(cString: strerror(code)))"])
                }
                coordinator.item(at: coordinatedSource, didMoveTo: coordinatedDestination)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw problem("The category folder rename did not run.") }
        try result.get()
    }

    func categoryRemovalBlockers(root: URL, name: String) throws -> [(year: Int, projects: [String])] {
        let name = try validatedCategoryName(name)
        guard name.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) != .orderedSame else { throw problem("Unsorted is required and cannot be removed.") }
        try requireDirectory(root)
        let years = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
        var blockers: [(Int, [String])] = []
        for yearURL in years {
            let values = try yearURL.resourceValues(forKeys: directoryKeys)
            guard values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true,
                  yearURL.lastPathComponent.count == 4, let year = Int(yearURL.lastPathComponent), (1000...9999).contains(year) else { continue }
            try requireDirectory(yearURL)
            let folders = try manager.contentsOfDirectory(at: yearURL, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
            let matches = folders.filter { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
            guard matches.count <= 1 else { throw problem("Year \(year) has duplicate category folders. Resolve them in Finder first.") }
            guard let category = matches.first else { continue }
            try requireDirectory(category)
            let projects = try manager.contentsOfDirectory(at: category, includingPropertiesForKeys: Array(directoryKeys), options: []).filter {
                let info = try $0.resourceValues(forKeys: directoryKeys)
                return info.isDirectory == true && info.isSymbolicLink != true && info.isAliasFile != true
            }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            if !projects.isEmpty { blockers.append((year, projects)) }
        }
        return blockers
    }

    func createCategoryFolder(in board: ProjectBoard, named input: String) throws -> URL {
        let name = try validatedCategoryName(input)
        guard board.isOrganised, try identity(board.yearURL) == board.yearID else {
            throw problem("Custom category folders can be created only in a verified organised year.")
        }
        let destination = board.yearURL.appendingPathComponent(name, isDirectory: true)
        let existing = try manager.contentsOfDirectory(at: board.yearURL, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
        guard !existing.contains(where: { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw problem("A folder already exists at \(destination.path). Refresh and review it before creating a category folder.")
        }
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        return destination
    }

    private func readState(_ year: URL) throws -> State {
        let url = stateURL(year)
        do {
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true, (info.fileSize ?? 0) <= 2_000_000 else {
                throw problem("Board metadata must be a regular file smaller than 2 MB. It has not been changed.")
            }
            let state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
            guard state.version == 1 else { throw problem("This board metadata version is unsupported. It has not been changed.") }
            guard state.projects.values.allSatisfy({ ProjectColumn.allCases.contains($0) }) else {
                throw problem("Board metadata contains an unknown category. It has not been changed.")
            }
            return state
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return State()
        }
    }

    func load(projectsRoot: URL, year: Int, categories: [ProjectColumn] = ProjectColumn.allCases) throws -> ProjectBoard {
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
        let categories = Self.orderedCategories(categories)
        var columnFolders: [ProjectColumn: URL] = [:]
        for folder in folders {
            if Self.noteStorageFolders.contains(folder.lastPathComponent.lowercased()) { continue }
            let info = try folder.resourceValues(forKeys: directoryKeys)
            guard let column = categories.first(where: { $0.rawValue.caseInsensitiveCompare(folder.lastPathComponent) == .orderedSame }) else {
                guard info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else { continue }
                continue
            }
            try requireDirectory(folder)
            guard columnFolders[column] == nil else { throw problem("More than one folder represents \(column.rawValue). Resolve the duplicate folders in Finder first.") }
            columnFolders[column] = folder
        }
        var unregisteredCategories: [ProjectCategoryCandidate] = []
        let hasCustomCategories = categories.contains { category in !ProjectColumn.allCases.contains(category) }
        if !columnFolders.isEmpty || hasCustomCategories {
            for folder in folders {
                if Self.noteStorageFolders.contains(folder.lastPathComponent.lowercased()) || categories.contains(where: { $0.rawValue.caseInsensitiveCompare(folder.lastPathComponent) == .orderedSame }) { continue }
                let info = try folder.resourceValues(forKeys: directoryKeys)
                guard info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else { continue }
                let children = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
                let projectFolders = try children.filter { child in
                    let values = try child.resourceValues(forKeys: directoryKeys)
                    return values.isDirectory == true && values.isSymbolicLink != true && values.isAliasFile != true
                }
                let projects = projectFolders.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let isCategoryContainer = !projectFolders.isEmpty && projectFolders.allSatisfy { project in
                    guard let contents = try? manager.contentsOfDirectory(atPath: project.path).map({ $0.lowercased() }) else { return false }
                    return contents.contains("docs") || contents.contains("readme.md")
                        || contents.contains(project.lastPathComponent.lowercased() + ".docx")
                }
                if isCategoryContainer {
                    unregisteredCategories.append(ProjectCategoryCandidate(url: folder, folderID: try identity(folder),
                        projectNames: projects, isCategoryContainer: true))
                }
            }
        }
        let isOrganised = !columnFolders.isEmpty || (hasCustomCategories && unregisteredCategories.contains { $0.isCategoryContainer })
        if !isOrganised { unregisteredCategories = [] }
        var state = State(), issue: String?
        if !isOrganised {
            do { state = try readState(yearURL) }
            catch { issue = "Board status is read-only: \(error.localizedDescription)" }
        }
        var projects: [ProjectFolder] = []
        let activeOrder = isOrganised ? categories : ProjectColumn.allCases
        for (directory, column) in [(yearURL, ProjectColumn.unsorted)] + columnFolders.map({ ($0.value, $0.key) }) {
            let entries = directory == yearURL ? folders : try manager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles])
            for folder in entries {
                try Task.checkCancellation()
                if directory == yearURL, Self.noteStorageFolders.contains(folder.lastPathComponent.lowercased()) { continue }
                if directory == yearURL, categories.contains(where: { $0.rawValue.caseInsensitiveCompare(folder.lastPathComponent) == .orderedSame }) { continue }
                if directory == yearURL, isOrganised, unregisteredCategories.contains(where: { $0.isCategoryContainer && $0.url.standardizedFileURL == folder.standardizedFileURL }) { continue }
                let info = try folder.resourceValues(forKeys: directoryKeys)
                guard info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else { continue }
                let id = try identity(folder)
                projects.append(ProjectFolder(id: id, url: folder, name: folder.lastPathComponent,
                    column: isOrganised ? column : state.projects[id] ?? .unsorted))
            }
        }
        projects.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
        return ProjectBoard(yearURL: yearURL, yearID: yearID, years: years.sorted(by: >), projects: projects,
                            metadataIssue: issue, columnFolders: columnFolders, isOrganised: isOrganised, categoryOrder: activeOrder,
                            unregisteredCategories: unregisteredCategories)
    }

    private nonisolated static func orderedCategories(_ input: [ProjectColumn]) -> [ProjectColumn] {
        var result: [ProjectColumn] = []
        for category in input where !result.contains(category) { result.append(category) }
        if !result.contains(.unsorted) { result.insert(.unsorted, at: 0) }
        return result
    }

    func validateCategoryCandidate(_ candidate: ProjectCategoryCandidate, in board: ProjectBoard) throws {
        try requireDirectory(board.yearURL)
        guard try identity(board.yearURL) == board.yearID,
              candidate.url.deletingLastPathComponent().standardizedFileURL == board.yearURL.standardizedFileURL else {
            throw problem("The year changed after the preview. Review the folder again.")
        }
        try requireDirectory(candidate.url)
        guard try identity(candidate.url) == candidate.folderID else {
            throw problem("The folder changed after the preview. Review it again before registering.")
        }
        let current = try manager.contentsOfDirectory(at: candidate.url, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles]).filter {
            let values = try $0.resourceValues(forKeys: directoryKeys)
            return values.isDirectory == true && values.isSymbolicLink != true && values.isAliasFile != true
        }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard current == candidate.projectNames else {
            throw problem("The folder contents changed after the preview. Refresh and review it again.")
        }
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
    func setColumn(_ column: ProjectColumn, for project: ProjectFolder, categories: [ProjectColumn] = ProjectColumn.allCases) throws -> ProjectFolder {
        let year = project.yearURL
        let board = try load(projectsRoot: year.deletingLastPathComponent(), year: Int(year.lastPathComponent) ?? 0, categories: categories)
        if board.isOrganised {
            guard let folder = board.columnFolders[column] else {
                throw problem("The \(column.folderName) folder is missing. Use Organise folders first.")
            }
            let moved = try moveProject(project, to: folder.appendingPathComponent(project.name), yearID: board.yearID)
            return ProjectFolder(id: moved.id, url: moved.url, name: moved.name, column: column)
        }
        guard ProjectColumn.allCases.contains(column) else { throw problem("Custom categories are available only in an organised year.") }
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
        let moved = try moveProject(project, to: destination, yearID: try identity(project.yearURL))
        return ProjectFolder(id: moved.id, url: moved.url, name: moved.name, column: project.column)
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
            column: ProjectColumn(rawValue: destination.deletingLastPathComponent().lastPathComponent) ?? project.column)
    }

    func organise(_ preview: ProjectBoard) throws {
        try requireDirectory(preview.yearURL.deletingLastPathComponent())
        try requireDirectory(preview.yearURL)
        let current = try load(projectsRoot: preview.yearURL.deletingLastPathComponent(), year: Int(preview.yearURL.lastPathComponent) ?? 0, categories: preview.categoryOrder)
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
            for column in current.categoryOrder where current.columnFolders[column] == nil {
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
