import Foundation
import AideCore

/// A node in the sidebar folder tree. Children are listed lazily on first expansion.
@MainActor
final class FileNode: ObservableObject, Identifiable {
    /// Directory / file names never shown in the tree.
    nonisolated static let hiddenNames: Set<String> = [
        ".git", ".build", ".swiftpm", "node_modules", ".DS_Store", "DerivedData",
        "__pycache__", ".venv", "venv", ".mypy_cache", ".pytest_cache", ".tox",
        ".idea", ".gradle", ".next", ".nuxt", ".cache", ".parcel-cache", "Pods",
        ".terraform", ".hg", ".svn", "xcuserdata", ".claude",
    ]

    nonisolated let url: URL
    nonisolated let isDirectory: Bool
    nonisolated var id: URL { url }
    nonisolated var name: String { url.lastPathComponent }

    /// nil until loaded.
    @Published private(set) var children: [FileNode]?
    @Published var isExpanded = false {
        didSet { if isExpanded && children == nil { loadChildren() } }
    }
    @Published private(set) var loadError: String?
    /// Content modification date, as of the last listing of the parent folder.
    @Published private(set) var modificationDate: Date?

    private var isLoading = false
    /// A listing was requested while one was running; list again when it finishes.
    private var needsReload = false

    init(url: URL, isDirectory: Bool, modificationDate: Date? = nil) {
        self.url = url.standardizedFileURL
        self.isDirectory = isDirectory
        self.modificationDate = modificationDate
    }

    var sortFields: FileSortFields {
        FileSortFields(name: name, isDirectory: isDirectory, modified: modificationDate)
    }

    /// Children in the given order; nil until loaded.
    func sortedChildren(_ order: FileSortOrder) -> [FileNode]? {
        children.map { order.sorted($0) { $0.sortFields } }
    }

    /// Lists the directory off the main thread.
    func loadChildren() {
        guard isDirectory else { return }
        if isLoading { needsReload = true; return }
        isLoading = true
        let dir = url
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[Entry], Error> in
                Result { try FileNode.list(dir) }
            }.value
            isLoading = false
            switch result {
            case .success(let entries):
                // Preserve existing nodes (and their expansion state) on refresh.
                let existing = Dictionary((children ?? []).map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
                children = entries.map { entry in
                    if let node = existing[entry.url.standardizedFileURL], node.isDirectory == entry.isDirectory {
                        if node.modificationDate != entry.modified { node.modificationDate = entry.modified }
                        return node
                    }
                    return FileNode(url: entry.url, isDirectory: entry.isDirectory, modificationDate: entry.modified)
                }
                loadError = nil
            case .failure(let error):
                children = []
                loadError = error.localizedDescription
            }
            if needsReload {
                needsReload = false
                loadChildren()
            }
        }
    }

    /// Re-lists this folder only, if it has been listed before (the watcher calls this for
    /// each folder whose contents changed).
    func reloadListing() {
        guard isDirectory, children != nil else { return }
        loadChildren()
    }

    /// The listed node at `components` below this one, if every folder on the way is listed.
    func descendant(_ components: [String]) -> FileNode? {
        var node = self
        for name in components {
            guard let next = node.children?.first(where: { $0.name == name }) else { return nil }
            node = next
        }
        return node
    }

    /// Re-lists this node and every expanded descendant.
    func refresh() {
        guard isDirectory, children != nil else { return }
        loadChildren()
        children?.filter { $0.isExpanded }.forEach { $0.refresh() }
    }

    private struct Entry: Sendable {
        var url: URL
        var isDirectory: Bool
        var modified: Date?
    }

    /// Lists a folder, unsorted; the view sorts with the user's `FileSortOrder`.
    nonisolated private static func list(_ dir: URL) throws -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [])
        var entries: [Entry] = []
        for url in urls where !hiddenNames.contains(url.lastPathComponent) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            entries.append(Entry(url: url, isDirectory: isDir, modified: values?.contentModificationDate))
        }
        return entries
    }
}

/// Git working-tree status indexed for fast sidebar lookups. Value object.
struct GitStatusIndex: Equatable {
    /// Repo-relative path -> badge.
    var files: [String: GitBadge] = [:]
    /// Repo-relative directory paths that contain changes.
    var directories: Set<String> = []

    static let empty = GitStatusIndex()

    init() {}

    init(statuses: [FileStatus]) {
        for status in statuses {
            guard let badge = GitBadge(status: status) else { continue }
            files[status.path] = badge
            var components = status.path.split(separator: "/").dropLast()
            while !components.isEmpty {
                directories.insert(components.joined(separator: "/"))
                components = components.dropLast()
            }
        }
    }
}

/// Single-letter status shown next to files in the tree.
enum GitBadge: String, Equatable {
    case modified = "M", added = "A", deleted = "D", renamed = "R", untracked = "U", conflicted = "C"

    init?(status: FileStatus) {
        let kinds = [status.unstaged, status.staged]
        if kinds.contains(.conflicted) { self = .conflicted }
        else if kinds.contains(.untracked) { self = .untracked }
        else if kinds.contains(.added) { self = .added }
        else if kinds.contains(.deleted) { self = .deleted }
        else if kinds.contains(.renamed) || kinds.contains(.copied) { self = .renamed }
        else if kinds.contains(.modified) || kinds.contains(.typeChanged) { self = .modified }
        else { return nil }
    }

    var help: String {
        switch self {
        case .modified: return "Modified"
        case .added: return "Added"
        case .deleted: return "Deleted"
        case .renamed: return "Renamed"
        case .untracked: return "Untracked"
        case .conflicted: return "Conflicted"
        }
    }
}
