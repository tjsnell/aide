import XCTest
import AideCore
@testable import AideGit

/// Integration tests against real temporary git repositories.
final class GitRepositoryTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        // NB: temporaryDirectory is under /var/folders (a symlink to /private/var), which
        // exercises path canonicalization.
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("aide-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try sh("init", "-q", "-b", "main")
        try sh("config", "user.name", "Test User")
        try sh("config", "user.email", "test@example.com")
        try sh("config", "commit.gpgsign", "false")
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    // MARK: Helpers

    @discardableResult
    func sh(_ args: String..., date: Int? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git"] + args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env["HOME"] = dir.path
        env["XDG_CONFIG_HOME"] = dir.path
        if let date {
            env["GIT_AUTHOR_DATE"] = "@\(date) +0000"
            env["GIT_COMMITTER_DATE"] = "@\(date) +0000"
        }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            XCTFail("git \(args) failed: \(String(decoding: errData, as: UTF8.self))")
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ path: String, _ text: String) throws {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func commitAll(_ message: String, date: Int = 1_700_000_000) throws -> CommitID {
        try sh("add", "-A")
        try sh("commit", "-q", "-m", message, date: date)
        return CommitID(try sh("rev-parse", "HEAD"))
    }

    func repo() throws -> GitRepository {
        try XCTUnwrap(GitRepository.open(containing: dir))
    }

    let fileBody = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"

    // MARK: Open / paths

    func testOpenAndRelativePath() throws {
        try write("sub dir/file é.txt", "x\n")
        let file = dir.appendingPathComponent("sub dir/file é.txt")
        let r = try XCTUnwrap(GitRepository.open(containing: file))
        XCTAssertTrue(r.rootURL.path.hasPrefix("/private/"), r.rootURL.path)
        XCTAssertEqual(r.relativePath(for: file), "sub dir/file é.txt")
        // The /private/var spelling must work too.
        let privateURL = URL(fileURLWithPath: "/private" + file.path.replacingOccurrences(of: "/private", with: ""))
        XCTAssertEqual(r.relativePath(for: privateURL), "sub dir/file é.txt")
        // Non-existent file inside the repo.
        XCTAssertEqual(r.relativePath(for: dir.appendingPathComponent("nope/missing.txt")), "nope/missing.txt")
        XCTAssertEqual(r.relativePath(for: dir), "")
        XCTAssertNil(r.relativePath(for: URL(fileURLWithPath: "/usr/bin/true")))
        // Opening from a subdirectory finds the same root.
        XCTAssertEqual(GitRepository.open(containing: dir.appendingPathComponent("sub dir"))?.rootURL.path, r.rootURL.path)
        // Constructed directly with the non-canonical path.
        XCTAssertEqual(GitRepository(rootURL: dir).relativePath(for: privateURL), "sub dir/file é.txt")
    }

    func testOpenOutsideRepository() throws {
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("aide-norepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        XCTAssertNil(GitRepository.open(containing: other))
    }

    // MARK: History

    func testLogCommitAndResolve() async throws {
        try write("a.txt", "1\n")
        let c1 = try commitAll("first", date: 1_700_000_000)
        try write("a.txt", "2\n")
        try sh("add", "-A")
        try sh("commit", "-q", "-m", "second subject", "-m", "Body line one\nBody line two", date: 1_700_000_100)
        let c2 = CommitID(try sh("rev-parse", "HEAD"))
        try write("a.txt", "3\n")
        let c3 = try commitAll("third", date: 1_700_000_200)
        try sh("tag", "v1.0", c2.rawValue)

        let r = try repo()
        let log = try await r.log(limit: nil, skip: 0)
        XCTAssertEqual(log.map(\.id), [c3, c2, c1])
        XCTAssertEqual(log[1].subject, "second subject")
        XCTAssertEqual(log[1].body, "Body line one\nBody line two")
        XCTAssertEqual(log[1].parents, [c1])
        XCTAssertEqual(log[2].parents, [])
        XCTAssertEqual(log[0].authorName, "Test User")
        XCTAssertEqual(log[0].authorEmail, "test@example.com")
        XCTAssertEqual(log[0].authorDate, Date(timeIntervalSince1970: 1_700_000_200))
        XCTAssertTrue(log[0].refs.contains("HEAD -> main"), "\(log[0].refs)")
        XCTAssertTrue(log[1].refs.contains("tag: v1.0"), "\(log[1].refs)")

        let page = try await r.log(limit: 1, skip: 1)
        XCTAssertEqual(page.map(\.id), [c2])

        let one = try await r.commit(c2)
        XCTAssertEqual(one, log[1])
        let resolved = try await r.resolve("HEAD~1")
        XCTAssertEqual(resolved, c2)
        let tagResolved = try await r.resolve("v1.0")
        XCTAssertEqual(tagResolved, c2)
        let short = try await r.resolve(c1.short)
        XCTAssertEqual(short, c1)
        do {
            _ = try await r.resolve("does-not-exist")
            XCTFail("expected failure")
        } catch GitError.commandFailed { }
    }

    func testEmptyRepository() async throws {
        let r = try repo()
        let log = try await r.log(limit: nil, skip: 0)
        XCTAssertEqual(log, [])
        let branch = try await r.currentBranch()
        XCTAssertEqual(branch, "main")
        let history = try await r.fileHistory(path: "x", limit: nil)
        XCTAssertTrue(history.isEmpty)
    }

    func testFileHistoryAcrossRename() async throws {
        let oldPath = "docs/a file.txt"
        let newPath = "docs/ünï côdé.txt"
        try write(oldPath, fileBody)
        try write("other.txt", "o\n")
        let c1 = try commitAll("add")
        try write(oldPath, fileBody + "more\n")
        let c2 = try commitAll("modify old")
        try write("other.txt", "o2\n")
        _ = try commitAll("unrelated")
        try sh("mv", oldPath, newPath)
        let c4 = try commitAll("rename")
        try write(newPath, fileBody + "more\nand more\n")
        let c5 = try commitAll("modify new")

        let r = try repo()
        let history = try await r.fileHistory(path: newPath, limit: nil)
        XCTAssertEqual(history.map(\.commit.id), [c5, c4, c2, c1])
        XCTAssertEqual(history.map(\.path), [newPath, newPath, oldPath, oldPath])
        XCTAssertEqual(history.map(\.changeKind), [.modified, .renamed, .modified, .added])

        let limited = try await r.fileHistory(path: newPath, limit: 2)
        XCTAssertEqual(limited.map(\.commit.id), [c5, c4])

        // Contents of each history entry must be readable at its own path.
        for entry in history {
            let data = try await r.contents(of: entry.path, at: .commit(entry.commit.id))
            XCTAssertFalse(data.isEmpty)
        }
    }

    // MARK: Contents

    func testContentsAtRevisions() async throws {
        try write("f g.txt", "v1\n")
        let c1 = try commitAll("one")
        try write("f g.txt", "v2\n")
        _ = try commitAll("two")
        try write("f g.txt", "staged\n")
        try sh("add", "f g.txt")
        try write("f g.txt", "disk\n")

        let r = try repo()
        let s = { (d: Data) in String(decoding: d, as: UTF8.self) }
        let atC1 = try await r.contents(of: "f g.txt", at: .commit(c1))
        XCTAssertEqual(s(atC1), "v1\n")
        let atHead = try await r.contents(of: "f g.txt", at: .symbolic("HEAD"))
        XCTAssertEqual(s(atHead), "v2\n")
        let atIndex = try await r.contents(of: "f g.txt", at: .index)
        XCTAssertEqual(s(atIndex), "staged\n")
        let atDisk = try await r.contents(of: "f g.txt", at: .workingTree)
        XCTAssertEqual(s(atDisk), "disk\n")

        do { _ = try await r.contents(of: "missing.txt", at: .commit(c1)); XCTFail() }
        catch GitError.fileNotInRevision(let p, _) { XCTAssertEqual(p, "missing.txt") }
        do { _ = try await r.contents(of: "missing.txt", at: .index); XCTFail() }
        catch GitError.fileNotInRevision { }
        do { _ = try await r.contents(of: "missing.txt", at: .workingTree); XCTFail() }
        catch GitError.fileNotInRevision { }
        do { _ = try await r.contents(of: "f g.txt", at: .symbolic("no-such-branch")); XCTFail() }
        catch GitError.commandFailed { }

        let exists = await r.fileExists(path: "f g.txt", at: .commit(c1))
        XCTAssertTrue(exists)
        let missing = await r.fileExists(path: "missing.txt", at: .symbolic("HEAD"))
        XCTAssertFalse(missing)
        let onDisk = await r.fileExists(path: "f g.txt", at: .workingTree)
        XCTAssertTrue(onDisk)
    }

    func testLargeOutputDoesNotDeadlock() async throws {
        // ~4 MB blob, well beyond the pipe buffer size.
        let big = String(repeating: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde\n", count: 64_000)
        try write("big.txt", big)
        _ = try commitAll("big")
        let r = try repo()
        let data = try await r.contents(of: "big.txt", at: .symbolic("HEAD"))
        XCTAssertEqual(data.count, big.utf8.count)
    }

    // MARK: Status & changes

    func testStatus() async throws {
        try write("mod.txt", fileBody)
        try write("del.txt", "d\n")
        try write("ren.txt", fileBody + "x\n")
        _ = try commitAll("base")
        try write("mod.txt", fileBody + "changed\n")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("del.txt"))
        try sh("mv", "ren.txt", "renamed é.txt")
        try write("staged new.txt", "n\n")
        try sh("add", "staged new.txt")
        try write("untracked dir/ü file.txt", "u\n")

        let r = try repo()
        let st = try await r.status()
        let byPath = Dictionary(uniqueKeysWithValues: st.map { ($0.path, $0) })
        XCTAssertEqual(byPath["mod.txt"]?.staged, .unmodified)
        XCTAssertEqual(byPath["mod.txt"]?.unstaged, .modified)
        XCTAssertEqual(byPath["del.txt"]?.unstaged, .deleted)
        XCTAssertEqual(byPath["renamed é.txt"]?.staged, .renamed)
        XCTAssertEqual(byPath["renamed é.txt"]?.originalPath, "ren.txt")
        XCTAssertEqual(byPath["staged new.txt"]?.staged, .added)
        XCTAssertEqual(byPath["untracked dir/ü file.txt"]?.unstaged, .untracked)
        XCTAssertEqual(st.count, 5, "\(st)")
    }

    func testListFiles() async throws {
        try write("keep.txt", "k\n")
        try write("gone.txt", "g\n")
        try write(".gitignore", "build/\n")
        _ = try commitAll("base")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("gone.txt"))
        try write("new dir/ü.txt", "u\n")
        try write("build/out.o", "o\n")
        let files = try await repo().listFiles().sorted()
        XCTAssertEqual(files, [".gitignore", "keep.txt", "new dir/ü.txt"])
    }

    func testChangedFiles() async throws {
        try write("keep.txt", "k\n")
        try write("mod.txt", "a\nb\nc\n")
        try write("del.txt", "gone\n")
        try write("ren old.txt", fileBody)
        let c1 = try commitAll("base")
        try write("mod.txt", "a\nB\nc\nd\n")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("del.txt"))
        try sh("mv", "ren old.txt", "ren new ü.txt")
        try write("new.txt", "n1\nn2\n")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data([0, 1, 2, 3]).write(to: dir.appendingPathComponent("bin/blob.bin"))
        let c2 = try commitAll("changes")

        let r = try repo()
        let changes = try await r.changedFiles(from: .commit(c1), to: .commit(c2))
        let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })
        XCTAssertEqual(byPath["mod.txt"]?.kind, .modified)
        XCTAssertEqual(byPath["mod.txt"]?.additions, 2)
        XCTAssertEqual(byPath["mod.txt"]?.deletions, 1)
        XCTAssertEqual(byPath["del.txt"]?.kind, .deleted)
        XCTAssertEqual(byPath["del.txt"]?.deletions, 1)
        XCTAssertEqual(byPath["new.txt"]?.kind, .added)
        XCTAssertEqual(byPath["new.txt"]?.additions, 2)
        XCTAssertEqual(byPath["ren new ü.txt"]?.kind, .renamed)
        XCTAssertEqual(byPath["ren new ü.txt"]?.oldPath, "ren old.txt")
        XCTAssertEqual(byPath["ren new ü.txt"]?.additions, 0)
        XCTAssertEqual(byPath["bin/blob.bin"]?.kind, .added)
        XCTAssertNil(byPath["bin/blob.bin"]?.additions)
        XCTAssertNil(byPath["keep.txt"])
        XCTAssertEqual(changes.count, 5)

        // Same via the commit itself.
        let inC2 = try await r.changedFiles(in: c2)
        XCTAssertEqual(Set(inC2.map(\.path)), Set(changes.map(\.path)))
        // Root commit: everything added.
        let inC1 = try await r.changedFiles(in: c1)
        XCTAssertEqual(Set(inC1.map(\.path)), ["keep.txt", "mod.txt", "del.txt", "ren old.txt"])
        XCTAssertTrue(inC1.allSatisfy { $0.kind == .added })
        XCTAssertEqual(inC1.first { $0.path == "mod.txt" }?.additions, 3)

        // Reverse direction inverts kinds.
        let reversed = try await r.changedFiles(from: .commit(c2), to: .commit(c1))
        XCTAssertEqual(reversed.first { $0.path == "new.txt" }?.kind, .deleted)

        // Working tree and index comparisons.
        try write("keep.txt", "k\nchanged\n")
        let wt = try await r.changedFiles(from: .symbolic("HEAD"), to: .workingTree)
        XCTAssertEqual(wt.map(\.path), ["keep.txt"])
        XCTAssertEqual(wt.first?.additions, 1)
        let staged0 = try await r.changedFiles(from: .symbolic("HEAD"), to: .index)
        XCTAssertTrue(staged0.isEmpty)
        try sh("add", "keep.txt")
        let staged = try await r.changedFiles(from: .symbolic("HEAD"), to: .index)
        XCTAssertEqual(staged.map(\.path), ["keep.txt"])
        let unstaged = try await r.changedFiles(from: .index, to: .workingTree)
        XCTAssertTrue(unstaged.isEmpty)
        let inverse = try await r.changedFiles(from: .workingTree, to: .symbolic("HEAD"))
        XCTAssertEqual(inverse.first?.deletions, 1)
    }

    // MARK: Blame

    func testBlame() async throws {
        try write("b.txt", "one\ntwo\nthree\n")
        let c1 = try commitAll("first", date: 1_700_000_000)
        try write("b.txt", "one\nTWO\nthree\nfour\n")
        let c2 = try commitAll("second", date: 1_700_000_500)

        let r = try repo()
        let blame = try await r.blame(path: "b.txt", at: .commit(c2))
        XCTAssertEqual(blame.map(\.lineNumber), [1, 2, 3, 4])
        XCTAssertEqual(blame.map(\.commitID), [c1, c2, c1, c2])
        XCTAssertEqual(blame[1].summary, "second")
        XCTAssertEqual(blame[0].summary, "first")
        XCTAssertEqual(blame[0].authorName, "Test User")
        XCTAssertEqual(blame[1].authorDate, Date(timeIntervalSince1970: 1_700_000_500))

        let old = try await r.blame(path: "b.txt", at: .commit(c1))
        XCTAssertEqual(old.count, 3)
        XCTAssertTrue(old.allSatisfy { $0.commitID == c1 })

        try write("b.txt", "one\nTWO\nthree\nfour\nfive\n")
        let wt = try await r.blame(path: "b.txt", at: .workingTree)
        XCTAssertEqual(wt.count, 5)
        XCTAssertTrue(wt[4].commitID.rawValue.allSatisfy { $0 == "0" })

        let idx = try await r.blame(path: "b.txt", at: .index)
        XCTAssertEqual(idx.count, 4)

        do { _ = try await r.blame(path: "nope.txt", at: .commit(c1)); XCTFail() }
        catch GitError.fileNotInRevision { }
    }

    // MARK: Branches

    func testBranchesTagsAndCurrentBranch() async throws {
        try write("a.txt", "a\n")
        let c1 = try commitAll("one")
        try sh("branch", "feature/x")
        try sh("tag", "v1")
        try sh("update-ref", "refs/remotes/origin/main", c1.rawValue)
        try sh("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")

        let r = try repo()
        let current = try await r.currentBranch()
        XCTAssertEqual(current, "main")
        let branches = try await r.branches()
        XCTAssertEqual(branches.map(\.name), ["feature/x", "main", "origin/main"])
        XCTAssertEqual(branches.map(\.isCurrent), [false, true, false])
        XCTAssertEqual(branches.map(\.isRemote), [false, false, true])
        XCTAssertTrue(branches.allSatisfy { $0.head == c1 })
        let tags = try await r.tags()
        XCTAssertEqual(tags, ["v1"])

        try sh("checkout", "-q", "--detach")
        let detached = try await r.currentBranch()
        XCTAssertNil(detached)
    }

    func testCancellation() async throws {
        try write("a.txt", "a\n")
        _ = try commitAll("one")
        let r = try repo()
        let task = Task { try await r.log(limit: nil, skip: 0) }
        task.cancel()
        do { _ = try await task.value } catch is CancellationError { } // either outcome is fine; must not hang
    }
}
