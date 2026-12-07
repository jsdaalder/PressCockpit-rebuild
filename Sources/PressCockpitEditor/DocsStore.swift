import AppKit
import Foundation
import Darwin

enum DocsLocation: String, Sendable {
    case inbox
    case legacy
    case assigned
}

struct DocsItem: Identifiable, Sendable {
    let id: String
    let url: URL
    let name: String
    let date: Date
    let location: DocsLocation
    var projectName: String?
}

struct DocsCollection: Sendable {
    let yearURL: URL
    let unassigned: [DocsItem]
    let assigned: [DocsItem]
    let issue: String?
}

actor DocsStore {
    private struct Record: Codable {
        var id: String
        var projectID: String
        var relativePath: String
        var filename: String
        var assignedAt: Date
        var complete: Bool
    }
    private struct History: Codable {
        var version = 1
        var yearID: String
        var records: [Record] = []
    }

    private let manager = FileManager.default
    private let historyName = ".presscockpit-docs.json"

    private func problem(_ text: String) -> NSError {
        NSError(domain: "PressCockpit.Docs", code: 1,
                userInfo: [NSLocalizedDescriptionKey: text])
    }

    private func info(_ url: URL) throws -> URLResourceValues {
        try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                                         .isAliasFileKey, .volumeUUIDStringKey,
                                         .contentModificationDateKey, .creationDateKey])
    }

    private func requireDirectory(_ url: URL) throws {
        let value = try info(url)
        guard url.isFileURL, value.isDirectory == true,
              value.isSymbolicLink != true, value.isAliasFile != true else {
            throw problem("Choose a real folder. Links and aliases are not followed.")
        }
    }

    private func yearIdentity(_ url: URL) throws -> String {
        try requireDirectory(url.deletingLastPathComponent())
        try requireDirectory(url)
        let attrs = try manager.attributesOfItem(atPath: url.path)
        guard let volume = try info(url).volumeUUIDString,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let created = attrs[.creationDate] as? Date else {
            throw problem("The Projects year does not provide a stable file identity.")
        }
        return "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)"
    }

    private func fileIdentity(_ url: URL) throws -> String {
        let value = try info(url)
        let attrs = try manager.attributesOfItem(atPath: url.path)
        guard value.isRegularFile == true, value.isSymbolicLink != true,
              value.isAliasFile != true,
              let volume = value.volumeUUIDString,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let created = attrs[.creationDate] as? Date else {
            throw problem("Choose a regular file. Folders, links and aliases are not accepted.")
        }
        return "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)"
    }

    private func historyURL(_ yearURL: URL) -> URL { yearURL.appendingPathComponent(historyName) }

    private func readHistory(_ yearURL: URL, yearID: String) throws -> History {
        let url = historyURL(yearURL)
        do {
            let value = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard value.isRegularFile == true, value.isSymbolicLink != true,
                  (value.fileSize ?? 0) <= 8_000_000 else {
                throw problem("Docs history must be a regular file smaller than 8 MB. It was not changed.")
            }
            let history = try JSONDecoder().decode(History.self, from: Data(contentsOf: url))
            guard history.version == 1, history.yearID == yearID else {
                throw problem("Docs history belongs to a different or unsupported Projects year. It was not changed.")
            }
            return history
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return History(yearID: yearID)
        }
    }

    private func writeHistory(_ history: History, in yearURL: URL) throws {
        let destination = historyURL(yearURL)
        if manager.fileExists(atPath: destination.path) {
            let value = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard value.isRegularFile == true, value.isSymbolicLink != true else {
                throw problem("Docs history is not a regular file. It was not changed.")
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(history).write(to: destination, options: .atomic)
    }

    private func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var operationError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [],
            writingItemAt: destination, options: .forReplacing, error: &coordinationError) { readURL, writeURL in
                do { try manager.copyItem(at: readURL, to: writeURL) }
                catch { operationError = error }
            }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    private func coordinatedMove(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var operationError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: source, options: .forMoving,
            writingItemAt: destination, options: .forMerging, error: &coordinationError) { sourceURL, destinationURL in
                do { try manager.moveItem(at: sourceURL, to: destinationURL) }
                catch { operationError = error }
            }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }

    private func inbox(_ yearURL: URL, create: Bool) throws -> URL {
        try requireDirectory(yearURL.deletingLastPathComponent())
        try requireDirectory(yearURL)
        let destination = yearURL.appendingPathComponent("unassigned_docs", isDirectory: true)
        do { try requireDirectory(destination) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            guard create else { return destination }
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            try requireDirectory(destination)
        }
        return destination
    }

    private func legacyInbox(_ yearURL: URL) -> URL {
        yearURL.appendingPathComponent("unassigned_notes/unassigned_docs", isDirectory: true)
    }

    private func visibleFiles(in directory: URL, location: DocsLocation) throws -> [DocsItem] {
        guard manager.fileExists(atPath: directory.path) else { return [] }
        try requireDirectory(directory)
        let urls = try manager.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey,
                                         .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles])
        var result: [DocsItem] = []
        for url in urls {
            let value = try info(url)
            guard value.isRegularFile == true, value.isSymbolicLink != true,
                  value.isAliasFile != true else { continue }
            let date = value.creationDate ?? value.contentModificationDate ?? .distantPast
            result.append(DocsItem(id: try fileIdentity(url), url: url, name: url.lastPathComponent,
                                   date: date, location: location))
        }
        return result.sorted { $0.date > $1.date }
    }

    func load(yearURL: URL, projects: [ProjectFolder]) throws -> DocsCollection {
        let yearURL = yearURL.standardizedFileURL
        let yearID = try yearIdentity(yearURL)
        let inboxItems = try visibleFiles(in: inbox(yearURL, create: false), location: .inbox)
        let oldInbox = legacyInbox(yearURL)
        let legacyItems = manager.fileExists(atPath: oldInbox.path)
            ? try visibleFiles(in: oldInbox, location: .legacy) : []
        var history = try readHistory(yearURL, yearID: yearID)
        var assigned: [DocsItem] = []
        var changed = false
        for index in history.records.indices {
            let record = history.records[index]
            guard let project = projects.first(where: { $0.id == record.projectID }) else { continue }
            let components = record.relativePath.split(separator: "/").map(String.init)
            guard components.count == 2, ["doc", "docs"].contains(components[0]), !components.contains("..") else { continue }
            let url = project.url.appendingPathComponent(components[0], isDirectory: true)
                .appendingPathComponent(components[1])
            guard (try? fileIdentity(url)) == record.id else {
                if history.records[index].complete {
                    // Retain the identity so it can reappear if a provider or project comes back.
                    history.records[index].complete = false
                    changed = true
                }
                continue
            }
            if !record.complete {
                history.records[index].complete = true
                changed = true
            }
            assigned.append(DocsItem(id: record.id, url: url, name: record.filename,
                date: record.assignedAt, location: .assigned, projectName: project.name))
        }
        if changed { try? writeHistory(history, in: yearURL) }
        return DocsCollection(yearURL: yearURL,
            unassigned: (inboxItems + legacyItems).sorted { $0.date > $1.date },
            assigned: assigned.sorted { $0.date > $1.date }, issue: nil)
    }

    func importFile(_ source: URL, into yearURL: URL, keepBoth: Bool = false) throws -> URL {
        let source = source.standardizedFileURL
        let sourceID = try fileIdentity(source)
        let directory = try inbox(yearURL, create: true)
        var name = source.lastPathComponent
        if manager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            guard keepBoth else { throw CocoaError(.fileWriteFileExists) }
            name = uniqueName(for: name, in: directory)
        }
        let destination = directory.appendingPathComponent(name)
        let stage = directory.appendingPathComponent(".presscockpit-import-\(UUID().uuidString).tmp")
        try coordinatedCopy(from: source, to: stage)
        do {
            guard try fileIdentity(source) == sourceID, try fileIdentity(stage) != sourceID else {
                throw problem("The source changed while it was being copied. The source was retained.")
            }
            try coordinatedMove(from: stage, to: destination)
            return destination
        } catch {
            try? manager.removeItem(at: stage)
            throw error
        }
    }

    func writeGeneratedFile(_ data: Data, named filename: String, into yearURL: URL,
                            keepBoth: Bool = false) throws -> URL {
        let directory = try inbox(yearURL, create: true)
        var name = filename
        if manager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            guard keepBoth else { throw CocoaError(.fileWriteFileExists) }
            name = uniqueName(for: name, in: directory)
        }
        let destination = directory.appendingPathComponent(name)
        let stage = directory.appendingPathComponent(".presscockpit-generated-\(UUID().uuidString).tmp")
        try data.write(to: stage, options: .withoutOverwriting)
        do {
            try manager.moveItem(at: stage, to: destination)
            return destination
        } catch {
            try? manager.removeItem(at: stage)
            throw error
        }
    }

    func assign(_ item: DocsItem, to project: ProjectFolder, in yearURL: URL,
                keepBoth: Bool) throws -> URL {
        let yearURL = yearURL.standardizedFileURL
        let yearID = try yearIdentity(yearURL)
        try validate(project, yearURL: yearURL)
        let sourceID = try fileIdentity(item.url)
        let allowedRoot = item.location == .inbox ? try inbox(yearURL, create: false) : legacyInbox(yearURL)
        guard sourceID == item.id,
              item.location == .inbox || item.location == .legacy,
              isInside(item.url, root: allowedRoot) else {
            throw problem("This item is no longer available in Docs. Refresh and retry.")
        }

        let doc = project.url.appendingPathComponent("docs", isDirectory: true)
        do { try requireDirectory(doc) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            try manager.createDirectory(at: doc, withIntermediateDirectories: false)
            try requireDirectory(doc)
        }

        var name = item.name
        if manager.fileExists(atPath: doc.appendingPathComponent(name).path) {
            guard keepBoth else { throw CocoaError(.fileWriteFileExists) }
            name = uniqueName(for: item.name, in: doc)
        }
        let destination = doc.appendingPathComponent(name)

        var history = try readHistory(yearURL, yearID: yearID)
        let relative = "docs/\(name)"
        let record = Record(id: sourceID, projectID: project.id, relativePath: relative,
                            filename: name, assignedAt: Date(), complete: false)
        history.records.removeAll { $0.id == sourceID }
        history.records.append(record)
        try writeHistory(history, in: yearURL)
        do {
            guard try yearIdentity(yearURL) == yearID else { throw problem("The Projects year changed before assignment.") }
            try validate(project, yearURL: yearURL)
            guard try fileIdentity(item.url) == sourceID else { throw problem("The Docs item changed before assignment.") }
            try coordinatedMove(from: item.url, to: destination)
        } catch {
            history.records.removeAll { $0.id == sourceID && $0.relativePath == relative }
            try? writeHistory(history, in: yearURL)
            throw error
        }
        do {
            _ = try fileIdentity(destination)
            history.records[history.records.firstIndex { $0.id == sourceID && $0.relativePath == relative }!].complete = true
            try writeHistory(history, in: yearURL)
        } catch {
            // The pending record still points at the moved file; the next load can restore it.
            throw problem("The file was assigned to \(destination.path), but Docs history could not be finalized: \(error.localizedDescription)")
        }
        return destination
    }

    func legacyFiles(in yearURL: URL) throws -> [DocsItem] {
        try visibleFiles(in: legacyInbox(yearURL), location: .legacy)
    }

    func moveLegacy(_ item: DocsItem, into yearURL: URL, keepBoth: Bool) throws -> URL {
        guard item.location == .legacy, try fileIdentity(item.url) == item.id,
              isInside(item.url, root: legacyInbox(yearURL)) else {
            throw problem("This legacy item changed before it could be moved.")
        }
        let directory = try inbox(yearURL, create: true)
        var name = item.name
        if manager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            guard keepBoth else { throw CocoaError(.fileWriteFileExists) }
            name = uniqueName(for: item.name, in: directory)
        }
        let destination = directory.appendingPathComponent(name)
        try coordinatedMove(from: item.url, to: destination)
        return destination
    }

    private func validate(_ project: ProjectFolder, yearURL: URL) throws {
        try requireDirectory(yearURL)
        try requireDirectory(project.url.deletingLastPathComponent())
        try requireDirectory(project.url)
        let attrs = try manager.attributesOfItem(atPath: project.url.path)
        guard let volume = try info(project.url).volumeUUIDString,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let created = attrs[.creationDate] as? Date,
              "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)" == project.id,
              project.yearURL.standardizedFileURL == yearURL.standardizedFileURL else {
            throw problem("The project changed or belongs to a different year. Refresh Projects and retry.")
        }
    }

    private func uniqueName(for input: String, in directory: URL) -> String {
        let source = URL(fileURLWithPath: input)
        let suffix = source.pathExtension
        let stem = suffix.isEmpty ? input : source.deletingPathExtension().lastPathComponent
        for number in 2...10_000 {
            let candidate = suffix.isEmpty ? "\(stem) (\(number))" : "\(stem) (\(number)).\(suffix)"
            if !manager.fileExists(atPath: directory.appendingPathComponent(candidate).path) { return candidate }
        }
        return "\(UUID().uuidString)-\(input)"
    }

    private func isInside(_ url: URL, root: URL) -> Bool {
        let path = url.standardizedFileURL.path, prefix = root.standardizedFileURL.path + "/"
        return path.hasPrefix(prefix)
    }
}
