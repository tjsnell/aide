import Foundation
import AideCore

/// POSIX shell / bash / zsh: keywords, command names (as `function`), builtins,
/// variables (`$X`, `${…}`, `$1`, `$@`), strings with expansions, heredocs, comments.
/// With `makeMode`, `$(…)`/`${…}` are Make variable references (used for recipe lines).
final class ShellLexer: Lexer, @unchecked Sendable {
    let makeMode: Bool
    init(makeMode: Bool = false) { self.makeMode = makeMode }

    static let keywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac",
        "in", "function", "select", "return", "local", "export", "declare", "readonly", "unset",
        "typeset", "time", "break", "continue", "exit", "shift", "trap", "source", "eval", "exec",
        "alias", "set", "let", "coproc",
    ]
    /// Keywords after which a new command begins.
    private static let commandKeywords: Set<String> = [
        "if", "then", "else", "elif", "do", "while", "until", "time", "exec", "eval", "!", "coproc",
    ]

    private static func isWordChar(_ c: UInt16) -> Bool {
        if c >= 128 { return true }
        if isSpace(c) { return false }
        switch c {
        case C.semicolon, C.amp, C.pipe, C.lt, C.gt, C.lparen, C.rparen, C.dollar, C.backtick,
             C.squote, C.dquote, C.backslash:
            return false
        default:
            return c > 32
        }
    }

    private struct Heredoc { var word: [UInt16]; var stripTabs: Bool; var quoted: Bool }

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        let end = src.end
        var i = start
        var commandPosition = true
        var pendingHeredocs: [Heredoc] = []

        while i < end {
            let c = src.buf[i]
            if c == C.nl || c == C.cr {
                i += 1
                if c == C.cr && src[i] == C.nl { i += 1 }
                commandPosition = true
                // Heredoc bodies start on the line after the operator.
                for h in pendingHeredocs { i = scanHeredocBody(src, i, h, sink: sink) }
                pendingHeredocs.removeAll()
                continue
            }
            if isBlank(c) { i += 1; continue }
            if c == C.backslash { i += 2; continue }

            // Comments start a word.
            if c == C.hash && (i == start || isSpace(src[i - 1]) || src[i - 1] == C.semicolon) {
                let e = src.lineEnd(from: i)
                sink.emit(i, e, .comment); i = e; continue
            }
            if c == C.squote {
                var j = i + 1
                while j < end && src.buf[j] != C.squote { j += 1 }
                j = min(j + 1, end)
                sink.emit(i, j, .string); let i0 = i; i = j; if src[i0 - 1] != C.eq { commandPosition = false }; continue
            }
            if c == C.dquote || c == C.backtick {
                let i0 = i; i = scanDoubleQuoted(src, i, quote: c, sink: sink); if src[i0 - 1] != C.eq { commandPosition = false }; continue
            }
            if c == C.dollar {
                if src[i + 1] == C.squote {   // $'ansi-c'
                    var j = i + 2
                    while j < end && src.buf[j] != C.squote { if src.buf[j] == C.backslash { j += 1 }; j += 1 }
                    j = min(j + 1, end)
                    sink.emit(i, j, .string); i = j; continue
                }
                if let e = scanExpansion(src, i, sink: sink) { if src[i - 1] != C.eq { commandPosition = false }; i = e; continue }
            }
            // Heredoc operator.
            if c == C.lt && src[i + 1] == C.lt && src[i + 2] != C.lt {
                var j = i + 2
                var strip = false
                if src[j] == C.minus { strip = true; j += 1 }
                j = src.skipBlanks(from: j)
                var quoted = false
                var q: UInt16 = 0
                if src[j] == C.squote || src[j] == C.dquote { q = src[j]; quoted = true; j += 1 }
                let ws = j
                while j < end, isIdent(src.buf[j]) || src.buf[j] == C.minus || src.buf[j] == C.dot { j += 1 }
                if j > ws {
                    let word = Array(UnsafeBufferPointer(rebasing: src.buf[ws..<j]))
                    if quoted && src[j] == q { j += 1 }
                    sink.emit(i, i + (strip ? 3 : 2), .operator)
                    sink.emit(i + (strip ? 3 : 2), j, .string)
                    pendingHeredocs.append(Heredoc(word: word, stripTabs: strip, quoted: quoted))
                    i = j; continue
                }
            }
            // Operators.
            if c == C.semicolon || c == C.amp || c == C.pipe || c == C.lt || c == C.gt || c == C.lparen || c == C.rparen {
                var j = i + 1
                while j < end, [C.semicolon, C.amp, C.pipe, C.lt, C.gt].contains(src.buf[j]) { j += 1 }
                sink.emit(i, j, .operator)
                if c != C.gt && c != C.lt && c != C.rparen { commandPosition = true }
                i = j; continue
            }
            // Words.
            if Self.isWordChar(c) {
                var e = i
                while e < end && Self.isWordChar(src.buf[e]) {
                    if src.buf[e] == C.eq { break }
                    e += 1
                }
                // Assignment: NAME=value / NAME+=value
                if e > i, src[e] == C.eq || (src[e - 1] == C.plus && src[e] == C.eq), isIdentStart(src.buf[i]) {
                    let nameEnd = src[e - 1] == C.plus ? e - 1 : e
                    if (i..<nameEnd).allSatisfy({ isIdent(src.buf[$0]) }) {
                        sink.emit(i, nameEnd, .variable)
                        sink.emit(nameEnd, e + 1, .operator)
                        i = e + 1
                        // An unquoted value is plain text; the command (if any) follows it.
                        while i < end && Self.isWordChar(src.buf[i]) { i += 1 }
                        continue
                    }
                }
                // Continue the word past `=` (e.g. --flag=value).
                while e < end && Self.isWordChar(src.buf[e]) { e += 1 }
                let word = src.string(i, e)
                if Self.keywords.contains(word) && (commandPosition || word == "in" || word == "do" || word == "then") {
                    sink.emit(i, e, .keyword)
                    commandPosition = Self.commandKeywords.contains(word)
                    if word == "function" {
                        let ns = src.skipBlanks(from: e)
                        var ne = ns
                        while ne < end && Self.isWordChar(src.buf[ne]) { ne += 1 }
                        sink.emit(ns, ne, .function); i = ne; continue
                    }
                } else if src[e] == C.lparen && src[e + 1] == C.rparen {
                    sink.emit(i, e, .function)        // name() { … }
                } else if commandPosition {
                    if word == "[" || word == "[[" || word == "]]" || word == "]" || word == "{" || word == "}" || word == "!" {
                        sink.emit(i, e, .operator)
                        // `[ -f x ]` / `[[ … ]]` take arguments; `{` / `!` precede a command.
                        commandPosition = word == "{" || word == "!"
                        i = e; continue
                    }
                    sink.emit(i, e, .function)
                    commandPosition = false
                } else if word.allSatisfy({ $0.isASCII && $0.isNumber }) {
                    sink.emit(i, e, .number)
                } else if word == "]" || word == "]]" || word == "}" {
                    sink.emit(i, e, .operator)
                }
                i = e; continue
            }
            i += 1
        }
    }

    /// `$NAME`, `${…}`, `$(…)`, `$((…))`, `$1`, `$@`. Returns end or nil if not an expansion.
    private func scanExpansion(_ src: Source, _ i: Int, sink: TokenSink) -> Int? {
        let n = src[i + 1]
        if n == C.lbrace || (makeMode && n == C.lparen) {
            let close: UInt16 = n == C.lbrace ? C.rbrace : C.rparen
            var depth = 0
            var j = i + 1
            while j < src.end {
                let d = src.buf[j]
                if d == n { depth += 1 } else if d == close { depth -= 1; if depth == 0 { break } }
                else if isNewline(d) { break }
                j += 1
            }
            let e = min(j + 1, src.end)
            sink.emit(i, e, .variable); return e
        }
        if n == C.lparen {
            // Command / arithmetic substitution: mark the opener, lex the inside normally.
            let len = src[i + 2] == C.lparen ? 3 : 2
            sink.emit(i, i + len, .variable)
            return i + len
        }
        if makeMode && n == C.dollar {   // `$$` escapes `$` in make recipes
            if isIdentStart(src[i + 2]) {
                let e = src.identEnd(from: i + 2); sink.emit(i, e, .variable); return e
            }
            if src[i + 2] == C.lbrace || src[i + 2] == C.lparen {
                sink.emit(i, i + 2, .variable); return i + 2
            }
        }
        if isIdentStart(n) && n < 128 {
            let e = src.identEnd(from: i + 1)
            sink.emit(i, e, .variable); return e
        }
        if isDigit(n) || [C.at, C.star, C.hash, C.question, C.dollar, C.bang, C.minus, UInt16(48)].contains(n) || (makeMode && n == C.lt || makeMode && n == C.caret) {
            sink.emit(i, i + 2, .variable); return i + 2
        }
        return nil
    }

    /// Double-quoted (or backtick) string: literal segments are strings, expansions variables.
    private func scanDoubleQuoted(_ src: Source, _ i: Int, quote: UInt16, sink: TokenSink) -> Int {
        var j = i + 1
        var seg = i
        while j < src.end {
            let d = src.buf[j]
            if d == C.backslash { j += 2; continue }
            if d == quote { j += 1; sink.emit(seg, j, .string); return j }
            if d == C.dollar && quote == C.dquote, src[j + 1] != C.lparen {
                let mark = j
                let probe = TokenSink()
                if let e = scanExpansion(src, j, sink: probe) {
                    sink.emit(seg, mark, .string)
                    sink.emit(mark, e, .variable)
                    j = e; seg = j; continue
                }
            }
            j += 1
        }
        sink.emit(seg, src.end, .string)
        return src.end
    }

    private func scanHeredocBody(_ src: Source, _ start: Int, _ h: Heredoc, sink: TokenSink) -> Int {
        var ls = start
        while ls < src.end {
            let le = src.lineEnd(from: ls)
            var p = ls
            if h.stripTabs { while src[p] == C.tab { p += 1 } }
            if le - p == h.word.count && src.matches(h.word, at: p) {
                sink.emit(start, ls, .string)
                sink.emit(p, le, .keyword)
                return src.nextLineStart(from: ls)
            }
            ls = src.nextLineStart(from: ls)
            if ls == le { break }
        }
        sink.emit(start, src.end, .string)
        return src.end
    }
}

/// Dockerfile: instructions, comments/parser directives, `$VAR`, strings, flags; RUN/CMD/…
/// bodies are highlighted as shell (or JSON in exec form).
final class DockerfileLexer: Lexer, @unchecked Sendable {
    private static let instructions: Set<String> = [
        "from", "run", "cmd", "label", "maintainer", "expose", "env", "add", "copy", "entrypoint",
        "volume", "user", "workdir", "arg", "onbuild", "stopsignal", "healthcheck", "shell",
    ]
    private static let shellInstructions: Set<String> = ["run", "cmd", "entrypoint", "shell", "healthcheck", "onbuild"]
    private let shell = ShellLexer()
    private let json = JSONLexer()

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        var ls = start
        while ls < src.end {
            let le = src.lineEnd(from: ls)
            let p = src.skipBlanks(from: ls, to: le)
            if src[p] == C.hash {
                sink.emit(p, le, .comment); ls = src.nextLineStart(from: ls); continue
            }
            // Logical line: extends across `\` continuations.
            var logicalEnd = le
            var probe = le
            while probe < src.end {
                var k = probe
                while k > ls && isBlank(src.buf[k - 1]) { k -= 1 }
                guard k > ls, src.buf[k - 1] == C.backslash else { break }
                let nextStart = src.nextLineStart(from: probe)
                if nextStart >= src.end { break }
                probe = src.lineEnd(from: nextStart)
                logicalEnd = probe
            }
            var e = p
            while isAlpha(src[e]) { e += 1 }
            let word = src.string(p, e).lowercased()
            if Self.instructions.contains(word) {
                sink.emit(p, e, .keyword)
                let body = src.limited(to: logicalEnd)
                var b = src.skipBlanks(from: e, to: logicalEnd)
                // Flags like --from=builder.
                while src[b] == C.minus && src[b + 1] == C.minus {
                    var fe = b
                    while fe < logicalEnd && !isSpace(src.buf[fe]) { fe += 1 }
                    sink.emit(b, fe, .attribute)
                    b = src.skipBlanks(from: fe, to: logicalEnd)
                }
                if Self.shellInstructions.contains(word) {
                    if src[b] == C.lbracket { json.lex(body, from: b, sink: sink) }
                    else { shell.lex(body, from: b, sink: sink) }
                } else {
                    lexArguments(body, from: b, instruction: word, sink: sink)
                }
            } else {
                lexArguments(src.limited(to: logicalEnd), from: p, instruction: "", sink: sink)
            }
            ls = src.nextLineStart(from: logicalEnd)
        }
    }

    private func lexArguments(_ src: Source, from start: Int, instruction: String, sink: TokenSink) {
        var i = start
        let isKV = instruction == "env" || instruction == "arg" || instruction == "label"
        while i < src.end {
            let c = src.buf[i]
            if isSpace(c) || c == C.backslash { i += 1; continue }
            if c == C.dquote || c == C.squote {
                var j = i + 1
                while j < src.end && src.buf[j] != c { if src.buf[j] == C.backslash { j += 1 }; j += 1 }
                j = min(j + 1, src.end)
                sink.emit(i, j, .string); i = j; continue
            }
            if c == C.dollar {
                if src[i + 1] == C.lbrace {
                    var j = i + 2
                    while j < src.end && src.buf[j] != C.rbrace && !isNewline(src.buf[j]) { j += 1 }
                    j = min(j + 1, src.end)
                    sink.emit(i, j, .variable); i = j; continue
                }
                if isIdentStart(src[i + 1]) {
                    let e = src.identEnd(from: i + 1); sink.emit(i, e, .variable); i = e; continue
                }
            }
            var e = i
            while e < src.end && !isSpace(src.buf[e]) && src.buf[e] != C.eq && src.buf[e] != C.dollar && src.buf[e] != C.dquote { e += 1 }
            if e == i { i += 1; continue }
            if instruction == "from" && src.string(i, e).lowercased() == "as" {
                sink.emit(i, e, .keyword)
            } else if isKV && src[e] == C.eq {
                sink.emit(i, e, .property); sink.emit(e, e + 1, .operator); e += 1
            } else if isKV && instruction != "label" && i == start {
                sink.emit(i, e, .property)
            } else if src.string(i, e).allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "/") }) {
                sink.emit(i, e, .number)
            }
            i = e
        }
    }
}

/// Makefile: targets, variables and assignments, directives, comments, `$(…)` references;
/// recipe lines (tab-indented) are highlighted as shell.
final class MakefileLexer: Lexer, @unchecked Sendable {
    private static let directives: Set<String> = [
        "include", "-include", "sinclude", "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif",
        "define", "endef", "export", "unexport", "override", "vpath", "undefine", "private",
    ]
    private let recipe = ShellLexer(makeMode: true)

    func lex(_ src: Source, from start: Int, sink: TokenSink) {
        var ls = start
        var inDefine = false
        while ls < src.end {
            let le = src.lineEnd(from: ls)
            let next = src.nextLineStart(from: ls)
            let line = src.limited(to: le)
            if src[ls] == C.tab && !inDefine {
                recipe.lex(line, from: ls + 1, sink: sink); ls = next; continue
            }
            let p = src.skipBlanks(from: ls, to: le)
            if p == le { ls = next; continue }
            if src[p] == C.hash { sink.emit(p, le, .comment); ls = next; continue }

            var we = p
            while we < le, isIdent(src.buf[we]) || src.buf[we] == C.minus { we += 1 }
            let word = src.string(p, we)
            if Self.directives.contains(word), we == le || isBlank(src[we]) || src[we] == C.lparen {
                sink.emit(p, we, .keyword)
                if word == "define" { inDefine = true }
                if word == "endef" { inDefine = false }
                if word == "export" || word == "override" || word == "private" {
                    lexStatement(line, from: src.skipBlanks(from: we, to: le), sink: sink)
                } else {
                    lexExpr(line, from: we, sink: sink)
                }
                ls = next; continue
            }
            if inDefine { lexExpr(line, from: p, sink: sink); ls = next; continue }
            lexStatement(line, from: p, sink: sink)
            ls = next
        }
    }

    /// An assignment (`VAR = x`, `:=`, `?=`, `+=`, `!=`, `::=`) or a rule (`target: deps`).
    private func lexStatement(_ src: Source, from p: Int, sink: TokenSink) {
        var j = p
        var parens = 0
        while j < src.end {
            let c = src.buf[j]
            if c == C.dollar && (src[j + 1] == C.lparen || src[j + 1] == C.lbrace) { parens += 1; j += 2; continue }
            if (c == C.rparen || c == C.rbrace) && parens > 0 { parens -= 1; j += 1; continue }
            if parens == 0 {
                if c == C.hash { break }
                if c == C.eq || ((c == C.question || c == C.plus || c == C.bang) && src[j + 1] == C.eq) {
                    var ne = j
                    while ne > p && isBlank(src.buf[ne - 1]) { ne -= 1 }
                    sink.emit(p, ne, .variable)
                    let opEnd = c == C.eq ? j + 1 : j + 2
                    sink.emit(j, opEnd, .operator)
                    lexExpr(src, from: opEnd, sink: sink)
                    return
                }
                if c == C.colon {
                    if src[j + 1] == C.eq || (src[j + 1] == C.colon && src[j + 2] == C.eq) {
                        var ne = j
                        while ne > p && isBlank(src.buf[ne - 1]) { ne -= 1 }
                        sink.emit(p, ne, .variable)
                        let opEnd = src[j + 1] == C.eq ? j + 2 : j + 3
                        sink.emit(j, opEnd, .operator)
                        lexExpr(src, from: opEnd, sink: sink)
                        return
                    }
                    // Rule: targets before ':'
                    lexTargets(src, p, j, sink: sink)
                    var k = j + 1
                    if src[k] == C.colon { k += 1 }
                    sink.emit(j, k, .operator)
                    // Inline recipe after ';'
                    var s = k
                    while s < src.end && src.buf[s] != C.semicolon && src.buf[s] != C.hash { s += 1 }
                    lexExpr(src.limited(to: s), from: k, sink: sink)
                    if src[s] == C.semicolon {
                        sink.emit(s, s + 1, .operator)
                        recipe.lex(src, from: s + 1, sink: sink)
                    } else if src[s] == C.hash {
                        sink.emit(s, src.end, .comment)
                    }
                    return
                }
            }
            j += 1
        }
        lexExpr(src, from: p, sink: sink)
    }

    private func lexTargets(_ src: Source, _ a: Int, _ b: Int, sink: TokenSink) {
        var i = a
        while i < b {
            if isBlank(src.buf[i]) { i += 1; continue }
            if src.buf[i] == C.dollar, let e = scanVar(src, i, limit: b) { sink.emit(i, e, .variable); i = e; continue }
            var e = i
            while e < b && !isBlank(src.buf[e]) && src.buf[e] != C.dollar { e += 1 }
            if e == i { e += 1 }
            sink.emit(i, e, src.buf[i] == C.dot && isUpper(src[i + 1]) ? .keyword : .function)
            i = e
        }
    }

    /// Variable references and comments in an arbitrary make expression.
    private func lexExpr(_ src: Source, from start: Int, sink: TokenSink) {
        var i = start
        while i < src.end {
            let c = src.buf[i]
            if c == C.hash && (i == start || src.buf[i - 1] != C.backslash) {
                sink.emit(i, src.end, .comment); return
            }
            if c == C.dollar, let e = scanVar(src, i, limit: src.end) {
                sink.emit(i, e, .variable); i = e; continue
            }
            i += 1
        }
    }

    private func scanVar(_ src: Source, _ i: Int, limit: Int) -> Int? {
        let n = src[i + 1]
        if n == C.lparen || n == C.lbrace {
            let close: UInt16 = n == C.lparen ? C.rparen : C.rbrace
            var depth = 0
            var j = i + 1
            while j < limit {
                let d = src.buf[j]
                if d == n { depth += 1 } else if d == close { depth -= 1; if depth == 0 { return j + 1 } }
                j += 1
            }
            return limit
        }
        if n != 0 && !isSpace(n) { return i + 2 }   // $@ $< $^ $* $X $$
        return nil
    }
}
