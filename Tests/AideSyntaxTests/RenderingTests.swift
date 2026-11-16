import XCTest
import AppKit
import AideCore
@testable import AideSyntax

final class RenderingTests: XCTestCase {

    func testHighlightedHTMLEscapesAndWraps() {
        let html = SyntaxHighlighter.shared.highlightedHTML("if a < b && c > \"d\" { 'e' }", language: .swift)
        XCTAssertTrue(html.contains("<span class=\"tok-keyword\">if</span>"))
        XCTAssertTrue(html.contains("&lt;"))
        XCTAssertTrue(html.contains("&amp;&amp;"))
        XCTAssertTrue(html.contains("&gt;"))
        XCTAssertTrue(html.contains("<span class=\"tok-string\">&quot;d&quot;</span>"))
        XCTAssertFalse(html.contains("< b"), "raw angle bracket leaked")
    }

    func testHighlightedHTMLPlainTextOnlyEscapes() {
        XCTAssertEqual(SyntaxHighlighter.shared.highlightedHTML("<a & 'b'>", language: .plainText),
                       "&lt;a &amp; &#39;b&#39;&gt;")
    }

    func testHighlightedHTMLRoundTripsText() {
        // Stripping tags and unescaping must give back the original code.
        let code = "<div class=\"x\">a &amp; 😀</div>\n<script>if (a<b) {}</script>"
        let html = SyntaxHighlighter.shared.highlightedHTML(code, language: .html)
        let stripped = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        XCTAssertEqual(stripped, code)
    }

    func testHighlightedHTMLIsThreadSafe() {
        let code = String(repeating: "func f() { return \"x\" } // c\n", count: 200)
        let expected = SyntaxHighlighter.shared.highlightedHTML(code, language: .swift)
        DispatchQueue.concurrentPerform(iterations: 16) { i in
            let lang: Language = i % 2 == 0 ? .swift : .markdown
            let out = SyntaxHighlighter.shared.highlightedHTML(code, language: lang)
            if lang == .swift { XCTAssertEqual(out, expected) }
        }
    }

    func testAttributedStringColorsTokens() {
        let theme = SyntaxTheme.light
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let s = SyntaxHighlighter.shared.attributedString("let x = 1", language: .swift, theme: theme, font: font)
        XCTAssertEqual(s.string, "let x = 1")
        XCTAssertEqual(s.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.color(for: .keyword))
        XCTAssertEqual(s.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor, theme.foreground)
        XCTAssertEqual(s.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor, theme.color(for: .number))

        let md = SyntaxHighlighter.shared.attributedString("# Head", language: .markdown, theme: theme, font: font)
        let headingFont = md.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: headingFont!).contains(.boldFontMask))
    }

    func testThemesAndCSS() {
        XCTAssertFalse(SyntaxTheme.light.isDark)
        XCTAssertTrue(SyntaxTheme.dark.isDark)
        XCTAssertNotEqual(SyntaxTheme.light.color(for: .keyword), SyntaxTheme.dark.color(for: .keyword))
        for kind in TokenKind.allCases {
            XCTAssertNotNil(SyntaxTheme.light.colors[kind], "light missing \(kind)")
            XCTAssertNotNil(SyntaxTheme.dark.colors[kind], "dark missing \(kind)")
        }
        XCTAssertTrue(SyntaxTheme.current(for: NSAppearance(named: .darkAqua)).isDark)
        XCTAssertFalse(SyntaxTheme.current(for: NSAppearance(named: .aqua)).isDark)

        let adaptive = SyntaxTheme.light.css()
        XCTAssertTrue(adaptive.contains(".tok-keyword { color: #9b2393; }"))
        XCTAssertTrue(adaptive.contains("@media (prefers-color-scheme: dark)"))
        XCTAssertTrue(adaptive.contains("  .tok-keyword { color: #fc5fa3; }"))
        XCTAssertFalse(adaptive.contains("tok-plain"))

        let flatLight = SyntaxTheme.light.css(adaptive: false)
        XCTAssertFalse(flatLight.contains("@media"))
        let dark = SyntaxTheme.dark.css()
        XCTAssertFalse(dark.contains("@media"))
        XCTAssertTrue(dark.contains(".tok-heading { color: #6bdfff; font-weight: 600; }"))
        XCTAssertTrue(SyntaxTheme.light.css(selectorPrefix: ".md").contains(".md .tok-string"))
    }

    func testLineIndex() {
        let idx = LineIndex("a\nbb\r\nccc\rd\n")
        XCTAssertEqual(idx.lineCount, 5)
        XCTAssertEqual(idx.lineStarts, [0, 2, 6, 10, 12])
        XCTAssertEqual(idx.range(ofLine: 1), NSRange(location: 2, length: 2))
        XCTAssertEqual(idx.range(ofLine: 1, includingTerminator: true), NSRange(location: 2, length: 4))
        XCTAssertEqual(idx.range(ofLine: 2), NSRange(location: 6, length: 3))
        XCTAssertEqual(idx.range(ofLine: 4), NSRange(location: 12, length: 0))
        XCTAssertEqual(idx.line(at: 0), 0)
        XCTAssertEqual(idx.line(at: 3), 1)
        XCTAssertEqual(idx.line(at: 6), 2)
        XCTAssertEqual(idx.line(at: 100), 4)
        XCTAssertEqual(LineIndex("").lineCount, 1)
    }

    func testEditorFontDefaults() {
        XCTAssertTrue(EditorFont.font(size: 15).isFixedPitch)
        XCTAssertEqual(EditorFont.font(size: 15).pointSize, 15)
        XCTAssertTrue((1...16).contains(EditorFont.tabWidth))
    }
}
