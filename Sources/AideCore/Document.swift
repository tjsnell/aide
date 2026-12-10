import Foundation

/// How a document is presented when opened.
public enum DocumentKind: String, Codable, Sendable, Hashable {
    /// Markdown: editable with live preview.
    case markdown
    /// Source code / text: highlighted viewer (editable on demand).
    case source
    /// Binary or unreadable content: not displayed as text.
    case binary
    /// Word documents: shown read-only with their formatting (`RichTextFormat`).
    case richText
    /// Excel workbooks: shown read-only as a grid per sheet (`SpreadsheetFormat`).
    case spreadsheet
}

/// Formatted document types Aide can display, read-only, with the system's importers.
public enum RichTextFormat: String, CaseIterable, Sendable {
    /// Word 97–2004 (.doc).
    case doc
    /// Word 2007 and later, Office Open XML (.docx).
    case docx

    public init?(url: URL) {
        self.init(rawValue: url.pathExtension.lowercased())
    }

    public var title: String {
        switch self {
        case .doc: return "Word 97–2004 Document"
        case .docx: return "Word Document"
        }
    }
}

/// Identity + classification of a file opened in Aide. Value object.
public struct DocumentDescriptor: Hashable, Codable, Sendable, Identifiable {
    public var id: URL { url }
    public let url: URL
    public let language: Language
    public let kind: DocumentKind

    public init(url: URL, language: Language? = nil, kind: DocumentKind? = nil) {
        self.url = url.standardizedFileURL
        let lang = language ?? Language.detect(url: url)
        self.language = lang
        if let kind {
            self.kind = kind
        } else if RichTextFormat(url: url) != nil {
            self.kind = .richText
        } else if SpreadsheetFormat(url: url) != nil {
            self.kind = .spreadsheet
        } else {
            self.kind = lang == .markdown ? .markdown : .source
        }
    }

    public var displayName: String { url.lastPathComponent }
}

/// Text file contents with detected encoding & line endings so we can save faithfully.
public struct TextContent: Equatable, Sendable {
    public enum LineEnding: String, Sendable { case lf = "\n", crlf = "\r\n", cr = "\r" }

    public var text: String
    public var encoding: String.Encoding
    public var lineEnding: LineEnding

    public init(text: String, encoding: String.Encoding = .utf8, lineEnding: LineEnding = .lf) {
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
    }

    /// Decodes data as text. Returns nil when the data looks binary.
    public static func decode(_ data: Data) -> TextContent? {
        if data.prefix(8000).contains(0) { return nil }
        let candidates: [String.Encoding] = [.utf8, .utf16, .isoLatin1]
        for enc in candidates {
            if let s = String(data: data, encoding: enc) {
                let ending: LineEnding = s.contains("\r\n") ? .crlf : (s.contains("\r") && !s.contains("\n") ? .cr : .lf)
                return TextContent(text: s, encoding: enc, lineEnding: ending)
            }
        }
        return nil
    }

    /// Splits text into lines without line terminators (handles \n, \r\n, \r).
    public static func lines(of text: String) -> [String] {
        if text.isEmpty { return [] }
        var result: [String] = []
        var current = ""
        var iterator = text.unicodeScalars.makeIterator()
        var pendingCR = false
        while let scalar = iterator.next() {
            if pendingCR {
                pendingCR = false
                if scalar == "\n" { continue }
            }
            if scalar == "\n" {
                result.append(current); current = ""
            } else if scalar == "\r" {
                result.append(current); current = ""; pendingCR = true
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
