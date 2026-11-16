import Foundation
import AideCore

/// Parsers for git's machine-readable outputs. Kept separate from process handling so they can
/// be unit-tested with canned output.
enum GitParsers {
    // MARK: Commits

    /// `--format` used for log/commit queries: a record separator, then 8 NUL-terminated fields.
    /// Combined with `-z`, any `--name-status` output follows as NUL-separated tokens.
    static let commitFormat = "--format=%x1e%H%x00%P%x00%an%x00%ae%x00%at%x00%D%x00%s%x00%b%x00"

    struct CommitRecord {
        var commit: Commit
        /// Remaining NUL-separated tokens after the header (e.g. name-status), empty ones dropped.
        var tokens: [String]
    }

    static func isObjectID(_ s: Substring) -> Bool {
        (s.count == 40 || s.count == 64) && s.allSatisfy { $0.isHexDigit }
    }

    static func parseCommits(_ data: Data) throws -> [CommitRecord] {
        let text = String(decoding: data, as: UTF8.self)
        // Split on RS; a segment only starts a new record if it begins with "<oid>\0"
        // (guards against RS characters inside commit messages).
        var segments: [Substring] = []
        for piece in text.split(separator: "\u{1E}", omittingEmptySubsequences: false).dropFirst() {
            if let nul = piece.firstIndex(of: "\0"), isObjectID(piece[..<nul]) {
                segments.append(piece)
            } else if let last = segments.popLast() {
                // Re-join with the separator that split removed.
                let joined = String(last) + "\u{1E}" + String(piece)
                segments.append(Substring(joined))
            }
        }
        var records: [CommitRecord] = []
        records.reserveCapacity(segments.count)
        for seg in segments {
            let fields = seg.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count >= 8 else { throw GitError.parseFailure("commit record has \(fields.count) fields") }
            let id = CommitID(String(fields[0]))
            let parents = fields[1].split(separator: " ").map { CommitID(String($0)) }
            let date = Date(timeIntervalSince1970: TimeInterval(Int(fields[4]) ?? 0))
            let refs = fields[5].isEmpty ? [] : fields[5].components(separatedBy: ", ")
            var body = String(fields[7])
            while body.hasSuffix("\n") { body.removeLast() }
            let commit = Commit(id: id, parents: parents, authorName: String(fields[2]), authorEmail: String(fields[3]),
                                authorDate: date, subject: String(fields[6]), body: body, refs: refs)
            let tokens = fields.dropFirst(8).map { tok -> String in
                var t = Substring(tok)
                while t.first == "\n" { t = t.dropFirst() }
                return String(t)
            }.filter { !$0.isEmpty }
            records.append(CommitRecord(commit: commit, tokens: tokens))
        }
        return records
    }

    // MARK: Name status / numstat

    static func changeKind(statusLetter c: Character?) -> FileChangeKind {
        switch c {
        case "A": .added
        case "M": .modified
        case "D": .deleted
        case "R": .renamed
        case "C": .copied
        case "T": .typeChanged
        case "U": .conflicted
        case "?": .untracked
        case "!": .ignored
        case ".": .unmodified
        default: .modified
        }
    }

    struct NameStatus { var kind: FileChangeKind; var path: String; var oldPath: String? }

    /// Parses `--name-status -z` tokens: `X\0path\0` or `R100\0old\0new\0`.
    static func parseNameStatus<S: Sequence>(tokens: S) -> [NameStatus] where S.Element == String {
        var result: [NameStatus] = []
        var it = tokens.makeIterator()
        while let status = it.next() {
            guard let letter = status.first, letter.isLetter else { continue }
            let kind = changeKind(statusLetter: letter)
            if kind == .renamed || kind == .copied {
                guard let old = it.next(), let new = it.next() else { break }
                result.append(NameStatus(kind: kind, path: new, oldPath: old))
            } else {
                guard let path = it.next() else { break }
                result.append(NameStatus(kind: kind, path: path, oldPath: nil))
            }
        }
        return result
    }

    static func nulTokens(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self).split(separator: "\0").map { tok in
            var t = Substring(tok)
            while t.first == "\n" { t = t.dropFirst() }
            return String(t)
        }.filter { !$0.isEmpty }
    }

    /// Parses `--numstat -z` into (path -> (additions, deletions)); binary files map to nil counts.
    static func parseNumstat(_ data: Data) -> [String: (Int?, Int?)] {
        var result: [String: (Int?, Int?)] = [:]
        let tokens = nulTokens(data)
        var k = 0
        while k < tokens.count {
            let parts = tokens[k].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            k += 1
            guard parts.count >= 2 else { continue }
            let counts = (Int(parts[0]), Int(parts[1]))
            if parts.count == 3, !parts[2].isEmpty {
                result[String(parts[2])] = counts
            } else {
                // Rename/copy: old and new paths follow as separate tokens.
                guard k + 1 < tokens.count else { break }
                result[tokens[k + 1]] = counts
                k += 2
            }
        }
        return result
    }

    static func mergeChanges(nameStatus: [NameStatus], numstat: [String: (Int?, Int?)]) -> [ChangedFile] {
        nameStatus.map { ns in
            let counts = numstat[ns.path]
            return ChangedFile(path: ns.path, oldPath: ns.oldPath, kind: ns.kind,
                               additions: counts?.0, deletions: counts?.1)
        }
    }

    // MARK: Status

    /// Parses `git status --porcelain=v2 -z`.
    static func parseStatus(_ data: Data) -> [FileStatus] {
        let tokens = String(decoding: data, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: true)
        var result: [FileStatus] = []
        var k = 0
        func xy(_ s: Substring) -> (FileChangeKind, FileChangeKind) {
            let chars = Array(s)
            guard chars.count == 2 else { return (.unmodified, .unmodified) }
            return (changeKind(statusLetter: chars[0]), changeKind(statusLetter: chars[1]))
        }
        while k < tokens.count {
            let line = tokens[k]
            k += 1
            guard let type = line.first else { continue }
            switch type {
            case "1":
                let f = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard f.count == 9 else { continue }
                let (s, u) = xy(f[1])
                result.append(FileStatus(path: String(f[8]), staged: s, unstaged: u))
            case "2":
                let f = line.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard f.count == 10 else { continue }
                let (s, u) = xy(f[1])
                let orig = k < tokens.count ? String(tokens[k]) : nil
                k += 1
                result.append(FileStatus(path: String(f[9]), originalPath: orig, staged: s, unstaged: u))
            case "u":
                let f = line.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard f.count == 11 else { continue }
                result.append(FileStatus(path: String(f[10]), staged: .conflicted, unstaged: .conflicted))
            case "?":
                result.append(FileStatus(path: String(line.dropFirst(2)), staged: .unmodified, unstaged: .untracked))
            case "!":
                result.append(FileStatus(path: String(line.dropFirst(2)), staged: .unmodified, unstaged: .ignored))
            default:
                continue // "#" headers
            }
        }
        return result
    }

    // MARK: Blame

    /// Parses `git blame --porcelain`.
    static func parseBlame(_ data: Data) throws -> [BlameLine] {
        struct Info { var author = ""; var time = 0; var summary = "" }
        var infos: [String: Info] = [:]
        var result: [BlameLine] = []
        var currentSHA: String?
        var currentLine = 0

        let bytes = [UInt8](data)
        var start = 0
        func handle(_ lineBytes: ArraySlice<UInt8>) throws {
            if lineBytes.first == 0x09 { // "\t" content line ends the entry
                guard let sha = currentSHA else { throw GitError.parseFailure("blame content without header") }
                let info = infos[sha] ?? Info()
                result.append(BlameLine(lineNumber: currentLine, commitID: CommitID(sha), authorName: info.author,
                                        authorDate: Date(timeIntervalSince1970: TimeInterval(info.time)), summary: info.summary))
                currentSHA = nil
                return
            }
            let line = String(decoding: lineBytes, as: UTF8.self)
            if currentSHA == nil {
                let parts = line.split(separator: " ")
                guard parts.count >= 3, isObjectID(parts[0]), let final = Int(parts[2]) else {
                    if line.isEmpty { return }
                    throw GitError.parseFailure("unexpected blame line: \(line)")
                }
                currentSHA = String(parts[0])
                currentLine = final
                if infos[currentSHA!] == nil { infos[currentSHA!] = Info() }
                return
            }
            let sha = currentSHA!
            if line.hasPrefix("author ") {
                infos[sha]?.author = String(line.dropFirst(7))
            } else if line.hasPrefix("author-time ") {
                infos[sha]?.time = Int(line.dropFirst(12)) ?? 0
            } else if line.hasPrefix("summary ") {
                infos[sha]?.summary = String(line.dropFirst(8))
            }
        }
        for (i, b) in bytes.enumerated() where b == 0x0A {
            try handle(bytes[start..<i])
            start = i + 1
        }
        if start < bytes.count { try handle(bytes[start..<bytes.count]) }
        return result
    }

    // MARK: Refs

    /// Parses `for-each-ref --format=%(refname)%00%(objectname)%00%(HEAD)%00%(symref)` output.
    static func parseBranches(_ data: Data) -> [Branch] {
        var result: [Branch] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard f.count >= 4, f[3].isEmpty else { continue } // skip symrefs like origin/HEAD
            let ref = String(f[0])
            let isRemote: Bool
            let name: String
            if ref.hasPrefix("refs/heads/") {
                isRemote = false; name = String(ref.dropFirst("refs/heads/".count))
            } else if ref.hasPrefix("refs/remotes/") {
                isRemote = true; name = String(ref.dropFirst("refs/remotes/".count))
            } else { continue }
            result.append(Branch(name: name, isRemote: isRemote, isCurrent: f[2] == "*", head: CommitID(String(f[1]))))
        }
        return result
    }
}
