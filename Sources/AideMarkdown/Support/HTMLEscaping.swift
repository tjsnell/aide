import Foundation

/// HTML escaping helpers used by the renderer.
enum HTML {
    /// Escapes text content (`&`, `<`, `>`, `"`).
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    /// Escapes an attribute value (text escaping plus single quotes).
    static func attribute(_ s: String) -> String {
        escape(s).replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Returns a URL safe to place in `href`/`src`: script-capable schemes are neutralised.
    static func safeURL(_ raw: String, allowData: Bool = false) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased().filter { !$0.isWhitespace && $0 != "\0" }
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") { return "#" }
        if lower.hasPrefix("data:") {
            return allowData && lower.hasPrefix("data:image/") ? trimmed : "#"
        }
        return trimmed
    }

    /// Encodes a Swift string as a JavaScript string literal (JSON-compatible).
    static func jsStringLiteral(_ s: String) -> String {
        if let data = try? JSONEncoder().encode(s), let json = String(data: data, encoding: .utf8) {
            return json
        }
        return "\"\""
    }
}
