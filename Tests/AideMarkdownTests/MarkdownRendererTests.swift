import XCTest
import CryptoKit
import AideCore
@testable import AideMarkdown

final class MarkdownRendererTests: XCTestCase {
    let renderer = MarkdownRenderer()

    private func render(_ md: String) -> String { renderer.renderFragment(md) }

    // MARK: Headings & anchors

    func testHeadingAnchorsAreGitHubStyle() {
        let html = render("# Hello, World!\n\n## API `v2` & Friends\n\n### Ünïcode Straße")
        XCTAssertTrue(html.contains("<h1 id=\"hello-world\" data-line=\"1\">"), html)
        XCTAssertTrue(html.contains("id=\"api-v2--friends\""), html)
        XCTAssertTrue(html.contains("id=\"ünïcode-straße\""), html)
    }

    func testDuplicateAnchorsAreDeduplicated() {
        let html = render("# Intro\n\n# Intro\n\n## Intro\n")
        XCTAssertTrue(html.contains("id=\"intro\""))
        XCTAssertTrue(html.contains("id=\"intro-1\""))
        XCTAssertTrue(html.contains("id=\"intro-2\""))
    }

    func testSlugger() {
        XCTAssertEqual(HeadingSlugger.slug("What's new?"), "whats-new")
        XCTAssertEqual(HeadingSlugger.slug("a_b-c d"), "a_b-c-d")
        var s = HeadingSlugger()
        XCTAssertEqual(s.uniqueSlug("x"), "x")
        XCTAssertEqual(s.uniqueSlug("x"), "x-1")
        XCTAssertEqual(s.uniqueSlug("x-1"), "x-1-1")
        XCTAssertEqual(s.uniqueSlug("x"), "x-2")
        XCTAssertEqual(s.uniqueSlug("!!!"), "section")
    }

    // MARK: data-line

    func testDataLineOnBlocks() {
        let md = """
        # Title

        Paragraph one.

        - item

        > quote

        ```swift
        let x = 1
        ```

        ---
        """
        let html = render(md)
        XCTAssertTrue(html.contains("<h1 id=\"title\" data-line=\"1\">"), html)
        XCTAssertTrue(html.contains("<p data-line=\"3\">Paragraph one.</p>"), html)
        XCTAssertTrue(html.contains("<ul data-line=\"5\">"), html)
        XCTAssertTrue(html.contains("<li data-line=\"5\">item</li>"), html)
        XCTAssertTrue(html.contains("<blockquote data-line=\"7\">"), html)
        XCTAssertTrue(html.contains("data-line=\"9\"><code class=\"language-swift\">"), html)
        XCTAssertTrue(html.contains("<hr data-line=\"13\" />"), html)
    }

    // MARK: Inline

    func testInlineFormatting() {
        let html = render("*em* **strong** ~~gone~~ `co<de>` [link](https://x.com \"T\") ![alt](img.png)")
        XCTAssertTrue(html.contains("<em>em</em>"))
        XCTAssertTrue(html.contains("<strong>strong</strong>"))
        XCTAssertTrue(html.contains("<del>gone</del>"))
        XCTAssertTrue(html.contains("<code>co&lt;de&gt;</code>"))
        XCTAssertTrue(html.contains("<a href=\"https://x.com\" title=\"T\">link</a>"))
        XCTAssertTrue(html.contains("<img src=\"img.png\" alt=\"alt\" />"))
    }

    func testAutolink() {
        let html = render("Visit <https://example.com> now")
        XCTAssertTrue(html.contains("<a href=\"https://example.com\">https://example.com</a>"), html)
    }

    func testBreaks() {
        let html = render("line one  \nline two\nline three")
        XCTAssertTrue(html.contains("line one<br />\nline two\nline three"), html)
    }

    func testNoSmartQuotes() {
        let html = render("\"quoted\" -- dash")
        XCTAssertTrue(html.contains("&quot;quoted&quot; -- dash"), html)
    }

    // MARK: Escaping

    func testScriptInTextIsEscaped() {
        let html = render("Text with \\<script>alert(1)\\</script> & stuff")
        XCTAssertFalse(html.contains("<script>"), html)
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt; &amp; stuff"), html)
    }

    func testCodeIsEscaped() {
        let html = render("```\n<script>alert(1)</script>\n```")
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;"))
    }

    func testJavascriptURLsNeutralised() {
        let html = render("[x](javascript:alert(1))")
        XCTAssertFalse(html.contains("javascript:"), html)
    }

    func testAttributeEscaping() {
        let html = render("[x](https://a.com/?q=\"&b=1 \"t'itle\")")
        XCTAssertTrue(html.contains("title=\"t&#39;itle\""), html)
    }

    func testHTMLPassthrough() {
        let html = render("<div align=\"center\">\n<b>hi</b>\n</div>\n\nInline <kbd>Cmd</kbd>.")
        XCTAssertTrue(html.contains("<div align=\"center\">\n<b>hi</b>\n</div>"), html)
        XCTAssertTrue(html.contains("<kbd>Cmd</kbd>"))
    }

    // MARK: Code

    func testFencedCodeLanguageClass() {
        let html = render("```js title=x\nconst a = 1;\n```")
        XCTAssertTrue(html.contains("<code class=\"language-js\">"), html)
        XCTAssertTrue(html.contains("data-lang=\"JavaScript\""), html)
        let text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        XCTAssertTrue(text.contains("const a = 1;"), html)
        XCTAssertTrue(html.contains("<span class=\"tok-keyword\">const</span>"), html)
    }

    func testUnknownLanguageAndIndentedCode() {
        let html = render("```weird\nx < y\n```\n\n    indented <b>\n")
        XCTAssertTrue(html.contains("<code class=\"language-weird\">x &lt; y</code>"), html)
        XCTAssertTrue(html.contains("<pre data-line=\"5\"><code>indented &lt;b&gt;</code></pre>"), html)
    }

    func testMermaid() {
        let html = render("```mermaid\ngraph TD; A-->B\n```")
        XCTAssertTrue(html.contains("<pre class=\"mermaid\""), html)
        XCTAssertTrue(html.contains("A--&gt;B"))
    }

    func testMermaidBlockCarriesLineForScrollSync() {
        let html = renderer.renderFragment("intro\n\n```mermaid\ngraph TD; A-->B\n```", showFrontMatter: true,
                                           extensions: MarkdownExtension.defaultSet)
        XCTAssertTrue(html.contains("<div class=\"mermaid-block\" data-line=\"3\"><pre class=\"mermaid\" data-lang=\"Mermaid\">"), html)
    }

    func testMermaidOffLeavesSource() {
        let html = renderer.renderFragment("```mermaid\ngraph TD; A-->B\n```", showFrontMatter: true,
                                           extensions: MarkdownExtension.defaultSet.subtracting([.mermaid]))
        XCTAssertFalse(html.contains("mermaid-block"), html)
        XCTAssertTrue(html.contains("<pre class=\"mermaid\""), html)
    }

    func testDiagramScriptSources() {
        let md = "```mermaid\ngraph TD; A-->B\n```"
        let ext = MarkdownExtension.defaultSet
        let preview = renderer.renderDocument(md, title: "t", baseURL: nil, options: .init(extensions: ext))
        XCTAssertTrue(preview.contains(DiagramScript.bundledURL))
        XCTAssertTrue(preview.contains("window.aideRenderDiagrams"))

        var exportOptions = MarkdownDocumentOptions.export
        exportOptions.extensions = ext
        let export = renderer.renderDocument(md, title: "t", baseURL: nil, options: exportOptions)
        XCTAssertTrue(export.contains(DiagramScript.cdnURL))
        XCTAssertTrue(export.contains(DiagramScript.mermaidIntegrity))
        XCTAssertFalse(export.contains(DiagramScript.bundledURL))

        var printOptions = MarkdownDocumentOptions.print
        printOptions.extensions = ext
        let printed = renderer.renderDocument(md, title: "t", baseURL: nil, options: printOptions)
        XCTAssertTrue(printed.contains(DiagramScript.bundledURL))
        XCTAssertTrue(printed.contains("var fixed = \"light\""))

        let plain = renderer.renderDocument("# No diagrams", title: "t", baseURL: nil, options: exportOptions)
        XCTAssertFalse(plain.contains("aideRenderDiagrams"))
    }

    func testBundledMermaidMatchesPinnedIntegrity() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "mermaid.min", withExtension: "js"))
        let data = try Data(contentsOf: url)
        // The bundled copy must be byte-identical to the CDN file exports load with this integrity.
        let digest = "sha384-" + Data(SHA384.hash(data: data)).base64EncodedString()
        XCTAssertEqual(digest, DiagramScript.mermaidIntegrity)
    }

    // MARK: Lists

    func testTaskList() {
        let html = render("- [x] done\n- [ ] todo\n")
        XCTAssertTrue(html.contains("<ul class=\"contains-task-list\" data-line=\"1\">"), html)
        XCTAssertTrue(html.contains("<li class=\"task-list-item\" data-line=\"1\"><input type=\"checkbox\" class=\"task-list-item-checkbox\" disabled checked /> done</li>"), html)
        XCTAssertTrue(html.contains("disabled /> todo"), html)
    }

    func testOrderedAndNestedLists() {
        let html = render("3. three\n4. four\n   - nested\n")
        XCTAssertTrue(html.contains("<ol start=\"3\" data-line=\"1\">"), html)
        XCTAssertTrue(html.contains("four\n<ul data-line=\"3\">"), html)
    }

    func testTightVersusLooseLists() {
        let tight = render("- a\n- b\n"); XCTAssertTrue(tight.contains("<li data-line=\"1\">a</li>"), tight)
        let loose = render("- a\n\n- b\n")
        XCTAssertTrue(loose.contains("<p data-line=\"1\">a</p>"), loose)
    }

    // MARK: Tables

    func testTableAlignment() {
        let md = """
        | Left | Center | Right | None |
        |:-----|:------:|------:|------|
        | a    | b      | c     | d    |
        """
        let html = render(md)
        XCTAssertTrue(html.contains("<table data-line=\"1\">"), html)
        XCTAssertTrue(html.contains("<th style=\"text-align: left\">Left</th>"), html)
        XCTAssertTrue(html.contains("<th style=\"text-align: center\">Center</th>"), html)
        XCTAssertTrue(html.contains("<td style=\"text-align: right\">c</td>"), html)
        XCTAssertTrue(html.contains("<td>d</td>"), html)
        XCTAssertTrue(html.contains("<tbody>"))
    }

    // MARK: Alerts

    func testAlerts() {
        for kind in ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"] {
            let html = render("> [!\(kind)]\n> Be careful.\n")
            let lower = kind.lowercased()
            XCTAssertTrue(html.contains("<div class=\"markdown-alert markdown-alert-\(lower)\" data-line=\"1\">"), html)
            XCTAssertTrue(html.contains("<p class=\"markdown-alert-title\">"), html)
            XCTAssertTrue(html.contains("<p>Be careful.</p>"), html)
            XCTAssertFalse(html.contains("<blockquote"))
        }
    }

    func testAlertWithMultipleParagraphsAndPlainQuote() {
        let html = render("> [!tip]\n>\n> First\n>\n> Second\n\n> [!BOGUS]\n> no\n")
        XCTAssertTrue(html.contains("markdown-alert-tip"), html)
        XCTAssertTrue(html.contains("First</p>"))
        XCTAssertTrue(html.contains("Second</p>"))
        XCTAssertTrue(html.contains("<blockquote data-line=\"7\">"), html)
    }

    // MARK: Front matter

    func testFrontMatterStrippedAndLinesPreserved() {
        let md = "---\ntitle: Hello\ntags: a\n---\n# Heading\n"
        let html = render(md)
        XCTAssertTrue(html.contains("<details class=\"front-matter\""), html)
        XCTAssertTrue(html.contains("<th>title</th><td>Hello</td>"), html)
        XCTAssertTrue(html.contains("<h1 id=\"heading\" data-line=\"5\">"), html)
        XCTAssertFalse(html.contains("<hr"))
        let hidden = renderer.renderFragment(md, showFrontMatter: false)
        XCTAssertFalse(hidden.contains("front-matter"))
    }

    func testLeadingThematicBreakIsNotFrontMatter() {
        let html = render("---\n\nText\n\n---\n")
        XCTAssertTrue(html.contains("<hr"), html)
        XCTAssertFalse(html.contains("front-matter"))
    }

    // MARK: Document

    func testRenderDocument() {
        let base = URL(fileURLWithPath: "/tmp/docs/readme.md")
        let html = renderer.renderDocument("# Hi <there>", title: "A <b> title", baseURL: base)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("<base href=\"file:///tmp/docs/readme.md\">"), html)
        XCTAssertTrue(html.contains("<title>A &lt;b&gt; title</title>"))
        XCTAssertTrue(html.contains("id=\"aide-content\""))
        XCTAssertTrue(html.contains("max-width: 900px"), "bundled CSS should be inlined")
        XCTAssertTrue(html.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(html.contains("window.aideScrollToLine"))
        XCTAssertTrue(html.contains("Content-Security-Policy"))
        let noMath = renderer.renderDocument("# Hi", title: "t", baseURL: base,
                                             options: .init(extensions: MarkdownExtension.defaultSet.subtracting([.math])))
        XCTAssertFalse(noMath.contains("http://") || noMath.contains("https://"), "no external resources without math")
    }

    func testExportDocumentHasNoScripts() {
        let html = renderer.renderDocument("text", title: "t", baseURL: nil, options: .print)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("<base"))
        XCTAssertTrue(html.contains("scheme-light"))
    }

    // MARK: Outline & statistics

    func testOutline() {
        let md = "---\nk: v\n---\n# One\n\ntext\n\n## Two *em*\n\n## Two em\n\nSetext\n------\n"
        let items = renderer.outline(of: md)
        XCTAssertEqual(items.map(\.level), [1, 2, 2, 2])
        XCTAssertEqual(items.map(\.title), ["One", "Two em", "Two em", "Setext"])
        XCTAssertEqual(items.map(\.anchor), ["one", "two-em", "two-em-1", "setext"])
        XCTAssertEqual(items.map(\.sourceLine), [4, 8, 10, 12])
    }

    func testOutlineAnchorsMatchRenderedIDs() {
        let md = "# A\n## A\n### B?\n"
        let html = render(md)
        for item in renderer.outline(of: md) {
            XCTAssertTrue(html.contains("id=\"\(item.anchor)\""), item.anchor)
        }
    }

    func testStatistics() {
        let md = "# Title here\n\nSome **bold** words, and [a link](http://x.y).\n\n- one\n- two\n"
        let stats = renderer.statistics(of: md)
        XCTAssertEqual(stats.words, 10)
        XCTAssertEqual(stats.characters, md.count)
        XCTAssertEqual(stats.lines, 6)
        XCTAssertEqual(stats.readingMinutes, 1)
        XCTAssertEqual(renderer.statistics(of: "").readingMinutes, 0)
        let long = String(repeating: "word ", count: 450)
        XCTAssertEqual(renderer.statistics(of: long).readingMinutes, 3)
    }

    func testStatisticsIgnoreFrontMatter() {
        XCTAssertEqual(renderer.statistics(of: "---\ntitle: a b c\n---\nhello world").words, 2)
    }
}
