// CONTRACT STUBS — owned by the Markdown agent. Keep these public signatures
// (you may add parameters WITH default values, and add new API).
import SwiftUI
import AideCore
import AideSyntax

public final class MarkdownRenderer: MarkdownRendering, @unchecked Sendable {
    public static let shared = MarkdownRenderer()
    public init() {}
    public func renderFragment(_ markdown: String) -> String { "" }
    public func renderDocument(_ markdown: String, title: String, baseURL: URL?) -> String { "" }
    public func outline(of markdown: String) -> [OutlineItem] { [] }
    public func statistics(of markdown: String) -> MarkdownStatistics { MarkdownStatistics(words: 0, characters: 0, lines: 0, readingMinutes: 0) }
}

/// Read-only rendered preview (WKWebView). Relative links/images resolve against `baseURL`.
public struct MarkdownPreviewView: View {
    public init(markdown: String, baseURL: URL?, scrollToLine: Int? = nil, scrollToAnchor: String? = nil) {}
    public var body: some View { EmptyView() }
}

/// Full markdown editor: highlighted source + live preview (editor/split/preview modes),
/// formatting toolbar, synchronized scrolling, outline.
public struct MarkdownEditorView: View {
    public init(text: Binding<String>, fileURL: URL?, mode: Binding<PreviewMode>) {}
    public var body: some View { EmptyView() }
}

/// Outline (table of contents) list; `onSelect` receives the chosen item.
public struct MarkdownOutlineView: View {
    public init(markdown: String, onSelect: @escaping (OutlineItem) -> Void) {}
    public var body: some View { EmptyView() }
}

/// HTML / PDF export.
@MainActor
public enum MarkdownExporter {
    /// Presents a save panel and writes standalone HTML.
    public static func exportHTML(markdown: String, suggestedName: String, baseURL: URL?) {}
    /// Presents a save panel and writes a paginated PDF.
    public static func exportPDF(markdown: String, suggestedName: String, baseURL: URL?) {}
    /// Prints the rendered document.
    public static func print(markdown: String, title: String, baseURL: URL?) {}
}
