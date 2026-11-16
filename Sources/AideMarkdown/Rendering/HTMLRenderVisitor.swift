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

    init(highlighter: @escaping (String, Language) -> String = { SyntaxHighlighter.shared.highlightedHTML($0, language: $1) }) {
        self.highlighter = highlighter
    }

    // MARK: Helpers

    private func lineAttr(_ markup: Markup) -> String {
        guard let line = markup.range?.lowerBound.line else { return "" }
        return " data-line=\"\(line)\""
    }

    private mutating func visitChildren(_ markup: Markup) {
        for child in markup.children { visit(child) }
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

        if langWord.lowercased() == "mermaid" {
            out += "<pre class=\"mermaid\" data-lang=\"Mermaid\"\(lineAttr(codeBlock))><code class=\"language-mermaid\">\(HTML.escape(code))</code></pre>\n"
            return
        }

        var body: String
        var label = langWord
        if let lang = Language.fromFenceInfo(info), lang != .plainText {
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
        list.children.contains { ($0 as? ListItem)?.checkbox != nil }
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
        if let checkbox = item.checkbox {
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

    mutating func visitText(_ text: Text) { out += HTML.escape(text.string) }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        out += "<em>"; visitChildren(emphasis); out += "</em>"
    }

    mutating func visitStrong(_ strong: Strong) {
        out += "<strong>"; visitChildren(strong); out += "</strong>"
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        out += "<del>"; visitChildren(strikethrough); out += "</del>"
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        out += "<code>\(HTML.escape(inlineCode.code))</code>"
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) { out += inlineHTML.rawHTML }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) { out += "\n" }

    mutating func visitLineBreak(_ lineBreak: LineBreak) { out += "<br />\n" }

    mutating func visitLink(_ link: Link) {
        let href = HTML.safeURL(link.destination ?? "")
        var attrs = " href=\"\(HTML.attribute(href))\""
        if let title = link.title, !title.isEmpty { attrs += " title=\"\(HTML.attribute(title))\"" }
        out += "<a\(attrs)>"
        visitChildren(link)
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
