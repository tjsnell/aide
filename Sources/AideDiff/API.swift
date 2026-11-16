import Foundation
import AideCore

/// Myers O(ND) line diff with intra-line word/char refinement.
///
/// - Lines are split with `TextContent.lines(of:)`, so `\n`, `\r\n` and `\r` are all accepted
///   and line terminators never appear in `DiffLine.text`.
/// - Hunk coordinates follow `git diff` conventions: 1-based starts; when a side's count is 0
///   its start is the line *before* the insertion/deletion point (0 at start of file).
/// - Change groups are slid to readable positions with git's indent heuristic.
/// - `DiffLine.id`s are contiguous (0, 1, 2, ...) across all hunks of a `FileDiff`.
public struct DiffEngine: DiffComputing {
    public init() {}

    // MARK: - Binary

    /// True when `data` looks binary (contains a NUL byte in its first 8000 bytes, like git).
    public static func isBinary(_ data: Data) -> Bool {
        data.prefix(8000).contains(0)
    }

    /// Diffs two raw file contents. If either side is binary or cannot be decoded as text, the
    /// result has `isBinary == true` and no hunks (even when the bytes are equal; compare the
    /// data yourself if you need to know).
    public func diff(oldData: Data, newData: Data, options: DiffOptions = .default) -> FileDiff {
        if Self.isBinary(oldData) || Self.isBinary(newData) { return FileDiff(hunks: [], additions: 0, deletions: 0, isBinary: true) }
        guard let old = TextContent.decode(oldData), let new = TextContent.decode(newData) else {
            return FileDiff(hunks: [], additions: 0, deletions: 0, isBinary: true)
        }
        return diff(old: old.text, new: new.text, options: options)
    }

    // MARK: - Line diff

    /// Computes the line diff of two texts.
    ///
    /// - `ignoreWhitespace` compares lines with all whitespace removed (like `git diff -w`);
    ///   context lines then display the *new* side's text.
    /// - `ignoreCase` compares lines case-insensitively.
    /// - `contextLines == Int.max` (or any value >= the line count) yields a single hunk covering
    ///   the whole file. In that mode identical non-empty texts produce one all-context hunk so a
    ///   viewer can still display the file; check `FileDiff.isIdentical` to detect "no changes".
    /// - `inlineChanges` fills `DiffLine.inlineChanges` for paired removed/added lines.
    public func diff(old: String, new: String, options: DiffOptions) -> FileDiff {
        let oldLines = TextContent.lines(of: old)
        let newLines = TextContent.lines(of: new)
        return diff(oldLines: oldLines, newLines: newLines, options: options)
    }

    /// Computes the diff of two pre-split line arrays (lines must not contain terminators).
    public func diff(oldLines: [String], newLines: [String], options: DiffOptions) -> FileDiff {
        let n1 = oldLines.count, n2 = newLines.count

        // Intern normalized lines.
        var interner = Interner<String>()
        func normalize(_ s: String) -> String {
            var t = s
            if options.ignoreWhitespace { t = String(t.unicodeScalars.filter { !CharacterSet.whitespaces.contains($0) }.map(Character.init)) }
            if options.ignoreCase { t = t.lowercased() }
            return t
        }
        let needsNormalization = options.ignoreWhitespace || options.ignoreCase
        let oldKeys = oldLines.map { interner.key(needsNormalization ? normalize($0) : $0) }
        let newKeys = newLines.map { interner.key(needsNormalization ? normalize($0) : $0) }

        let (oc, nc) = Myers.diff(oldKeys, newKeys)
        var oldSide = Compactor.Side(keys: oldKeys, texts: oldLines, changed: oc)
        var newSide = Compactor.Side(keys: newKeys, texts: newLines, changed: nc)
        Compactor.compact(old: &oldSide, new: &newSide)
        let oldChanged = oldSide.changedFlags, newChanged = newSide.changedFlags

        // Collect change blocks (0-based).
        struct Block { var o: Int; var oc: Int; var n: Int; var nc: Int }
        var blocks: [Block] = []
        var i = 0, j = 0
        while i < n1 || j < n2 {
            if i < n1, j < n2, !oldChanged[i], !newChanged[j] { i += 1; j += 1; continue }
            let bi = i, bj = j
            while i < n1 && oldChanged[i] { i += 1 }
            while j < n2 && newChanged[j] { j += 1 }
            if i == bi && j == bj {
                // Inconsistent flags (should not happen): treat the rest as replaced.
                i = n1; j = n2
                blocks.append(Block(o: bi, oc: n1 - bi, n: bj, nc: n2 - bj))
                break
            }
            blocks.append(Block(o: bi, oc: i - bi, n: bj, nc: j - bj))
        }

        let additions = blocks.reduce(0) { $0 + $1.nc }
        let deletions = blocks.reduce(0) { $0 + $1.oc }
        let ctx = max(0, min(options.contextLines, max(n1, n2)))
        let wholeFile = options.contextLines == .max

        if blocks.isEmpty {
            if wholeFile && n2 > 0 {
                // Whole-file mode: a single context hunk.
                var lines: [DiffLine] = []
                lines.reserveCapacity(n2)
                for k in 0..<n2 {
                    lines.append(DiffLine(id: k, kind: .context, text: newLines[k], oldLineNumber: k + 1, newLineNumber: k + 1))
                }
                return FileDiff(hunks: [DiffHunk(id: 0, oldStart: 1, oldCount: n1, newStart: 1, newCount: n2, lines: lines)],
                                additions: 0, deletions: 0)
            }
            return .empty
        }

        // Group blocks into hunks.
        var hunks: [DiffHunk] = []
        var lineID = 0
        var b = 0
        while b < blocks.count {
            var e = b
            while e + 1 < blocks.count {
                let gap = blocks[e + 1].o - (blocks[e].o + blocks[e].oc)
                if wholeFile || gap <= 2 * ctx { e += 1 } else { break }
            }
            let first = blocks[b], last = blocks[e]
            let hs = wholeFile ? 0 : max(0, first.o - ctx)
            let lead = first.o - hs
            let ns = first.n - lead
            let lastOldEnd = last.o + last.oc, lastNewEnd = last.n + last.nc
            let he = wholeFile ? n1 : min(n1, lastOldEnd + ctx)
            let trail = he - lastOldEnd
            let ne = lastNewEnd + trail

            var lines: [DiffLine] = []
            var oi = hs, ni = ns
            func context(until oldEnd: Int) {
                while oi < oldEnd {
                    lines.append(DiffLine(id: lineID, kind: .context, text: newLines[ni], oldLineNumber: oi + 1, newLineNumber: ni + 1))
                    lineID += 1; oi += 1; ni += 1
                }
            }
            for k in b...e {
                let blk = blocks[k]
                context(until: blk.o)
                for _ in 0..<blk.oc {
                    lines.append(DiffLine(id: lineID, kind: .removed, text: oldLines[oi], oldLineNumber: oi + 1, newLineNumber: nil))
                    lineID += 1; oi += 1
                }
                for _ in 0..<blk.nc {
                    lines.append(DiffLine(id: lineID, kind: .added, text: newLines[ni], oldLineNumber: nil, newLineNumber: ni + 1))
                    lineID += 1; ni += 1
                }
            }
            context(until: he)

            if options.inlineChanges { applyInlineChanges(&lines, options: options) }

            let oldCount = he - hs, newCount = ne - ns
            hunks.append(DiffHunk(id: hunks.count,
                                  oldStart: oldCount > 0 ? hs + 1 : hs, oldCount: oldCount,
                                  newStart: newCount > 0 ? ns + 1 : ns, newCount: newCount,
                                  lines: lines))
            b = e + 1
        }
        return FileDiff(hunks: hunks, additions: additions, deletions: deletions)
    }

    /// Finds runs of removed+added lines inside a hunk and fills their inline changes.
    private func applyInlineChanges(_ lines: inout [DiffLine], options: DiffOptions) {
        var k = 0
        while k < lines.count {
            guard lines[k].kind != .context else { k += 1; continue }
            var removed: [Int] = [], added: [Int] = []
            while k < lines.count, lines[k].kind != .context {
                if lines[k].kind == .removed { removed.append(k) } else { added.append(k) }
                k += 1
            }
            guard !removed.isEmpty, !added.isEmpty else { continue }
            let pairs = InlineDiff.pairLines(removed: removed.map { lines[$0].text }, added: added.map { lines[$0].text })
            for (r, a) in pairs {
                let ri = removed[r], ai = added[a]
                if let ch = InlineDiff.changes(old: lines[ri].text, new: lines[ai].text,
                                               ignoreCase: options.ignoreCase, ignoreWhitespace: options.ignoreWhitespace) {
                    lines[ri].inlineChanges = ch.old
                    lines[ai].inlineChanges = ch.new
                }
            }
        }
    }

    // MARK: - Side by side

    /// Aligns a diff into rows: context lines appear on both sides; inside a change block,
    /// removed lines go left and added lines right. Lines that were paired for inline
    /// highlighting share a row; remaining lines are stacked positionally, padded with nil.
    /// Row ids are contiguous from 0. Hunk boundaries can be detected from line-number jumps.
    public func sideBySideRows(for diff: FileDiff) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        func add(_ l: DiffLine?, _ r: DiffLine?) { rows.append(SideBySideRow(id: rows.count, left: l, right: r)) }
        for hunk in diff.hunks {
            let lines = hunk.lines
            var k = 0
            while k < lines.count {
                if lines[k].kind == .context { add(lines[k], lines[k]); k += 1; continue }
                var removed: [DiffLine] = [], added: [DiffLine] = []
                while k < lines.count, lines[k].kind != .context {
                    if lines[k].kind == .removed { removed.append(lines[k]) } else { added.append(lines[k]) }
                    k += 1
                }
                var pairs = InlineDiff.pairLines(removed: removed.map(\.text), added: added.map(\.text))
                pairs.append((removed.count, added.count)) // sentinel
                var ri = 0, ai = 0
                for (pr, pa) in pairs {
                    // Unpaired lines before this pair, stacked positionally.
                    while ri < pr || ai < pa {
                        add(ri < pr ? removed[ri] : nil, ai < pa ? added[ai] : nil)
                        if ri < pr { ri += 1 }
                        if ai < pa { ai += 1 }
                    }
                    if pr < removed.count && pa < added.count {
                        add(removed[pr], added[pa]); ri += 1; ai += 1
                    }
                }
            }
        }
        return rows
    }

    // MARK: - Patch

    /// Renders a unified diff (`diff -u` / `git diff` style). Names are given without the
    /// `a/` / `b/` prefixes, which are added here (except for `/dev/null`). Hunk headers omit
    /// a count of 1 as git does. Returns "" for identical or binary input (binary yields a
    /// `Binary files ... differ` line).
    public func unifiedPatch(for diff: FileDiff, oldName: String, newName: String) -> String {
        let a = oldName == "/dev/null" ? oldName : "a/" + oldName
        let b = newName == "/dev/null" ? newName : "b/" + newName
        if diff.isBinary { return "Binary files \(a) and \(b) differ\n" }
        if diff.isIdentical { return "" }
        var out = "--- \(a)\n+++ \(b)\n"
        func range(_ start: Int, _ count: Int) -> String { count == 1 ? "\(start)" : "\(start),\(count)" }
        for hunk in diff.hunks {
            out += "@@ -\(range(hunk.oldStart, hunk.oldCount)) +\(range(hunk.newStart, hunk.newCount)) @@\n"
            for line in hunk.lines {
                switch line.kind {
                case .context: out += " "
                case .removed: out += "-"
                case .added: out += "+"
                }
                out += line.text
                out += "\n"
            }
        }
        return out
    }
}
