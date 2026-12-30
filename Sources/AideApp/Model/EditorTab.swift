import Foundation
import AppKit
import AideCore
import AideSyntax
import AideGit

/// One open tab in a workspace window. Entity (identified by `id`); owns the editable
/// buffer for document tabs and per-tab view state.
@MainActor
final class EditorTab: ObservableObject, Identifiable {
    /// Whether the user may edit the buffer.
    enum Mode: String { case edit, view }

    /// Result of reading a document from disk.
    enum LoadState: Equatable {
        case loading
        case loaded
        /// Not decodable as text (or too large to edit). `size` in bytes.
        case binary(size: Int64, tooLarge: Bool)
        /// A Word document, shown read-only. Never `.loaded`, so it can't be edited, saved or overwritten.
        case richText(NSAttributedString)
        /// An Excel workbook, shown read-only. Like `.richText`, never `.loaded`.
        case spreadsheet(Workbook)
        case failed(String)
    }

    let id = UUID()
    @Published var content: TabContent
    @Published private(set) var loadState: LoadState
    /// The editable buffer (document tabs only).
    @Published var text: String = "" { didSet { updateDirty() } }
    @Published private(set) var isDirty = false
    @Published var mode: Mode = .edit
    /// Markdown editor/split/preview mode.
    @Published var previewMode: PreviewMode
    /// User-chosen language from the status bar; overrides detection.
    @Published var languageOverride: Language?
    @Published var lineEnding: TextContent.LineEnding = .lf { didSet { updateDirty() } }
    /// True when the file was deleted/moved on disk while open.
    @Published var fileMissing = false
    /// Index of the sheet shown for spreadsheet tabs.
    @Published var selectedSheet = 0

    private(set) var encoding: String.Encoding = .utf8
    private var savedText = ""
    private var savedLineEnding: TextContent.LineEnding = .lf
    /// Untitled buffers have a placeholder URL and must be "Saved As".
    private(set) var isUntitled: Bool
    /// Modification date of the file when last read or written; used to detect external edits.
    var fileModificationDate: Date?
    /// Pictures pasted while the document was untitled: the link destination inserted for each
    /// (a full path) and the file it names. Save turns them into paths relative to the document.
    var pastedImages: [String: URL] = [:]
    /// Folder last chosen for a pasted picture, offered again for the next one.
    var pastedImageFolder: URL?
    /// Git repository used for history tabs.
    var repository: GitRepository?
    /// Imperative handle to the code view (cursor position, scrolling, printing).
    let editorController: CodeEditorController
    /// Called whenever `isDirty` flips.
    var onDirtyChange: ((EditorTab) -> Void)?

    init(content: TabContent, isUntitled: Bool = false) {
        self.content = content
        self.isUntitled = isUntitled
        self.editorController = CodeEditorController()
        let raw = UserDefaults.standard.string(forKey: SettingsKey.markdownPreviewMode) ?? ""
        self.previewMode = PreviewMode(rawValue: raw) ?? .split
        self.loadState = (content.isDocument && !isUntitled) ? .loading : .loaded
    }

    // MARK: Derived

    var descriptor: DocumentDescriptor? { content.documentDescriptor }
    var fileURL: URL? { isUntitled ? nil : descriptor?.url }

    /// Language after applying the user's override.
    var effectiveLanguage: Language { languageOverride ?? descriptor?.language ?? .plainText }

    var isMarkdown: Bool {
        guard content.isDocument, loadState == .loaded else { return false }
        return effectiveLanguage == .markdown
    }

    var encodingName: String { String.localizedName(of: encoding) }

    var title: String {
        switch content {
        case .document(let d): return d.displayName
        case .fileHistory(let url): return "History — \(url.lastPathComponent)"
        case .compareFiles(let a, let b): return "\(a.lastPathComponent) ↔ \(b.lastPathComponent)"
        case .repository: return "Repository History"
        case .workingChanges: return "Working Changes"
        }
    }

    var toolTip: String {
        switch content {
        case .document(let d): return isUntitled ? d.displayName : d.url.path
        case .fileHistory(let url): return "History of \(url.path)"
        case .compareFiles(let a, let b): return "\(a.path)\n\(b.path)"
        case .repository: return repository?.rootURL.path ?? title
        case .workingChanges: return repository?.rootURL.path ?? title
        }
    }

    // MARK: Buffer lifecycle

    /// Installs freshly read text as the clean state.
    func applyLoaded(_ content: TextContent, modificationDate: Date?) {
        encoding = content.encoding
        lineEnding = content.lineEnding
        savedLineEnding = content.lineEnding
        savedText = content.text
        text = content.text
        fileModificationDate = modificationDate
        fileMissing = false
        loadState = .loaded
        updateDirty()
    }

    func applyBinary(size: Int64, tooLarge: Bool, modificationDate: Date?) {
        fileModificationDate = modificationDate
        loadState = .binary(size: size, tooLarge: tooLarge)
    }

    func applyRichText(_ text: NSAttributedString, modificationDate: Date?) {
        fileModificationDate = modificationDate
        loadState = .richText(text)
    }

    func applySpreadsheet(_ workbook: Workbook, modificationDate: Date?) {
        fileModificationDate = modificationDate
        if selectedSheet >= workbook.sheets.count { selectedSheet = 0 }
        loadState = .spreadsheet(workbook)
    }

    /// True when the tab shows something Print can output.
    var isPrintable: Bool {
        switch loadState {
        case .loaded: return content.isDocument
        case .richText, .spreadsheet: return true
        default: return false
        }
    }

    func applyFailure(_ message: String) { loadState = .failed(message) }

    /// The buffer encoded for disk, honoring the original encoding and line endings.
    func encodedData() throws -> Data {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let output = lineEnding == .lf ? normalized : normalized.replacingOccurrences(of: "\n", with: lineEnding.rawValue)
        guard let data = output.data(using: encoding, allowLossyConversion: false) else {
            throw ShellError.cannotEncode(fileName: descriptor?.displayName ?? "Untitled", encoding: encodingName)
        }
        return data
    }

    /// Switches the encoding used for subsequent saves (e.g. fallback to UTF-8).
    func setEncoding(_ encoding: String.Encoding) { self.encoding = encoding }

    /// Marks the current buffer as saved at `url` (which may differ after Save As).
    func markSaved(at url: URL, modificationDate: Date?) {
        if isUntitled || descriptor?.url != url.standardizedFileURL {
            content = .document(DocumentDescriptor(url: url))
            languageOverride = nil
        }
        isUntitled = false
        savedText = text
        savedLineEnding = lineEnding
        fileModificationDate = modificationDate
        fileMissing = false
        loadState = .loaded
        updateDirty()
    }

    private func updateDirty() {
        let dirty: Bool
        if isUntitled {
            dirty = !text.isEmpty
        } else {
            dirty = lineEnding != savedLineEnding
                || text.utf16.count != savedText.utf16.count
                || text != savedText
        }
        if dirty != isDirty {
            isDirty = dirty
            onDirtyChange?(self)
        }
    }
}
