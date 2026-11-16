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

    private var isLoading = false

    init(url: URL, isDirectory: Bool) {
        self.url = url.standardizedFileURL
        self.isDirectory = isDirectory
    }

    /// Lists the directory off the main thread.
    func loadChildren() {
        guard isDirectory, !isLoading else { return }
        isLoading = true
        let dir = url
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[(URL, Bool)], Error> in
                Result { try FileNode.list(dir) }
            }.value
            isLoading = false
            switch result {
            case .success(let entries):
                // Preserve existing nodes (and their expansion state) on refresh.
                let existing = Dictionary((children ?? []).map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
                children = entries.map { existing[$0.0.standardizedFileURL] ?? FileNode(url: $0.0, isDirectory: $0.1) }
                loadError = nil
            case .failure(let error):
                children = []
                loadError = error.localizedDescription
            }
        }
    }

    /// Re-lists this node and every expanded descendant.
    func refresh() {
        guard isDirectory, children != nil else { return }
        loadChildren()
        children?.filter { $0.isExpanded }.forEach { $0.refresh() }
    }

    nonisolated private static func list(_ dir: URL) throws -> [(URL, Bool)] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [])
        var entries: [(URL, Bool)] = []
        for url in urls where !hiddenNames.contains(url.lastPathComponent) {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            entries.append((url, isDir))
        }
        entries.sort { a, b in
            if a.1 != b.1 { return a.1 }
            return a.0.lastPathComponent.localizedStandardCompare(b.0.lastPathComponent) == .orderedAscending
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
