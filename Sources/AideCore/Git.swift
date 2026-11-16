import Foundation

/// A full git object id (40 hex chars for SHA-1, 64 for SHA-256).
public struct CommitID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var short: String { String(rawValue.prefix(7)) }
    public var description: String { rawValue }
}

/// A commit as shown in history lists.
public struct Commit: Hashable, Codable, Sendable, Identifiable {
    public var id: CommitID
    public var parents: [CommitID]
    public var authorName: String
    public var authorEmail: String
    public var authorDate: Date
    public var subject: String
    public var body: String
    /// Branch/tag names pointing at this commit (decorations), e.g. ["HEAD -> main", "tag: v1.0"].
    public var refs: [String]

    public init(id: CommitID, parents: [CommitID], authorName: String, authorEmail: String,
                authorDate: Date, subject: String, body: String = "", refs: [String] = []) {
        self.id = id; self.parents = parents; self.authorName = authorName
        self.authorEmail = authorEmail; self.authorDate = authorDate
        self.subject = subject; self.body = body; self.refs = refs
    }
}

/// One entry in a file's history: the commit plus the path the file had at that commit
/// (paths change across renames when history is followed).
public struct FileHistoryEntry: Hashable, Sendable, Identifiable {
    public var id: CommitID { commit.id }
    public var commit: Commit
    /// Repo-relative path of the file in this commit.
    public var path: String
    public var changeKind: FileChangeKind

    public init(commit: Commit, path: String, changeKind: FileChangeKind) {
        self.commit = commit; self.path = path; self.changeKind = changeKind
    }
}

/// Something a file's contents can be read from.
public enum RevisionRef: Hashable, Sendable, CustomStringConvertible {
    /// The file on disk (possibly with unsaved edits supplied by the caller).
    case workingTree
    /// The staged version (git index).
    case index
    /// A specific commit.
    case commit(CommitID)
    /// Any revision expression git understands: "HEAD", "HEAD~3", "main", "v1.2".
    case symbolic(String)

    public var description: String {
        switch self {
        case .workingTree: "Working Tree"
        case .index: "Staged"
        case .commit(let id): id.short
        case .symbolic(let s): s
        }
    }

    /// Argument accepted by `git show <rev>:<path>`; nil for working tree.
    public var gitRevision: String? {
        switch self {
        case .workingTree: nil
        case .index: ""          // `git show :path` reads the index
        case .commit(let id): id.rawValue
        case .symbolic(let s): s
        }
    }
}

public enum FileChangeKind: String, Codable, Sendable, Hashable {
    case added, modified, deleted, renamed, copied, typeChanged, untracked, ignored, conflicted, unmodified
}

/// Working-tree status of one file.
public struct FileStatus: Hashable, Sendable, Identifiable {
    public var id: String { path }
    /// Repo-relative path.
    public var path: String
    public var originalPath: String?
    public var staged: FileChangeKind
    public var unstaged: FileChangeKind

    public init(path: String, originalPath: String? = nil, staged: FileChangeKind, unstaged: FileChangeKind) {
        self.path = path; self.originalPath = originalPath; self.staged = staged; self.unstaged = unstaged
    }
}

/// A file touched by a commit (or between two commits).
public struct ChangedFile: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public var path: String
    public var oldPath: String?
    public var kind: FileChangeKind
    public var additions: Int?
    public var deletions: Int?

    public init(path: String, oldPath: String? = nil, kind: FileChangeKind, additions: Int? = nil, deletions: Int? = nil) {
        self.path = path; self.oldPath = oldPath; self.kind = kind
        self.additions = additions; self.deletions = deletions
    }
}

public struct Branch: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var isRemote: Bool
    public var isCurrent: Bool
    public var head: CommitID
    public init(name: String, isRemote: Bool, isCurrent: Bool, head: CommitID) {
        self.name = name; self.isRemote = isRemote; self.isCurrent = isCurrent; self.head = head
    }
}

public enum GitError: Error, LocalizedError, Sendable, Equatable {
    case gitNotFound
    case notARepository(URL)
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case fileNotInRevision(path: String, revision: String)
    case parseFailure(String)

    public var errorDescription: String? {
        switch self {
        case .gitNotFound: "The git executable could not be found. Install the Xcode command line tools."
        case .notARepository(let url): "\(url.path) is not inside a git repository."
        case .commandFailed(let cmd, let code, let err): "git \(cmd) failed (\(code)): \(err)"
        case .fileNotInRevision(let path, let rev): "\(path) does not exist in \(rev)."
        case .parseFailure(let msg): "Could not parse git output: \(msg)"
        }
    }
}

/// Read-only access to one git repository. Implemented in AideGit (`GitRepository`).
/// All methods may be slow and must be called off the main thread.
public protocol GitRepositoryService: Sendable {
    /// Absolute URL of the repository's working tree root.
    var rootURL: URL { get }

    /// Converts an absolute file URL into a repo-relative path.
    func relativePath(for fileURL: URL) -> String?

    /// Current branch name, or nil when detached.
    func currentBranch() async throws -> String?
    func branches() async throws -> [Branch]
    /// Tag names, sorted newest first where possible.
    func tags() async throws -> [String]

    /// Repository-wide history (newest first). `limit` nil = all.
    func log(limit: Int?, skip: Int) async throws -> [Commit]

    /// History of a single file, following renames (newest first).
    func fileHistory(path: String, limit: Int?) async throws -> [FileHistoryEntry]

    /// Contents of a file at a revision. For `.workingTree` reads from disk.
    /// Throws `GitError.fileNotInRevision` if absent.
    func contents(of path: String, at revision: RevisionRef) async throws -> Data

    /// Working tree status (porcelain v2), including untracked files.
    func status() async throws -> [FileStatus]

    /// Files changed between two revisions (`from` older, `to` newer). `to == .workingTree` compares to disk.
    func changedFiles(from: RevisionRef, to: RevisionRef) async throws -> [ChangedFile]

    /// Files changed by a single commit relative to its first parent.
    func changedFiles(in commit: CommitID) async throws -> [ChangedFile]

    /// Resolves a symbolic revision to a commit id.
    func resolve(_ revision: String) async throws -> CommitID

    /// Commit metadata for one id.
    func commit(_ id: CommitID) async throws -> Commit

    /// Line-by-line blame for a file at a revision.
    func blame(path: String, at revision: RevisionRef) async throws -> [BlameLine]
}

public struct BlameLine: Hashable, Sendable {
    public var lineNumber: Int        // 1-based in the blamed revision
    public var commitID: CommitID
    public var authorName: String
    public var authorDate: Date
    public var summary: String
    public init(lineNumber: Int, commitID: CommitID, authorName: String, authorDate: Date, summary: String) {
        self.lineNumber = lineNumber; self.commitID = commitID; self.authorName = authorName
        self.authorDate = authorDate; self.summary = summary
    }
}
