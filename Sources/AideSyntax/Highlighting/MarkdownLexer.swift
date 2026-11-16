import Foundation
import AideCore

/// Markdown (CommonMark + GFM-ish): headings (ATX & setext), emphasis, strong,
/// strikethrough, code spans, fenced code blocks (highlighted in their language),
/// indented code, links/images/autolinks/bare URLs, reference definitions, list
/// markers & task boxes, blockquotes, horizontal rules, tables, inline/block HTML,
/// and YAML front matter.
///
/// Inline emphasis is matched within a single line (fast and good enough for an editor).
final class MarkdownLexer: Lexer, @unchecked Sendable {
    private static let htmlCommentOpen = u16("<!--"), htmlCommentClose = u16("-->")
    private static let http = u16("http://"), https = u16("https://"), www = u16("www.")
    private let html = MarkupLexer(isHTML: true)
    private let yaml = YAMLLexer()

    private struct Fence {
        var char: UInt16
        var length: Int
        var indent: Int
        var contentStart: Int
        var language: Language?
    }

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var ls = start
        var fence: Fence? = nil
        var prevBlank = true
        var inList = false
        var prevParagraph = false

        // YAML front matter.
        if start == 0, src.matches(u16("---"), at: 0), src.lineEnd(from: 0) == 3 {
            var p = src.nextLineStart(from: 0)
            while p < end {
                let le = src.lineEnd(from: p)
                if (le - p == 3) && (src.matches(u16("---"), at: p) || src.matches(u16("..."), at: p)) {
                    sink.emit(0, 3, .rule)
                    yaml.lex(src.limited(to: p), from: src.nextLineStart(from: 0), sink: sink)
                    sink.emit(p, le, .rule)
                    ls = src.nextLineStart(from: p)
                    break
                }
                p = src.nextLineStart(from: p)
            }
        }

        while ls < end {
            let le = src.lineEnd(from: ls)
            let next = src.nextLineStart(from: ls)
            var indent = 0
            var p = ls
            while p < le {
                let c = src.buf[p]
                if c == C.space { indent += 1 } else if c == C.tab { indent += 4 - indent % 4 } else { break }
                p += 1
            }
            let blank = p == le

            // Inside a fenced code block.
            if var f = fence {
                if indent < 4, src[p] == f.char {
                    var q = p
                    while src[q] == f.char { q += 1 }
                    if q - p >= f.length && src.skipBlanks(from: q, to: le) == le {
                        emitFenceContent(src, f, upTo: ls, sink: sink)
                        sink.emit(p, le, .codeBlock)
                        fence = nil; prevBlank = false; prevParagraph = false
                        ls = next; continue
                    }
                }
                f.contentStart = min(f.contentStart, ls)
                fence = f
                ls = next; continue
            }

            if blank {
                prevBlank = true; prevParagraph = false
                ls = next; continue
            }

            // Indented code block.
            if indent >= 4 && prevBlank && !inList {
                sink.emit(p, le, .codeBlock)
                ls = next; continue
            }
            if indent == 0 && !isListStart(src, p, le) && !prevParagraph { inList = false }

            let c = src.buf[p]
            defer { prevBlank = false }

            // Fenced code start.
            if indent < 4 && (c == C.backtick || c == C.tilde) {
                var q = p
                while src[q] == c { q += 1 }
                let n = q - p
                if n >= 3 {
                    let info = src.string(src.skipBlanks(from: q, to: le), le).trimmingCharacters(in: .whitespaces)
                    if !(c == C.backtick && info.contains("`")) {
                        sink.emit(p, le, .codeBlock)
                        let lang = Language.fromFenceInfo(info.trimmingCharacters(in: CharacterSet(charactersIn: "{}.")))
                        fence = Fence(char: c, length: n, indent: indent, contentStart: next, language: lang)
                        prevParagraph = false
                        ls = next; continue
                    }
                }
            }

            // ATX heading.
            if indent < 4 && c == C.hash {
                var q = p
                while src[q] == C.hash { q += 1 }
                if q - p <= 6 && (q == le || isBlank(src[q])) {
                    sink.emit(p, le, .heading)
                    prevParagraph = false
                    ls = next; continue
                }
            }

            // Horizontal rule (before lists: `- - -`, `* * *`).
            if indent < 4 && (c == C.star || c == C.minus || c == C.underscore) && isThematicBreak(src, p, le, c) {
                // `---` right after a paragraph line is a setext underline, handled below via lookahead,
                // so reaching here means it is a real rule.
                sink.emit(p, le, .rule)
                prevParagraph = false
                ls = next; continue
            }

            // Blockquote.
            if indent < 4 && c == C.gt {
                var q = p
                while q < le && (src.buf[q] == C.gt || isBlank(src.buf[q])) { q += 1 }
                sink.emit(p, q, .quote)
                lexInline(src, q, le, fill: .quote, sink: sink)
                prevParagraph = false
                ls = next; continue
            }

            // List items.
            if let markerEnd = listMarkerEnd(src, p, le) {
                sink.emit(p, markerEnd, .listMarker)
                var q = src.skipBlanks(from: markerEnd, to: le)
                // Task box.
                if src[q] == C.lbracket, src[q + 2] == C.rbracket,
                   src[q + 1] == C.space || src[q + 1] == UInt16(120) || src[q + 1] == UInt16(88) {
                    sink.emit(q, q + 3, .listMarker)
                    q += 3
                }
                inList = true
                // A list item's content can itself be a heading etc.; keep it simple: inline.
                lexInline(src, q, le, fill: nil, sink: sink)
                prevParagraph = false
                ls = next; continue
            }

            // HTML comments / blocks.
            if indent < 4 && c == C.lt {
                if src.matches(Self.htmlCommentOpen, at: p) {
                    let e = src.find(Self.htmlCommentClose, from: p + 4).map { $0 + 3 } ?? end
                    sink.emit(p, e, .comment)
                    ls = src.nextLineStart(from: max(e - 1, p)); prevParagraph = false; continue
                }
                if isAlpha(src[p + 1]) || (src[p + 1] == C.slash && isAlpha(src[p + 2])) {
                    html.lex(src.limited(to: le), from: p, sink: sink)
                    prevParagraph = false
                    ls = next; continue
                }
            }

            // Link reference definition: [label]: url "title"
            if indent < 4 && c == C.lbracket, let close = closingBracket(src, p, le), src[close + 1] == C.colon {
                sink.emit(p, le, .link)
                prevParagraph = false
                ls = next; continue
            }

            // Table delimiter row.
            if isTableDelimiterRow(src, p, le) {
                sink.emit(p, le, .punctuation)
                prevParagraph = false
                ls = next; continue
            }

            // Paragraph line; setext heading if the next line is an underline.
            if next < end {
                let nle = src.lineEnd(from: next)
                let np = src.skipBlanks(from: next, to: nle)
                let u = src[np]
                if np - next < 4, u == C.eq || u == C.minus {
                    var q = np
                    while q < nle && src.buf[q] == u { q += 1 }
                    if src.skipBlanks(from: q, to: nle) == nle {
                        sink.emit(p, le, .heading)
                        sink.emit(np, nle, .heading)
                        prevParagraph = false
                        ls = src.nextLineStart(from: next); continue
                    }
                }
            }
            lexInline(src, p, le, fill: nil, sink: sink)
            prevParagraph = true
            ls = next
        }

        if let f = fence { emitFenceContent(src, f, upTo: end, sink: sink) }
    }

    private func emitFenceContent(_ src: Source, _ f: Fence, upTo stop: Int, sink: TokenSink) {
        guard stop > f.contentStart else { return }
        if let lang = f.language, lang != .markdown, lang != .plainText, let lexer = Lexers.lexer(for: lang) {
            lexer.lex(src.limited(to: stop), from: f.contentStart, sink: sink)
        } else {
            // Trim the trailing newline so the token ends at the last content character.
            var e = stop
            while e > f.contentStart && isNewline(src.buf[e - 1]) { e -= 1 }
            sink.emit(f.contentStart, e, .codeBlock)
        }
    }

    private func isListStart(_ src: Source, _ p: Int, _ le: Int) -> Bool { listMarkerEnd(src, p, le) != nil }

    /// End of a list marker (`-`, `*`, `+`, `1.`, `1)`) when followed by a space or EOL.
    private func listMarkerEnd(_ src: Source, _ p: Int, _ le: Int) -> Int? {
        let c = src[p]
        if c == C.minus || c == C.star || c == C.plus {
            return (p + 1 == le || isBlank(src[p + 1])) ? p + 1 : nil
        }
        if isDigit(c) {
            var q = p
            while isDigit(src[q]) && q - p < 9 { q += 1 }
            if (src[q] == C.dot || src[q] == C.rparen) && (q + 1 == le || isBlank(src[q + 1])) { return q + 1 }
        }
        return nil
    }

    private func isThematicBreak(_ src: Source, _ p: Int, _ le: Int, _ ch: UInt16) -> Bool {
        var count = 0
        for k in p..<le {
            let c = src.buf[k]
            if c == ch { count += 1 } else if !isBlank(c) { return false }
        }
        return count >= 3
    }

    private func isTableDelimiterRow(_ src: Source, _ p: Int, _ le: Int) -> Bool {
        var hasPipe = false, hasDash = false
        for k in p..<le {
            let c = src.buf[k]
            if c == C.pipe { hasPipe = true }
            else if c == C.minus { hasDash = true }
            else if c != C.colon && !isBlank(c) { return false }
        }
        return hasPipe && hasDash
    }

    /// Matching `]` on the same line, honoring escapes and nesting.
    private func closingBracket(_ src: Source, _ p: Int, _ le: Int) -> Int? {
        var depth = 0
        var k = p
        while k < le {
            let c = src.buf[k]
            if c == C.backslash { k += 2; continue }
            if c == C.backtick {
                // Skip code spans inside link text.
                var n = k
                while src[n] == C.backtick { n += 1 }
                if let close = findBacktickRun(src, n, le, length: n - k) { k = close + (n - k); continue }
                k = n; continue
            }
            if c == C.lbracket { depth += 1 }
            else if c == C.rbracket { depth -= 1; if depth == 0 { return k } }
            k += 1
        }
        return nil
    }

    private func closingParen(_ src: Source, _ p: Int, _ le: Int) -> Int? {
        var depth = 0
        var k = p
        while k < le {
            let c = src.buf[k]
            if c == C.backslash { k += 2; continue }
            if c == C.lparen { depth += 1 }
            else if c == C.rparen { depth -= 1; if depth == 0 { return k } }
            k += 1
        }
        return nil
    }

    private func findBacktickRun(_ src: Source, _ from: Int, _ le: Int, length: Int) -> Int? {
        var k = from
        while k < le {
            if src.buf[k] == C.backtick {
                var n = k
                while n < le && src.buf[n] == C.backtick { n += 1 }
                if n - k == length { return k }
                k = n; continue
            }
            k += 1
        }
        return nil
    }

    // MARK: - Inline

    /// Inline markup in `[a, b)`. Gaps are filled with `fill` (e.g. `.quote`) when non-nil.
    func lexInline(_ src: Source, _ a: Int, _ b: Int, fill: TokenKind?, sink: TokenSink) {
        var i = a
        var gap = a
        @inline(__always) func token(_ s: Int, _ e: Int, _ kind: TokenKind) {
            sink.fill(gap, s, fill)
            sink.emit(s, e, kind)
            gap = e
        }
        while i < b {
            let c = src.buf[i]
            switch c {
            case C.backslash:
                i += isASCIIPunctuation(src[i + 1]) ? 2 : 1

            case C.backtick:
                var n = i
                while n < b && src.buf[n] == C.backtick { n += 1 }
                if let close = findBacktickRun(src, n, b, length: n - i) {
                    token(i, close + (n - i), .codeSpan); i = close + (n - i)
                } else { i = n }

            case C.bang where src[i + 1] == C.lbracket, C.lbracket:
                let open = c == C.bang ? i + 1 : i
                if let close = closingBracket(src, open, b) {
                    let after = close + 1
                    if src[after] == C.lparen, let cp = closingParen(src, after, b) {
                        token(i, cp + 1, .link); i = cp + 1; continue
                    }
                    if src[after] == C.lbracket, let cb = closingBracket(src, after, b) {
                        token(i, cb + 1, .link); i = cb + 1; continue
                    }
                    // Footnote refs [^1] and shortcut references are left plain unless footnotes.
                    if src[open + 1] == C.caret { token(i, after, .link); i = after; continue }
                }
                i += 1

            case C.lt:
                // Autolink <scheme:...> or <a@b>, inline HTML tag, or comment.
                if src.matches(Self.htmlCommentOpen, at: i), let e = src.limited(to: b).find(Self.htmlCommentClose, from: i + 4) {
                    token(i, e + 3, .comment); i = e + 3; continue
                }
                var k = i + 1
                while k < b && src.buf[k] != C.gt && !isSpace(src.buf[k]) && src.buf[k] != C.lt { k += 1 }
                if k < b && src.buf[k] == C.gt && k > i + 1 {
                    let inner = src.string(i + 1, k)
                    if inner.contains(":") || inner.contains("@") {
                        token(i, k + 1, .link); i = k + 1; continue
                    }
                }
                if isAlpha(src[i + 1]) || (src[i + 1] == C.slash && isAlpha(src[i + 2])) {
                    var e = i + 1
                    var q: UInt16 = 0
                    while e < b {
                        let d = src.buf[e]
                        if q != 0 { if d == q { q = 0 } }
                        else if d == C.dquote || d == C.squote { q = d }
                        else if d == C.gt { break }
                        e += 1
                    }
                    if e < b {
                        sink.fill(gap, i, fill)
                        html.lex(src.limited(to: e + 1), from: i, sink: sink)
                        gap = e + 1; i = e + 1; continue
                    }
                }
                i += 1

            case C.star, C.underscore, C.tilde:
                var n = i
                while n < b && src.buf[n] == c { n += 1 }
                let run = n - i
                if c == C.tilde && run != 2 { i = n; continue }
                // Left-flanking: next char not whitespace; `_` must not be intraword.
                let nextC = src[n]
                if n >= b || isSpace(nextC) || (c == C.underscore && i > a && isAlnum(src.buf[i - 1])) { i = n; continue }
                if let close = findCloser(src, n, b, char: c, length: min(run, 3)) {
                    let len = min(run, 3)
                    let kind: TokenKind = c == C.tilde ? .emphasis : (len >= 2 ? .strong : .emphasis)
                    token(i, close + len, kind); i = close + len
                } else { i = n }

            case C.pipe:
                token(i, i + 1, .punctuation); i += 1

            case UInt16(104), UInt16(119): // h, w: bare URLs
                if (i == a || !isAlnum(src.buf[i - 1])) && (src.matches(Self.https, at: i) || src.matches(Self.http, at: i) || src.matches(Self.www, at: i)) {
                    var e = i
                    while e < b && !isSpace(src.buf[e]) && src.buf[e] != C.lt { e += 1 }
                    // Trailing punctuation is not part of the URL.
                    while e > i, [C.dot, C.comma, C.colon, C.semicolon, C.bang, C.question, C.rparen, C.squote, C.dquote, C.star, C.underscore].contains(src.buf[e - 1]) { e -= 1 }
                    token(i, e, .link); i = e
                } else { i += 1 }

            default:
                i += 1
            }
        }
        sink.fill(gap, b, fill)
    }

    /// Finds a closing delimiter run of exactly `length` chars (not preceded by whitespace).
    private func findCloser(_ src: Source, _ from: Int, _ b: Int, char: UInt16, length: Int) -> Int? {
        var k = from
        while k < b {
            let c = src.buf[k]
            if c == C.backslash { k += 2; continue }
            if c == C.backtick {
                var n = k
                while n < b && src.buf[n] == C.backtick { n += 1 }
                if let close = findBacktickRun(src, n, b, length: n - k) { k = close + (n - k) } else { k = n }
                continue
            }
            if c == char {
                var n = k
                while n < b && src.buf[n] == char { n += 1 }
                let run = n - k
                if run >= length && !isSpace(src.buf[k - 1]) {
                    // `_` closer must not be followed by an alphanumeric (intraword).
                    if char == C.underscore && isAlnum(src[k + length]) { k = n; continue }
                    return k + (run - length)
                }
                k = n; continue
            }
            k += 1
        }
        return nil
    }
}
