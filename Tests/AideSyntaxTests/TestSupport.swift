import XCTest
import AideCore
@testable import AideSyntax

/// Token text paired with its kind, for readable assertions.
struct Tok: Equatable, CustomStringConvertible {
    let text: String
    let kind: TokenKind
    init(_ text: String, _ kind: TokenKind) { self.text = text; self.kind = kind }
    var description: String { "\(kind.rawValue):\(text.debugDescription)" }
}

func toks(_ code: String, _ language: Language) -> [Tok] {
    let ns = code as NSString
    return SyntaxHighlighter.shared.tokens(in: code, language: language).map {
        Tok(ns.substring(with: $0.nsRange), $0.kind)
    }
}

/// Kind of the first token whose text equals `text` (nil if no such token).
func kind(of text: String, in code: String, _ language: Language) -> TokenKind? {
    toks(code, language).first { $0.text == text }?.kind
}

/// Asserts tokens are sorted, non-overlapping, non-empty, non-plain and within bounds.
func assertWellFormed(_ tokens: [SyntaxToken], length: Int, file: StaticString = #filePath, line: UInt = #line) {
    var lastEnd = 0
    for t in tokens {
        XCTAssertGreaterThan(t.length, 0, "empty token \(t)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(t.location, lastEnd, "overlap/unsorted at \(t)", file: file, line: line)
        XCTAssertLessThanOrEqual(t.location + t.length, length, "out of bounds \(t)", file: file, line: line)
        XCTAssertNotEqual(t.kind, .plain, file: file, line: line)
        lastEnd = t.location + t.length
    }
}
