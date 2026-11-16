import Foundation
import AppKit

/// Most-recently opened files and folders, persisted in UserDefaults and mirrored to
/// `NSDocumentController` (Dock menu / system "Recent Items").
@MainActor
final class RecentItems: ObservableObject {
    static let shared = RecentItems()

    private static let defaultsKey = "recentItems"
    private static let maxCount = 20

    @Published private(set) var urls: [URL] = []

    private init() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? []
        urls = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ url: URL) {
        let url = url.standardizedFileURL
        urls.removeAll { $0 == url }
        urls.insert(url, at: 0)
        if urls.count > Self.maxCount { urls.removeLast(urls.count - Self.maxCount) }
        persist()
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func clear() {
        urls = []
        persist()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    private func persist() {
        UserDefaults.standard.set(urls.map(\.path), forKey: Self.defaultsKey)
    }
}

extension URL {
    /// True when the URL points to an existing directory.
    var isExistingDirectory: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Path with the home directory abbreviated to `~`.
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}
