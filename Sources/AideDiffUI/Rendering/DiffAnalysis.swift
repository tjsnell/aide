import Foundation
import AideCore

/// A run of unchanged lines that the engine left out between (or after) hunks.
struct CollapsedGap: Hashable, Sendable {
    /// Gap before hunk `id`; `id == hunks.count` is the trailing gap after the last hunk.
    var id: Int
    /// 1-based first old/new line of the gap.
    var oldStart: Int
    var newStart: Int
    var count: Int
}

/// Result of the expensive, layout-independent part of a diff: the engine output,
/// aligned rows per hunk, collapsed gaps and per-line syntax tokens for both sides.
/// Computed off the main thread.
struct DiffAnalysis: Sendable {
    let id = UUID()
    let diff: FileDiff
    let options: DiffOptions
    /// Side-by-side rows grouped by hunk index.
    let hunkRows: [[SideBySideRow]]
    /// `hunks.count + 1` entries: gap before each hunk, then the trailing gap.
    let gaps: [CollapsedGap]
    let oldLines: [String]
    let newLines: [String]
    let oldTokens: LineTokenMap
    let newTokens: LineTokenMap
    /// True when the texts differ but the diff (e.g. ignoring whitespace) found nothing.
    let differsOnlyInIgnoredContent: Bool

    var hasChanges: Bool { !diff.isIdentical && !diff.isBinary }

    static func compute(old: String, new: String, language: Language, options: DiffOptions,
                        isBinary: Bool, engine: any DiffComputing,
                        tokenizer: any SyntaxTokenizing) -> DiffAnalysis {
        if isBinary {
            return DiffAnalysis(diff: FileDiff(hunks: [], additions: 0, deletions: 0, isBinary: true),
                                options: options, hunkRows: [], gaps: [], oldLines: [], newLines: [],
                                oldTokens: .empty, newTokens: .empty, differsOnlyInIgnoredContent: false)
        }
        let diff = engine.diff(old: old, new: new, options: options)
        let oldLines = TextContent.lines(of: old)
        let newLines = TextContent.lines(of: new)
        let rows = diff.hunks.isEmpty ? [] : engine.sideBySideRows(for: diff)
        let hunkRows = group(rows: rows, hunks: diff.hunks)
        let gaps = computeGaps(hunks: diff.hunks, oldCount: oldLines.count, newCount: newLines.count)
        let hasChanges = !diff.isIdentical && !diff.isBinary
        let oldTokens = hasChanges ? LineTokenMap.build(text: old, language: language, tokenizer: tokenizer) : .empty
        let newTokens = hasChanges ? LineTokenMap.build(text: new, language: language, tokenizer: tokenizer) : .empty
        return DiffAnalysis(diff: diff, options: options, hunkRows: hunkRows, gaps: gaps,
                            oldLines: oldLines, newLines: newLines, oldTokens: oldTokens, newTokens: newTokens,
                            differsOnlyInIgnoredContent: diff.isIdentical && old != new)
    }

    /// Assigns engine rows to hunks by line id. Falls back to local pairing when the
    /// engine's rows can't be mapped (or it returned none).
    static func group(rows: [SideBySideRow], hunks: [DiffHunk]) -> [[SideBySideRow]] {
        var hunkOfLine: [Int: Int] = [:]
        for (index, hunk) in hunks.enumerated() {
            for line in hunk.lines { hunkOfLine[line.id] = index }
        }
        var grouped = Array(repeating: [SideBySideRow](), count: hunks.count)
        var mapped = !rows.isEmpty
        if mapped {
            for row in rows {
                guard let id = row.left?.id ?? row.right?.id, let hunk = hunkOfLine[id] else {
                    mapped = false
                    break
                }
                grouped[hunk].append(row)
            }
        }
        if mapped { return grouped }
        return hunks.map { pairRows($0.lines) }
    }

    /// Simple side-by-side pairing: runs of removed lines are paired with the
    /// following run of added lines; context lines appear on both sides.
    static func pairRows(_ lines: [DiffLine]) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        var removed: [DiffLine] = []
        var added: [DiffLine] = []
        func flush() {
            for i in 0..<max(removed.count, added.count) {
                rows.append(SideBySideRow(id: rows.count,
                                          left: i < removed.count ? removed[i] : nil,
                                          right: i < added.count ? added[i] : nil))
            }
            removed.removeAll()
            added.removeAll()
        }
        for line in lines {
            switch line.kind {
            case .context:
                flush()
                rows.append(SideBySideRow(id: rows.count, left: line, right: line))
            case .removed:
                if !added.isEmpty { flush() }
                removed.append(line)
            case .added:
                added.append(line)
            }
        }
        flush()
        return rows
    }

    /// Unchanged regions outside the hunks. Uses line numbers present in each hunk so it
    /// does not depend on the exact `oldStart` convention for empty ranges.
    static func computeGaps(hunks: [DiffHunk], oldCount: Int, newCount: Int) -> [CollapsedGap] {
        var gaps: [CollapsedGap] = []
        var lastOld = 0
        var lastNew = 0
        for (index, hunk) in hunks.enumerated() {
            let firstOld = hunk.lines.lazy.compactMap(\.oldLineNumber).first
            let firstNew = hunk.lines.lazy.compactMap(\.newLineNumber).first
            var count = 0
            if let firstOld { count = firstOld - (lastOld + 1) } else if let firstNew { count = firstNew - (lastNew + 1) }
            gaps.append(CollapsedGap(id: index, oldStart: lastOld + 1, newStart: lastNew + 1, count: max(0, count)))
            if let maxOld = hunk.lines.lazy.compactMap(\.oldLineNumber).max() { lastOld = maxOld } else { lastOld += count }
            if let maxNew = hunk.lines.lazy.compactMap(\.newLineNumber).max() { lastNew = maxNew } else { lastNew += count }
        }
        let trailing = hunks.isEmpty ? 0 : max(0, min(oldCount - lastOld, newCount - lastNew))
        gaps.append(CollapsedGap(id: hunks.count, oldStart: lastOld + 1, newStart: lastNew + 1, count: trailing))
        return gaps
    }
}
