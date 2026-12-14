import Foundation
import Markdown
import AideCore
import AideSyntax

/// GitHub alert kinds (`> [!NOTE]` etc.).
enum AlertKind: String, CaseIterable {
    case note, tip, important, warning, caution

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Small inline SVG icon (16x16, currentColor).
    var icon: String {
        let path: String
        switch self {
        case .note:
            path = #"<circle cx="8" cy="8" r="6.25" fill="none" stroke="currentColor" stroke-width="1.5"/><rect x="7.25" y="7" width="1.5" height="4.5" rx=".75"/><circle cx="8" cy="4.9" r=".95"/>"#
        case .tip:
            path = #"<path d="M8 1.5a4.75 4.75 0 0 0-2.85 8.55c.4.3.6.7.6 1.15v.55h4.5v-.55c0-.45.2-.85.6-1.15A4.75 4.75 0 0 0 8 1.5Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/><rect x="5.75" y="13" width="4.5" height="1.5" rx=".75"/>"#
        case .important:
            path = #"<path d="M2.5 2.25h11a.75.75 0 0 1 .75.75v7.5a.75.75 0 0 1-.75.75H7l-3 2.75V11.25H2.5a.75.75 0 0 1-.75-.75V3a.75.75 0 0 1 .75-.75Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/><rect x="7.25" y="4" width="1.5" height="3.75" rx=".75"/><circle cx="8" cy="9.2" r=".9"/>"#
        case .warning:
            path = #"<path d="M8 1.75 14.75 13.75H1.25Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/><rect x="7.25" y="6" width="1.5" height="4" rx=".75"/><circle cx="8" cy="11.75" r=".9"/>"#
        case .caution:
            path = #"<path d="M5.1 1.5h5.8l3.6 3.6v5.8l-3.6 3.6H5.1l-3.6-3.6V5.1Z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/><rect x="7.25" y="4.25" width="1.5" height="4.5" rx=".75"/><circle cx="8" cy="10.9" r=".9"/>"#
        }
        return #"<svg class="octicon" viewBox="0 0 16 16" width="16" height="16" aria-hidden="true" fill="currentColor">"# + path + "</svg>"
    }
}

/// Walks a swift-markdown AST and emits GitHub-flavoured HTML with `data-line` attributes.
struct HTMLRenderVisitor: MarkupVisitor {
    typealias Result = Void

    private(set) var out = ""
    private var slugger = HeadingSlugger()
    /// Tightness of the lists currently being rendered (innermost last).
    private var tightLists: [Bool] = []
    /// Checkbox HTML waiting to be emitted at the start of a task item's first paragraph.
    private var pendingCheckbox: String?
    private let highlighter: (String, Language) -> String
    private let extensions: Set<MarkdownExtension>
    /// Source lines (UTF-8) of the parsed text, for inspecting emphasis delimiters.
    private let sourceLines: [[UInt8]]
    /// Added to source lines in `data-line` (for snippets re-parsed out of a larger document).
    private let lineOffset: Int
    private let footnotes: FootnoteState?
    /// Formulas whose placeholders appear in the source (see `MathExtractor`).
    private let math: [MathSpan]
    private var linkDepth = 0

    init(extensions: Set<MarkdownExtension> = MarkdownExtension.defaultSet, source: String = "",
         lineOffset: Int = 0, footnotes: FootnoteState? = nil, math: [MathSpan] = [],
         highlighter: @escaping (String, Language) -> String = { SyntaxHighlighter.shared.highlightedHTML($0, language: $1) }) {
        self.extensions = extensions
        self.sourceLines = source.split(separator: "\n", omittingEmptySubsequences: false).map { Array($0.utf8) }
        self.lineOffset = lineOffset
        self.footnotes = footnotes
        self.math = math
        self.highlighter = highlighter
    }

    // MARK: Helpers

    private func lineAttr(_ markup: Markup) -> String {
        guard let line = markup.range?.lowerBound.line else { return "" }
        return " data-line=\"\(line + lineOffset)\""
    }

    /// Visits children, rendering each run of adjacent text nodes as one string so the
    /// text-level extensions see `[^1]`, `==x==` etc. even when cmark split them.
    private mutating func visitChildren(_ markup: Markup) {
        var pendingText = ""
        for child in markup.children {
            if let text = child as? Text {
                pendingText += text.string
                continue
            }
            if !pendingText.isEmpty { renderText(pendingText); pendingText = "" }
            visit(child)
        }
        if !pendingText.isEmpty { renderText(pendingText) }
    }

    private mutating func renderText(_ string: String) {
        let html = InlineExtensions(extensions: extensions, footnotes: footnotes, allowAutolink: linkDepth == 0).render(string)
        out += math.isEmpty ? html : MathExtractor.restore(in: html, spans: math)
    }

    /// Byte at 1-based `line` / 0-based `index`, or nil outside the source.
    private func sourceByte(line: Int, index: Int) -> UInt8? {
        guard line >= 1, line <= sourceLines.count, index >= 0, index < sourceLines[line - 1].count else { return nil }
        return sourceLines[line - 1][index]
    }

    /// The opening delimiter character (`*`, `_`, `~`) of an inline span, read from source.
    private func delimiterCharacter(_ markup: Markup) -> Character? {
        guard let start = markup.range?.lowerBound,
              let byte = sourceByte(line: start.line, index: start.column - 1) else { return nil }
        return Character(UnicodeScalar(byte))
    }

    /// Number of repeated delimiter characters opening the span (e.g. 1 or 2 for `~`).
    private func delimiterRun(_ markup: Markup) -> Int {
        guard let start = markup.range?.lowerBound, let first = sourceByte(line: start.line, index: start.column - 1) else { return 0 }
        var n = 0
        while sourceByte(line: start.line, index: start.column - 1 + n) == first { n += 1 }
        return n
    }

    private static func isWordByte(_ byte: UInt8?) -> Bool {
        guard let byte else { return false }
        return byte >= 0x80 || (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
    }

    /// True when a span's delimiters touch letters/digits outside it, as in `foo*bar*` or `*foo*bar`.
    private func isIntraWord(_ markup: Markup) -> Bool {
        guard let range = markup.range else { return false }
        let before = sourceByte(line: range.lowerBound.line, index: range.lowerBound.column - 2)
        let after = sourceByte(line: range.upperBound.line, index: range.upperBound.column - 1)
        return Self.isWordByte(before) || Self.isWordByte(after)
    }

    /// Renders a span's children between literal delimiters (an extension that is turned off).
    private mutating func renderLiterally(_ markup: Markup, delimiter: String) {
        out += HTML.escape(delimiter)
        visitChildren(markup)
        out += HTML.escape(delimiter)
    }

    mutating func defaultVisit(_ markup: Markup) { visitChildren(markup) }

    // MARK: Blocks

    mutating func visitDocument(_ document: Document) { visitChildren(document) }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        let inTightItem = paragraph.parent is ListItem && (tightLists.last ?? false)
        if inTightItem {
            if let cb = pendingCheckbox { out += cb; pendingCheckbox = nil }
            visitChildren(paragraph)
            // Separate from a following block (e.g. nested list) like cmark does.
            if paragraph.indexInParent < (paragraph.parent?.childCount ?? 0) - 1 { out += "\n" }
            return
        }
        out += "<p\(lineAttr(paragraph))>"
        if let cb = pendingCheckbox { out += cb; pendingCheckbox = nil }
        visitChildren(paragraph)
        out += "</p>\n"
    }

    mutating func visitHeading(_ heading: Heading) {
        let level = min(max(heading.level, 1), 6)
        let anchor = slugger.uniqueSlug(heading.plainText)
        let id = HTML.attribute(anchor)
        out += "<h\(level) id=\"\(id)\"\(lineAttr(heading))>"
        out += "<a class=\"anchor\" href=\"#\(id)\" aria-hidden=\"true\"></a>"
        visitChildren(heading)
        out += "</h\(level)>\n"
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        out += "<hr\(lineAttr(thematicBreak)) />\n"
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        var code = codeBlock.code
        if code.hasSuffix("\n") { code.removeLast() }
        let info = (codeBlock.language ?? "").trimmingCharacters(in: .whitespaces)
        let langWord = info.split(separator: " ").first.map(String.init) ?? ""

        if !extensions.contains(.fencedCode), isFenced(codeBlock) {
            // Without the extension the fences are ordinary text: an inline code span.
            let collapsed = code.split(whereSeparator: \.isNewline).joined(separator: " ")
            out += "<p\(lineAttr(codeBlock))><code>\(HTML.escape(collapsed))</code></p>\n"
            return
        }

        if langWord.lowercased() == "mermaid" {
            if extensions.contains(.mermaid) {
                // Drawn by the page's diagram script, which keeps the source <pre> for errors and
                // copying; the wrapper carries the line number so scroll sync still finds it.
                out += "<div class=\"mermaid-block\"\(lineAttr(codeBlock))><pre class=\"mermaid\" data-lang=\"Mermaid\"><code class=\"language-mermaid\">\(HTML.escape(code))</code></pre></div>\n"
                return
            }
            out += "<pre class=\"mermaid\" data-lang=\"Mermaid\"\(lineAttr(codeBlock))><code class=\"language-mermaid\">\(HTML.escape(code))</code></pre>\n"
            return
        }

        var body: String
        var label = langWord
        if extensions.contains(.codeHighlighting), let lang = Language.fromFenceInfo(info), lang != .plainText {
            body = highlighter(code, lang)
            label = lang.displayName
        } else {
            body = HTML.escape(code)
        }
        if body.isEmpty && !code.isEmpty { body = HTML.escape(code) }
        let cls = langWord.isEmpty ? "" : " class=\"language-\(HTML.attribute(langWord.lowercased()))\""
        let dataLang = label.isEmpty ? "" : " data-lang=\"\(HTML.attribute(label))\""
        out += "<pre\(dataLang)\(lineAttr(codeBlock))><code\(cls)>\(body)</code></pre>\n"
    }

    private func isFenced(_ codeBlock: CodeBlock) -> Bool {
        guard let start = codeBlock.range?.lowerBound, start.line <= sourceLines.count else { return false }
        let line = sourceLines[start.line - 1].drop(while: { $0 == 0x20 })
        return line.starts(with: Array("```".utf8)) || line.starts(with: Array("~~~".utf8))
    }

    mutating func visitHTMLBlock(_ html: HTMLBlock) {
        out += html.rawHTML
        if !html.rawHTML.hasSuffix("\n") { out += "\n" }
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        if let alert = detectAlert(blockQuote) {
            out += "<div class=\"markdown-alert markdown-alert-\(alert.kind.rawValue)\"\(lineAttr(blockQuote))>"
            out += "<p class=\"markdown-alert-title\">\(alert.kind.icon)\(alert.kind.title)</p>\n"
            if let para = blockQuote.child(at: 0) as? Paragraph, alert.remainderStart < para.childCount {
                out += "<p>"
                for i in alert.remainderStart..<para.childCount {
                    if let child = para.child(at: i) { visit(child) }
                }
                out += "</p>\n"
            }
            for i in 1..<max(blockQuote.childCount, 1) {
                if let child = blockQuote.child(at: i) { visit(child) }
            }
            out += "</div>\n"
            return
        }
        out += "<blockquote\(lineAttr(blockQuote))>\n"
        visitChildren(blockQuote)
        out += "</blockquote>\n"
    }

    private struct Alert { var kind: AlertKind; var remainderStart: Int }

    /// Detects `[!KIND]` alone on the first line of a block quote.
    private func detectAlert(_ blockQuote: BlockQuote) -> Alert? {
        guard let para = blockQuote.child(at: 0) as? Paragraph else { return nil }
        var marker = ""
        var index = 0
        var sawBreak = false
        while index < para.childCount, let child = para.child(at: index) {
            index += 1
            if child is SoftBreak || child is LineBreak { sawBreak = true; break }
            guard let text = child as? Text else { return nil }
            marker += text.string
        }
        let trimmed = marker.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), trimmed.hasSuffix("]"), trimmed.count > 3 else { return nil }
        let name = trimmed.dropFirst(2).dropLast().lowercased()
        guard let kind = AlertKind(rawValue: name) else { return nil }
        return Alert(kind: kind, remainderStart: sawBreak ? index : para.childCount)
    }

    // MARK: Lists

    /// CommonMark looseness approximated from source ranges: a list is loose when any items,
    /// or blocks within an item, are separated by a blank line.
    private func isTight(_ list: Markup) -> Bool {
        var previousEnd: Int?
        for item in list.children {
            guard let range = item.range else { continue }
            if let prev = previousEnd, range.lowerBound.line > prev + 1 { return false }
            // cmark may extend an item's range over trailing blank lines, so measure
            // the item's end by its last child instead.
            var childEnd: Int?
            for block in item.children {
                guard let r = block.range else { continue }
                if let e = childEnd, r.lowerBound.line > e + 1 { return false }
                childEnd = Self.contentEndLine(block)
            }
            previousEnd = childEnd ?? range.lowerBound.line
        }
        return true
    }

    /// Last source line containing content of `markup` (ignores trailing blank lines).
    private static func contentEndLine(_ markup: Markup) -> Int {
        if markup is ListItem || markup is UnorderedList || markup is OrderedList || markup is BlockQuote,
           let last = markup.child(at: markup.childCount - 1) {
            return contentEndLine(last)
        }
        guard let range = markup.range else { return 0 }
        if range.upperBound.column == 1, range.upperBound.line > range.lowerBound.line {
            return range.upperBound.line - 1
        }
        return range.upperBound.line
    }

    private func containsTasks(_ list: Markup) -> Bool {
        extensions.contains(.taskLists) && list.children.contains { ($0 as? ListItem)?.checkbox != nil }
    }

    mutating func visitUnorderedList(_ list: UnorderedList) {
        let cls = containsTasks(list) ? " class=\"contains-task-list\"" : ""
        out += "<ul\(cls)\(lineAttr(list))>\n"
        tightLists.append(isTight(list))
        visitChildren(list)
        tightLists.removeLast()
        out += "</ul>\n"
    }

    mutating func visitOrderedList(_ list: OrderedList) {
        let cls = containsTasks(list) ? " class=\"contains-task-list\"" : ""
        let start = list.startIndex != 1 ? " start=\"\(list.startIndex)\"" : ""
        out += "<ol\(start)\(cls)\(lineAttr(list))>\n"
        tightLists.append(isTight(list))
        visitChildren(list)
        tightLists.removeLast()
        out += "</ol>\n"
    }

    mutating func visitListItem(_ item: ListItem) {
        if let checkbox = item.checkbox, !extensions.contains(.taskLists) {
            // Without the extension the marker is ordinary text.
            out += "<li\(lineAttr(item))>"
            let marker = checkbox == .checked ? "[x] " : "[ ] "
            if item.child(at: 0) is Paragraph { pendingCheckbox = marker } else { out += marker }
        } else if let checkbox = item.checkbox {
            let checked = checkbox == .checked ? " checked" : ""
            out += "<li class=\"task-list-item\"\(lineAttr(item))>"
            let input = "<input type=\"checkbox\" class=\"task-list-item-checkbox\" disabled\(checked) /> "
            if item.child(at: 0) is Paragraph {
                pendingCheckbox = input
            } else {
                out += input
            }
        } else {
            out += "<li\(lineAttr(item))>"
        }
        if !(tightLists.last ?? false), item.childCount > 0 { out += "\n" }
        visitChildren(item)
        pendingCheckbox = nil
        out += "</li>\n"
    }

    // MARK: Tables

    mutating func visitTable(_ table: Table) {
        if !extensions.contains(.tables), let range = table.range, range.lowerBound.line <= sourceLines.count {
            // Without the extension the rows are a plain paragraph: re-parse the source with the
            // pipes escaped so cmark can't see a table.
            let last = min(range.upperBound.line, sourceLines.count)
            let snippet = sourceLines[(range.lowerBound.line - 1)..<last]
                .map { String(decoding: $0, as: UTF8.self).replacingOccurrences(of: "|", with: "\\|") }
                .joined(separator: "\n")
            var nested = HTMLRenderVisitor(extensions: extensions, source: snippet,
                                           lineOffset: lineOffset + range.lowerBound.line - 1,
                                           footnotes: footnotes, math: math, highlighter: highlighter)
            nested.visit(Document(parsing: snippet, options: MarkdownRenderer.parseOptions(for: extensions)))
            out += nested.out
            return
        }
        let alignments = table.columnAlignments
        func alignAttr(_ column: Int) -> String {
            guard column < alignments.count, let a = alignments[column] else { return "" }
            switch a {
            case .left: return " style=\"text-align: left\""
            case .center: return " style=\"text-align: center\""
            case .right: return " style=\"text-align: right\""
            }
        }
        func renderRow(_ row: Markup, tag: String, visitor: inout HTMLRenderVisitor) {
            visitor.out += "<tr\(visitor.lineAttr(row))>\n"
            var column = 0
            for case let cell as Table.Cell in row.children {
                if cell.colspan == 0 || cell.rowspan == 0 { column += 1; continue }
                var attrs = alignAttr(column)
                if cell.colspan > 1 { attrs += " colspan=\"\(cell.colspan)\"" }
                if cell.rowspan > 1 { attrs += " rowspan=\"\(cell.rowspan)\"" }
                visitor.out += "<\(tag)\(attrs)>"
                visitor.visitChildren(cell)
                visitor.out += "</\(tag)>\n"
                column += Int(max(cell.colspan, 1))
            }
            visitor.out += "</tr>\n"
        }
        out += "<table\(lineAttr(table))>\n<thead>\n"
        renderRow(table.head, tag: "th", visitor: &self)
        out += "</thead>\n"
        if table.body.childCount > 0 {
            out += "<tbody>\n"
            for row in table.body.children { renderRow(row, tag: "td", visitor: &self) }
            out += "</tbody>\n"
        }
        out += "</table>\n"
    }

    // MARK: Inlines

    mutating func visitText(_ text: Text) { renderText(text.string) }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        let delimiter = delimiterCharacter(emphasis)
        if !extensions.contains(.intraWordEmphasis), isIntraWord(emphasis) {
            return renderLiterally(emphasis, delimiter: String(delimiter ?? "*"))
        }
        let tag = extensions.contains(.underline) && delimiter == "_" ? "u" : "em"
        out += "<\(tag)>"; visitChildren(emphasis); out += "</\(tag)>"
    }

    mutating func visitStrong(_ strong: Strong) {
        if !extensions.contains(.intraWordEmphasis), isIntraWord(strong) {
            return renderLiterally(strong, delimiter: String(repeating: delimiterCharacter(strong) ?? "*", count: 2))
        }
        out += "<strong>"; visitChildren(strong); out += "</strong>"
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        if !extensions.contains(.strikethrough) {
            return renderLiterally(strikethrough, delimiter: String(repeating: "~", count: max(delimiterRun(strikethrough), 1)))
        }
        out += "<del>"; visitChildren(strikethrough); out += "</del>"
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        out += "<code>\(HTML.escape(inlineCode.code))</code>"
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) { out += inlineHTML.rawHTML }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) {
        out += extensions.contains(.newlineBreaks) ? "<br />\n" : "\n"
    }

    mutating func visitLineBreak(_ lineBreak: LineBreak) { out += "<br />\n" }

    mutating func visitLink(_ link: Link) {
        let href = HTML.safeURL(link.destination ?? "")
        var attrs = " href=\"\(HTML.attribute(href))\""
        if let title = link.title, !title.isEmpty { attrs += " title=\"\(HTML.attribute(title))\"" }
        out += "<a\(attrs)>"
        linkDepth += 1
        visitChildren(link)
        linkDepth -= 1
        out += "</a>"
    }

    mutating func visitImage(_ image: Image) {
        let src = HTML.safeURL(image.source ?? "", allowData: true)
        var attrs = " src=\"\(HTML.attribute(src))\" alt=\"\(HTML.attribute(image.plainText))\""
        if let title = image.title, !title.isEmpty { attrs += " title=\"\(HTML.attribute(title))\"" }
        out += "<img\(attrs) />"
    }

    mutating func visitSymbolLink(_ symbolLink: SymbolLink) {
        out += "<code>\(HTML.escape(symbolLink.destination ?? ""))</code>"
    }

    mutating func visitInlineAttributes(_ attributes: InlineAttributes) { visitChildren(attributes) }
}
