import Foundation
import AideCore

/// JSON (with JSONC comments): object keys are `property`, string values `string`.
final class JSONLexer: Lexer, @unchecked Sendable {
    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var i = start
        while i < end {
            let c = src.buf[i]
            if isSpace(c) { i += 1; continue }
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
                let after = src.skipWhitespace(from: j)
                sink.emit(i, j, src[after] == C.colon ? .property : .string)
                i = j; continue
            }
            if c == C.slash && src[i + 1] == C.slash {
                let e = src.lineEnd(from: i); sink.emit(i, e, .comment); i = e; continue
            }
            if c == C.slash && src[i + 1] == C.star {
                let e = src.find(u16("*/"), from: i + 2).map { $0 + 2 } ?? end
                sink.emit(i, e, .comment); i = e; continue
            }
            if isDigit(c) || (c == C.minus && isDigit(src[i + 1])) {
                let e = src.scanNumber(from: c == C.minus ? i + 1 : i)
                sink.emit(i, e, .number); i = e; continue
            }
            if isAlpha(c) {
                var e = i
                while isAlnum(src[e]) { e += 1 }
                let w = src.string(i, e)
                if w == "true" || w == "false" || w == "null" { sink.emit(i, e, .constant) }
                else if src[src.skipWhitespace(from: e)] == C.colon { sink.emit(i, e, .property) }  // JSON5 bare keys
                i = e; continue
            }
            if c == C.lbrace || c == C.rbrace || c == C.lbracket || c == C.rbracket || c == C.comma || c == C.colon {
                sink.emit(i, i + 1, .punctuation)
            }
            i += 1
        }
    }
}

/// YAML: keys, comments, strings (quoted and plain scalars), numbers, booleans/null,
/// anchors/aliases, tags, block scalars, list markers, document markers, flow collections.
final class YAMLLexer: Lexer, @unchecked Sendable {
    private static let constants: Set<String> = ["true", "false", "yes", "no", "on", "off", "null", "~", "y", "n", ".inf", "-.inf", ".nan"]

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var ls = start
        var blockScalarIndent: Int? = nil   // indent of the line that introduced a block scalar
        var flowDepth = 0

        while ls < end {
            let le = src.lineEnd(from: ls)
            let next = src.nextLineStart(from: ls)
            var p = src.skipBlanks(from: ls, to: le)
            let indent = p - ls

            if let bi = blockScalarIndent {
                if p == le || indent > bi {
                    sink.emit(p, le, .string); ls = next; continue
                }
                blockScalarIndent = nil
            }
            if p == le { ls = next; continue }

            if flowDepth > 0 {
                flowDepth = lexFlow(src, p, le, depth: flowDepth, sink: sink)
                ls = next; continue
            }

            // Document markers / directives.
            if indent == 0 {
                if (src.matches(u16("---"), at: p) || src.matches(u16("..."), at: p)) && (p + 3 == le || isBlank(src[p + 3])) {
                    sink.emit(p, p + 3, .keyword); p = src.skipBlanks(from: p + 3, to: le)
                } else if src[p] == C.percent {
                    sink.emit(p, le, .preprocessor); ls = next; continue
                }
            }
            if src[p] == C.hash { sink.emit(p, le, .comment); ls = next; continue }

            // Sequence markers (possibly several: `- - a`).
            var keyIndent = indent
            while src[p] == C.minus && (p + 1 == le || isBlank(src[p + 1])) {
                sink.emit(p, p + 1, .operator)
                p = src.skipBlanks(from: p + 1, to: le)
                keyIndent = p - ls
            }
            if src[p] == C.question && (p + 1 == le || isBlank(src[p + 1])) {
                sink.emit(p, p + 1, .operator); p = src.skipBlanks(from: p + 1, to: le)
            }

            // Key.
            if let (keyEnd, colon) = scanKey(src, p, le) {
                sink.emit(p, keyEnd, .property)
                sink.emit(colon, colon + 1, .punctuation)
                p = src.skipBlanks(from: colon + 1, to: le)
            }
            let r = lexValue(src, p, le, sink: sink)
            if r.blockScalar { blockScalarIndent = keyIndent }
            flowDepth = r.flowDepth
            if r.multilineEnd > le {
                ls = src.nextLineStart(from: r.multilineEnd)
                continue
            }
            ls = next
        }
    }

    /// Detects `key:` (followed by space or EOL). Returns key end and colon index.
    private func scanKey(_ src: Source, _ p: Int, _ le: Int) -> (Int, Int)? {
        let c = src[p]
        if c == C.dquote || c == C.squote {
            var j = p + 1
            while j < le {
                let d = src.buf[j]
                if d == C.backslash && c == C.dquote { j += 2; continue }
                if d == c { break }
                j += 1
            }
            guard j < le else { return nil }
            let keyEnd = j + 1
            let k = src.skipBlanks(from: keyEnd, to: le)
            if src[k] == C.colon && (k + 1 == le || isBlank(src[k + 1])) { return (keyEnd, k) }
            return nil
        }
        if c == C.lbracket || c == C.lbrace || c == C.hash || c == C.amp || c == C.star || c == C.bang || c == C.pipe || c == C.gt || c == C.at || c == C.backtick {
            return nil
        }
        var j = p
        while j < le {
            let d = src.buf[j]
            if d == C.colon && (j + 1 == le || isBlank(src.buf[j + 1])) {
                var ke = j
                while ke > p && isBlank(src.buf[ke - 1]) { ke -= 1 }
                return ke > p ? (ke, j) : nil
            }
            if d == C.hash && j > p && isBlank(src.buf[j - 1]) { return nil }
            j += 1
        }
        return nil
    }

    private struct ValueResult { var blockScalar = false; var flowDepth = 0; var multilineEnd = 0 }

    private func lexValue(_ src: Source, _ start: Int, _ le: Int, sink: TokenSink) -> ValueResult {
        var r = ValueResult()
        var p = start
        while p < le {
            let c = src.buf[p]
            if isBlank(c) { p += 1; continue }
            if c == C.hash && (p == start || isBlank(src.buf[p - 1])) { sink.emit(p, le, .comment); return r }
            if c == C.amp || c == C.star, isIdent(src[p + 1]) || src[p + 1] == C.minus {
                var e = p + 1
                while e < le && !isSpace(src.buf[e]) && src.buf[e] != C.comma { e += 1 }
                sink.emit(p, e, .variable); p = e; continue
            }
            if c == C.bang {
                var e = p + 1
                while e < le && !isSpace(src.buf[e]) { e += 1 }
                sink.emit(p, e, .type); p = e; continue
            }
            if c == C.pipe || c == C.gt {
                var e = p + 1
                while e < le, src.buf[e] == C.minus || src.buf[e] == C.plus || isDigit(src.buf[e]) { e += 1 }
                let after = src.skipBlanks(from: e, to: le)
                if after == le || src.buf[after] == C.hash {
                    sink.emit(p, e, .operator)
                    if after < le { sink.emit(after, le, .comment) }
                    r.blockScalar = true
                    return r
                }
            }
            if c == C.dquote || c == C.squote {
                // Quoted scalars may span lines.
                var j = p + 1
                while j < src.end {
                    let d = src.buf[j]
                    if d == C.backslash && c == C.dquote { j += 2; continue }
                    if d == c {
                        if c == C.squote && src[j + 1] == C.squote { j += 2; continue }
                        j += 1; break
                    }
                    j += 1
                }
                j = min(j, src.end)
                sink.emit(p, j, .string)
                if j > le { r.multilineEnd = j; return r }
                p = j; continue
            }
            if c == C.lbracket || c == C.lbrace {
                r.flowDepth = lexFlow(src, p, le, depth: 0, sink: sink)
                return r
            }
            // Plain scalar up to ` #` or EOL.
            var e = p
            while e < le {
                if src.buf[e] == C.hash && isBlank(src.buf[e - 1]) { break }
                e += 1
            }
            var te = e
            while te > p && isBlank(src.buf[te - 1]) { te -= 1 }
            sink.emit(p, te, classifyScalar(src, p, te))
            p = e
        }
        return r
    }

    private func classifyScalar(_ src: Source, _ a: Int, _ b: Int) -> TokenKind {
        if b - a <= 6 && Self.constants.contains(src.string(a, b).lowercased()) { return .constant }
        var j = a
        if src[j] == C.minus || src[j] == C.plus { j += 1 }
        if isDigit(src[j]) || (src[j] == C.dot && isDigit(src[j + 1])) {
            let e = src.scanNumber(from: j)
            if e == b { return .number }
            // Dates / times: digits with - : . T Z
            var k = j
            while k < b, isDigit(src.buf[k]) || [C.minus, C.colon, C.dot, C.plus, UInt16(84), UInt16(90), C.space].contains(src.buf[k]) { k += 1 }
            if k == b { return .number }
        }
        return .string
    }

    /// Lexes a flow collection segment on one line; returns remaining nesting depth.
    private func lexFlow(_ src: Source, _ start: Int, _ le: Int, depth startDepth: Int, sink: TokenSink) -> Int {
        var depth = startDepth
        var p = start
        while p < le {
            let c = src.buf[p]
            if isBlank(c) { p += 1; continue }
            if c == C.hash && (p == start || isBlank(src.buf[p - 1])) { sink.emit(p, le, .comment); return depth }
            if c == C.lbracket || c == C.lbrace { depth += 1; sink.emit(p, p + 1, .punctuation); p += 1; continue }
            if c == C.rbracket || c == C.rbrace { depth = max(0, depth - 1); sink.emit(p, p + 1, .punctuation); p += 1; continue }
            if c == C.comma || c == C.colon { sink.emit(p, p + 1, .punctuation); p += 1; continue }
            if c == C.dquote || c == C.squote {
                var j = p + 1
                while j < le && src.buf[j] != c { if src.buf[j] == C.backslash { j += 1 }; j += 1 }
                j = min(j + 1, le)
                let after = src.skipBlanks(from: j, to: le)
                sink.emit(p, j, src[after] == C.colon ? .property : .string); p = j; continue
            }
            var e = p
            while e < le {
                let d = src.buf[e]
                if d == C.comma || d == C.rbracket || d == C.rbrace || d == C.lbracket || d == C.lbrace { break }
                if d == C.colon && (e + 1 == le || isBlank(src.buf[e + 1]) || src.buf[e + 1] == C.comma) { break }
                e += 1
            }
            var te = e
            while te > p && isBlank(src.buf[te - 1]) { te -= 1 }
            let isKey = src[e] == C.colon
            sink.emit(p, te, isKey ? .property : classifyScalar(src, p, te))
            p = max(e, p + 1)
        }
        return depth
    }
}

/// TOML: tables, keys, strings (basic/literal/multi-line), numbers, dates, booleans, comments.
final class TOMLLexer: Lexer, @unchecked Sendable {
    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var i = start
        var expectKey = true      // at line start or after `{` / `,` in an inline table
        var braceDepth = 0
        var bracketDepth = 0
        while i < end {
            let c = src.buf[i]
            if isNewline(c) {
                i += 1
                if bracketDepth == 0 && braceDepth == 0 { expectKey = true }
                continue
            }
            if isBlank(c) { i += 1; continue }
            if c == C.hash { let e = src.lineEnd(from: i); sink.emit(i, e, .comment); i = e; continue }

            // Table headers.
            if c == C.lbracket && expectKey && braceDepth == 0 && bracketDepth == 0 && src.isAtLineStart(i) {
                let le = src.lineEnd(from: i)
                var j = i
                var close = -1
                while j < le {
                    if src.buf[j] == C.rbracket { close = j; if src[j + 1] == C.rbracket { close = j + 1 }; break }
                    j += 1
                }
                if close >= 0 {
                    sink.emit(i, close + 1, .type)
                    i = close + 1; expectKey = false; continue
                }
            }
            // Strings.
            if c == C.dquote || c == C.squote {
                let triple = src[i + 1] == c && src[i + 2] == c
                let e = scanString(src, i, quote: c, triple: triple)
                let after = src.skipBlanks(from: e)
                let isKey = expectKey && !triple && (src[after] == C.eq || src[after] == C.dot)
                sink.emit(i, e, isKey ? .property : .string)
                i = e; continue
            }
            if c == C.eq { sink.emit(i, i + 1, .operator); i += 1; expectKey = false; continue }
            if c == C.dot && expectKey { sink.emit(i, i + 1, .punctuation); i += 1; continue }
            if c == C.lbrace { braceDepth += 1; sink.emit(i, i + 1, .punctuation); i += 1; expectKey = true; continue }
            if c == C.rbrace { braceDepth = max(0, braceDepth - 1); sink.emit(i, i + 1, .punctuation); i += 1; continue }
            if c == C.lbracket { bracketDepth += 1; sink.emit(i, i + 1, .punctuation); i += 1; continue }
            if c == C.rbracket { bracketDepth = max(0, bracketDepth - 1); sink.emit(i, i + 1, .punctuation); i += 1; continue }
            if c == C.comma { sink.emit(i, i + 1, .punctuation); i += 1; if braceDepth > 0 && bracketDepth == 0 { expectKey = true }; continue }

            // Bare words: keys, numbers, dates, booleans.
            if isIdent(c) || c == C.minus || c == C.plus {
                var e = i
                while e < end {
                    let d = src.buf[e]
                    if isIdent(d) || d == C.minus || d == C.plus || (!expectKey && (d == C.dot || d == C.colon)) { e += 1 }
                    else if !expectKey && d == C.space && isDigit(src[e + 1]) && isDigit(src[e - 1]) { e += 1 } // "1979-05-27 07:32:00"
                    else { break }
                }
                if e == i { e = i + 1 }
                if expectKey {
                    sink.emit(i, e, .property)
                } else {
                    let w = src.string(i, e)
                    if w == "true" || w == "false" { sink.emit(i, e, .constant) }
                    else if w == "inf" || w == "+inf" || w == "-inf" || w == "nan" || w == "+nan" || w == "-nan" { sink.emit(i, e, .number) }
                    else if isDigit(src[i]) || (src[i] == C.minus || src[i] == C.plus) && isDigit(src[i + 1]) { sink.emit(i, e, .number) }
                }
                i = e; continue
            }
            i += 1
        }
    }

    private func scanString(_ src: Source, _ i: Int, quote: UInt16, triple: Bool) -> Int {
        let escapes = quote == C.dquote
        var j = i + (triple ? 3 : 1)
        while j < src.end {
            let d = src.buf[j]
            if escapes && d == C.backslash { j += 2; continue }
            if d == quote {
                if !triple { return j + 1 }
                if src[j + 1] == quote && src[j + 2] == quote {
                    var e = j + 3
                    while src[e] == quote && e - j < 5 { e += 1 }   // up to two extra quotes are content
                    return e
                }
            }
            if !triple && isNewline(d) { return j }
            j += 1
        }
        return src.end
    }
}
