import Foundation
import AideCore

/// Renders a run of plain text, applying the text-level extensions (footnote references,
/// autolinks, ==highlight==, ^superscript, "quote") and escaping everything else.
struct InlineExtensions {
    var extensions: Set<MarkdownExtension>
    var footnotes: FootnoteState?
    /// False inside links, so URLs in link text are not linked again.
    var allowAutolink = true

    private enum Kind: CaseIterable { case footnote, autolink, highlight, superscript, quote }

    private static let patterns: [Kind: NSRegularExpression] = [
        .footnote: try! NSRegularExpression(pattern: #"\[\^([^\]\s]+)\]"#),
        .autolink: try! NSRegularExpression(pattern: #"\b(?:https?://|www\.)[^\s<>"]*[^\s<>".,:;!?'’”)\]]"#),
        .highlight: try! NSRegularExpression(pattern: #"==(?=\S)(.+?)(?<=\S)=="#),
        .superscript: try! NSRegularExpression(pattern: #"\^\(([^)\n]+)\)|\^([^\s^()]+)"#),
        .quote: try! NSRegularExpression(pattern: #""([^"\n]+)"|“([^”\n]+)”"#),
    ]

    private func isEnabled(_ kind: Kind) -> Bool {
        switch kind {
        case .footnote: return footnotes != nil && extensions.contains(.footnotes)
        case .autolink: return allowAutolink && extensions.contains(.autolink)
        case .highlight: return extensions.contains(.highlight)
        case .superscript: return extensions.contains(.superscript)
        case .quote: return extensions.contains(.quote)
        }
    }

    /// True when none of the text-level extensions could apply (fast path).
    var isInactive: Bool { !Kind.allCases.contains(where: isEnabled) }

    func render(_ text: String) -> String {
        if isInactive || text.isEmpty { return HTML.escape(text) }
        let ns = text as NSString
        var out = ""
        var position = 0
        while position < ns.length {
            guard let (kind, match) = earliestMatch(in: text, from: position) else { break }
            out += HTML.escape(ns.substring(with: NSRange(location: position, length: match.range.location - position)))
            if let html = replacement(kind, match, ns) {
                out += html
            } else {
                out += HTML.escape(ns.substring(with: match.range))
            }
            position = match.range.location + match.range.length
        }
        out += HTML.escape(ns.substring(from: position))
        return out
    }

    private func earliestMatch(in text: String, from position: Int) -> (Kind, NSTextCheckingResult)? {
        let range = NSRange(location: position, length: (text as NSString).length - position)
        var best: (Kind, NSTextCheckingResult)?
        for kind in Kind.allCases where isEnabled(kind) {
            guard let match = Self.patterns[kind]!.firstMatch(in: text, range: range) else { continue }
            // A footnote reference to an unknown id stays literal text; let other kinds try it.
            if kind == .footnote, footnotes?.definitions[(text as NSString).substring(with: match.range(at: 1))] == nil { continue }
            if best == nil || match.range.location < best!.1.range.location { best = (kind, match) }
        }
        return best
    }

    private func group(_ match: NSTextCheckingResult, _ ns: NSString) -> String {
        for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
            return ns.substring(with: match.range(at: i))
        }
        return ""
    }

    private func replacement(_ kind: Kind, _ match: NSTextCheckingResult, _ ns: NSString) -> String? {
        let inner = group(match, ns)
        switch kind {
        case .footnote:
            guard let ref = footnotes?.reference(inner) else { return nil }
            let idAttr = ref.isFirst ? " id=\"\(HTML.attribute(FootnoteState.referenceAnchor(inner)))\"" : ""
            return "<sup class=\"footnote-ref\"><a href=\"#\(HTML.attribute(FootnoteState.anchor(inner)))\"\(idAttr)>\(ref.number)</a></sup>"
        case .autolink:
            let url = ns.substring(with: match.range)
            let href = url.hasPrefix("www.") ? "http://" + url : url
            return "<a href=\"\(HTML.attribute(HTML.safeURL(href)))\">\(HTML.escape(url))</a>"
        case .highlight:
            return "<mark>\(render(inner))</mark>"
        case .superscript:
            return "<sup>\(render(inner))</sup>"
        case .quote:
            return "<q>\(render(inner))</q>"
        }
    }
}
