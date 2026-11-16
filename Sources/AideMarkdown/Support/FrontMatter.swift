import Foundation

/// YAML front matter (`---` ... `---` / `...` at the very top of a document).
struct FrontMatter {
    /// Raw YAML between the delimiters.
    var yaml: String
    /// Number of source lines occupied, including both delimiters.
    var lineCount: Int

    /// Simple `key: value` pairs when the YAML is flat; nil when it has nesting/lists.
    var flatPairs: [(key: String, value: String)]? {
        var pairs: [(String, String)] = []
        for line in yaml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.first == " " || line.first == "\t" || trimmed.hasPrefix("- ") { return nil }
            guard let colon = trimmed.firstIndex(of: ":") else { return nil }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if key.isEmpty { return nil }
            if value.count >= 2, let f = value.first, let l = value.last, (f == "\"" && l == "\"") || (f == "'" && l == "'") {
                value = String(value.dropFirst().dropLast())
            }
            pairs.append((key, value))
        }
        return pairs
    }

    /// Splits front matter off `markdown`. The returned body keeps the original line numbering:
    /// front matter lines are replaced with empty lines so AST source lines stay correct.
    static func split(_ markdown: String) -> (frontMatter: FrontMatter?, body: String) {
        guard markdown.hasPrefix("---") else { return (nil, markdown) }
        var lines = markdown.components(separatedBy: "\n")
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\r"))) == "---" else {
            return (nil, markdown)
        }
        var closing: Int?
        for i in 1..<lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\r")))
            if t == "---" || t == "..." { closing = i; break }
        }
        guard let end = closing, end > 1 || lines.count > 2 else { return (nil, markdown) }
        // Require at least one `key:` line so a leading thematic break isn't mistaken for front matter.
        let yamlLines = Array(lines[1..<end]).map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard yamlLines.contains(where: { $0.contains(":") }) else { return (nil, markdown) }
        for i in 0...end { lines[i] = "" }
        return (FrontMatter(yaml: yamlLines.joined(separator: "\n"), lineCount: end + 1), lines.joined(separator: "\n"))
    }
}
