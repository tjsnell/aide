import XCTest
import AideCore
@testable import AideSyntax

final class TokenizerTests: XCTestCase {

    // MARK: - Swift

    func testSwiftKeywordsTypesAndFunctions() {
        let code = "@MainActor final class Foo: Bar {\n  func go(_ n: Int) -> String { return print(n) }\n}"
        let t = toks(code, .swift)
        XCTAssertTrue(t.contains(Tok("@MainActor", .attribute)))
        XCTAssertTrue(t.contains(Tok("final", .keyword)))
        XCTAssertTrue(t.contains(Tok("class", .keyword)))
        XCTAssertTrue(t.contains(Tok("Foo", .type)))
        XCTAssertTrue(t.contains(Tok("Bar", .type)))
        XCTAssertTrue(t.contains(Tok("go", .function)), "declared function name")
        XCTAssertTrue(t.contains(Tok("Int", .type)))
        XCTAssertTrue(t.contains(Tok("print", .function)), "call")
        XCTAssertTrue(t.contains(Tok("->", .operator)))
    }

    func testSwiftStringInterpolationAndEscapes() {
        let code = #"let s = "a\"b\(x + 1)c""#
        let t = toks(code, .swift)
        XCTAssertEqual(t.first { $0.kind == .string }?.text, #""a\"b"#, "escaped quote stays inside the string")
        XCTAssertTrue(t.contains(Tok("1", .number)), "interpolated expression is lexed as code")
        XCTAssertTrue(t.contains(Tok(#"c""#, .string)))
    }

    func testSwiftNestedBlockCommentsAndRawStrings() {
        let code = "/* a /* b */ c */ let r = #\"x\"y\"# ; let m = \"\"\"\nline \"q\"\n\"\"\""
        let t = toks(code, .swift)
        XCTAssertEqual(t[0], Tok("/* a /* b */ c */", .comment))
        XCTAssertTrue(t.contains(Tok("#\"x\"y\"#", .string)))
        XCTAssertTrue(t.contains(Tok("\"\"\"\nline \"q\"\n\"\"\"", .string)))
    }

    func testSwiftDirectivesAndNumbers() {
        let t = toks("#if DEBUG\nlet n = 0x1F_FF + 1_000 + 1.5e-3 + 0b1010\n#endif", .swift)
        XCTAssertTrue(t.contains(Tok("#if", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("#endif", .preprocessor)))
        for n in ["0x1F_FF", "1_000", "1.5e-3", "0b1010"] { XCTAssertTrue(t.contains(Tok(n, .number)), n) }
    }

    func testMemberAccessKeywordIsNotKeyword() {
        XCTAssertNil(kind(of: "default", in: "obj.default = 1", .javascript))
    }

    func testRangeOperatorIsNotFraction() {
        let t = toks("for i in 0..<10 {}", .swift)
        XCTAssertTrue(t.contains(Tok("0", .number)))
        XCTAssertTrue(t.contains(Tok("10", .number)))
    }

    // MARK: - Unterminated / edge cases

    func testUnterminatedStringStopsAtEndOfLine() {
        let code = "let s = \"abc\nlet t = 1"
        let t = toks(code, .swift)
        XCTAssertTrue(t.contains(Tok("\"abc", .string)))
        XCTAssertTrue(t.contains(Tok("let", .keyword)))
        XCTAssertEqual(t.filter { $0.text == "let" }.count, 2, "next line is lexed normally")
    }

    func testUnterminatedBlockCommentRunsToEnd() {
        let code = "int a; /* never closed\nint b;"
        let t = toks(code, .c)
        XCTAssertEqual(t.last, Tok("/* never closed\nint b;", .comment))
    }

    func testUnterminatedMultilineStringRunsToEnd() {
        let t = toks("x = '''abc\ndef", .python)
        XCTAssertEqual(t.last, Tok("'''abc\ndef", .string))
    }

    func testEmptyAndPlainText() {
        XCTAssertEqual(SyntaxHighlighter.shared.tokens(in: "", language: .swift), [])
        XCTAssertEqual(SyntaxHighlighter.shared.tokens(in: "let x = 1", language: .plainText), [])
    }

    func testUTF16Offsets() {
        // Emoji are 2 UTF-16 units; offsets must be NSRange-compatible.
        let code = "let 😀 = \"é😀\" // ü"
        let ns = code as NSString
        let tokens = SyntaxHighlighter.shared.tokens(in: code, language: .swift)
        let str = tokens.first { $0.kind == .string }!
        XCTAssertEqual(ns.substring(with: str.nsRange), "\"é😀\"")
        let comment = tokens.first { $0.kind == .comment }!
        XCTAssertEqual(ns.substring(with: comment.nsRange), "// ü")
    }

    // MARK: - Python / JS / C family

    func testPython() {
        let code = "@dec\ndef f(a, b=None):\n    '''doc'''\n    return rb'\\d' + f\"x{a}\" # c\nclass K(Base): pass"
        let t = toks(code, .python)
        XCTAssertTrue(t.contains(Tok("@dec", .attribute)))
        XCTAssertTrue(t.contains(Tok("f", .function)))
        XCTAssertTrue(t.contains(Tok("None", .constant)))
        XCTAssertTrue(t.contains(Tok("'''doc'''", .string)))
        XCTAssertTrue(t.contains(Tok("rb'\\d'", .string)))
        XCTAssertTrue(t.contains(Tok("f\"x{a}\"", .string)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertTrue(t.contains(Tok("K", .type)))
    }

    func testJavaScriptRegexVsDivisionAndTemplates() {
        let code = "const re = /ab+c/gi; x = a / b / c; let s = `t ${a + 1} u`;"
        let t = toks(code, .javascript)
        XCTAssertTrue(t.contains(Tok("/ab+c/gi", .regex)))
        XCTAssertEqual(t.filter { $0.kind == .regex }.count, 1, "division is not a regex")
        XCTAssertTrue(t.contains(Tok("`t ", .string)))
        XCTAssertTrue(t.contains(Tok("1", .number)))
        XCTAssertTrue(t.contains(Tok(" u`", .string)))
    }

    func testTypeScriptTypes() {
        let t = toks("interface A { x: number; y?: string }", .typescript)
        XCTAssertTrue(t.contains(Tok("interface", .keyword)))
        XCTAssertTrue(t.contains(Tok("A", .type)))
        XCTAssertTrue(t.contains(Tok("number", .type)))
    }

    func testCPreprocessorAndCharLiterals() {
        let code = "#include <stdio.h>\n#define X 1\nint main(void) { char c = '\\n'; return printf(\"%d\\n\", X); }"
        let t = toks(code, .c)
        XCTAssertTrue(t.contains(Tok("#include", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("<stdio.h>", .string)))
        XCTAssertTrue(t.contains(Tok("#define", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("'\\n'", .string)))
        XCTAssertTrue(t.contains(Tok("printf", .function)))
        XCTAssertTrue(t.contains(Tok("int", .type)))
    }

    func testCppRawString() {
        let t = toks("auto s = R\"x(a \"quoted\" )\" b)x\";", .cpp)
        XCTAssertTrue(t.contains(Tok("R\"x(a \"quoted\" )\" b)x\"", .string)))
    }

    func testObjectiveCAtKeywords() {
        let t = toks("@interface Foo : NSObject\n@property NSString *s;\n@end\nNSString *x = @\"hi\";", .objc)
        XCTAssertTrue(t.contains(Tok("@interface", .keyword)))
        XCTAssertTrue(t.contains(Tok("@end", .keyword)))
        XCTAssertTrue(t.contains(Tok("@\"hi\"", .string)))
        XCTAssertTrue(t.contains(Tok("NSObject", .type)))
    }

    func testRustLifetimesMacrosRawStrings() {
        let t = toks("#[derive(Debug)]\nfn main<'a>() { let s = r#\"hi \"x\"\"#; println!(\"{}\", 'c'); }", .rust)
        XCTAssertTrue(t.contains(Tok("#[derive(Debug)]", .attribute)))
        XCTAssertTrue(t.contains(Tok("main", .function)))
        XCTAssertTrue(t.contains(Tok("'a", .type)))
        XCTAssertTrue(t.contains(Tok("r#\"hi \"x\"\"#", .string)))
        XCTAssertTrue(t.contains(Tok("println!", .function)))
        XCTAssertTrue(t.contains(Tok("'c'", .string)))
    }

    func testGoRawStringsAndKotlinTemplates() {
        XCTAssertEqual(kind(of: "`raw \\n`", in: "s := `raw \\n`", .go), .string)
        let k = toks("val s = \"a $x ${y + 1}\"", .kotlin)
        XCTAssertTrue(k.contains(Tok("$x", .variable)))
        XCTAssertTrue(k.contains(Tok("1", .number)))
    }

    func testCSharpVerbatimAndPreprocessor() {
        let t = toks("#region R\nvar s = @\"c:\\x\"\"y\";", .csharp)
        XCTAssertTrue(t.contains(Tok("#region", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("@\"c:\\x\"\"y\"", .string)))
    }

    func testRubyAndPHP() {
        let r = toks("def foo?(x)\n  @a = :sym; $g = \"v#{x}\" # c\nend", .ruby)
        XCTAssertTrue(r.contains(Tok("foo?", .function)))
        XCTAssertTrue(r.contains(Tok("@a", .variable)))
        XCTAssertTrue(r.contains(Tok(":sym", .constant)))
        XCTAssertTrue(r.contains(Tok("# c", .comment)))
        XCTAssertTrue(r.contains(Tok("end", .keyword)))

        let p = toks("<?php $x = 'a'; function f() { return NULL; } ?>", .php)
        XCTAssertTrue(p.contains(Tok("<?php", .preprocessor)))
        XCTAssertTrue(p.contains(Tok("$x", .variable)))
        XCTAssertTrue(p.contains(Tok("NULL", .constant)), "case-insensitive constants")
    }

    func testSQLCaseInsensitiveKeywordsAndQuotes() {
        let t = toks("select Id, 'it''s' FROM t WhErE x = 1 -- c\n", .sql)
        XCTAssertTrue(t.contains(Tok("select", .keyword)))
        XCTAssertTrue(t.contains(Tok("FROM", .keyword)))
        XCTAssertTrue(t.contains(Tok("WhErE", .keyword)))
        XCTAssertTrue(t.contains(Tok("'it''s'", .string)))
        XCTAssertTrue(t.contains(Tok("-- c", .comment)))
        XCTAssertNil(kind(of: "Id", in: "select Id from t", .sql))
    }

    // MARK: - Markup & data

    func testHTML() {
        let code = "<!DOCTYPE html><div class=\"a\" id=x>&amp; hi<!-- c --></div><script>let a = 1;</script><style>p { color: red; }</style>"
        let t = toks(code, .html)
        XCTAssertTrue(t.contains(Tok("<!DOCTYPE html>", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("div", .tag)))
        XCTAssertTrue(t.contains(Tok("class", .attribute)))
        XCTAssertTrue(t.contains(Tok("\"a\"", .string)))
        XCTAssertTrue(t.contains(Tok("x", .string)), "unquoted attribute value")
        XCTAssertTrue(t.contains(Tok("&amp;", .constant)))
        XCTAssertTrue(t.contains(Tok("<!-- c -->", .comment)))
        XCTAssertTrue(t.contains(Tok("let", .keyword)), "script body is JavaScript")
        XCTAssertTrue(t.contains(Tok("color", .property)), "style body is CSS")
    }

    func testXMLProcessingInstructionAndCDATA() {
        let t = toks("<?xml version=\"1.0\"?><a b='1'><![CDATA[<x>]]></a>", .xml)
        XCTAssertTrue(t.contains(Tok("<?xml version=\"1.0\"?>", .preprocessor)))
        XCTAssertTrue(t.contains(Tok("<![CDATA[<x>]]>", .string)))
        XCTAssertTrue(t.contains(Tok("'1'", .string)))
    }

    func testCSS() {
        let code = "@media (max-width: 600px) { .a > #b:hover { color: #fff; margin: 0 1.5em !important; background: url(x.png); --v: var(--w) } }"
        let t = toks(code, .css)
        XCTAssertTrue(t.contains(Tok("@media", .keyword)))
        XCTAssertTrue(t.contains(Tok(".a", .attribute)))
        XCTAssertTrue(t.contains(Tok("#b", .attribute)))
        XCTAssertTrue(t.contains(Tok(":hover", .keyword)))
        XCTAssertTrue(t.contains(Tok("color", .property)))
        XCTAssertTrue(t.contains(Tok("#fff", .number)))
        XCTAssertTrue(t.contains(Tok("1.5em", .number)))
        XCTAssertTrue(t.contains(Tok("!important", .keyword)))
        XCTAssertTrue(t.contains(Tok("x.png", .string)))
        XCTAssertTrue(t.contains(Tok("--v", .variable)))
        XCTAssertTrue(t.contains(Tok("var", .function)))
    }

    func testJSONKeysVsValues() {
        let t = toks("{\"k\": \"v\", \"n\": -1.5e3, \"b\": true, \"z\": null, \"e\": \"a\\\"b\"}", .json)
        XCTAssertTrue(t.contains(Tok("\"k\"", .property)))
        XCTAssertTrue(t.contains(Tok("\"v\"", .string)))
        XCTAssertTrue(t.contains(Tok("-1.5e3", .number)))
        XCTAssertTrue(t.contains(Tok("true", .constant)))
        XCTAssertTrue(t.contains(Tok("null", .constant)))
        XCTAssertTrue(t.contains(Tok("\"a\\\"b\"", .string)))
    }

    func testYAML() {
        let code = "---\n# c\nkey: value # trailing\nlist:\n  - a: 1\n  - \"q\"\nb: true\nurl: http://x:80\nblock: |\n  text: not a key\nnext: &anc [a, b]\n"
        let t = toks(code, .yaml)
        XCTAssertTrue(t.contains(Tok("---", .keyword)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertTrue(t.contains(Tok("key", .property)))
        XCTAssertTrue(t.contains(Tok("value", .string)))
        XCTAssertTrue(t.contains(Tok("# trailing", .comment)))
        XCTAssertTrue(t.contains(Tok("a", .property)))
        XCTAssertTrue(t.contains(Tok("1", .number)))
        XCTAssertTrue(t.contains(Tok("true", .constant)))
        XCTAssertTrue(t.contains(Tok("http://x:80", .string)), "colon without space is not a key separator")
        XCTAssertTrue(t.contains(Tok("text: not a key", .string)), "block scalar content")
        XCTAssertTrue(t.contains(Tok("&anc", .variable)))
    }

    func testTOML() {
        let t = toks("[server]\nname = \"x\" # c\nport = 8080\nd = 1979-05-27T07:32:00Z\n[[arr]]\na.b = true\nm = '''lit\n'''\n", .toml)
        XCTAssertTrue(t.contains(Tok("[server]", .type)))
        XCTAssertTrue(t.contains(Tok("name", .property)))
        XCTAssertTrue(t.contains(Tok("\"x\"", .string)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertTrue(t.contains(Tok("8080", .number)))
        XCTAssertTrue(t.contains(Tok("1979-05-27T07:32:00Z", .number)))
        XCTAssertTrue(t.contains(Tok("[[arr]]", .type)))
        XCTAssertTrue(t.contains(Tok("true", .constant)))
        XCTAssertTrue(t.contains(Tok("'''lit\n'''", .string)))
    }

    // MARK: - Shell family

    func testShell() {
        let code = "if [ -f \"$HOME/x\" ]; then\n  echo \"hi ${USER}\" | grep -v x # c\nfi\nFOO=bar ls $1\ncat <<EOF\nbody\nEOF\necho done"
        let t = toks(code, .shell)
        XCTAssertTrue(t.contains(Tok("if", .keyword)))
        XCTAssertTrue(t.contains(Tok("$HOME", .variable)))
        XCTAssertTrue(t.contains(Tok("${USER}", .variable)))
        XCTAssertTrue(t.contains(Tok("echo", .function)))
        XCTAssertTrue(t.contains(Tok("grep", .function)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertTrue(t.contains(Tok("FOO", .variable)))
        XCTAssertNil(kind(of: "-f", in: code, .shell))
        XCTAssertNil(kind(of: "bar", in: code, .shell), "assignment value is not a command")
        XCTAssertTrue(t.contains(Tok("ls", .function)))
        XCTAssertTrue(t.contains(Tok("$1", .variable)))
        XCTAssertTrue(t.contains(Tok("body\n", .string)), "heredoc body")
        XCTAssertNil(kind(of: "done", in: code, .shell), "argument, not keyword")
    }

    func testShellHashInsideWordIsNotComment() {
        XCTAssertNil(toks("echo a#b", .shell).first { $0.kind == .comment })
    }

    func testDockerfile() {
        let code = "FROM node:18 AS build\n# c\nRUN apt-get update && \\\n    apt-get install -y curl\nENV A=1 B=$X\nCMD [\"node\", \"x.js\"]"
        let t = toks(code, .dockerfile)
        XCTAssertTrue(t.contains(Tok("FROM", .keyword)))
        XCTAssertTrue(t.contains(Tok("AS", .keyword)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertEqual(t.filter { $0 == Tok("apt-get", .function) }.count, 2, "continuation lines are shell")
        XCTAssertTrue(t.contains(Tok("A", .property)))
        XCTAssertTrue(t.contains(Tok("$X", .variable)))
        XCTAssertTrue(t.contains(Tok("\"node\"", .string)))
    }

    func testMakefile() {
        let code = "CC := gcc\nall: main.o $(OBJS)\n\t$(CC) -o $@ $^ # c\n.PHONY: all\nifeq ($(X),1)\nendif"
        let t = toks(code, .makefile)
        XCTAssertTrue(t.contains(Tok("CC", .variable)))
        XCTAssertTrue(t.contains(Tok(":=", .operator)))
        XCTAssertTrue(t.contains(Tok("all", .function)))
        XCTAssertTrue(t.contains(Tok("$(OBJS)", .variable)))
        XCTAssertTrue(t.contains(Tok("$(CC)", .variable)))
        XCTAssertTrue(t.contains(Tok("$@", .variable)))
        XCTAssertTrue(t.contains(Tok("# c", .comment)))
        XCTAssertTrue(t.contains(Tok(".PHONY", .keyword)))
        XCTAssertTrue(t.contains(Tok("ifeq", .keyword)))
    }

    // MARK: - Markdown

    func testMarkdownBlocksAndInlines() {
        let code = """
        ---
        title: x
        ---
        # Head

        Some *em* and **strong** and `code` [link](http://x) https://y.com.

        - item
        - [ ] task
        1. one
        > quote *e*

        ***

        Setext
        ===
        """
        let t = toks(code, .markdown)
        XCTAssertTrue(t.contains(Tok("title", .property)), "front matter is YAML")
        XCTAssertTrue(t.contains(Tok("# Head", .heading)))
        XCTAssertTrue(t.contains(Tok("*em*", .emphasis)))
        XCTAssertTrue(t.contains(Tok("**strong**", .strong)))
        XCTAssertTrue(t.contains(Tok("`code`", .codeSpan)))
        XCTAssertTrue(t.contains(Tok("[link](http://x)", .link)))
        XCTAssertTrue(t.contains(Tok("https://y.com", .link)), "trailing period excluded")
        XCTAssertTrue(t.contains(Tok("-", .listMarker)))
        XCTAssertTrue(t.contains(Tok("[ ]", .listMarker)))
        XCTAssertTrue(t.contains(Tok("1.", .listMarker)))
        XCTAssertTrue(t.contains(Tok("> quote ", .quote)))
        XCTAssertTrue(t.contains(Tok("*e*", .emphasis)))
        XCTAssertTrue(t.contains(Tok("***", .rule)))
        XCTAssertTrue(t.contains(Tok("Setext", .heading)))
        XCTAssertTrue(t.contains(Tok("===", .heading)))
    }

    func testMarkdownFencedCodeIsHighlightedInItsLanguage() {
        let code = "text\n\n```swift\nlet a = \"*not em*\"\n```\n\n```\n# not heading\n```\nafter *x*"
        let t = toks(code, .markdown)
        XCTAssertTrue(t.contains(Tok("```swift", .codeBlock)))
        XCTAssertTrue(t.contains(Tok("let", .keyword)))
        XCTAssertTrue(t.contains(Tok("\"*not em*\"", .string)))
        XCTAssertTrue(t.contains(Tok("# not heading", .codeBlock)))
        XCTAssertFalse(t.contains { $0.kind == .heading })
        XCTAssertTrue(t.contains(Tok("*x*", .emphasis)), "lexing resumes after the fence")
    }

    func testMarkdownUnterminatedFenceAndIntrawordUnderscore() {
        let t = toks("```\ncode *x*", .markdown)
        XCTAssertEqual(t.last, Tok("code *x*", .codeBlock))
        XCTAssertFalse(toks("snake_case_name here", .markdown).contains { $0.kind == .emphasis })
        XCTAssertTrue(toks("a _b_ c", .markdown).contains(Tok("_b_", .emphasis)))
    }

    func testMarkdownCodeSpanProtectsEmphasis() {
        let t = toks("`*a*` and *b*", .markdown)
        XCTAssertTrue(t.contains(Tok("`*a*`", .codeSpan)))
        XCTAssertTrue(t.contains(Tok("*b*", .emphasis)))
        XCTAssertFalse(t.contains(Tok("*a*", .emphasis)))
    }

    // MARK: - Invariants

    func testAllLanguagesProduceWellFormedTokens() {
        let corpus = [
            "func main() { let x = \"a\\\"\" + 'b' /* c */ // d\n}",
            "<a href=\"x\">&amp;</a> # h\n- l\n`c` **s** {\"k\": [1, true]}",
            "key: value\n  - item\n[t]\na = 'x'\n$VAR ${X} $(Y) @at #[attr] r#\"raw\"#",
            "\"unterminated\n'also\n/* open\n<!-- open\n```\nfence",
            "", "\n", "\"", "'", "`", "/", "<", "#", "$", "@", "\\", "*", "[", "{", "---", "```",
            "😀 é \u{0} \r\n\r mixed\r\nendings",
        ]
        for lang in Language.allCases {
            for code in corpus {
                let tokens = SyntaxHighlighter.shared.tokens(in: code, language: lang)
                assertWellFormed(tokens, length: (code as NSString).length)
            }
        }
    }

    func testRandomInputIsWellFormed() {
        var rng = SeededGenerator(seed: 42)
        let alphabet = Array("abcXYZ019_ \n\t\"'`/*#<>{}[]()=:;,.-+!?$@&|\\~%^😀é")
        for lang in Language.allCases {
            for _ in 0..<40 {
                let len = Int.random(in: 0..<300, using: &rng)
                let code = String((0..<len).map { _ in alphabet.randomElement(using: &rng)! })
                let tokens = SyntaxHighlighter.shared.tokens(in: code, language: lang)
                assertWellFormed(tokens, length: (code as NSString).length)
            }
        }
    }

    func testNSStringOverloadMatchesString() {
        let code = "let a = \"😀\" // x\nfunc f() {}"
        XCTAssertEqual(SyntaxHighlighter.shared.tokens(in: code, language: .swift),
                       SyntaxHighlighter.shared.tokens(in: code as NSString, language: .swift))
    }

    // MARK: - Performance

    func testLargeFilePerformance() {
        let unit = """
        /// Doc comment for the thing.
        public final class Thing<T: Hashable>: NSObject {
            private var items: [String: Int] = ["a": 1, "b": 0x2F]
            func compute(_ value: Double, label: String = "x\\(value)") -> Bool {
                guard value > 1.5e3 else { return false } // trailing
                return items.keys.contains { $0.hasPrefix("prefix") } && value != .nan
            }
        }

        """
        let code = String(repeating: unit, count: max(1, 1_100_000 / unit.utf16.count))
        XCTAssertGreaterThan(code.utf16.count, 1_000_000)
        let start = Date()
        let tokens = SyntaxHighlighter.shared.tokens(in: code, language: .swift)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(tokens.count, 100_000)
        #if DEBUG
        let budget = 5.0     // unoptimised test builds are ~10x slower
        #else
        let budget = 0.5
        #endif
        XCTAssertLessThan(elapsed, budget, "tokenizing 1MB took \(elapsed)s")

        let md = String(repeating: "# Title\n\nSome *text* with `code` and [a link](http://x).\n\n- item **b**\n\n```js\nlet a = 1;\n```\n", count: 12_000)
        let mdStart = Date()
        _ = SyntaxHighlighter.shared.tokens(in: md, language: .markdown)
        XCTAssertLessThan(Date().timeIntervalSince(mdStart), budget)
    }
}

/// Deterministic RNG for fuzz-style tests.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
