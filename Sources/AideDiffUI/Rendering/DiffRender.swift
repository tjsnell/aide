import AppKit
import AideCore
import AideSyntax

/// Layout-specific, display-ready diff: one pane (unified) or two aligned panes
/// (side-by-side) plus the display-line ranges of each change block for navigation.
final class DiffRender: @unchecked Sendable {
    let analysisID: UUID
    let layout: DiffLayout
    /// Left pane (side-by-side) or the single pane (unified).
    let primary: PaneContent
    /// Right pane in side-by-side layout.
    let secondary: PaneContent?
    /// Display-line ranges of contiguous changes, in order.
    let changeBlocks: [Range<Int>]
    let metrics: PaneMetrics

    init(analysisID: UUID, layout: DiffLayout, primary: PaneContent, secondary: PaneContent?,
         changeBlocks: [Range<Int>], metrics: PaneMetrics) {
        self.analysisID = analysisID; self.layout = layout; self.primary = primary
        self.secondary = secondary; self.changeBlocks = changeBlocks; self.metrics = metrics
    }

    static func build(analysis: DiffAnalysis, layout: DiffLayout, expandedGaps: Set<Int>,
                      theme: SyntaxTheme, metrics: PaneMetrics) -> DiffRender {
        switch layout {
        case .sideBySide:
            return buildSideBySide(analysis, expandedGaps, theme, metrics)
        case .unified:
            return buildUnified(analysis, expandedGaps, theme, metrics)
        }
    }

    // MARK: Side by side

    private static func buildSideBySide(_ a: DiffAnalysis, _ expanded: Set<Int>,
                                        _ theme: SyntaxTheme, _ metrics: PaneMetrics) -> DiffRender {
        var left = PaneBuilder(gutter: [.lineNumber])
        var right = PaneBuilder(gutter: [.lineNumber])

        func appendGap(_ gap: CollapsedGap) {
            for i in 0..<gap.count {
                let o = gap.oldStart + i, n = gap.newStart + i
                left.append(line(a.oldLines, o), style: .plain, gutter: ["\(o)"], tokens: a.oldTokens.tokens(forLine: o))
                right.append(line(a.newLines, n), style: .plain, gutter: ["\(n)"], tokens: a.newTokens.tokens(forLine: n))
            }
        }
        func appendSeparator(header: String?, gap: CollapsedGap) {
            let expandable = gap.count > 0 ? gap.id : nil
            let hint = gap.count > 0 ? "↕ Show \(gap.count) unchanged \(gap.count == 1 ? "line" : "lines")" : ""
            left.append(header ?? hint, style: .separator, gutter: [""], expandsGap: expandable)
            right.append(header == nil ? "" : hint, style: .separator, gutter: [""], expandsGap: expandable)
        }
        func appendSide(_ builder: inout PaneBuilder, _ line: DiffLine?, old: Bool) {
            guard let line else {
                builder.append("", style: .padding, gutter: [""])
                return
            }
            let number = (old ? line.oldLineNumber : line.newLineNumber) ?? line.oldLineNumber ?? line.newLineNumber
            let style: LineStyle = switch line.kind {
            case .context: .plain
            case .added: .added
            case .removed: .removed
            }
            let usesOldTokens = line.kind == .removed || (line.kind == .context && old)
            let tokens = usesOldTokens ? a.oldTokens.tokens(forLine: number) : a.newTokens.tokens(forLine: number)
            let source = usesOldTokens ? a.oldLines : a.newLines
            let text = line.kind == .context ? (number.flatMap { lineOrNil(source, $0) } ?? line.text) : line.text
            builder.append(text, style: style, gutter: [number.map(String.init) ?? ""], tokens: tokens,
                           inline: line.kind == .context ? [] : line.inlineChanges)
        }

        for (index, hunk) in a.diff.hunks.enumerated() {
            let gap = a.gaps[safe: index] ?? CollapsedGap(id: index, oldStart: 1, newStart: 1, count: 0)
            if gap.count > 0, expanded.contains(gap.id) {
                appendGap(gap)
            } else if gap.count > 0 || index > 0 {
                appendSeparator(header: hunk.header, gap: gap)
            }
            for row in a.hunkRows[safe: index] ?? [] {
                appendSide(&left, row.left, old: true)
                appendSide(&right, row.right, old: false)
            }
        }
        if let trailing = a.gaps.last, trailing.count > 0, !a.diff.hunks.isEmpty {
            if expanded.contains(trailing.id) { appendGap(trailing) } else { appendSeparator(header: nil, gap: trailing) }
        }

        let blocks = changeBlocks(left.lineStyles, right.lineStyles)
        return DiffRender(analysisID: a.id, layout: .sideBySide,
                          primary: left.build(theme: theme, metrics: metrics),
                          secondary: right.build(theme: theme, metrics: metrics),
                          changeBlocks: blocks, metrics: metrics)
    }

    // MARK: Unified

    private static func buildUnified(_ a: DiffAnalysis, _ expanded: Set<Int>,
                                     _ theme: SyntaxTheme, _ metrics: PaneMetrics) -> DiffRender {
        var pane = PaneBuilder(gutter: [.lineNumber, .lineNumber, .marker])

        func appendGap(_ gap: CollapsedGap) {
            for i in 0..<gap.count {
                let o = gap.oldStart + i, n = gap.newStart + i
                pane.append(line(a.newLines, n), style: .plain, gutter: ["\(o)", "\(n)", ""],
                            tokens: a.newTokens.tokens(forLine: n))
            }
        }
        func appendSeparator(header: String?, gap: CollapsedGap) {
            let hint = gap.count > 0 ? "↕ Show \(gap.count) unchanged \(gap.count == 1 ? "line" : "lines")" : ""
            let text = [header, hint].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "    ")
            pane.append(text, style: .separator, gutter: ["", "", ""], expandsGap: gap.count > 0 ? gap.id : nil)
        }

        for (index, hunk) in a.diff.hunks.enumerated() {
            let gap = a.gaps[safe: index] ?? CollapsedGap(id: index, oldStart: 1, newStart: 1, count: 0)
            if gap.count > 0, expanded.contains(gap.id) {
                appendGap(gap)
            } else if gap.count > 0 || index > 0 {
                appendSeparator(header: hunk.header, gap: gap)
            }
            for line in hunk.lines {
                let oldNumber = line.oldLineNumber.map(String.init) ?? ""
                let newNumber = line.newLineNumber.map(String.init) ?? ""
                switch line.kind {
                case .context:
                    let text = line.newLineNumber.flatMap { lineOrNil(a.newLines, $0) } ?? line.text
                    pane.append(text, style: .plain, gutter: [oldNumber, newNumber, ""],
                                tokens: a.newTokens.tokens(forLine: line.newLineNumber))
                case .removed:
                    pane.append(line.text, style: .removed, gutter: [oldNumber, "", "−"],
                                tokens: a.oldTokens.tokens(forLine: line.oldLineNumber), inline: line.inlineChanges)
                case .added:
                    pane.append(line.text, style: .added, gutter: ["", newNumber, "+"],
                                tokens: a.newTokens.tokens(forLine: line.newLineNumber), inline: line.inlineChanges)
                }
            }
        }
        if let trailing = a.gaps.last, trailing.count > 0, !a.diff.hunks.isEmpty {
            if expanded.contains(trailing.id) { appendGap(trailing) } else { appendSeparator(header: nil, gap: trailing) }
        }

        let blocks = changeBlocks(pane.lineStyles, nil)
        return DiffRender(analysisID: a.id, layout: .unified, primary: pane.build(theme: theme, metrics: metrics),
                          secondary: nil, changeBlocks: blocks, metrics: metrics)
    }

    // MARK: Helpers

    private static func line(_ lines: [String], _ number: Int) -> String {
        lineOrNil(lines, number) ?? ""
    }

    private static func lineOrNil(_ lines: [String], _ number: Int) -> String? {
        number >= 1 && number <= lines.count ? lines[number - 1] : nil
    }

    /// Groups consecutive changed display lines into blocks.
    static func changeBlocks(_ primary: [LineStyle], _ secondary: [LineStyle]?) -> [Range<Int>] {
        var blocks: [Range<Int>] = []
        var start: Int?
        for index in primary.indices {
            let changed = primary[index].isChange || (secondary?[safe: index]?.isChange ?? false)
            if changed, start == nil { start = index }
            if !changed, let s = start { blocks.append(s..<index); start = nil }
        }
        if let s = start { blocks.append(s..<primary.count) }
        return blocks
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        index >= 0 && index < count ? self[index] : nil
    }
}
