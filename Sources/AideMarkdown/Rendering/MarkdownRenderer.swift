import Foundation
import Markdown
import AideCore
import AideSyntax

/// Options for `MarkdownRenderer.renderDocument(_:title:baseURL:options:)`.
public struct MarkdownDocumentOptions: Hashable, Sendable {
    /// Which color scheme(s) the page's CSS supports.
    public enum ColorScheme: String, Hashable, Sendable {
        /// Light and dark via `prefers-color-scheme` (follows the web view's appearance).
        case automatic
        /// Always light (used for print / PDF).
        case light
        /// Always dark.
        case dark
    }

    public var colorScheme: ColorScheme
    /// Include the preview script (scroll sync, link interception, copy buttons).
    public var includeScripts: Bool
    /// Render YAML front matter as a small collapsible table above the content.
    public var showFrontMatter: Bool
    /// Extra CSS appended after the built-in stylesheet.
    public var extraCSS: String
    /// Syntax extensions to apply; nil uses the user's preferences.
    public var extensions: Set<MarkdownExtension>?
    /// Load Mermaid from the app bundle (pages shown in Aide's web views). False for exported
    /// HTML, which is opened elsewhere and loads it from the CDN.
    public var bundledResources: Bool

    public init(colorScheme: ColorScheme = .automatic, includeScripts: Bool = true,
                showFrontMatter: Bool = true, extraCSS: String = "", extensions: Set<MarkdownExtension>? = nil,
                bundledResources: Bool = true) {
        self.colorScheme = colorScheme; self.includeScripts = includeScripts
        self.showFrontMatter = showFrontMatter; self.extraCSS = extraCSS; self.extensions = extensions
        self.bundledResources = bundledResources
    }

    /// Interactive in-app preview (default).
    public static let preview = MarkdownDocumentOptions()
    /// Standalone HTML export: automatic colors, no scripts.
    public static let export = MarkdownDocumentOptions(includeScripts: false, bundledResources: false)
    /// Printing / PDF: light colors, no scripts.
    public static let print = MarkdownDocumentOptions(colorScheme: .light, includeScripts: false)
}

/// Converts markdown (CommonMark + GitHub Flavored Markdown) to HTML using swift-markdown.
///
/// Output features: GitHub-style heading anchors, `data-line` attributes (1-based source lines)
/// on block elements for scroll sync, syntax-highlighted fenced code, task lists, aligned tables,
/// GitHub alerts (`> [!NOTE]`), YAML front matter stripping, Mermaid source blocks.
/// Thread-safe: may be called from any thread.
public final class MarkdownRenderer: MarkdownRendering, @unchecked Sendable {
    public static let shared = MarkdownRenderer()
    public init() {}

    /// Parser options for a set of extensions (Smartypants is cmark's smart punctuation).
    static func parseOptions(for extensions: Set<MarkdownExtension>) -> ParseOptions {
        extensions.contains(.smartypants) ? [] : [.disableSmartOpts]
    }

    /// Element id of the container whose innerHTML holds the rendered fragment in `renderDocument`.
    public static let contentElementID = "aide-content"

    // MARK: Fragment

    /// Renders an HTML fragment (body content only), including front matter.
    public func renderFragment(_ markdown: String) -> String {
        renderFragment(markdown, showFrontMatter: true)
    }

    /// Renders an HTML fragment; `showFrontMatter` controls whether YAML front matter is shown.
    /// `extensions` defaults to the user's preferences.
    public func renderFragment(_ markdown: String, showFrontMatter: Bool,
                               extensions: Set<MarkdownExtension>? = nil) -> String {
        let extensions = extensions ?? MarkdownExtension.enabled()
        var (frontMatter, body) = extensions.contains(.frontMatter) ? FrontMatter.split(markdown) : (nil, markdown)
        var math: [MathSpan] = []
        if extensions.contains(.math) {
            (body, math) = MathExtractor.extract(from: body, dollarInline: extensions.contains(.mathDollar))
        }
        var footnotes: FootnoteState?
        if extensions.contains(.footnotes) {
            let extracted = FootnoteState.extract(from: body)
            body = extracted.body
            if !extracted.definitions.isEmpty { footnotes = FootnoteState(definitions: extracted.definitions) }
        }
        let document = Document(parsing: body, options: Self.parseOptions(for: extensions))
        var visitor = HTMLRenderVisitor(extensions: extensions, source: body, footnotes: footnotes, math: math)
        visitor.visit(document)
        var html = visitor.out
        if let footnotes { html += Self.footnotesHTML(footnotes, extensions: extensions, math: math) }
        guard showFrontMatter, let fm = frontMatter else { return html }
        return Self.frontMatterHTML(fm) + html
    }

    /// The numbered list of referenced footnotes, each with a link back to its first reference.
    private static func footnotesHTML(_ footnotes: FootnoteState, extensions: Set<MarkdownExtension>, math: [MathSpan]) -> String {
        guard !footnotes.order.isEmpty else { return "" }
        var items = ""
        var index = 0
        // Definitions may reference further footnotes, which append to `order` as they render.
        while index < footnotes.order.count {
            let id = footnotes.order[index]
            index += 1
            guard let definition = footnotes.definitions[id] else { continue }
            let document = Document(parsing: definition.text, options: parseOptions(for: extensions))
            var visitor = HTMLRenderVisitor(extensions: extensions, source: definition.text,
                                            lineOffset: definition.line - 1, footnotes: footnotes, math: math)
            visitor.visit(document)
            var body = visitor.out
            let backref = "<a href=\"#\(HTML.attribute(FootnoteState.referenceAnchor(id)))\" class=\"footnote-backref\" aria-label=\"Back to reference\">↩</a>"
            if let close = body.range(of: "</p>", options: .backwards) {
                body.insert(contentsOf: " " + backref, at: close.lowerBound)
            } else {
                body += "<p>\(backref)</p>\n"
            }
            items += "<li id=\"\(HTML.attribute(FootnoteState.anchor(id)))\" data-line=\"\(definition.line)\">\n\(body)</li>\n"
        }
        return "<section class=\"footnotes\">\n<hr />\n<ol>\n\(items)</ol>\n</section>\n"
    }

    private static func frontMatterHTML(_ fm: FrontMatter) -> String {
        var html = "<details class=\"front-matter\" data-line=\"1\"><summary>Front matter</summary>\n"
        if let pairs = fm.flatPairs, !pairs.isEmpty {
            html += "<table>\n<tbody>\n"
            for (k, v) in pairs {
                html += "<tr><th>\(HTML.escape(k))</th><td>\(HTML.escape(v))</td></tr>\n"
            }
            html += "</tbody>\n</table>\n"
        } else {
            html += "<pre><code class=\"language-yaml\">\(SyntaxHighlighter.shared.highlightedHTML(fm.yaml, language: .yaml))</code></pre>\n"
        }
        return html + "</details>\n"
    }

    // MARK: Document

    /// Renders a complete standalone HTML page for the in-app preview (light + dark, scripts).
    public func renderDocument(_ markdown: String, title: String, baseURL: URL?) -> String {
        renderDocument(markdown, title: title, baseURL: baseURL, options: .preview)
    }

    /// Renders a complete standalone HTML page.
    /// - Parameters:
    ///   - baseURL: The markdown file (or its directory); emitted as `<base href>` so relative
    ///     links and images resolve.
    ///   - options: Color scheme / scripts / front matter options.
    public func renderDocument(_ markdown: String, title: String, baseURL: URL?, options: MarkdownDocumentOptions) -> String {
        let extensions = options.extensions ?? MarkdownExtension.enabled()
        let fragment = renderFragment(markdown, showFrontMatter: options.showFrontMatter, extensions: extensions)
        return Self.page(body: fragment, title: title, baseURL: baseURL, options: options,
                         math: extensions.contains(.math), diagrams: extensions.contains(.mermaid), codeTheme: CodeBlockTheme.current(),
                         customCSS: MarkdownStyles.selectedCustomCSS())
    }

    /// Wraps an already-rendered fragment into a full page.
    static func page(body: String, title: String, baseURL: URL?, options: MarkdownDocumentOptions,
                     math: Bool = false, diagrams: Bool = false, codeTheme: CodeBlockTheme = .automatic, customCSS: String = "") -> String {
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var head = "<meta charset=\"utf-8\">\n"
        head += "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        // Scripts embedded in the markdown are blocked; only our nonce'd script runs.
        head += "<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'nonce-\(nonce)'; object-src 'none'\">\n"
        switch options.colorScheme {
        case .automatic: head += "<meta name=\"color-scheme\" content=\"light dark\">\n"
        case .light: head += "<meta name=\"color-scheme\" content=\"light\">\n"
        case .dark: head += "<meta name=\"color-scheme\" content=\"dark\">\n"
        }
        if let baseURL {
            head += "<base href=\"\(HTML.attribute(baseURL.absoluteString))\">\n"
        }
        head += "<title>\(HTML.escape(title))</title>\n"
        head += "<style>\n\(stylesheet(for: options.colorScheme, codeTheme: codeTheme))\n\(customCSS)\n\(options.extraCSS)\n</style>\n"

        let schemeClass: String
        switch options.colorScheme {
        case .automatic: schemeClass = "scheme-auto"
        case .light: schemeClass = "scheme-light"
        case .dark: schemeClass = "scheme-dark"
        }
        var html = "<!DOCTYPE html>\n<html class=\"\(schemeClass)\">\n<head>\n\(head)</head>\n<body>\n"
        html += "<article id=\"\(contentElementID)\" class=\"markdown-body\">\n\(body)</article>\n"
        if options.includeScripts {
            html += "<script nonce=\"\(nonce)\">\n\(Resources.previewScript)\n</script>\n"
        }
        // The interactive preview may gain formulas as the user types; exports only need it if present.
        if math && (options.includeScripts || body.contains("class=\"math ")) {
            html += "<script nonce=\"\(nonce)\">\n\(mathScript(nonce: nonce))\n</script>\n"
        }
        // Diagrams: always in the interactive preview (a block may be typed later), otherwise only if present.
        if diagrams && (options.includeScripts || body.contains("class=\"mermaid-block\"")) {
            let theme: String
            switch options.colorScheme {
            case .automatic: theme = "auto"
            case .light: theme = "light"
            case .dark: theme = "dark"
            }
            html += "<script nonce=\"\(nonce)\">\n\(DiagramScript.script(nonce: nonce, bundled: options.bundledResources, theme: theme))\n</script>\n"
        }
        html += "</body>\n</html>\n"
        return html
    }

    /// KaTeX (from the jsDelivr CDN, pinned with subresource integrity), loaded on demand the
    /// first time the page contains a `.math` element. Formulas show as TeX source until then,
    /// or if the network is unavailable.
    static let katexVersion = "0.16.11"
    static func mathScript(nonce: String) -> String {
        let base = "https://cdn.jsdelivr.net/npm/katex@\(katexVersion)/dist/"
        return """
        (function () {
          var loading = false;
          function render(root) {
            var els = (root || document).querySelectorAll(".math:not([data-rendered])");
            if (!els.length) return;
            if (!window.katex) { load(); return; }
            for (var i = 0; i < els.length; i++) {
              var el = els[i];
              try {
                window.katex.render(el.textContent, el, { displayMode: el.classList.contains("math-display"), throwOnError: false });
                el.setAttribute("data-rendered", "1");
              } catch (e) {}
            }
          }
          function load() {
            if (loading) return;
            loading = true;
            var css = document.createElement("link");
            css.rel = "stylesheet";
            css.href = "\(base)katex.min.css";
            css.integrity = "sha384-nB0miv6/jRmo5UMMR1wu3Gz6NLsoTkbqJghGIsx//Rlm+ZU03BU6SQNC66uf4l5+";
            css.crossOrigin = "anonymous";
            document.head.appendChild(css);
            var js = document.createElement("script");
            js.src = "\(base)katex.min.js";
            js.integrity = "sha384-7zkQWkzuo3B5mTepMUcHkMB5jZaolc2xDwL6VFqjFALcbeS9Ggm/Yr2r3Dy4lfFg";
            js.crossOrigin = "anonymous";
            js.nonce = "\(nonce)";
            js.onload = function () { render(document); };
            js.onerror = function () { loading = false; };
            document.head.appendChild(js);
          }
          window.aideRenderMath = render;
          if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function () { render(document); });
          else render(document);
        })();
        """
    }

    /// Built-in CSS plus syntax token colors for the requested scheme.
    static func stylesheet(for scheme: MarkdownDocumentOptions.ColorScheme, codeTheme: CodeBlockTheme = .automatic) -> String {
        var css = Resources.stylesheet
        switch codeTheme {
        case .light, .dark:
            let theme = codeTheme == .dark ? SyntaxTheme.dark : SyntaxTheme.light
            css += "\n/* Syntax tokens (\(theme.name)) */\n" + theme.css(adaptive: false)
            css += ".markdown-body pre { background: \(SyntaxTheme.cssColor(theme.background)); color: \(SyntaxTheme.cssColor(theme.foreground)); }\n"
            return css
        case .automatic:
            break
        }
        switch scheme {
        case .automatic:
            css += "\n/* Syntax tokens */\n" + SyntaxTheme.light.css()
            css += "\n@media (prefers-color-scheme: dark) {\n" + SyntaxTheme.dark.css() + "\n}\n"
        case .light:
            css += "\n/* Syntax tokens */\n" + SyntaxTheme.light.css()
        case .dark:
            css += "\n/* Syntax tokens */\n" + SyntaxTheme.dark.css()
        }
        return css
    }

    // MARK: Outline & statistics

    /// Headings in document order with the same anchors `renderFragment` emits.
    public func outline(of markdown: String) -> [OutlineItem] {
        let extensions = MarkdownExtension.enabled()
        let body = extensions.contains(.frontMatter) ? FrontMatter.split(markdown).1 : markdown
        let document = Document(parsing: body, options: Self.parseOptions(for: extensions))
        var collector = OutlineCollector()
        collector.visit(document)
        return collector.items
    }

    /// Word/character/line counts and an estimated reading time (200 words per minute).
    /// Words are counted from rendered text (markup syntax and front matter excluded).
    public func statistics(of markdown: String) -> MarkdownStatistics {
        let (_, body) = FrontMatter.split(markdown)
        let document = Document(parsing: body, options: Self.parseOptions(for: MarkdownExtension.enabled()))
        var collector = PlainTextCollector()
        collector.visit(document)
        let words = Self.countWords(collector.text)
        let minutes = words == 0 ? 0 : max(1, Int((Double(words) / 200.0).rounded(.up)))
        return MarkdownStatistics(words: words, characters: markdown.count,
                                  lines: TextContent.lines(of: markdown).count, readingMinutes: minutes)
    }

    static func countWords(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            let isWordChar = CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "\u{2019}" || scalar == "_"
            if isWordChar {
                if !inWord, CharacterSet.alphanumerics.contains(scalar) { count += 1; inWord = true }
            } else {
                inWord = false
            }
        }
        return count
    }
}

/// Collects headings with GitHub anchors.
struct OutlineCollector: MarkupWalker {
    var items: [OutlineItem] = []
    private var slugger = HeadingSlugger()

    mutating func visitHeading(_ heading: Heading) {
        let title = heading.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let anchor = slugger.uniqueSlug(heading.plainText)
        items.append(OutlineItem(level: min(max(heading.level, 1), 6), title: title, anchor: anchor,
                                 sourceLine: heading.range?.lowerBound.line ?? 1))
    }
}

/// Collects human-readable text for word counting.
struct PlainTextCollector: MarkupWalker {
    var text = ""
    mutating func visitText(_ t: Text) { text += t.string }
    mutating func visitInlineCode(_ c: InlineCode) { text += c.code }
    mutating func visitCodeBlock(_ c: CodeBlock) { text += "\n" + c.code + "\n" }
    mutating func visitSoftBreak(_ b: SoftBreak) { text += " " }
    mutating func visitLineBreak(_ b: LineBreak) { text += " " }
    mutating func visitParagraph(_ p: Paragraph) { text += "\n"; descendInto(p); text += "\n" }
    mutating func visitHeading(_ h: Heading) { text += "\n"; descendInto(h); text += "\n" }
    mutating func visitTableCell(_ c: Table.Cell) { text += " "; descendInto(c); text += " " }
    mutating func visitImage(_ i: Image) { text += " " + i.plainText + " " }
}

/// Bundled web resources.
enum Resources {
    static let stylesheet: String = load("markdown", "css")
    static let previewScript: String = load("preview", "js")

    private static func load(_ name: String, _ ext: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext),
              let s = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("Missing AideMarkdown resource \(name).\(ext)")
            return ""
        }
        return s
    }
}
