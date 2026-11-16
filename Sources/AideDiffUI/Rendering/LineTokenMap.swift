import Foundation
import AideCore

/// Syntax tokens of a whole text, split into per-line buckets with line-relative
/// UTF-16 offsets. Tokenizing the full text once (instead of per line) keeps
/// multi-line constructs (block comments, multi-line strings) colored correctly.
struct LineTokenMap: Sendable {
    /// Index 0 = line 1. Token locations are relative to the start of the line.
    private(set) var lines: [[SyntaxToken]]

    static let empty = LineTokenMap(lines: [])

    /// Tokens for a 1-based line number (empty when unknown).
    func tokens(forLine number: Int?) -> [SyntaxToken] {
        guard let number, number >= 1, number <= lines.count else { return [] }
        return lines[number - 1]
    }

    /// Tokenizes `text` and buckets the tokens by line.
    static func build(text: String, language: Language, tokenizer: any SyntaxTokenizing) -> LineTokenMap {
        guard language != .plainText, !text.isEmpty else { return .empty }
        let tokens = tokenizer.tokens(in: text, language: language)
        guard !tokens.isEmpty else { return .empty }
        return map(tokens: tokens, lineRanges: lineRanges(of: text))
    }

    /// Splits tokens (absolute UTF-16 ranges) into line-relative buckets.
    /// Tokens spanning several lines are clipped into one piece per line.
    static func map(tokens: [SyntaxToken], lineRanges ranges: [NSRange]) -> LineTokenMap {
        var buckets = Array(repeating: [SyntaxToken](), count: ranges.count)
        guard !ranges.isEmpty else { return LineTokenMap(lines: buckets) }
        let sorted = tokens.sorted { $0.location < $1.location }
        var lineIndex = 0
        for token in sorted where token.length > 0 && token.kind != .plain {
            while lineIndex + 1 < ranges.count, ranges[lineIndex + 1].location <= token.location {
                lineIndex += 1
            }
            let tokenEnd = token.location + token.length
            var index = lineIndex
            while index < ranges.count, ranges[index].location < tokenEnd {
                let line = ranges[index]
                let start = max(token.location, line.location)
                let end = min(tokenEnd, line.location + line.length)
                if end > start {
                    buckets[index].append(SyntaxToken(location: start - line.location, length: end - start, kind: token.kind))
                }
                index += 1
            }
        }
        return LineTokenMap(lines: buckets)
    }

    /// UTF-16 ranges of each line (terminators excluded). Splits on `\n`, `\r\n` and `\r`,
    /// matching `TextContent.lines(of:)` (no trailing empty line after a final terminator).
    static func lineRanges(of text: String) -> [NSRange] {
        var result: [NSRange] = []
        var start = 0
        var offset = 0
        var previousWasCR = false
        for unit in text.utf16 {
            if unit == 10 {                       // \n
                if previousWasCR {
                    start = offset + 1            // second half of \r\n: line already ended
                } else {
                    result.append(NSRange(location: start, length: offset - start))
                    start = offset + 1
                }
                previousWasCR = false
            } else if unit == 13 {                // \r
                result.append(NSRange(location: start, length: offset - start))
                start = offset + 1
                previousWasCR = true
            } else {
                previousWasCR = false
            }
            offset += 1
        }
        if start < offset { result.append(NSRange(location: start, length: offset - start)) }
        return result
    }
}
