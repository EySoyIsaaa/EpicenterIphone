import Foundation

/// Production stored absolute paths inside Documents/AudioLibrary. An app update
/// can move the entire sandbox while keeping the imported files and SQLite IDs.
enum ImportedMediaPath {
    static func resolve(_ stored: String?, documents: URL) -> String? {
        guard let stored else { return nil }
        let isFileURL = stored.hasPrefix("file://")
        let path = isFileURL ? URL(string: stored)?.path : stored
        guard let path, path.hasPrefix("/"),
              let marker = path.range(of: "/Documents/AudioLibrary/", options: .backwards),
              !FileManager.default.fileExists(atPath: path) else { return stored }

        let oldContainer = URL(fileURLWithPath: String(path[..<marker.lowerBound]))
        guard UUID(uuidString: oldContainer.lastPathComponent) != nil,
              oldContainer.deletingLastPathComponent().path.hasSuffix("/Containers/Data/Application") else { return stored }

        let suffix = path[marker.upperBound...]
        let parts = suffix.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return stored }
        let current = documents.appendingPathComponent("AudioLibrary").appendingPathComponent(String(suffix))
        guard FileManager.default.fileExists(atPath: current.path) else { return stored }
        return isFileURL ? current.absoluteString : current.path
    }
}
