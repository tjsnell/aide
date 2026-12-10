import AppKit
import AideCore

/// Reads Word documents with AppKit's importers. Safe off the main thread for these formats
/// (unlike HTML import, they don't use WebKit).
enum RichTextImporter {
    static func read(_ url: URL, format: RichTextFormat) throws -> NSAttributedString {
        let type: NSAttributedString.DocumentType = switch format {
        case .doc: .docFormat
        case .docx: .officeOpenXML
        }
        do {
            return try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
        } catch {
            throw ShellError.unreadable(url, "It isn’t a valid \(format.title.lowercased()), or it uses features macOS can’t read.")
        }
    }
}
