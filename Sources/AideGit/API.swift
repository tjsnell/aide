// CONTRACT STUBS — owned by the Engine agent.
import Foundation
import AideCore

/// GitRepositoryService backed by the `git` CLI (Process).
public final class GitRepository: GitRepositoryService, @unchecked Sendable {
    public let rootURL: URL
    public init(rootURL: URL) { self.rootURL = rootURL }

    /// Finds the repository containing `url` (file or directory); nil if not in a repo or git missing.
    public static func open(containing url: URL) -> GitRepository? { nil }

    public func relativePath(for fileURL: URL) -> String? { nil }
    public func currentBranch() async throws -> String? { nil }
    public func branches() async throws -> [Branch] { [] }
    public func log(limit: Int?, skip: Int) async throws -> [Commit] { [] }
    public func fileHistory(path: String, limit: Int?) async throws -> [FileHistoryEntry] { [] }
    public func contents(of path: String, at revision: RevisionRef) async throws -> Data { Data() }
    public func status() async throws -> [FileStatus] { [] }
    public func changedFiles(from: RevisionRef, to: RevisionRef) async throws -> [ChangedFile] { [] }
    public func changedFiles(in commit: CommitID) async throws -> [ChangedFile] { [] }
    public func resolve(_ revision: String) async throws -> CommitID { CommitID(revision) }
    public func commit(_ id: CommitID) async throws -> Commit { throw GitError.parseFailure("stub") }
    public func blame(path: String, at revision: RevisionRef) async throws -> [BlameLine] { [] }
}
