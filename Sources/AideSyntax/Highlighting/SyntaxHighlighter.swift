import AppKit
import AideCore

/// Fast, table-driven tokenizer for every `Language`.
///
/// Tokens are sorted, non-overlapping, use UTF-16 offsets (NSRange-compatible) and never
/// have kind `.plain` (unhighlighted text simply has no token). `.plainText` yields no
/// tokens. All methods are thread-safe: the lexers are immutable and keep no shared state.
public final class SyntaxHighlighter: SyntaxTokenizing, @unchecked Sendable {
    public static let shared = SyntaxHighlighter()
    public init() {}

    /// Tokenizes `text` as `language`.
    public func tokens(in text: String, language: Language) -> [SyntaxToken] {
        guard language != .plainText, !text.isEmpty, let lexer = Lexers.lexer(for: language) else { return [] }
        let units = Array(text.utf16)
        return Self.run(lexer, units)
    }

    /// Tokenizes an `NSString` (e.g. `NSTextStorage.string`) without bridging to `String`.
    public func tokens(in text: NSString, language: Language) -> [SyntaxToken] {
        guard language != .plainText, text.length > 0, let lexer = Lexers.lexer(for: language) else { return [] }
        var units = [UInt16](repeating: 0, count: text.length)
        units.withUnsafeMutableBufferPointer { buf in
            text.getCharacters(buf.baseAddress!, range: NSRange(location: 0, length: text.length))
        }
        return Self.run(lexer, units)
    }

    private static func run(_ lexer: Lexer, _ units: [UInt16]) -> [SyntaxToken] {
        units.withUnsafeBufferPointer { buf in
            let sink = TokenSink(capacity: min(buf.count / 4, 1 << 20))
            lexer.lex(Source(buf: buf), from: 0, sink: sink)
            return sink.tokens
        }
    }

    // MARK: - HTML

    /// Escaped HTML with `<span class="tok-<kind>">` wrappers (no `<pre>`/`<code>` wrapper).
    /// `&`, `<`, `>`, `"` and `'` are escaped. Thread-safe.
    public func highlightedHTML(_ code: String, language: Language) -> String {
        let units = Array(code.utf16)
        let tokens = language == .plainText ? [] : (Lexers.lexer(for: language).map { Self.run($0, units) } ?? [])
        var out: [UInt16] = []
        out.reserveCapacity(units.count + units.count / 2 + tokens.count * 32)
        var pos = 0
        for t in tokens {
            Self.appendEscaped(units, pos, t.location, into: &out)
            out.append(contentsOf: Self.openTags[t.kind]!)
            Self.appendEscaped(units, t.location, t.location + t.length, into: &out)
            out.append(contentsOf: Self.closeTag)
            pos = t.location + t.length
        }
        Self.appendEscaped(units, pos, units.count, into: &out)
        return String(decoding: out, as: UTF16.self)
    }

    /// Escapes text for HTML (`& < > " '`). Exposed for callers that build their own markup.
    public static func escapeHTML(_ text: String) -> String {
        let units = Array(text.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(units.count + 16)
        appendEscaped(units, 0, units.count, into: &out)
        return String(decoding: out, as: UTF16.self)
    }

    private static let openTags: [TokenKind: [UInt16]] = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map {
        ($0, u16("<span class=\"tok-\($0.rawValue)\">"))
    })
    private static let closeTag = u16("</span>")
    private static let amp = u16("&amp;"), lt = u16("&lt;"), gt = u16("&gt;"), quot = u16("&quot;"), apos = u16("&#39;")

    private static func appendEscaped(_ units: [UInt16], _ a: Int, _ b: Int, into out: inout [UInt16]) {
        guard b > a else { return }
        for k in a..<b {
            let c = units[k]
            switch c {
            case C.amp: out.append(contentsOf: amp)
            case C.lt: out.append(contentsOf: lt)
            case C.gt: out.append(contentsOf: gt)
            case C.dquote: out.append(contentsOf: quot)
            case C.squote: out.append(contentsOf: apos)
            default: out.append(c)
            }
        }
    }

    // MARK: - Attributed strings

    /// Attributed string colored with `theme`, using `font` as base. Token kinds listed in
    /// `theme.boldKinds` / `theme.italicKinds` get bold / italic variants of `font`.
    public func attributedString(_ code: String, language: Language, theme: SyntaxTheme, font: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString(string: code, attributes: [.font: font, .foregroundColor: theme.foreground])
        let tokens = tokens(in: code, language: language)
        guard !tokens.isEmpty else { return result }
        let fonts = FontVariants(base: font)
        result.beginEditing()
        for t in tokens {
            let range = t.nsRange
            let color = theme.color(for: t.kind)
            if color != theme.foreground { result.addAttribute(.foregroundColor, value: color, range: range) }
            if let f = fonts.font(for: t.kind, theme: theme) { result.addAttribute(.font, value: f, range: range) }
        }
        result.endEditing()
        return result
    }
}

/// Bold / italic variants of a base font, computed once.
struct FontVariants {
    let base: NSFont
    let bold: NSFont
    let italic: NSFont
    let boldItalic: NSFont

    init(base: NSFont) {
        self.base = base
        let fm = NSFontManager.shared
        bold = fm.convert(base, toHaveTrait: .boldFontMask)
        // Monospaced system fonts often lack an italic face; fall back to an oblique transform.
        let it = fm.convert(base, toHaveTrait: .italicFontMask)
        if fm.traits(of: it).contains(.italicFontMask) {
            italic = it
        } else {
            let matrix = AffineTransform(m11: 1, m12: 0, m21: 0.2, m22: 1, tX: 0, tY: 0)
            let desc = base.fontDescriptor.withMatrix(matrix)
            italic = NSFont(descriptor: desc, size: base.pointSize) ?? base
        }
        let bi = fm.convert(bold, toHaveTrait: .italicFontMask)
        boldItalic = fm.traits(of: bi).contains(.italicFontMask) ? bi : bold
    }

    func font(for kind: TokenKind, theme: SyntaxTheme) -> NSFont? {
        let b = theme.boldKinds.contains(kind), i = theme.italicKinds.contains(kind)
        switch (b, i) {
        case (true, true): return boldItalic
        case (true, false): return bold
        case (false, true): return italic
        default: return nil
        }
    }
}
