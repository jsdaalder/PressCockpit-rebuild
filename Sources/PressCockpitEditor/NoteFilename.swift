import Foundation
import Darwin

enum NoteFilename {
    static func suggested(for text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.trimmingCharacters(in: CharacterSet(charactersIn: "#>*- \t")).split(maxSplits: 8, whereSeparator: \.isWhitespace)
            let title = words.prefix(8).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: "#>*- \t"))
            let safe = String(title.map { "/\\:\0".contains($0) || $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) ? " " : $0 })
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            var stem = String(safe.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            while stem.decomposedStringWithCanonicalMapping.utf8.count > 220 { stem.removeLast() }
            if !stem.isEmpty { return stem + ".md" }
        }
        return "Note.md"
    }

    static func validated(_ filename: String) throws -> String {
        let entered = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        // The filename field is a title field in normal use; append Markdown's
        // extension when the user enters only a name. Keep rejecting other types.
        let value = (entered as NSString).pathExtension.isEmpty ? entered + ".md" : entered
        let stem = (value as NSString).deletingPathExtension
        guard !stem.isEmpty, !value.hasPrefix("."),
              !value.contains(where: { "/\\:".contains($0) || $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }),
              ["md", "markdown"].contains((value as NSString).pathExtension.lowercased()),
              value.decomposedStringWithCanonicalMapping.utf8.count <= 240 else {
            throw NSError(domain: "PressCockpit.Notes", code: 1, userInfo: [NSLocalizedDescriptionKey: "Use a visible Markdown filename of at most 240 bytes, without slashes, colons or control characters."])
        }
        return value
    }

    static func isTemporary(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.hasPrefix("Draft ") && stem.split(separator: " ").last.flatMap { UUID(uuidString: String($0)) } != nil
    }
}

// The coordinator is created for one operation, then used only by its background task.
final class NoteFileRename: @unchecked Sendable {
    let source: URL
    let destination: URL
    private let requestedFilename: String
    private let validate: @Sendable () throws -> Void
    private let coordinator: NSFileCoordinator

    init(source: URL, filename: String, presenter: (any NSFilePresenter)? = nil) {
        self.source = source
        self.destination = source.deletingLastPathComponent().appendingPathComponent(filename)
        self.requestedFilename = filename
        self.validate = {}
        coordinator = NSFileCoordinator(filePresenter: presenter)
    }

    init(source: URL, destination: URL, presenter: (any NSFilePresenter)? = nil,
         validate: @escaping @Sendable () throws -> Void) {
        self.source = source
        self.destination = destination
        self.requestedFilename = destination.lastPathComponent
        self.validate = validate
        coordinator = NSFileCoordinator(filePresenter: presenter)
    }

    func run() throws -> URL {
        _ = try NoteFilename.validated(requestedFilename)
        if source.standardizedFileURL == destination.standardizedFileURL { return source }
        var coordinationError: NSError?
        var result: Result<URL, any Error>?
        coordinator.coordinate(writingItemAt: source, options: .forMoving,
                               writingItemAt: destination, options: .forReplacing, error: &coordinationError) { old, new in
            result = Result {
                try validate()
                let parent = try new.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey])
                guard parent.isDirectory == true, parent.isSymbolicLink != true, parent.isAliasFile != true else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                let info = try old.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, info.isAliasFile != true else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                coordinator.item(at: old, willMoveTo: new)
                // Exclusive rename refuses collisions atomically, including files, directories and links.
                // shortcut: cross-volume filing fails safely; add verified transfer only when external-volume projects are needed.
                guard renamex_np(old.path, new.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                coordinator.item(at: old, didMoveTo: new)
                return new
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }
}
