import Foundation

/// Semantic category of a highlighted token. Themes map these to colors.
public enum TokenKind: String, CaseIterable, Hashable, Sendable {
    case keyword, type, string, number, comment, function, variable, constant
    case `operator`, punctuation, attribute, tag, property, preprocessor, regex
    // Markdown-specific
    case heading, emphasis, strong, link, codeSpan, codeBlock, listMarker, quote, rule
    case diffAdded, diffRemoved
    case plain
}

/// A highlighted range (UTF-16 offsets, NSRange-compatible).
public struct SyntaxToken: Hashable, Sendable {
    public var location: Int
    public var length: Int
    public var kind: TokenKind
    public init(location: Int, length: Int, kind: TokenKind) {
        self.location = location; self.length = length; self.kind = kind
    }
    public var nsRange: NSRange { NSRange(location: location, length: length) }
}

/// Tokenizes source text. Implemented in AideSyntax (`SyntaxHighlighter`).
public protocol SyntaxTokenizing: Sendable {
    func tokens(in text: String, language: Language) -> [SyntaxToken]
}
