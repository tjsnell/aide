import Foundation

/// Footnote definitions (`[^id]: text`) pulled out of a document, plus the numbering assigned
/// as references are rendered. Shared between the main visitor and the ones that render
/// definitions, so footnotes referenced from other footnotes are numbered too.
final class FootnoteState {
    struct Definition { var text: String; var line: Int }

    let definitions: [String: Definition]
    /// Ids in order of first reference; a footnote's number is its index + 1.
    private(set) var order: [String] = []
    private var referenceCounts: [String: Int] = [:]

    init(definitions: [String: Definition]) { self.definitions = definitions }

    /// Registers a reference to `id`. Returns nil when there is no such definition.
    func reference(_ id: String) -> (number: Int, isFirst: Bool)? {
        guard definitions[id] != nil else { return nil }
        let count = referenceCounts[id, default: 0]
        referenceCounts[id] = count + 1
        if let index = order.firstIndex(of: id) { return (index + 1, false) }
        order.append(id)
        return (order.count, count == 0)
    }

    static func anchor(_ id: String) -> String { "fn-" + id }
    static func referenceAnchor(_ id: String) -> String { "fnref-" + id }

    /// Removes footnote definitions from `markdown`, replacing their lines with empty lines so
    /// source line numbers are unchanged. Definitions inside fenced code are left alone.
    /// A definition continues on following lines indented by 4 spaces or a tab, and across
    /// blank lines that are followed by such an indented line.
    static func extract(from markdown: String) -> (body: String, definitions: [String: Definition]) {
        var lines = markdown.components(separatedBy: "\n")
        var definitions: [String: Definition] = [:]
        var fence: String?
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.drop(while: { $0 == " " })
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                i += 1; continue
            }
            if trimmed.hasPrefix("```") { fence = "```"; i += 1; continue }
            if trimmed.hasPrefix("~~~") { fence = "~~~"; i += 1; continue }
            guard line.count - trimmed.count <= 3, let match = definitionStart(String(trimmed)) else { i += 1; continue }
            var text = match.rest
            lines[i] = ""
            var j = i + 1
            while j < lines.count {
                if isIndented(lines[j]) {
                    text += "\n" + dedent(lines[j]); lines[j] = ""; j += 1
                } else if lines[j].trimmingCharacters(in: .whitespaces).isEmpty,
                          j + 1 < lines.count, isIndented(lines[j + 1]) {
                    text += "\n"; lines[j] = ""; j += 1
                } else {
                    break
                }
            }
            if definitions[match.id] == nil { definitions[match.id] = Definition(text: text, line: i + 1) }
            i = j
        }
        return (lines.joined(separator: "\n"), definitions)
    }

    private static func definitionStart(_ line: String) -> (id: String, rest: String)? {
        guard line.hasPrefix("[^"), let close = line.firstIndex(of: "]") else { return nil }
        let id = line[line.index(line.startIndex, offsetBy: 2)..<close]
        let afterClose = line.index(after: close)
        guard !id.isEmpty, !id.contains(where: \.isWhitespace),
              afterClose < line.endIndex, line[afterClose] == ":" else { return nil }
        let rest = line[line.index(after: afterClose)...].trimmingCharacters(in: .whitespaces)
        return (String(id), rest)
    }

    private static func isIndented(_ line: String) -> Bool { line.hasPrefix("    ") || line.hasPrefix("\t") }

    private static func dedent(_ line: String) -> String {
        line.hasPrefix("\t") ? String(line.dropFirst()) : String(line.dropFirst(4))
    }
}
