import Foundation
import AideCore

/// How `${…}`-style interpolation inside a string literal is recognised.
enum Interpolation: Sendable {
    case none
    /// JavaScript/TypeScript template literals: `${ expr }`.
    case dollarBrace
    /// Swift: `\( expr )`.
    case backslashParen
    /// Ruby: `#{ expr }`.
    case hashBrace
    /// Kotlin: `$name` and `${ expr }`.
    case kotlin
}

/// A string literal form.
struct StringRule: Sendable {
    var open: [UInt16]
    var close: [UInt16]
    var escapes = true
    var multiline = false
    /// `''` inside `'…'` is an escaped quote (SQL, C# verbatim).
    var doubledCloseEscapes = false
    var interpolation: Interpolation = .none
    var kind: TokenKind = .string

    init(_ open: String, _ close: String? = nil, escapes: Bool = true, multiline: Bool = false,
         doubledCloseEscapes: Bool = false, interpolation: Interpolation = .none, kind: TokenKind = .string) {
        self.open = u16(open); self.close = u16(close ?? open)
        self.escapes = escapes; self.multiline = multiline
        self.doubledCloseEscapes = doubledCloseEscapes; self.interpolation = interpolation; self.kind = kind
    }
}

/// How `#` is treated when it is not a comment.
enum HashMode: Sendable {
    case none
    /// C family / C#: `#directive` at line start is preprocessor.
    case preprocessorAtLineStart
    /// Swift: `#if`, `#available`, `#selector` anywhere; `#"raw"#` strings.
    case swift
    /// Rust: `#[attr]` / `#![attr]`.
    case rustAttribute
}

/// Table describing a C-like language for `CodeLexer`.
struct CodeSpec: Sendable {
    var keywords: Set<String> = []
    var types: Set<String> = []
    var constants: Set<String> = []
    /// Identifiers coloured as functions even without a following `(`.
    var builtins: Set<String> = []
    /// Keywords after which the next identifier is a function name (`func`, `def`, `fn`).
    var functionDeclKeywords: Set<String> = []
    /// Keywords after which the next identifier is a type name (`class`, `struct`).
    var typeDeclKeywords: Set<String> = []
    /// Keyword lookup ignores ASCII case (SQL, PHP).
    var caseInsensitive = false

    var lineComments: [[UInt16]] = []
    var blockComment: (open: [UInt16], close: [UInt16])?
    var nestedBlockComments = false
    /// Ruby `=begin` … `=end`.
    var rubyBlockComments = false

    /// Ordered: longer delimiters (`"""`) must precede shorter ones (`"`).
    var strings: [StringRule] = []
    /// Identifier prefixes allowed directly before a quote (`r"…"`, `f'…'`, `L"…"`). Lowercase.
    var stringPrefixes: Set<String> = []
    /// A prefix containing one of these (lowercase) letters disables escapes (Python `r`).
    var rawPrefixLetters: Set<UInt16> = []
    /// C-style `'c'` character literals.
    var charLiterals = false
    /// Rust: `'a` lifetimes, `r#"…"#` raw strings, `name!` macros.
    var rust = false
    /// C++ `R"delim(…)delim"` raw strings.
    var cppRawStrings = false
    /// C# `@"verbatim"`, `$"interpolated"`.
    var csharpStrings = false

    var hashMode: HashMode = .none
    /// `@name` is an attribute / decorator / annotation.
    var atAttributes = false
    /// Objective-C: `@interface` etc. are keywords, `@"…"` is a string.
    var objcAt = false
    /// PHP `$var`.
    var dollarVariables = false
    /// Ruby `@ivar`, `@@cvar`, `$global`, `:symbol`, trailing `?`/`!` in identifiers.
    var ruby = false
    /// PHP `<?php` / `?>` tags.
    var phpTags = false
    /// `/regex/` literals where an expression may start (JS/TS/Ruby).
    var regexLiterals = false
    /// Capitalised identifiers are types; ALL_CAPS are constants.
    var capitalizedTypes = false
    /// ALL_CAPS identifiers are constants even without `capitalizedTypes`.
    var allCapsConstants = true
    /// Extra identifier characters (e.g. `$` in JavaScript).
    var identExtra: [UInt16] = []
}

/// Generic table-driven lexer for C-like languages (and Python, Ruby, SQL, …).
final class CodeLexer: Lexer, @unchecked Sendable {
    let spec: CodeSpec
    private let lowerKeywords: Set<String>
    private let lowerTypes: Set<String>
    private let lowerConstants: Set<String>

    init(_ spec: CodeSpec) {
        self.spec = spec
        lowerKeywords = Set(spec.keywords.map { $0.lowercased() })
        lowerTypes = Set(spec.types.map { $0.lowercased() })
        lowerConstants = Set(spec.constants.map { $0.lowercased() })
    }

    private enum Decl { case none, function, type }

    private static let phpOpen = u16("<?php"), phpOpenShort = u16("<?="), phpClose = u16("?>")
    private static let rubyBegin = u16("=begin"), rubyEnd = u16("=end")

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let spec = self.spec
        let end = src.end
        var i = start
        var regexAllowed = true
        var decl = Decl.none

        while i < end {
            let c = src.buf[i]

            // Whitespace.
            if isSpace(c) { i += 1; continue }

            // Line comments.
            if let lc = matchLineComment(src, i) {
                _ = lc
                let e = src.lineEnd(from: i)
                sink.emit(i, e, .comment); i = e; continue
            }
            // Block comments.
            if let bc = spec.blockComment, src.matches(bc.open, at: i) {
                i = scanBlockComment(src, i, bc.open, bc.close, sink: sink); continue
            }
            if spec.rubyBlockComments, c == C.eq, src.matches(Self.rubyBegin, at: i), src.isAtLineStart(i) {
                var j = src.nextLineStart(from: i)
                while j < end {
                    if src.matches(Self.rubyEnd, at: j) { j = src.lineEnd(from: j); break }
                    j = src.nextLineStart(from: j)
                }
                sink.emit(i, j, .comment); i = j; continue
            }

            // PHP open/close tags.
            if spec.phpTags, c == C.lt || c == C.question {
                if src.matchesCI(Self.phpOpen, at: i) { sink.emit(i, i + 5, .preprocessor); i += 5; continue }
                if src.matches(Self.phpOpenShort, at: i) { sink.emit(i, i + 3, .preprocessor); i += 3; continue }
                if src.matches(Self.phpClose, at: i) { sink.emit(i, i + 2, .preprocessor); i += 2; continue }
            }

            // Strings.
            if let rule = stringRule(src, i) {
                i = scanString(src, i, rule, escapes: rule.escapes, contentStart: i + rule.open.count, sink: sink)
                regexAllowed = false; decl = .none; continue
            }

            // Special prefixed string forms.
            if spec.csharpStrings, c == C.at || c == C.dollar {
                var j = i
                var verbatim = false
                while src[j] == C.at || src[j] == C.dollar { if src[j] == C.at { verbatim = true }; j += 1 }
                if j - i <= 2, src[j] == C.dquote, !src.matches(u16("\"\"\""), at: j) {
                    let rule = StringRule("\"", escapes: !verbatim, multiline: verbatim, doubledCloseEscapes: verbatim)
                    i = scanString(src, i, rule, escapes: !verbatim, contentStart: j + 1, sink: sink)
                    regexAllowed = false; continue
                }
            }

            if spec.charLiterals, c == C.squote {
                if let e = scanCharLiteral(src, i) {
                    sink.emit(i, e, .string); i = e; regexAllowed = false; continue
                }
            }

            if spec.rust, c == C.squote {
                // Lifetime `'a` vs char literal `'a'`.
                if isIdentStart(src[i + 1]) {
                    let e = src.identEnd(from: i + 1)
                    if src[e] != C.squote {
                        sink.emit(i, e, .type); i = e; continue
                    }
                }
                if let e = scanCharLiteral(src, i) { sink.emit(i, e, .string); i = e; continue }
            }

            // `#` handling.
            if c == C.hash {
                switch spec.hashMode {
                case .preprocessorAtLineStart where src.isAtLineStart(i):
                    var j = src.skipBlanks(from: i + 1)
                    let wordStart = j
                    j = src.identEnd(from: j)
                    sink.emit(i, j, .preprocessor)
                    let directive = src.string(wordStart, j)
                    i = j
                    if directive == "include" || directive == "import" || directive == "include_next" {
                        let k = src.skipBlanks(from: i)
                        if src[k] == C.lt {
                            let le = src.lineEnd(from: k)
                            var m = k + 1
                            while m < le && src.buf[m] != C.gt { m += 1 }
                            if m < le { sink.emit(k, m + 1, .string); i = m + 1 }
                        }
                    }
                    continue
                case .swift:
                    if let e = scanHashRawString(src, i, sink: sink) { i = e; regexAllowed = false; continue }
                    if isIdentStart(src[i + 1]) {
                        let e = src.identEnd(from: i + 1)
                        sink.emit(i, e, .preprocessor); i = e; continue
                    }
                case .rustAttribute:
                    var j = i + 1
                    if src[j] == C.bang { j += 1 }
                    if src[j] == C.lbracket {
                        let close = matchingClose(src, j, open: C.lbracket, close: C.rbracket) ?? src.lineEnd(from: j) - 1
                        sink.emit(i, close + 1, .attribute); i = close + 1; continue
                    }
                default:
                    break
                }
            }

            // Numbers.
            if isDigit(c) || (c == C.dot && isDigit(src[i + 1]) && !isIdent(src[i - 1])) {
                let e = src.scanNumber(from: i)
                sink.emit(i, e, .number); i = e
                regexAllowed = false; decl = .none; continue
            }

            // `@` forms.
            if c == C.at {
                if spec.objcAt {
                    if src[i + 1] == C.dquote {
                        i = scanString(src, i, StringRule("\""), escapes: true, contentStart: i + 2, sink: sink); continue
                    }
                    if isIdentStart(src[i + 1]) {
                        let e = src.identEnd(from: i + 1)
                        sink.emit(i, e, .keyword); i = e; continue
                    }
                }
                if spec.ruby {
                    var j = i + 1
                    if src[j] == C.at { j += 1 }
                    if isIdentStart(src[j]) {
                        let e = src.identEnd(from: j)
                        sink.emit(i, e, .variable); i = e; regexAllowed = false; continue
                    }
                }
                if spec.atAttributes, isIdentStart(src[i + 1]) {
                    var e = src.identEnd(from: i + 1)
                    // Qualified annotations: @foo.Bar
                    while src[e] == C.dot && isIdentStart(src[e + 1]) { e = src.identEnd(from: e + 1) }
                    sink.emit(i, e, .attribute); i = e; continue
                }
            }

            // `$` variables (PHP, Ruby globals).
            if c == C.dollar, spec.dollarVariables || spec.ruby, isIdentStart(src[i + 1]) {
                let e = src.identEnd(from: i + 1)
                sink.emit(i, e, .variable); i = e; regexAllowed = false; decl = .none; continue
            }

            // Ruby symbols `:name` (not `::`, not `a ? b : c` with a space).
            if spec.ruby, c == C.colon, src[i - 1] != C.colon, !isIdent(src[i - 1]), isIdentStart(src[i + 1]) {
                var e = src.identEnd(from: i + 1)
                if src[e] == C.question || src[e] == C.bang || src[e] == C.eq && src[e + 1] != C.gt && src[e + 1] != C.eq { e += 1 }
                sink.emit(i, e, .constant); i = e; regexAllowed = false; continue
            }

            // Identifiers & keywords.
            if isIdentStart(c) || (!spec.identExtra.isEmpty && spec.identExtra.contains(c)) {
                var e = src.identEnd(from: i, extra: spec.identExtra)
                if spec.ruby, src[e] == C.question || src[e] == C.bang, src[e + 1] != C.eq { e += 1 }

                // Prefixed strings: r"…", f'…', b"…", L"…", u8"…", R"(…)".
                let next = src[e]
                if (next == C.dquote || next == C.squote), e - i <= 3, !spec.stringPrefixes.isEmpty {
                    let prefix = src.string(i, e).lowercased()
                    if spec.stringPrefixes.contains(prefix) {
                        if spec.cppRawStrings, prefix.hasSuffix("r"), next == C.dquote, let re = scanCppRaw(src, e) {
                            sink.emit(i, re, .string); i = re; regexAllowed = false; continue
                        }
                        if let rule = stringRule(src, e) {
                            let raw = prefix.utf16.contains { spec.rawPrefixLetters.contains($0) }
                            i = scanString(src, i, rule, escapes: rule.escapes && !raw, contentStart: e + rule.open.count, sink: sink)
                            regexAllowed = false; continue
                        }
                    }
                }
                // Rust raw strings and macros.
                if spec.rust {
                    let w = e - i
                    if (w == 1 && src.buf[i] == UInt16(114)) || (w == 2 && src.buf[i] == UInt16(98) && src.buf[i + 1] == UInt16(114)),
                       next == C.hash || next == C.dquote, let re = scanRustRaw(src, e) {
                        sink.emit(i, re, .string); i = re; continue
                    }
                    if w == 1, src.buf[i] == UInt16(98), next == C.dquote || next == C.squote {
                        if next == C.dquote {
                            i = scanString(src, i, StringRule("\""), escapes: true, contentStart: e + 1, sink: sink)
                        } else if let ce = scanCharLiteral(src, e) {
                            sink.emit(i, ce, .string); i = ce
                        } else { i = e }
                        continue
                    }
                    if next == C.bang, src[e + 1] != C.eq {
                        sink.emit(i, e + 1, .function); i = e + 1; regexAllowed = true; continue
                    }
                }

                let word = src.string(i, e)
                let key = spec.caseInsensitive ? word.lowercased() : word
                let kws = spec.caseInsensitive ? lowerKeywords : spec.keywords
                if kws.contains(key) && !(src[i - 1] == C.dot && !spec.caseInsensitive && decl == .none && !isKeywordAfterDot(word)) {
                    sink.emit(i, e, .keyword)
                    if spec.functionDeclKeywords.contains(key) { decl = .function }
                    else if spec.typeDeclKeywords.contains(key) { decl = .type }
                    else { decl = .none }
                    regexAllowed = true
                    i = e; continue
                }
                let kind: TokenKind?
                switch decl {
                case .function: kind = .function
                case .type: kind = .type
                case .none:
                    if (spec.caseInsensitive ? lowerConstants : spec.constants).contains(key) {
                        kind = .constant
                    } else if (spec.caseInsensitive ? lowerTypes : spec.types).contains(key) {
                        kind = .type
                    } else if next == C.lparen {
                        kind = .function
                    } else if spec.builtins.contains(key) {
                        kind = .function
                    } else if isAllCaps(src, i, e) && (spec.allCapsConstants || spec.capitalizedTypes) {
                        kind = .constant
                    } else if spec.capitalizedTypes && isUpper(src.buf[i]) {
                        kind = .type
                    } else {
                        kind = nil
                    }
                }
                if let kind { sink.emit(i, e, kind) }
                decl = .none
                regexAllowed = false
                i = e; continue
            }

            // Regex literals.
            if spec.regexLiterals, c == C.slash, regexAllowed, let e = scanRegex(src, i) {
                sink.emit(i, e, .regex); i = e; regexAllowed = false; continue
            }

            // Operators and punctuation.
            if isOperatorChar(c) || c == C.at || c == C.hash || c == C.dollar {
                var j = i + 1
                while j < end, isOperatorChar(src.buf[j]),
                      !(src.buf[j] == C.slash && (src[j + 1] == C.slash || src[j + 1] == C.star)) { j += 1 }
                sink.emit(i, j, .operator)
                i = j; regexAllowed = true; decl = .none; continue
            }
            if isPunctChar(c) {
                sink.emit(i, i + 1, .punctuation)
                regexAllowed = !(c == C.rparen || c == C.rbracket || c == C.rbrace)
                if c != C.dot { decl = .none }
                i += 1; continue
            }
            i += 1
        }
    }

    // MARK: - Helpers

    private func isKeywordAfterDot(_ word: String) -> Bool {
        // `.self`, `.init`, `.Type` stay keywords after a dot in Swift.
        word == "self" || word == "init" || word == "Type" || word == "Protocol"
    }

    private func isAllCaps(_ src: Source, _ a: Int, _ b: Int) -> Bool {
        guard b - a >= 2 else { return false }
        var hasLetter = false
        for k in a..<b {
            let c = src.buf[k]
            if isLower(c) || c >= 128 { return false }
            if isUpper(c) { hasLetter = true }
        }
        return hasLetter
    }

    @inline(__always) private func matchLineComment(_ src: Source, _ i: Int) -> [UInt16]? {
        let c = src.buf[i]
        for lc in spec.lineComments where lc[0] == c && src.matches(lc, at: i) {
            // `#` comments must not swallow Ruby's `#{` outside strings — harmless; but in
            // Swift-like languages `#` is never a comment, so specs don't list it there.
            return lc
        }
        return nil
    }

    @inline(__always) private func stringRule(_ src: Source, _ i: Int) -> StringRule? {
        let c = src.buf[i]
        for rule in spec.strings where rule.open[0] == c && src.matches(rule.open, at: i) { return rule }
        return nil
    }

    private func scanBlockComment(_ src: Source, _ i: Int, _ open: [UInt16], _ close: [UInt16], sink: TokenSink) -> Int {
        var depth = 1
        var j = i + open.count
        while j < src.end {
            if src.matches(close, at: j) {
                depth -= 1; j += close.count
                if depth == 0 || !spec.nestedBlockComments { break }
                continue
            }
            if spec.nestedBlockComments && src.matches(open, at: j) { depth += 1; j += open.count; continue }
            j += 1
        }
        let e = min(j, src.end)
        sink.emit(i, e, .comment)
        return e
    }

    /// Scans a string literal. `start` is where the token begins (including any prefix),
    /// `contentStart` just after the opening delimiter. Interpolated expressions are
    /// re-lexed with this lexer; the surrounding literal segments are emitted as strings.
    func scanString(_ src: Source, _ start: Int, _ rule: StringRule, escapes: Bool, contentStart: Int, sink: TokenSink) -> Int {
        let end = src.end
        var j = contentStart
        var segStart = start
        let close = rule.close
        let close0 = close[0]
        while j < end {
            let c = src.buf[j]
            if escapes && c == C.backslash {
                if rule.interpolation == .backslashParen && src[j + 1] == C.lparen,
                   let cp = matchingClose(src, j + 1, open: C.lparen, close: C.rparen, singleLine: !rule.multiline) {
                    sink.emit(segStart, j, rule.kind)
                    sink.emit(j, j + 2, .punctuation)
                    lex(src.limited(to: cp), from: j + 2, sink: sink)
                    sink.emit(cp, cp + 1, .punctuation)
                    j = cp + 1; segStart = j; continue
                }
                j += 2; continue
            }
            if (rule.interpolation == .dollarBrace || rule.interpolation == .kotlin) && c == C.dollar && src[j + 1] == C.lbrace
                || rule.interpolation == .hashBrace && c == C.hash && src[j + 1] == C.lbrace {
                if let cb = matchingClose(src, j + 1, open: C.lbrace, close: C.rbrace, singleLine: !rule.multiline) {
                    sink.emit(segStart, j, rule.kind)
                    sink.emit(j, j + 2, .punctuation)
                    lex(src.limited(to: cb), from: j + 2, sink: sink)
                    sink.emit(cb, cb + 1, .punctuation)
                    j = cb + 1; segStart = j; continue
                }
            }
            if rule.interpolation == .kotlin && c == C.dollar && isIdentStart(src[j + 1]) {
                sink.emit(segStart, j, rule.kind)
                let e = src.identEnd(from: j + 1)
                sink.emit(j, e, .variable)
                j = e; segStart = j; continue
            }
            if c == close0 && src.matches(close, at: j) {
                if rule.doubledCloseEscapes && src.matches(close, at: j + close.count) {
                    j += close.count * 2; continue
                }
                j += close.count
                sink.emit(segStart, j, rule.kind)
                return j
            }
            if !rule.multiline && (c == C.nl || c == C.cr) {
                sink.emit(segStart, j, rule.kind)   // unterminated: stop at end of line
                return j
            }
            j += 1
        }
        sink.emit(segStart, end, rule.kind)
        return end
    }

    /// Index of the bracket closing the one at `openIndex`, skipping nested pairs and
    /// simple quoted strings. Nil when unbalanced (or a newline is hit with `singleLine`).
    func matchingClose(_ src: Source, _ openIndex: Int, open: UInt16, close: UInt16, singleLine: Bool = false) -> Int? {
        var depth = 0
        var j = openIndex
        while j < src.end {
            let c = src.buf[j]
            if c == open { depth += 1 }
            else if c == close { depth -= 1; if depth == 0 { return j } }
            else if c == C.dquote || c == C.squote || c == C.backtick {
                // Skip a nested string.
                var k = j + 1
                while k < src.end, src.buf[k] != c, !isNewline(src.buf[k]) {
                    if src.buf[k] == C.backslash { k += 1 }
                    k += 1
                }
                j = k
            } else if singleLine && isNewline(c) { return nil }
            j += 1
        }
        return nil
    }

    /// `'x'`, `'\n'`, `'\u{1F600}'`, multi-char `'abcd'` (C). Nil if not a char literal.
    private func scanCharLiteral(_ src: Source, _ i: Int) -> Int? {
        var j = i + 1
        var count = 0
        while j < src.end && count < 12 {
            let c = src.buf[j]
            if c == C.squote { return count > 0 ? j + 1 : nil }
            if isNewline(c) { return nil }
            if c == C.backslash { j += 2 } else { j += 1 }
            count += 1
        }
        return nil
    }

    /// Swift raw strings: `#"…"#`, `##"…"##`, `#"""…"""#`.
    private func scanHashRawString(_ src: Source, _ i: Int, sink: TokenSink) -> Int? {
        var j = i
        while src[j] == C.hash { j += 1 }
        let hashes = j - i
        guard src[j] == C.dquote else { return nil }
        let triple = src[j + 1] == C.dquote && src[j + 2] == C.dquote
        let quoteLen = triple ? 3 : 1
        var k = j + quoteLen
        while k < src.end {
            let c = src.buf[k]
            if c == C.dquote {
                var q = 0
                while q < quoteLen && src[k + q] == C.dquote { q += 1 }
                if q == quoteLen {
                    var h = 0
                    while h < hashes && src[k + q + h] == C.hash { h += 1 }
                    if h == hashes {
                        let e = k + q + h
                        sink.emit(i, e, .string); return e
                    }
                }
            }
            if !triple && isNewline(c) { break }
            k += 1
        }
        sink.emit(i, k, .string)
        return k
    }

    /// Rust raw strings: after `r`/`br`, at `#…#"` or `"`.
    private func scanRustRaw(_ src: Source, _ i: Int) -> Int? {
        var j = i
        while src[j] == C.hash { j += 1 }
        let hashes = j - i
        guard src[j] == C.dquote else { return nil }
        var k = j + 1
        while k < src.end {
            if src.buf[k] == C.dquote {
                var h = 0
                while h < hashes && src[k + 1 + h] == C.hash { h += 1 }
                if h == hashes { return k + 1 + hashes }
            }
            k += 1
        }
        return src.end
    }

    /// C++ `R"delim( … )delim"` with `i` at the opening quote.
    private func scanCppRaw(_ src: Source, _ i: Int) -> Int? {
        var j = i + 1
        var delim: [UInt16] = []
        while j < src.end && src.buf[j] != C.lparen && delim.count <= 16 {
            let c = src.buf[j]
            if isSpace(c) || c == C.backslash || c == C.rparen { return nil }
            delim.append(c); j += 1
        }
        guard src[j] == C.lparen else { return nil }
        let terminator = [C.rparen] + delim + [C.dquote]
        if let t = src.find(terminator, from: j + 1) { return t + terminator.count }
        return src.end
    }

    /// `/pattern/flags` on one line. Nil if no closing slash.
    private func scanRegex(_ src: Source, _ i: Int) -> Int? {
        let next = src[i + 1]
        if next == C.slash || next == C.star || isBlank(next) && !spec.ruby || next == C.eq { return nil }
        var j = i + 1
        var inClass = false
        while j < src.end {
            let c = src.buf[j]
            if isNewline(c) { return nil }
            if c == C.backslash { j += 2; continue }
            if c == C.lbracket { inClass = true }
            else if c == C.rbracket { inClass = false }
            else if c == C.slash && !inClass {
                j += 1
                while isAlpha(src[j]) { j += 1 }
                return j
            }
            j += 1
        }
        return nil
    }
}
