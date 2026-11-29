import XCTest
import AideCore
@testable import AideMarkdown

final class MarkdownExtensionTests: XCTestCase {
    private func render(_ md: String, _ ext: Set<MarkdownExtension>) -> String {
        MarkdownRenderer.shared.renderFragment(md, showFrontMatter: false, extensions: ext)
    }
    private let none: Set<MarkdownExtension> = []

    func testDefaults() {
        XCTAssertEqual(MarkdownExtension.defaultSet,
                       [.tables, .fencedCode, .intraWordEmphasis, .strikethrough, .footnotes])
        let defaults = UserDefaults(suiteName: "aide.ext.test")!
        defaults.removePersistentDomain(forName: "aide.ext.test")
        XCTAssertEqual(MarkdownExtension.enabled(in: defaults), MarkdownExtension.defaultSet)
        defaults.set(true, forKey: MarkdownExtension.highlight.settingsKey)
        defaults.set(false, forKey: MarkdownExtension.tables.settingsKey)
        let enabled = MarkdownExtension.enabled(in: defaults)
        XCTAssertTrue(enabled.contains(.highlight))
        XCTAssertFalse(enabled.contains(.tables))
        defaults.removePersistentDomain(forName: "aide.ext.test")
    }

    func testSmartypants() {
        let md = "\"Hi\" -- it's --- done..."
        XCTAssertTrue(render(md, [.smartypants]).contains("“Hi” – it’s — done…"), render(md, [.smartypants]))
        XCTAssertTrue(render(md, none).contains("&quot;Hi&quot; -- it's --- done..."), render(md, none))
    }

    func testTables() {
        let md = "| a | b |\n|---|---|\n| 1 | **2** |\n"
        XCTAssertTrue(render(md, [.tables]).contains("<table"))
        let off = render(md, none)
        XCTAssertFalse(off.contains("<table"), off)
        XCTAssertTrue(off.contains("| a | b |"), off)
        XCTAssertTrue(off.contains("<strong>2</strong>"), off)
        XCTAssertTrue(off.contains("data-line=\"1\""), off)
    }

    func testFencedCode() {
        let md = "```swift\nlet x = 1\n```\n\n    indented\n"
        XCTAssertTrue(render(md, [.fencedCode]).contains("data-lang=\"Swift\""))
        let off = render(md, none)
        XCTAssertTrue(off.contains("<p data-line=\"1\"><code>let x = 1</code></p>"), off)
        XCTAssertTrue(off.contains("<pre data-line=\"5\"><code>indented</code></pre>"), off)
    }

    func testIntraWordEmphasis() {
        let md = "foo*bar*baz and *word* and snake__case__x"
        XCTAssertTrue(render(md, [.intraWordEmphasis]).contains("foo<em>bar</em>baz"))
        let off = render(md, none)
        XCTAssertTrue(off.contains("foo*bar*baz"), off)
        XCTAssertTrue(off.contains("<em>word</em>"), off)
    }

    func testStrikethrough() {
        XCTAssertTrue(render("a ~~gone~~ b", [.strikethrough]).contains("<del>gone</del>"))
        XCTAssertTrue(render("a ~~gone~~ b", none).contains("a ~~gone~~ b"))
    }

    func testUnderline() {
        let md = "_under_ and *em*"
        let on = render(md, [.underline])
        XCTAssertTrue(on.contains("<u>under</u>") && on.contains("<em>em</em>"), on)
        XCTAssertTrue(render(md, none).contains("<em>under</em>"))
    }

    func testQuote() {
        XCTAssertTrue(render("say \"hello there\" now", [.quote]).contains("say <q>hello there</q> now"))
        XCTAssertTrue(render("say \"hi\" now", [.quote, .smartypants]).contains("<q>hi</q>"))
        XCTAssertFalse(render("say \"hi\" now", none).contains("<q>"))
    }

    func testHighlight() {
        XCTAssertTrue(render("a ==marked== b", [.highlight]).contains("a <mark>marked</mark> b"))
        XCTAssertTrue(render("a ==marked== b", none).contains("a ==marked== b"))
        XCTAssertTrue(render("x == y", [.highlight]).contains("x == y"))
    }

    func testSuperscript() {
        let on = render("x^2 and e^(i pi)", [.superscript])
        XCTAssertTrue(on.contains("x<sup>2</sup> and e<sup>i pi</sup>"), on)
        XCTAssertTrue(render("x^2", none).contains("x^2"))
    }

    func testAutolink() {
        let on = render("See https://example.com/a?b=1. And www.apple.com, ok", [.autolink])
        XCTAssertTrue(on.contains("<a href=\"https://example.com/a?b=1\">https://example.com/a?b=1</a>."), on)
        XCTAssertTrue(on.contains("<a href=\"http://www.apple.com\">www.apple.com</a>,"), on)
        XCTAssertFalse(render("See https://example.com", none).contains("<a "))
        // Not linked again inside an existing link.
        let linked = render("[https://x.com](https://x.com)", [.autolink])
        XCTAssertEqual(linked.components(separatedBy: "<a ").count, 2, linked)
    }

    func testFootnotes() {
        let md = "Text[^n] and again[^n] and[^2].\n\n[^n]: First *note*.\n[^2]: Second\n    continued.\n"
        let on = render(md, [.footnotes])
        XCTAssertTrue(on.contains("<sup class=\"footnote-ref\"><a href=\"#fn-n\" id=\"fnref-n\">1</a></sup>"), on)
        XCTAssertTrue(on.contains("<a href=\"#fn-n\">1</a>"), on)
        XCTAssertTrue(on.contains("<a href=\"#fn-2\" id=\"fnref-2\">2</a>"), on)
        XCTAssertTrue(on.contains("<li id=\"fn-n\" data-line=\"3\">"), on)
        XCTAssertTrue(on.contains("First <em>note</em>."), on)
        XCTAssertTrue(on.contains("Second\ncontinued."), on)
        XCTAssertFalse(on.contains("[^n]:"), on)
        let off = render(md, none)
        XCTAssertTrue(off.contains("Text[^n]"), off)
        XCTAssertFalse(off.contains("footnotes"), off)
        // Unknown ids and definitions in code stay literal.
        XCTAssertTrue(render("a[^zz]", [.footnotes]).contains("a[^zz]"))
        XCTAssertTrue(render("```\n[^n]: x\n```\n", [.footnotes]).contains("[^n]: x"))
    }

    func testDocumentOptionsCarryExtensions() {
        let html = MarkdownRenderer.shared.renderDocument("a ==b==", title: "t", baseURL: nil,
                                                          options: .init(extensions: [.highlight]))
        XCTAssertTrue(html.contains("<mark>b</mark>"))
    }
}
