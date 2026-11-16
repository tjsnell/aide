#if DEBUG
import Foundation
import AideCore

/// Development-only diff engine (simple LCS) used by `#Preview`s and internal checks.
/// Production code always uses `AideDiff.DiffEngine`.
struct PreviewDiffEngine: DiffComputing {
    private enum Op { case same(Int, Int), removed(Int), added(Int) }

    func diff(old: String, new: String, options: DiffOptions) -> FileDiff {
        let a = TextContent.lines(of: old)
        let b = TextContent.lines(of: new)
        func key(_ s: String) -> String {
            var k = options.ignoreWhitespace ? s.filter { !$0.isWhitespace } : s
            if options.ignoreCase { k = k.lowercased() }
            return k
        }
        let ka = a.map(key), kb = b.map(key)
        let ops = lcs(ka, kb)

        // Assign line ids and numbers.
        var lines: [DiffLine] = []
        for op in ops {
            switch op {
            case .same(let i, let j):
                lines.append(DiffLine(id: lines.count, kind: .context, text: b[j], oldLineNumber: i + 1, newLineNumber: j + 1))
            case .removed(let i):
                lines.append(DiffLine(id: lines.count, kind: .removed, text: a[i], oldLineNumber: i + 1, newLineNumber: nil))
            case .added(let j):
                lines.append(DiffLine(id: lines.count, kind: .added, text: b[j], oldLineNumber: nil, newLineNumber: j + 1))
            }
        }
        if options.inlineChanges { addInlineChanges(&lines) }

        let changed = lines.indices.filter { lines[$0].kind != .context }
        guard !changed.isEmpty else { return FileDiff(hunks: [], additions: 0, deletions: 0) }
        let context = min(options.contextLines, lines.count)
        var ranges: [ClosedRange<Int>] = []
        for index in changed {
            let range = max(0, index - context)...min(lines.count - 1, index + context)
            if let last = ranges.last, range.lowerBound <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                ranges.append(range)
            }
        }
        let hunks = ranges.enumerated().map { index, range -> DiffHunk in
            let slice = Array(lines[range])
            let oldNumbers = slice.compactMap(\.oldLineNumber), newNumbers = slice.compactMap(\.newLineNumber)
            let precedingOld = lines[..<range.lowerBound].compactMap(\.oldLineNumber).last ?? 0
            let precedingNew = lines[..<range.lowerBound].compactMap(\.newLineNumber).last ?? 0
            return DiffHunk(id: index, oldStart: oldNumbers.first ?? precedingOld, oldCount: oldNumbers.count,
                            newStart: newNumbers.first ?? precedingNew, newCount: newNumbers.count, lines: slice)
        }
        return FileDiff(hunks: hunks, additions: lines.filter { $0.kind == .added }.count,
                        deletions: lines.filter { $0.kind == .removed }.count)
    }

    func sideBySideRows(for diff: FileDiff) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        for hunk in diff.hunks {
            for row in DiffAnalysis.pairRows(hunk.lines) {
                rows.append(SideBySideRow(id: rows.count, left: row.left, right: row.right))
            }
        }
        return rows
    }

    func unifiedPatch(for diff: FileDiff, oldName: String, newName: String) -> String {
        var out = "--- \(oldName)\n+++ \(newName)\n"
        for hunk in diff.hunks {
            out += hunk.header + "\n"
            for line in hunk.lines {
                let prefix = line.kind == .added ? "+" : (line.kind == .removed ? "-" : " ")
                out += prefix + line.text + "\n"
            }
        }
        return out
    }

    private func lcs(_ a: [String], _ b: [String]) -> [Op] {
        let n = a.count, m = b.count
        guard n * m <= 4_000_000 else {
            return (0..<n).map { Op.removed($0) } + (0..<m).map { Op.added($0) }
        }
        var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                ops.append(.same(i, j)); i += 1; j += 1
            } else if j < m, i == n || table[i][j + 1] >= table[i + 1][j] {
                ops.append(.added(j)); j += 1
            } else {
                ops.append(.removed(i)); i += 1
            }
        }
        // Order removals before additions within each changed run (conventional display).
        var result: [Op] = []
        var removed: [Op] = [], added: [Op] = []
        for op in ops {
            switch op {
            case .same: result += removed + added; removed = []; added = []; result.append(op)
            case .removed: removed.append(op)
            case .added: added.append(op)
            }
        }
        return result + removed + added
    }

    /// Marks the differing middle (after common prefix/suffix) of paired removed/added lines.
    private func addInlineChanges(_ lines: inout [DiffLine]) {
        var index = 0
        while index < lines.count {
            guard lines[index].kind == .removed else { index += 1; continue }
            var removedEnd = index
            while removedEnd < lines.count, lines[removedEnd].kind == .removed { removedEnd += 1 }
            var addedEnd = removedEnd
            while addedEnd < lines.count, lines[addedEnd].kind == .added { addedEnd += 1 }
            let pairs = min(removedEnd - index, addedEnd - removedEnd)
            for k in 0..<pairs {
                let old = Array(lines[index + k].text.utf16), new = Array(lines[removedEnd + k].text.utf16)
                var prefix = 0
                while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
                var suffix = 0
                while suffix < old.count - prefix, suffix < new.count - prefix,
                      old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
                if old.count - prefix - suffix > 0 {
                    lines[index + k].inlineChanges = [InlineChange(location: prefix, length: old.count - prefix - suffix)]
                }
                if new.count - prefix - suffix > 0 {
                    lines[removedEnd + k].inlineChanges = [InlineChange(location: prefix, length: new.count - prefix - suffix)]
                }
            }
            index = max(addedEnd, index + 1)
        }
    }
}
#endif
