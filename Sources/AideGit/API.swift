import Foundation
import AideCore

/// `GitRepositoryService` backed by the `git` CLI (`Process`).
///
/// Every async method runs git on a background queue (never the caller's thread), drains
/// stdout/stderr concurrently, and terminates the git process if the calling task is cancelled.
/// Non-zero exits surface as `GitError.commandFailed`. Paths are repo-relative, use `/`, and are
/// passed after `--` with `--literal-pathspecs`, so names with spaces, unicode or glob characters
/// are safe.
public final class GitRepository: GitRepositoryService, @unchecked Sendable {
    /// Working tree root as given (for repositories found via `open(containing:)`, the
    /// symlink-resolved path that git reports).
    public let rootURL: URL
    /// Canonical (realpath) form of the root used for path comparisons.
    private let canonicalRoot: String

    public init(rootURL: URL) {
        self.rootURL = rootURL
        self.canonicalRoot = PathCanonicalizer.canonical(rootURL.path)
    }

    /// Finds the repository containing `url` (file or directory); nil if not in a repo or git is
    /// missing. Runs `git rev-parse --show-toplevel` synchronously (fast, but avoid the main
    /// thread for network volumes).
    public static func open(containing url: URL) -> GitRepository? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        var dir = url.standardizedFileURL
        if !(fm.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue) {
            dir = dir.deletingLastPathComponent()
        }
        // Walk up to an existing directory (the file or its folder may have been deleted).
        while !fm.fileExists(atPath: dir.path), dir.path != "/" { dir = dir.deletingLastPathComponent() }
        guard let out = try? GitRunner.runSync(["rev-parse", "--show-toplevel"], in: dir), out.exitCode == 0 else { return nil }
        let top = out.text.trimmingCharacters(in: .newlines)
        guard !top.isEmpty else { return nil } // e.g. inside .git
        return GitRepository(rootURL: URL(fileURLWithPath: top, isDirectory: true))
    }

    /// Converts an absolute file URL into a repo-relative path (`/`-separated). Symlinks are
    /// resolved on both sides (e.g. `/var` vs `/private/var`); the file need not exist.
    /// Returns nil for URLs outside the working tree, and "" for the root itself.
    public func relativePath(for fileURL: URL) -> String? {
        let path = PathCanonicalizer.canonical(fileURL.standardizedFileURL.path)
        if path == canonicalRoot { return "" }
        let prefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    /// Absolute URL of a repo-relative path in the working tree.
    public func absoluteURL(for relativePath: String) -> URL {
        rootURL.appendingPathComponent(relativePath)
    }

    // MARK: - Running

    private func git(_ args: [String], allowed: Set<Int32> = [0]) async throws -> GitOutput {
        try await GitRunner.check(args, in: rootURL, allowedExitCodes: allowed)
    }

    private func validate(_ revision: String) throws {
        if revision.hasPrefix("-") || revision.contains("\0") {
            throw GitError.commandFailed(command: "rev-parse", exitCode: 128, stderr: "invalid revision '\(revision)'")
        }
    }

    // MARK: - Branches & refs

    /// Current branch name, or nil when HEAD is detached. Works on an unborn branch.
    public func currentBranch() async throws -> String? {
        let o = try await git(["symbolic-ref", "--quiet", "--short", "HEAD"], allowed: [0, 1])
        guard o.exitCode == 0 else { return nil }
        let name = o.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Local branches then remote-tracking branches (symbolic refs like `origin/HEAD` omitted).
    public func branches() async throws -> [Branch] {
        let o = try await git(["for-each-ref", "--format=%(refname)%00%(objectname)%00%(HEAD)%00%(symref)",
                               "refs/heads", "refs/remotes"])
        let all = GitParsers.parseBranches(o.stdout)
        return all.filter { !$0.isRemote } + all.filter(\.isRemote)
    }

    /// Tag names, most recently created first.
    public func tags() async throws -> [String] {
        let o = try await git(["for-each-ref", "--sort=-creatordate", "--format=%(refname)", "refs/tags"])
        return o.text.split(separator: "\n").map { String($0.dropFirst("refs/tags/".count)) }
    }

    // MARK: - History

    /// History reachable from HEAD, newest first. Returns [] for a repository without commits.
    public func log(limit: Int?, skip: Int) async throws -> [Commit] {
        try await log(revision: nil, limit: limit, skip: skip)
    }

    /// History reachable from `revision` (default HEAD), newest first.
    public func log(revision: String?, limit: Int?, skip: Int = 0) async throws -> [Commit] {
        if let revision { try validate(revision) }
        var args = ["log", "-z", GitParsers.commitFormat]
        if let limit { args.append("--max-count=\(max(0, limit))") }
        if skip > 0 { args.append("--skip=\(skip)") }
        args.append(revision ?? "HEAD")
        args.append("--")
        let o = try await GitRunner.run(args, in: rootURL)
        if o.exitCode != 0 {
            if revision == nil, try await !hasCommits() { return [] }
            throw GitRunner.failure(args, o)
        }
        return try GitParsers.parseCommits(o.stdout).map(\.commit)
    }

    private func hasCommits() async throws -> Bool {
        try await GitRunner.run(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], in: rootURL).exitCode == 0
    }

    /// History of one file following renames (`--follow`), newest first. Each entry carries the
    /// path the file had in that commit. Merge commits without their own change keep the path of
    /// the next newer entry.
    public func fileHistory(path: String, limit: Int?) async throws -> [FileHistoryEntry] {
        var args = ["log", "--follow", "-M", "--name-status", "-z", GitParsers.commitFormat]
        if let limit { args.append("--max-count=\(max(0, limit))") }
        args += ["HEAD", "--", path]
        let o = try await GitRunner.run(args, in: rootURL)
        if o.exitCode != 0 {
            if try await !hasCommits() { return [] }
            throw GitRunner.failure(args, o)
        }
        var currentPath = path
        var entries: [FileHistoryEntry] = []
        for record in try GitParsers.parseCommits(o.stdout) {
            let statuses = GitParsers.parseNameStatus(tokens: record.tokens)
            // Prefer the entry for the path we are following; fall back to the first one.
            let ns = statuses.first { $0.path == currentPath } ?? statuses.first
            if let ns {
                entries.append(FileHistoryEntry(commit: record.commit, path: ns.path, changeKind: ns.kind))
                if let old = ns.oldPath { currentPath = old } else { currentPath = ns.path }
            } else {
                entries.append(FileHistoryEntry(commit: record.commit, path: currentPath, changeKind: .modified))
            }
        }
        return entries
    }

    /// Commit metadata for one id (or any revision string git accepts).
    public func commit(_ id: CommitID) async throws -> Commit {
        try validate(id.rawValue)
        let o = try await git(["log", "-1", "-z", GitParsers.commitFormat, id.rawValue, "--"])
        guard let c = try GitParsers.parseCommits(o.stdout).first?.commit else {
            throw GitError.parseFailure("no commit for \(id.rawValue)")
        }
        return c
    }

    /// Resolves a revision expression ("HEAD~2", "main", "v1.0", a short id) to a full commit id.
    public func resolve(_ revision: String) async throws -> CommitID {
        try validate(revision)
        let o = try await git(["rev-parse", "--verify", "\(revision)^{commit}"])
        return CommitID(o.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Contents

    /// Contents of a file at a revision (raw blob bytes; no filters/textconv). `.workingTree`
    /// reads from disk, `.index` reads the staged blob. Throws `GitError.fileNotInRevision` when
    /// the path does not exist there.
    public func contents(of path: String, at revision: RevisionRef) async throws -> Data {
        guard let rev = revision.gitRevision else {
            let url = absoluteURL(for: path)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                throw GitError.fileNotInRevision(path: path, revision: revision.description)
            }
            return try Data(contentsOf: url)
        }
        try validate(rev)
        let args = ["cat-file", "blob", "\(rev):\(path)"]
        let o = try await GitRunner.run(args, in: rootURL)
        if o.exitCode == 0 { return o.stdout }
        // Distinguish a bad revision from a missing path.
        if case .index = revision { throw GitError.fileNotInRevision(path: path, revision: revision.description) }
        if try await revisionExists(rev) { throw GitError.fileNotInRevision(path: path, revision: revision.description) }
        throw GitRunner.failure(args, o)
    }

    /// True when `path` exists as a file at `revision` (never throws; false on any error).
    public func fileExists(path: String, at revision: RevisionRef) async -> Bool {
        guard let rev = revision.gitRevision else {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: absoluteURL(for: path).path, isDirectory: &isDir) && !isDir.boolValue
        }
        guard (try? validate(rev)) != nil,
              let o = try? await GitRunner.run(["cat-file", "-t", "\(rev):\(path)"], in: rootURL) else { return false }
        return o.exitCode == 0 && o.text.trimmingCharacters(in: .whitespacesAndNewlines) == "blob"
    }

    private func revisionExists(_ rev: String) async throws -> Bool {
        try await GitRunner.run(["rev-parse", "--verify", "--quiet", "\(rev)^{commit}"], in: rootURL).exitCode == 0
    }

    // MARK: - Status & changes

    /// Files in the working tree that git tracks or would track: committed, staged and
    /// untracked-but-not-ignored, repo-relative. Tracked files deleted from disk are left out.
    public func listFiles() async throws -> [String] {
        let o = try await git(["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate"])
        let root = rootURL
        return o.stdout.split(separator: 0).compactMap { bytes in
            let path = String(decoding: bytes, as: UTF8.self)
            return FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) ? path : nil
        }
    }

    /// Working tree status (porcelain v2), including untracked files (individually, not
    /// collapsed into directories) and staged renames.
    public func status() async throws -> [FileStatus] {
        let o = try await git(["status", "--porcelain=v2", "-z", "--untracked-files=all"])
        return GitParsers.parseStatus(o.stdout)
    }

    /// Files changed between two revisions (`from` older, `to` newer), with rename detection and
    /// line counts (nil for binary files). `to == .workingTree` compares against files on disk
    /// (tracked files only), `.index` against the staged state.
    public func changedFiles(from: RevisionRef, to: RevisionRef) async throws -> [ChangedFile] {
        switch (from, to) {
        case (.workingTree, .workingTree), (.index, .index):
            return []
        case (.workingTree, _), (.index, .commit), (.index, .symbolic):
            // Reversed direction: compute the natural one and invert.
            return try await changedFiles(from: to, to: from).map(Self.inverted)
        case (.index, .workingTree):
            return try await diffChanges(["diff"])
        case (_, .workingTree):
            try validate(from.gitRevision!)
            return try await diffChanges(["diff", from.gitRevision!])
        case (_, .index):
            try validate(from.gitRevision!)
            return try await diffChanges(["diff", "--cached", from.gitRevision!])
        default:
            try validate(from.gitRevision!); try validate(to.gitRevision!)
            return try await diffChanges(["diff", from.gitRevision!, to.gitRevision!])
        }
    }

    /// Files changed by one commit relative to its first parent (root commits: everything added).
    public func changedFiles(in commit: CommitID) async throws -> [ChangedFile] {
        try validate(commit.rawValue)
        let c = try await self.commit(commit)
        if let parent = c.parents.first {
            return try await diffChanges(["diff", parent.rawValue, c.id.rawValue])
        }
        return try await diffChanges(["diff-tree", "-r", "--root", "--no-commit-id", c.id.rawValue])
    }

    private func diffChanges(_ base: [String]) async throws -> [ChangedFile] {
        let common = ["-M", "--no-ext-diff", "--no-textconv", "-z"]
        async let ns = git(base + common + ["--name-status", "--"])
        async let num = git(base + common + ["--numstat", "--"])
        let nameStatus = GitParsers.parseNameStatus(tokens: GitParsers.nulTokens(try await ns.stdout))
        let numstat = GitParsers.parseNumstat(try await num.stdout)
        return GitParsers.mergeChanges(nameStatus: nameStatus, numstat: numstat)
    }

    private static func inverted(_ f: ChangedFile) -> ChangedFile {
        var kind = f.kind
        var path = f.path, oldPath = f.oldPath
        switch f.kind {
        case .added: kind = .deleted
        case .deleted: kind = .added
        case .renamed:
            if let old = f.oldPath { path = old; oldPath = f.path }
        default: break
        }
        return ChangedFile(path: path, oldPath: oldPath, kind: kind, additions: f.deletions, deletions: f.additions)
    }

    // MARK: - Blame

    /// Line-by-line blame. `.workingTree` blames the file on disk (uncommitted lines get the
    /// all-zero commit id and author "Not Committed Yet"); `.index` blames the staged contents.
    public func blame(path: String, at revision: RevisionRef) async throws -> [BlameLine] {
        var args = ["blame", "--porcelain"]
        var tempFile: URL?
        defer { if let tempFile { try? FileManager.default.removeItem(at: tempFile) } }
        switch revision {
        case .workingTree:
            break
        case .index:
            let data = try await contents(of: path, at: .index)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aide-blame-\(UUID().uuidString)")
            try data.write(to: tmp)
            tempFile = tmp
            args += ["--contents", tmp.path]
        case .commit, .symbolic:
            let rev = revision.gitRevision!
            try validate(rev)
            if !(await fileExists(path: path, at: revision)) {
                if try await revisionExists(rev) { throw GitError.fileNotInRevision(path: path, revision: revision.description) }
            }
            args.append(rev)
        }
        args += ["--", path]
        let o = try await GitRunner.run(args, in: rootURL)
        guard o.exitCode == 0 else {
            if case .workingTree = revision, !(await fileExists(path: path, at: .workingTree)) {
                throw GitError.fileNotInRevision(path: path, revision: revision.description)
            }
            throw GitRunner.failure(args, o)
        }
        return try GitParsers.parseBlame(o.stdout)
    }
}

/// Canonicalizes paths with realpath(3), resolving symlinks (e.g. `/var` -> `/private/var`).
/// For paths that do not exist, the deepest existing ancestor is resolved and the rest appended.
enum PathCanonicalizer {
    static func canonical(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if let r = realpath(standardized, nil) {
            defer { free(r) }
            return String(cString: r)
        }
        let parent = (standardized as NSString).deletingLastPathComponent
        let last = (standardized as NSString).lastPathComponent
        if parent == standardized || parent.isEmpty { return standardized }
        return (canonical(parent) as NSString).appendingPathComponent(last)
    }
}
