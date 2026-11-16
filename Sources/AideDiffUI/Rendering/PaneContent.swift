import AppKit
import AideCore
import AideSyntax

/// Background treatment of one display line in a pane.
enum LineStyle: UInt8, Sendable {
    case plain, added, removed, padding, separator, blameEven, blameOdd

    var isChange: Bool { self == .added || self == .removed || self == .padding }
}

/// One column of the gutter (left of the text): line numbers, +/- markers or blame annotations.
struct GutterColumn: Sendable {
    enum Role: Sendable { case lineNumber, marker, annotation }
    var role: Role
    /// One value per display line ("" = blank).
    var values: [String]
    /// Width in characters.
    var width: Int
}

/// Font metrics shared by all panes of a diff. Every line has exactly `lineHeight`
/// (enforced by the paragraph style), which makes line geometry trivially computable.
struct PaneMetrics: @unchecked Sendable, Equatable {
    let font: NSFont
    let lineHeight: CGFloat
    let characterWidth: CGFloat
    let tabWidth: Int

    init(font: NSFont, tabWidth: Int = 4) {
        self.font = font
        self.tabWidth = max(1, tabWidth)
        let manager = NSLayoutManager()
        lineHeight = ceil(manager.defaultLineHeight(for: font)) + 1
        characterWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
    }

    var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.lineBreakMode = .byClipping
        style.tabStops = []
        style.defaultTabInterval = characterWidth * CGFloat(tabWidth)
        return style
    }

    static func == (lhs: PaneMetrics, rhs: PaneMetrics) -> Bool {
        lhs.font == rhs.font && lhs.lineHeight == rhs.lineHeight && lhs.tabWidth == rhs.tabWidth
    }
}

/// Fully prepared content of one text pane: attributed text (one paragraph per display
/// line), per-line styles, gutter columns and clickable "expand" lines.
final class PaneContent: @unchecked Sendable {
    let text: NSAttributedString
    let styles: [LineStyle]
    let gutter: [GutterColumn]
    /// Display line index -> collapsed gap id that clicking the line expands.
    let expandableLines: [Int: Int]

    init(text: NSAttributedString, styles: [LineStyle], gutter: [GutterColumn], expandableLines: [Int: Int]) {
        self.text = text; self.styles = styles; self.gutter = gutter; self.expandableLines = expandableLines
    }

    var lineCount: Int { styles.count }

    static let empty = PaneContent(text: NSAttributedString(), styles: [], gutter: [], expandableLines: [:])
}

/// Accumulates display lines for one pane and produces a `PaneContent`.
struct PaneBuilder {
    private struct Decoration {
        var tokens: [SyntaxToken]
        var inline: [InlineChange]
    }

    private var lines: [String] = []
    private var styles: [LineStyle] = []
    private var decorations: [Decoration] = []
    private var gutterValues: [[String]]
    private let gutterRoles: [GutterColumn.Role]
    private var expandable: [Int: Int] = [:]

    init(gutter roles: [GutterColumn.Role]) {
        gutterRoles = roles
        gutterValues = Array(repeating: [], count: roles.count)
    }

    var count: Int { lines.count }
    var lineStyles: [LineStyle] { styles }

    mutating func append(_ text: String, style: LineStyle, gutter: [String],
                         tokens: [SyntaxToken] = [], inline: [InlineChange] = [], expandsGap gap: Int? = nil) {
        if let gap { expandable[lines.count] = gap }
        // A line must not contain paragraph breaks (as seen by TextKit), or the fixed
        // line geometry would break. Replacements keep UTF-16 offsets unchanged.
        let clean = text.utf16.contains(where: PaneBuilder.isParagraphBreak)
            ? String(decoding: text.utf16.map { PaneBuilder.isParagraphBreak($0) ? 0x20 : $0 }, as: UTF16.self)
            : text
        lines.append(clean)
        styles.append(style)
        decorations.append(Decoration(tokens: tokens, inline: inline))
        for column in gutterValues.indices {
            gutterValues[column].append(column < gutter.count ? gutter[column] : "")
        }
    }

    func build(theme: SyntaxTheme, metrics: PaneMetrics) -> PaneContent {
        let joined = lines.joined(separator: "\n")
        let base: [NSAttributedString.Key: Any] = [
            .font: metrics.font,
            .foregroundColor: theme.foreground,
            .paragraphStyle: metrics.paragraphStyle,
        ]
        let attributed = NSMutableAttributedString(string: joined, attributes: base)
        attributed.beginEditing()
        var offset = 0
        for (index, line) in lines.enumerated() {
            let length = line.utf16.count
            let style = styles[index]
            if style == .separator {
                if length > 0 {
                    attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                            range: NSRange(location: offset, length: length))
                }
            } else {
                let decoration = decorations[index]
                for token in decoration.tokens {
                    guard let range = clip(token.location, token.length, to: length) else { continue }
                    attributed.addAttribute(.foregroundColor, value: theme.color(for: token.kind),
                                            range: NSRange(location: offset + range.location, length: range.length))
                }
                if !decoration.inline.isEmpty {
                    let color = style == .removed ? theme.removedInline : theme.addedInline
                    for change in decoration.inline {
                        guard let range = clip(change.location, change.length, to: length) else { continue }
                        attributed.addAttribute(.backgroundColor, value: color,
                                                range: NSRange(location: offset + range.location, length: range.length))
                    }
                }
            }
            offset += length + 1
        }
        attributed.endEditing()

        let columns = gutterRoles.enumerated().map { index, role -> GutterColumn in
            let values = gutterValues[index]
            let width: Int
            switch role {
            case .lineNumber: width = max(3, values.reduce(0) { max($0, $1.count) })
            case .marker: width = 1
            case .annotation: width = min(48, max(8, values.reduce(0) { max($0, $1.count) }))
            }
            return GutterColumn(role: role, values: values, width: width)
        }
        return PaneContent(text: attributed, styles: styles, gutter: columns, expandableLines: expandable)
    }

    private static func isParagraphBreak(_ unit: UTF16.CodeUnit) -> Bool {
        unit == 0x0A || unit == 0x0D || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    private func clip(_ location: Int, _ length: Int, to lineLength: Int) -> NSRange? {
        let start = max(0, location)
        let end = min(lineLength, location + length)
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}
