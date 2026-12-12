import Foundation
import AideCore
import AideGit

/// Lists the files Go to File offers for a folder. In a git repository this is what git
/// tracks or would track, so build output and other ignored files stay out; elsewhere it is a
/// walk of the folder that skips the same names the sidebar hides.
enum QuickOpenIndex {
    static let maxFiles = 100_000

    static func files(in root: URL, repository: GitRepository?) async -> [QuickOpenFile] {
        if let repository, let files = try? await fromGit(root, repository) { return files }
        return await Task.detached(priority: .userInitiated) { walk(root) }.value
    }

    private static func fromGit(_ root: URL, _ repo: GitRepository) async throws -> [QuickOpenFile]? {
        guard let prefix = repo.relativePath(for: root) else { return nil }
        let paths = try await repo.listFiles()
        let lead = prefix.isEmpty ? "" : prefix + "/"
        var files: [QuickOpenFile] = []
        for path in paths where lead.isEmpty || path.hasPrefix(lead) {
            let relative = String(path.dropFirst(lead.count))
            if relative.split(separator: "/").contains(where: { FileNode.hiddenNames.contains(String($0)) }) { continue }
            files.append(QuickOpenFile(relativePath: relative))
            if files.count >= maxFiles { break }
        }
        return files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    private static func walk(_ root: URL) -> [QuickOpenFile] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsPackageDescendants]) else { return [] }
        let base = root.standardizedFileURL.path
        var files: [QuickOpenFile] = []
        while let url = enumerator.nextObject() as? URL {
            if FileNode.hiddenNames.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true && values?.isPackage != true { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            files.append(QuickOpenFile(relativePath: String(path.dropFirst(base.count + 1))))
            if files.count >= maxFiles { break }
        }
        return files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }
}
