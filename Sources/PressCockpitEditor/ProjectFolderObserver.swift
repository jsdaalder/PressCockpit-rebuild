import Foundation
import Darwin

// All descriptors and pending work belong to the serial queue, never the editor thread.
final class ProjectFolderObserver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nl.presscockpit.project-folders", qos: .utility)
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private var revision = 0

    func observe(root: URL, year: Int, categories: [ProjectColumn] = ProjectColumn.allCases,
                 changed: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async { [weak self] in
            self?.bind(root: root, year: year, categories: categories, changed: changed)
        }
    }

    private func bind(root: URL, year: Int, categories: [ProjectColumn], changed: @escaping @MainActor @Sendable (String?) -> Void) {
        pending?.cancel()
        revision += 1
        let revision = revision
        sources.forEach { $0.cancel() }
        sources = []
        // The parent detects replacement of Projects; Projects detects replacement of the year.
        let yearURL = root.appendingPathComponent(String(year))
        var paths = [root.deletingLastPathComponent(), root, yearURL]
        // Category directories add one bounded level; project contents remain unobserved.
        if paths.allSatisfy({ path in
            guard let info = try? path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]) else { return false }
            return info.isDirectory == true && info.isSymbolicLink != true && info.isAliasFile != true
        }),
           let entries = try? FileManager.default.contentsOfDirectory(at: yearURL, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            paths += entries.filter { entry in categories.contains { $0.rawValue.caseInsensitiveCompare(entry.lastPathComponent) == .orderedSame } }
        }
        var issue: String?
        for (index, path) in paths.enumerated() {
            guard let info = try? path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey]),
                  info.isDirectory == true, info.isSymbolicLink != true, info.isAliasFile != true else {
                if index < 3 { break }
                continue
            }
            let descriptor = open(path.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else {
                issue = "Automatic Finder updates unavailable. Use Refresh."
                break
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .revoke, .attrib], queue: queue)
            source.setCancelHandler { close(descriptor) }
            source.setEventHandler { [weak self] in
                guard let self, self.revision == revision else { return }
                self.pending?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.revision == revision else { return }
                    self.bind(root: root, year: year, categories: categories, changed: changed)
                }
                self.pending = work
                self.queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: work)
            }
            sources.append(source)
            source.resume()
        }
        if sources.isEmpty { issue = "Automatic Finder updates unavailable. Use Refresh or choose the Projects folder again." }
        Task { @MainActor in changed(issue) }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.revision += 1
            self.pending?.cancel()
            self.sources.forEach { $0.cancel() }
            self.sources = []
        }
    }

    deinit {
        pending?.cancel()
        sources.forEach { $0.cancel() }
    }
}
