import Foundation
import AideCore

// Low-level scanning primitives shared by all lexers. Everything works on UTF-16
// code units so token offsets are directly NSRange-compatible and scanning never
// touches `Character` (grapheme) iteration.

/// ASCII code unit constants used by the lexers.
enum C {
    static let tab: UInt16 = 9, nl: UInt16 = 10, cr: UInt16 = 13, space: UInt16 = 32
    static let bang: UInt16 = 33, dquote: UInt16 = 34, hash: UInt16 = 35, dollar: UInt16 = 36
    static let percent: UInt16 = 37, amp: UInt16 = 38, squote: UInt16 = 39
    static let lparen: UInt16 = 40, rparen: UInt16 = 41, star: UInt16 = 42, plus: UInt16 = 43
    static let comma: UInt16 = 44, minus: UInt16 = 45, dot: UInt16 = 46, slash: UInt16 = 47
    static let zero: UInt16 = 48, nine: UInt16 = 57, colon: UInt16 = 58, semicolon: UInt16 = 59
    static let lt: UInt16 = 60, eq: UInt16 = 61, gt: UInt16 = 62, question: UInt16 = 63, at: UInt16 = 64
    static let A: UInt16 = 65, Z: UInt16 = 90
    static let lbracket: UInt16 = 91, backslash: UInt16 = 92, rbracket: UInt16 = 93
    static let caret: UInt16 = 94, underscore: UInt16 = 95, backtick: UInt16 = 96
    static let a: UInt16 = 97, z: UInt16 = 122
    static let lbrace: UInt16 = 123, pipe: UInt16 = 124, rbrace: UInt16 = 125, tilde: UInt16 = 126
}

/// Character-class bit flags for the ASCII range.
enum CharClass {
    static let identStart: UInt8 = 1
    static let ident: UInt8 = 2
    static let digit: UInt8 = 4
    static let hex: UInt8 = 8
    static let space: UInt8 = 16       // space, tab, newline, CR, FF, VT
    static let op: UInt8 = 32          // + - * / % = < > ! & | ^ ~ ? :
    static let punct: UInt8 = 64       // ( ) [ ] { } , ; .

    static let table: [UInt8] = {
        var t = [UInt8](repeating: 0, count: 128)
        for c in UInt16(65)...90 { t[Int(c)] |= identStart | ident }
        for c in UInt16(97)...122 { t[Int(c)] |= identStart | ident }
        t[Int(C.underscore)] |= identStart | ident
        for c in UInt16(48)...57 { t[Int(c)] |= ident | digit | hex }
        for c in UInt16(65)...70 { t[Int(c)] |= hex }
        for c in UInt16(97)...102 { t[Int(c)] |= hex }
        for c in [9, 10, 11, 12, 13, 32] { t[c] |= space }
        for s in "+-*/%=<>!&|^~?:".utf16 { t[Int(s)] |= op }
        for s in "()[]{},;.".utf16 { t[Int(s)] |= punct }
        return t
    }()

    @inline(__always) static func has(_ c: UInt16, _ flag: UInt8) -> Bool {
        c < 128 ? (table[Int(c)] & flag) != 0 : false
    }
}

@inline(__always) func isIdentStart(_ c: UInt16) -> Bool { c >= 128 || CharClass.has(c, CharClass.identStart) }
@inline(__always) func isIdent(_ c: UInt16) -> Bool { c >= 128 || CharClass.has(c, CharClass.ident) }
@inline(__always) func isDigit(_ c: UInt16) -> Bool { c >= C.zero && c <= C.nine }
@inline(__always) func isHexDigit(_ c: UInt16) -> Bool { CharClass.has(c, CharClass.hex) }
@inline(__always) func isSpace(_ c: UInt16) -> Bool { CharClass.has(c, CharClass.space) }
@inline(__always) func isBlank(_ c: UInt16) -> Bool { c == C.space || c == C.tab }
@inline(__always) func isNewline(_ c: UInt16) -> Bool { c == C.nl || c == C.cr }
@inline(__always) func isAlpha(_ c: UInt16) -> Bool { (c >= C.A && c <= C.Z) || (c >= C.a && c <= C.z) }
@inline(__always) func isAlnum(_ c: UInt16) -> Bool { isAlpha(c) || isDigit(c) }
@inline(__always) func isUpper(_ c: UInt16) -> Bool { c >= C.A && c <= C.Z }
@inline(__always) func isLower(_ c: UInt16) -> Bool { c >= C.a && c <= C.z }
@inline(__always) func lowerASCII(_ c: UInt16) -> UInt16 { isUpper(c) ? c + 32 : c }
@inline(__always) func isOperatorChar(_ c: UInt16) -> Bool { CharClass.has(c, CharClass.op) }
@inline(__always) func isPunctChar(_ c: UInt16) -> Bool { CharClass.has(c, CharClass.punct) }
@inline(__always) func isASCIIPunctuation(_ c: UInt16) -> Bool {
    (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126)
}

/// Converts a Swift string literal to UTF-16 units (used to prepare lexer tables).
@inline(__always) func u16(_ s: String) -> [UInt16] { Array(s.utf16) }

/// A read-only window onto UTF-16 text. `end` is an exclusive limit; reads at or past it
/// return 0, which no lexer treats as meaningful, so scanners never need explicit bounds
/// checks in their inner loops. Sub-lexers (e.g. JavaScript inside an HTML `<script>`) get a
/// `Source` limited to the embedded range.
struct Source {
    let buf: UnsafeBufferPointer<UInt16>
    let end: Int

    init(buf: UnsafeBufferPointer<UInt16>, end: Int? = nil) {
        self.buf = buf
        self.end = min(end ?? buf.count, buf.count)
    }

    @inline(__always) subscript(i: Int) -> UInt16 {
        (i >= 0 && i < end) ? buf[i] : 0
    }

    /// Same buffer, read limit lowered to `newEnd`.
    func limited(to newEnd: Int) -> Source { Source(buf: buf, end: min(newEnd, end)) }

    func matches(_ lit: [UInt16], at i: Int) -> Bool {
        if i < 0 || i + lit.count > end { return false }
        for k in 0..<lit.count where buf[i + k] != lit[k] { return false }
        return true
    }

    /// ASCII case-insensitive match. `lit` must be lowercase.
    func matchesCI(_ lit: [UInt16], at i: Int) -> Bool {
        if i < 0 || i + lit.count > end { return false }
        for k in 0..<lit.count where lowerASCII(buf[i + k]) != lit[k] { return false }
        return true
    }

    func string(_ a: Int, _ b: Int) -> String {
        let lo = max(0, a), hi = min(b, end)
        if hi <= lo { return "" }
        return String(decoding: UnsafeBufferPointer(rebasing: buf[lo..<hi]), as: UTF16.self)
    }

    /// Index of the line terminator (`\n` / `\r`) at or after `i`, or `end`.
    func lineEnd(from i: Int) -> Int {
        var j = max(i, 0)
        while j < end {
            let c = buf[j]
            if c == C.nl || c == C.cr { return j }
            j += 1
        }
        return end
    }

    /// Index of the first character of the next line after the terminator at/after `i`.
    func nextLineStart(from i: Int) -> Int {
        var j = lineEnd(from: i)
        if j < end && buf[j] == C.cr { j += 1 }
        if j < end && buf[j] == C.nl { j += 1 }
        return j
    }

    /// Index of the start of the line containing `i`.
    func lineStart(of i: Int) -> Int {
        var j = min(i, end)
        while j > 0 {
            let c = buf[j - 1]
            if c == C.nl || c == C.cr { break }
            j -= 1
        }
        return j
    }

    /// Skips spaces and tabs (not newlines).
    func skipBlanks(from i: Int, to limit: Int? = nil) -> Int {
        let lim = min(limit ?? end, end)
        var j = i
        while j < lim && isBlank(buf[j]) { j += 1 }
        return j
    }

    /// Skips all whitespace including newlines.
    func skipWhitespace(from i: Int) -> Int {
        var j = i
        while j < end && isSpace(buf[j]) { j += 1 }
        return j
    }

    /// True when only blanks precede `i` on its line.
    func isAtLineStart(_ i: Int) -> Bool {
        var j = i - 1
        while j >= 0 {
            let c = buf[j]
            if c == C.nl || c == C.cr { return true }
            if !isBlank(c) { return false }
            j -= 1
        }
        return true
    }

    /// End of an identifier starting at `i` (which must satisfy `isIdentStart`).
    func identEnd(from i: Int, extra: [UInt16] = []) -> Int {
        var j = i
        while j < end {
            let c = buf[j]
            if isIdent(c) || (!extra.isEmpty && extra.contains(c)) { j += 1 } else { break }
        }
        return j
    }

    /// Finds `lit` at or after `i`; returns its start or nil.
    func find(_ lit: [UInt16], from i: Int) -> Int? {
        guard let first = lit.first else { return i }
        var j = max(i, 0)
        let last = end - lit.count
        while j <= last {
            if buf[j] == first && matches(lit, at: j) { return j }
            j += 1
        }
        return nil
    }

    /// Case-insensitive `find`. `lit` must be lowercase.
    func findCI(_ lit: [UInt16], from i: Int) -> Int? {
        guard let first = lit.first else { return i }
        var j = max(i, 0)
        let last = end - lit.count
        while j <= last {
            if lowerASCII(buf[j]) == first && matchesCI(lit, at: j) { return j }
            j += 1
        }
        return nil
    }

    /// Scans a numeric literal starting at `i` (a digit, or `.` followed by a digit).
    /// Handles hex/binary/octal prefixes, `_` separators, fractions, exponents and
    /// alphanumeric suffixes (`10u`, `1.5f`, `100n`, `3i32`).
    func scanNumber(from i: Int) -> Int {
        var j = i
        if self[j] == C.zero, lowerASCII(self[j + 1]) == UInt16(120) /* x */ {
            j += 2
            while isHexDigit(self[j]) || self[j] == C.underscore { j += 1 }
            if self[j] == C.dot && isHexDigit(self[j + 1]) {
                j += 1
                while isHexDigit(self[j]) || self[j] == C.underscore { j += 1 }
            }
            if lowerASCII(self[j]) == UInt16(112) /* p */ {
                var k = j + 1
                if self[k] == C.plus || self[k] == C.minus { k += 1 }
                if isDigit(self[k]) { j = k; while isDigit(self[j]) { j += 1 } }
            }
        } else if self[j] == C.zero, [UInt16(98), UInt16(111)].contains(lowerASCII(self[j + 1])) /* b o */ {
            j += 2
            while isAlnum(self[j]) || self[j] == C.underscore { j += 1 }
            return j
        } else {
            while isDigit(self[j]) || self[j] == C.underscore { j += 1 }
            if self[j] == C.dot && isDigit(self[j + 1]) {
                j += 1
                while isDigit(self[j]) || self[j] == C.underscore { j += 1 }
            }
            if lowerASCII(self[j]) == UInt16(101) /* e */ {
                var k = j + 1
                if self[k] == C.plus || self[k] == C.minus { k += 1 }
                if isDigit(self[k]) { j = k; while isDigit(self[j]) || self[j] == C.underscore { j += 1 } }
            }
        }
        // Type suffixes.
        while isAlnum(self[j]) || self[j] == C.underscore { j += 1 }
        return j
    }
}

/// Collects tokens, guaranteeing they are sorted and non-overlapping: anything emitted
/// before the previous token's end is clipped. Adjacent tokens of the same kind merge.
final class TokenSink {
    private(set) var tokens: [SyntaxToken] = []
    private(set) var lastEnd = 0

    init(capacity: Int = 0) { tokens.reserveCapacity(capacity) }

    @inline(__always) func emit(_ start: Int, _ end: Int, _ kind: TokenKind) {
        var a = start
        if a < lastEnd { a = lastEnd }
        guard end > a, kind != .plain else { return }
        if let last = tokens.last, last.kind == kind, last.location + last.length == a {
            tokens[tokens.count - 1].length = end - last.location
        } else {
            tokens.append(SyntaxToken(location: a, length: end - a, kind: kind))
        }
        lastEnd = end
    }

    /// Emits `kind` over `[start, end)` — used to fill gaps between inline tokens.
    func fill(_ start: Int, _ end: Int, _ kind: TokenKind?) {
        if let kind { emit(start, end, kind) }
    }
}

/// A lexer produces tokens for `[from, src.end)`. Lexers are immutable and thread-safe.
protocol Lexer: AnyObject, Sendable {
    func lex(_ src: Source, from start: Int, sink: TokenSink)
}
