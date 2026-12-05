import Foundation

struct ProjectCategorySettings: Codable, Equatable, Sendable {
    var names: [String]
    static let defaults = Self(names: ProjectColumn.allCases.map(\.rawValue))
    var columns: [ProjectColumn] { names.compactMap(ProjectColumn.init(rawValue:)) }

    static func load(for root: URL?, preferences: UserDefaults) -> Self {
        guard let root, let identity = rootIdentity(root),
              let data = preferences.data(forKey: key(identity)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.identity == identity else { return .defaults }
        return validated(saved.names)
    }

    func save(for root: URL?, preferences: UserDefaults) {
        guard let root, let identity = Self.rootIdentity(root) else { return }
        let saved = Saved(identity: identity, path: root.standardizedFileURL.path, names: Self.validated(names).names)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        preferences.set(data, forKey: Self.key(identity))
    }

    static func validated(_ names: [String]) -> Self {
        var result: [String] = []
        for name in names {
            guard let clean = validName(name), !result.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else { continue }
            result.append(clean)
        }
        if !result.contains(where: { $0.caseInsensitiveCompare(ProjectColumn.unsorted.rawValue) == .orderedSame }) {
            result.insert(ProjectColumn.unsorted.rawValue, at: 0)
        }
        return Self(names: result)
    }

    static func validName(_ input: String) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains(where: { "/:\\\0".contains($0) }),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !["unassigned_notes", "unassigned_docs"].contains(name.lowercased()),
              name.utf8.count <= 120 else { return nil }
        return name
    }

    private struct Saved: Codable {
        let identity: String
        let path: String
        let names: [String]
    }
    private static func key(_ identity: String) -> String { "projectCategories.\(identity)" }
    private static func rootIdentity(_ root: URL) -> String? {
        guard let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey, .volumeUUIDStringKey]),
              values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true,
              let volume = values.volumeUUIDString,
              let attributes = try? FileManager.default.attributesOfItem(atPath: root.path),
              let number = attributes[.systemFileNumber] as? NSNumber,
              let created = attributes[.creationDate] as? Date else { return nil }
        return "\(volume):\(number.uint64Value):\(created.timeIntervalSince1970)"
    }
}
