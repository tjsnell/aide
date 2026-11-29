import Foundation

/// A TeX formula pulled out of the source before markdown parsing.
struct MathSpan: Equatable {
    var tex: String
    var display: Bool
}

/// Replaces TeX math (`$$…$$`, `\[…\]`, `\(…\)` and optionally `$…$`) with placeholders before
/// markdown parsing, so `_`, `*` and `\` inside formulas are not read as markdown. Code spans and
/// fenced code are left alone. Line numbering is preserved: a formula spanning lines is replaced
/// by its placeholder followed by one filler-only line per removed line break.
enum MathExtractor {
    static let open: Character = "\u{E000}"
    static let close: Character = "\u{E001}"
    /// Keeps a line non-blank (so a paragraph isn't split) and is removed from output.
    static let filler: Character = "\u{E002}"

    static func extract(from markdown: String, dollarInline: Bool) -> (body: String, spans: [MathSpan]) {
        guard markdown.contains("$") || markdown.contains("\\") else { return (markdown, []) }
        let chars = Array(markdown)
        var out = String()
        out.reserveCapacity(markdown.utf8.count)
        var spans: [MathSpan] = []
        var i = 0
        var atLineStart = true
        var fence: (char: Character, count: Int)?

        func run(of c: Character, at index: Int) -> Int {
            var n = 0
            while index + n < chars.count, chars[index + n] == c { n += 1 }
            return n
        }
        /// Index of `needle` at or after `from`, not preceded by a backslash; optionally within one line.
        func find(_ needle: [Character], from: Int, singleLine: Bool = false) -> Int? {
            var j = from
            while j + needle.count <= chars.count {
                if singleLine, chars[j] == "\n" { return nil }
                if chars[j] == "\\", needle.first != "\\" { j += 2; continue }
                if Array(chars[j..<(j + needle.count)]) == needle { return j }
                j += 1
            }
            return nil
        }
        func emit(_ tex: [Character], display: Bool) {
            spans.append(MathSpan(tex: String(tex).trimmingCharacters(in: .whitespacesAndNewlines), display: display))
            out.append(open); out += String(spans.count - 1); out.append(close)
            for c in tex where c == "\n" { out.append("\n"); out.append(filler) }
        }

        while i < chars.count {
            let c = chars[i]
            if atLineStart {
                // Fenced code: copy lines verbatim until the closing fence.
                var k = i, spaces = 0
                while k < chars.count, chars[k] == " ", spaces < 4 { k += 1; spaces += 1 }
                if spaces < 4, k < chars.count, chars[k] == "`" || chars[k] == "~" {
                    let n = run(of: chars[k], at: k)
                    if n >= 3 {
                        if let f = fence {
                            if f.char == chars[k], n >= f.count { fence = nil }
                        } else {
                            fence = (chars[k], n)
                        }
                        let end = chars[i...].firstIndex(of: "\n") ?? chars.count
                        out += String(chars[i..<end]); i = end
                        atLineStart = false
                        continue
                    }
                }
            }
            if fence != nil {
                out.append(c); i += 1; atLineStart = c == "\n"; continue
            }
            atLineStart = c == "\n"

            switch c {
            case "`":
                // Code span: copy through the matching backtick run.
                let n = run(of: "`", at: i)
                var j = i + n, closeAt: Int?
                while j < chars.count {
                    if chars[j] == "`" {
                        let m = run(of: "`", at: j)
                        if m == n { closeAt = j; break }
                        j += m
                    } else { j += 1 }
                }
                let end = closeAt.map { $0 + n } ?? (i + n)
                out += String(chars[i..<end]); i = end
                atLineStart = false
            case "\\" where i + 1 < chars.count:
                let next = chars[i + 1]
                if next == "[" || next == "(", let end = find(next == "[" ? ["\\", "]"] : ["\\", ")"], from: i + 2) {
                    emit(Array(chars[(i + 2)..<end]), display: next == "[")
                    i = end + 2
                } else {
                    out.append(c); out.append(next); i += 2   // keep escapes such as \$ intact
                }
            case "$":
                if i + 1 < chars.count, chars[i + 1] == "$" {
                    if let end = find(["$", "$"], from: i + 2), end > i + 2 {
                        emit(Array(chars[(i + 2)..<end]), display: true)
                        i = end + 2
                    } else { out += "$$"; i += 2 }
                } else if dollarInline, let end = inlineDollarEnd(chars, open: i) {
                    emit(Array(chars[(i + 1)..<end]), display: false)
                    i = end + 1
                } else { out.append(c); i += 1 }
            default:
                out.append(c); i += 1
            }
        }
        return (out, spans)
    }

    /// Closing `$` for an inline formula opening at `open`, using pandoc's rules: the opening `$`
    /// is followed by a non-space, the closing one is preceded by a non-space and not followed by
    /// a digit (so "$5 and $10" stays text). Must end on the same line.
    private static func inlineDollarEnd(_ chars: [Character], open: Int) -> Int? {
        let first = open + 1
        guard first < chars.count, !chars[first].isWhitespace, chars[first] != "$" else { return nil }
        var j = first
        while j < chars.count, chars[j] != "\n" {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == "$" {
                let after = j + 1 < chars.count ? chars[j + 1] : " "
                return !chars[j - 1].isWhitespace && !after.isNumber ? j : nil
            }
            j += 1
        }
        return nil
    }

    /// Replaces placeholders in rendered (escaped) HTML with math elements and drops fillers.
    static func restore(in html: String, spans: [MathSpan]) -> String {
        guard !spans.isEmpty || html.contains(filler) else { return html }
        var out = ""
        var it = html.makeIterator()
        while let c = it.next() {
            if c == filler { continue }
            guard c == open else { out.append(c); continue }
            var digits = ""
            while let d = it.next(), d != close { digits.append(d) }
            guard let index = Int(digits), index < spans.count else { continue }
            let span = spans[index]
            out += "<span class=\"math \(span.display ? "math-display" : "math-inline")\">\(HTML.escape(span.tex))</span>"
        }
        return out
    }
}
