import Foundation
import AideCore

/// HTML and XML: tags, attributes, attribute values, comments, CDATA, doctype /
/// processing instructions, entities. In HTML, `<script>` and `<style>` bodies are
/// highlighted as JavaScript and CSS.
final class MarkupLexer: Lexer, @unchecked Sendable {
    let isHTML: Bool
    init(isHTML: Bool) { self.isHTML = isHTML }

    private static let commentOpen = u16("<!--"), commentClose = u16("-->")
    private static let cdataOpen = u16("<![CDATA["), cdataClose = u16("]]>")
    private static let piClose = u16("?>")
    private static let scriptClose = u16("</script"), styleClose = u16("</style")

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var i = start
        while i < end {
            let c = src.buf[i]
            if c == C.lt {
                if src.matches(Self.commentOpen, at: i) {
                    let e = src.find(Self.commentClose, from: i + 4).map { $0 + 3 } ?? end
                    sink.emit(i, e, .comment); i = e; continue
                }
                if src.matches(Self.cdataOpen, at: i) {
                    let e = src.find(Self.cdataClose, from: i + 9).map { $0 + 3 } ?? end
                    sink.emit(i, e, .string); i = e; continue
                }
                if src[i + 1] == C.question {
                    let e = src.find(Self.piClose, from: i + 2).map { $0 + 2 } ?? end
                    sink.emit(i, e, .preprocessor); i = e; continue
                }
                if src[i + 1] == C.bang {
                    var e = i + 2
                    while e < end && src.buf[e] != C.gt { e += 1 }
                    e = min(e + 1, end)
                    sink.emit(i, e, .preprocessor); i = e; continue
                }
                let closing = src[i + 1] == C.slash
                let nameStart = closing ? i + 2 : i + 1
                if isAlpha(src[nameStart]) || src[nameStart] == C.underscore || src[nameStart] >= 128 {
                    i = lexTag(src, i, nameStart: nameStart, closing: closing, sink: sink)
                    continue
                }
                i += 1; continue
            }
            if c == C.amp {
                if let e = scanEntity(src, i) { sink.emit(i, e, .constant); i = e; continue }
                i += 1; continue
            }
            // Fast-forward through text content.
            i += 1
            while i < end {
                let d = src.buf[i]
                if d == C.lt || d == C.amp { break }
                i += 1
            }
        }
    }

    private func isNameChar(_ c: UInt16) -> Bool {
        isIdent(c) || c == C.minus || c == C.colon || c == C.dot
    }

    /// Lexes a start or end tag beginning at `i` (`<`). Returns the index after it (and
    /// after any embedded script/style body).
    private func lexTag(_ src: Source, _ i: Int, nameStart: Int, closing: Bool, sink: TokenSink) -> Int {
        let end = src.end
        sink.emit(i, nameStart, .punctuation)
        var j = nameStart
        while j < end && isNameChar(src.buf[j]) { j += 1 }
        sink.emit(nameStart, j, .tag)
        let tagName = isHTML ? src.string(nameStart, j).lowercased() : ""
        var selfClosing = false
        while j < end {
            let c = src.buf[j]
            if isSpace(c) { j += 1; continue }
            if c == C.gt { sink.emit(j, j + 1, .punctuation); j += 1; break }
            if c == C.slash && src[j + 1] == C.gt { sink.emit(j, j + 2, .punctuation); j += 2; selfClosing = true; break }
            if c == C.lt { break }   // malformed: a new tag starts
            if c == C.eq {
                sink.emit(j, j + 1, .operator); j += 1
                j = src.skipWhitespace(from: j)
                let q = src[j]
                if q == C.dquote || q == C.squote {
                    var k = j + 1
                    while k < end && src.buf[k] != q { k += 1 }
                    k = min(k + 1, end)
                    sink.emit(j, k, .string); j = k
                } else {
                    var k = j
                    while k < end, !isSpace(src.buf[k]), src.buf[k] != C.gt { k += 1 }
                    if k > j && src.buf[k - 1] == C.slash && src[k] == C.gt { k -= 1 }
                    sink.emit(j, k, .string); j = k
                }
                continue
            }
            if isNameChar(c) || c == C.at || c == C.colon {
                var k = j + 1
                while k < end, isNameChar(src.buf[k]) || src.buf[k] == C.at { k += 1 }
                sink.emit(j, k, .attribute); j = k; continue
            }
            j += 1
        }
        // Embedded languages.
        if isHTML && !closing && !selfClosing && (tagName == "script" || tagName == "style") {
            let closeLit = tagName == "script" ? Self.scriptClose : Self.styleClose
            let bodyEnd = src.findCI(closeLit, from: j) ?? end
            let lexer: Lexer? = tagName == "script" ? Lexers.lexer(for: .javascript) : Lexers.lexer(for: .css)
            if let lexer, bodyEnd > j { lexer.lex(src.limited(to: bodyEnd), from: j, sink: sink) }
            return bodyEnd
        }
        return j
    }

    /// `&name;`, `&#123;`, `&#x1F;`.
    private func scanEntity(_ src: Source, _ i: Int) -> Int? {
        var j = i + 1
        if src[j] == C.hash {
            j += 1
            let hex = lowerASCII(src[j]) == UInt16(120)
            if hex { j += 1 }
            let s = j
            while hex ? isHexDigit(src[j]) : isDigit(src[j]) { j += 1 }
            if j == s { return nil }
        } else {
            let s = j
            while isAlnum(src[j]) && j - s < 32 { j += 1 }
            if j == s { return nil }
        }
        return src[j] == C.semicolon ? j + 1 : nil
    }
}

/// CSS (also good enough for SCSS/Less): selectors, properties, values, at-rules,
/// comments, strings, numbers with units, colors, functions, `!important`, variables.
final class CSSLexer: Lexer, @unchecked Sendable {
    private enum State { case selector, property, value, atRule }

    private static let important = u16("important")
    private static let url = u16("url(")

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var i = start
        var depth = 0
        var state = statementKind(src, start, depth: 0)

        while i < end {
            let c = src.buf[i]
            if isSpace(c) { i += 1; continue }

            // Comments.
            if c == C.slash && src[i + 1] == C.star {
                let e = src.find(u16("*/"), from: i + 2).map { $0 + 2 } ?? end
                sink.emit(i, e, .comment); i = e; continue
            }
            if c == C.slash && src[i + 1] == C.slash && (i == 0 || isSpace(src[i - 1]) || src[i - 1] == C.semicolon || src[i - 1] == C.lbrace || src[i - 1] == C.rbrace) {
                let e = src.lineEnd(from: i)
                sink.emit(i, e, .comment); i = e; continue
            }
            // Strings.
            if c == C.dquote || c == C.squote {
                var j = i + 1
                while j < end {
                    let d = src.buf[j]
                    if d == C.backslash { j += 2; continue }
                    if d == c { j += 1; break }
                    if isNewline(d) { break }
                    j += 1
                }
                j = min(j, end)
                sink.emit(i, j, .string); i = j; continue
            }
            // Structure.
            if c == C.lbrace {
                sink.emit(i, i + 1, .punctuation); depth += 1; i += 1
                state = statementKind(src, i, depth: depth); continue
            }
            if c == C.rbrace {
                sink.emit(i, i + 1, .punctuation); depth = max(0, depth - 1); i += 1
                state = statementKind(src, i, depth: depth); continue
            }
            if c == C.semicolon {
                sink.emit(i, i + 1, .punctuation); i += 1
                state = statementKind(src, i, depth: depth); continue
            }
            // At-rules.
            if c == C.at && isIdentStart(src[i + 1]) {
                let e = identEnd(src, i + 1)
                sink.emit(i, e, .keyword); i = e
                if state != .value { state = .atRule }
                continue
            }
            // SCSS variables.
            if c == C.dollar && isIdentStart(src[i + 1]) {
                let e = identEnd(src, i + 1)
                sink.emit(i, e, .variable); i = e; continue
            }

            switch state {
            case .selector:
                if c == C.dot || c == C.hash, isIdentStart(src[i + 1]) || src[i + 1] == C.minus {
                    let e = identEnd(src, i + 1)
                    sink.emit(i, e, .attribute); i = e; continue
                }
                if c == C.colon {
                    var j = i + 1
                    if src[j] == C.colon { j += 1 }
                    if isIdentStart(src[j]) || src[j] == C.minus {
                        let e = identEnd(src, j)
                        sink.emit(i, e, .keyword); i = e; continue
                    }
                    sink.emit(i, j, .punctuation); i = j; continue
                }
                if c == C.lbracket {
                    // Attribute selector [name="value"].
                    sink.emit(i, i + 1, .punctuation)
                    var j = i + 1
                    let le = src.lineEnd(from: j)
                    let nameStart = j
                    while j < le && (isIdent(src.buf[j]) || src.buf[j] == C.minus) { j += 1 }
                    sink.emit(nameStart, j, .attribute)
                    i = j; continue
                }
                if isIdentStart(c) || c == C.minus && isIdentStart(src[i + 1]) {
                    let e = identEnd(src, i)
                    sink.emit(i, e, .tag); i = e; continue
                }
                if isDigit(c) { let e = scanCSSNumber(src, i); sink.emit(i, e, .number); i = e; continue }
                if c == C.gt || c == C.plus || c == C.tilde || c == C.star || c == C.amp || c == C.eq || c == C.pipe || c == C.caret {
                    sink.emit(i, i + 1, .operator); i += 1; continue
                }
                if c == C.comma || c == C.lparen || c == C.rparen || c == C.rbracket {
                    sink.emit(i, i + 1, .punctuation); i += 1; continue
                }
                i += 1

            case .property:
                if isIdentStart(c) || c == C.minus || c == C.star /* IE hacks */ {
                    let e = identEnd(src, i)
                    sink.emit(i, e, src[i] == C.minus && src[i + 1] == C.minus ? .variable : .property)
                    i = e; continue
                }
                if c == C.colon {
                    sink.emit(i, i + 1, .punctuation); i += 1; state = .value; continue
                }
                i += 1

            case .value, .atRule:
                if isDigit(c) || (c == C.dot || c == C.minus || c == C.plus) && isDigit(src[i + 1]) {
                    let e = scanCSSNumber(src, i)
                    sink.emit(i, e, .number); i = e; continue
                }
                if c == C.hash && isHexDigit(src[i + 1]) {
                    var e = i + 1
                    while isAlnum(src[e]) { e += 1 }
                    sink.emit(i, e, .number); i = e; continue
                }
                if c == C.bang && src.matchesCI(Self.important, at: src.skipBlanks(from: i + 1)) {
                    let e = src.skipBlanks(from: i + 1) + Self.important.count
                    sink.emit(i, e, .keyword); i = e; continue
                }
                if src.matchesCI(Self.url, at: i) {
                    sink.emit(i, i + 3, .function); sink.emit(i + 3, i + 4, .punctuation)
                    var j = i + 4
                    while j < end && src.buf[j] != C.rparen && !isNewline(src.buf[j]) { j += 1 }
                    sink.emit(i + 4, j, .string)
                    if src[j] == C.rparen { sink.emit(j, j + 1, .punctuation); j += 1 }
                    i = j; continue
                }
                if isIdentStart(c) || c == C.minus && (isIdentStart(src[i + 1]) || src[i + 1] == C.minus) {
                    let e = identEnd(src, i)
                    let kind: TokenKind
                    if src[e] == C.lparen { kind = .function }
                    else if c == C.minus && src[i + 1] == C.minus { kind = .variable }
                    else if state == .atRule { kind = .attribute }
                    else { kind = .constant }
                    sink.emit(i, e, kind); i = e; continue
                }
                if c == C.colon && state == .atRule {
                    sink.emit(i, i + 1, .punctuation); i += 1; continue
                }
                if isOperatorChar(c) { sink.emit(i, i + 1, .operator); i += 1; continue }
                if isPunctChar(c) { sink.emit(i, i + 1, .punctuation); i += 1; continue }
                i += 1
            }
        }
    }

    /// End of a CSS identifier starting at `i`; always consumes at least one character so
    /// callers make progress even on stray characters (e.g. `*` hacks).
    private func identEnd(_ src: Source, _ i: Int) -> Int {
        var j = i + 1
        while j < src.end {
            let c = src.buf[j]
            if isIdent(c) || c == C.minus { j += 1 }
            else if c == C.backslash { j += 2 }
            else { break }
        }
        return min(j, src.end)
    }

    private func scanCSSNumber(_ src: Source, _ i: Int) -> Int {
        var j = i
        if src[j] == C.plus || src[j] == C.minus { j += 1 }
        while isDigit(src[j]) { j += 1 }
        if src[j] == C.dot && isDigit(src[j + 1]) { j += 1; while isDigit(src[j]) { j += 1 } }
        if lowerASCII(src[j]) == UInt16(101) /* e */, isDigit(src[j + 1]) { j += 1; while isDigit(src[j]) { j += 1 } }
        if src[j] == C.percent { return j + 1 }
        while isAlpha(src[j]) { j += 1 }   // unit
        return j
    }

    /// Decides what the statement starting at `i` is by looking for the first of
    /// `{` (selector / at-rule block) vs `;` / `}` (declaration).
    private func statementKind(_ src: Source, _ i: Int, depth: Int) -> State {
        let j = src.skipWhitespace(from: i)
        if src[j] == C.at { return .atRule }
        var k = j
        var parens = 0
        while k < src.end {
            let c = src.buf[k]
            switch c {
            case C.lparen: parens += 1
            case C.rparen: parens = max(0, parens - 1)
            case C.lbrace:
                // `#{…}` interpolation (SCSS) is not a block.
                if k > 0 && src.buf[k - 1] == C.hash { break }
                return .selector
            case C.semicolon where parens == 0: return depth > 0 || isDeclarationLike(src, j) ? .property : .selector
            case C.rbrace: return depth > 0 ? .property : .selector
            case C.dquote, C.squote:
                var m = k + 1
                while m < src.end && src.buf[m] != c && !isNewline(src.buf[m]) { m += 1 }
                k = m
            case C.slash where src[k + 1] == C.star:
                k = (src.find(u16("*/"), from: k + 2) ?? src.end) + 1
            default: break
            }
            k += 1
        }
        return depth > 0 ? .property : .selector
    }

    private func isDeclarationLike(_ src: Source, _ i: Int) -> Bool {
        // Top-level `$var: value;` / `--x: y;`
        src[i] == C.dollar || (src[i] == C.minus && src[i + 1] == C.minus)
    }
}
