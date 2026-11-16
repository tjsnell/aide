#if DEBUG
import Foundation
import AideCore

/// In-memory `GitRepositoryService` with a small canned history, for `#Preview`s only.
final class PreviewRepository: GitRepositoryService, @unchecked Sendable {
    let rootURL = URL(fileURLWithPath: "/tmp/AidePreviewRepo")

    static let filePath = "Sources/App/Greeter.swift"
    static var fileURL: URL { URL(fileURLWithPath: "/tmp/AidePreviewRepo/\(filePath)") }

    private struct Revision {
        let commit: Commit
        let path: String
        let kind: FileChangeKind
        let text: String
    }

    private let revisions: [Revision]   // newest first

    init() {
        let v1 = """
        import Foundation

        struct Greeter {
            func greet(_ name: String) -> String {
                return "Hello, " + name
            }
        }
        """
        let v2 = """
        import Foundation

        /// Greets people.
        struct Greeter {
            var punctuation = "!"

            func greet(_ name: String) -> String {
                return "Hello, " + name + punctuation
            }
        }
        """
        let v3 = """
        import Foundation

        /// Greets people politely.
        struct Greeter {
            var punctuation = "!"
            var greeting = "Hello"

            /* Builds the greeting
               for one person. */
            func greet(_ name: String) -> String {
                "\\(greeting), \\(name)\\(punctuation)"
            }

            func greetAll(_ names: [String]) -> [String] {
                names.map(greet)
            }
        }
        """
        let day: TimeInterval = 86_400
        let now = Date()
        func commit(_ sha: String, _ parent: String?, _ subject: String, _ author: String, _ age: TimeInterval,
                    refs: [String] = [], body: String = "") -> Commit {
            Commit(id: CommitID(sha), parents: parent.map { [CommitID($0)] } ?? [], authorName: author,
                   authorEmail: "\(author.lowercased().replacingOccurrences(of: " ", with: "."))@example.com",
                   authorDate: now.addingTimeInterval(-age), subject: subject, body: body, refs: refs)
        }
        revisions = [
            Revision(commit: commit("c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3", "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2",
                                    "Add greetAll and configurable greeting", "Ada Lovelace", 2 * 3600,
                                    refs: ["HEAD -> main", "origin/main", "tag: v1.1"],
                                    body: "Greeter now supports greeting several people at once.\n\nAlso uses string interpolation."),
                     path: Self.filePath, kind: .modified, text: v3),
            Revision(commit: commit("b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2", "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
                                    "Move Greeter into Sources/App and add punctuation", "Grace Hopper", 3 * day),
                     path: Self.filePath, kind: .renamed, text: v2),
            Revision(commit: commit("a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1", nil, "Initial commit", "Grace Hopper", 30 * day,
                                    refs: ["tag: v1.0"]),
                     path: "Greeter.swift", kind: .added, text: v1),
        ]
    }

    private var workingText: String {
        revisions[0].text.replacingOccurrences(of: "politely", with: "very politely")
    }

    func relativePath(for fileURL: URL) -> String? {
        let root = rootURL.path + "/"
        return fileURL.path.hasPrefix(root) ? String(fileURL.path.dropFirst(root.count)) : nil
    }

    func currentBranch() async throws -> String? { "main" }

    func tags() async throws -> [String] { ["v1.0"] }

    func branches() async throws -> [Branch] {
        [Branch(name: "main", isRemote: false, isCurrent: true, head: revisions[0].commit.id),
         Branch(name: "feature/emoji", isRemote: false, isCurrent: false, head: revisions[1].commit.id),
         Branch(name: "origin/main", isRemote: true, isCurrent: false, head: revisions[0].commit.id)]
    }

    func log(limit: Int?, skip: Int) async throws -> [Commit] {
        let all = revisions.map(\.commit)
        guard skip < all.count else { return [] }
        return Array(all[skip..<min(all.count, skip + (limit ?? all.count))])
    }

    func fileHistory(path: String, limit: Int?) async throws -> [FileHistoryEntry] {
        guard path == Self.filePath else { return [] }
        return revisions.prefix(limit ?? revisions.count).map { FileHistoryEntry(commit: $0.commit, path: $0.path, changeKind: $0.kind) }
    }

    private func revisionIndex(_ ref: RevisionRef) throws -> Int {
        switch ref {
        case .workingTree, .index: return 0
        case .commit(let id): return try index(of: id.rawValue)
        case .symbolic(let name): return try index(of: name)
        }
    }

    private func index(of name: String) throws -> Int {
        switch name {
        case "HEAD", "main", "origin/main", "v1.1": return 0
        case "HEAD~1", "HEAD^", "feature/emoji": return 1
        case "HEAD~2", "v1.0": return 2
        default:
            if let index = revisions.firstIndex(where: { $0.commit.id.rawValue.hasPrefix(name) && name.count >= 4 }) { return index }
            throw GitError.commandFailed(command: "rev-parse \(name)", exitCode: 128, stderr: "unknown revision")
        }
    }

    func contents(of path: String, at revision: RevisionRef) async throws -> Data {
        if revision == .workingTree, path == Self.filePath { return Data(workingText.utf8) }
        if path == "Assets/logo.png" { return Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 1]) }
        let start = try revisionIndex(revision)
        // The file as of `start` is the newest revision at or before it that wrote this path,
        // unless a rename at or before `start` moved it away.
        for candidate in revisions[start...] {
            if candidate.path == path { return Data(candidate.text.utf8) }
            if candidate.kind == .renamed { break }
        }
        throw GitError.fileNotInRevision(path: path, revision: revision.description)
    }

    func status() async throws -> [FileStatus] {
        [FileStatus(path: Self.filePath, staged: .unmodified, unstaged: .modified),
         FileStatus(path: "README.md", staged: .modified, unstaged: .unmodified),
         FileStatus(path: "Notes/todo.txt", staged: .untracked, unstaged: .untracked)]
    }

    func changedFiles(from: RevisionRef, to: RevisionRef) async throws -> [ChangedFile] {
        [ChangedFile(path: Self.filePath, oldPath: "Greeter.swift", kind: .renamed, additions: 12, deletions: 2),
         ChangedFile(path: "Assets/logo.png", kind: .added)]
    }

    func changedFiles(in commit: CommitID) async throws -> [ChangedFile] {
        let revision = revisions[try index(of: commit.rawValue)]
        return [ChangedFile(path: revision.path, oldPath: revision.kind == .renamed ? "Greeter.swift" : nil,
                            kind: revision.kind, additions: 6, deletions: 2)]
    }

    func resolve(_ revision: String) async throws -> CommitID {
        revisions[try index(of: revision)].commit.id
    }

    func commit(_ id: CommitID) async throws -> Commit {
        revisions[try index(of: id.rawValue)].commit
    }

    func blame(path: String, at revision: RevisionRef) async throws -> [BlameLine] {
        let index = try revisionIndex(revision)
        let text = revisions[index].text
        return TextContent.lines(of: text).indices.map { line in
            let source = revisions[line % 3 == 0 ? min(index + 1, revisions.count - 1) : index].commit
            return BlameLine(lineNumber: line + 1, commitID: source.id, authorName: source.authorName,
                             authorDate: source.authorDate, summary: source.subject)
        }
    }
}
#endif
