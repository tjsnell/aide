import Foundation

/// A heading extracted from a markdown document, for the outline sidebar.
public struct OutlineItem: Hashable, Sendable, Identifiable {
    public var id: String { anchor }
    public var level: Int          // 1...6
    public var title: String
    /// HTML anchor id, GitHub style ("my-heading", deduplicated "-1", "-2").
    public var anchor: String
    /// 1-based source line of the heading.
    public var sourceLine: Int
    public init(level: Int, title: String, anchor: String, sourceLine: Int) {
        self.level = level; self.title = title; self.anchor = anchor; self.sourceLine = sourceLine
    }
}

public struct MarkdownStatistics: Hashable, Sendable {
    public var words: Int
    public var characters: Int
    public var lines: Int
    public var readingMinutes: Int
    public init(words: Int, characters: Int, lines: Int, readingMinutes: Int) {
        self.words = words; self.characters = characters; self.lines = lines; self.readingMinutes = readingMinutes
    }
}

/// Converts markdown to HTML. Implemented in AideMarkdown (`MarkdownRenderer`).
public protocol MarkdownRendering: Sendable {
    /// Renders an HTML *fragment* (body content only). Headings carry `id` anchors;
    /// block elements carry `data-line="N"` (1-based source line) for scroll sync.
    func renderFragment(_ markdown: String) -> String
    /// Renders a complete standalone HTML document (with CSS) suitable for preview or export.
    func renderDocument(_ markdown: String, title: String, baseURL: URL?) -> String
    func outline(of markdown: String) -> [OutlineItem]
}
