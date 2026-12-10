import Foundation
import AideCore

/// What an editor tab displays. Value object; two tabs with equal content are the same tab
/// (opening the same thing twice focuses the existing tab).
enum TabContent: Hashable {
    /// A file (or untitled buffer) shown in the markdown editor, code editor or binary placeholder.
    case document(DocumentDescriptor)
    /// Git history of one file (AideDiffUI `FileHistoryView`).
    case fileHistory(URL)
    /// Plain comparison of two files on disk (AideDiffUI `DiffView`).
    case compareFiles(URL, URL)
    /// Repository-wide history browser (AideDiffUI `RepositoryBrowserView`).
    case repository
    /// `git status` changes (AideDiffUI `WorkingChangesView`).
    case workingChanges

    var isDocument: Bool {
        if case .document = self { return true }
        return false
    }

    var documentDescriptor: DocumentDescriptor? {
        if case .document(let d) = self { return d }
        return nil
    }

    /// SF Symbol used in the tab bar.
    var symbolName: String {
        switch self {
        case .document(let d):
            switch d.kind {
            case .markdown: return "doc.richtext"
            case .binary: return "doc"
            case .richText: return "doc.text.image"
            case .spreadsheet: return "tablecells"
            case .source: return d.language == .plainText ? "doc.text" : "chevron.left.forwardslash.chevron.right"
            }
        case .fileHistory: return "clock.arrow.circlepath"
        case .compareFiles: return "arrow.left.arrow.right"
        case .repository: return "point.3.connected.trianglepath.dotted"
        case .workingChanges: return "plusminus"
        }
    }
}

/// An item selectable in the sidebar.
enum SidebarItem: Hashable {
    case file(URL)
    case repositoryHistory
    case workingChanges
}

/// Errors raised by the shell, presented to the user via alerts.
enum ShellError: LocalizedError {
    case fileNotFound(URL)
    case cannotEncode(fileName: String, encoding: String)
    case notInRepository(URL)
    case noRepository
    case unreadable(URL, String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "The file “\(url.lastPathComponent)” couldn’t be found."
        case .cannotEncode(let name, let enc):
            return "“\(name)” contains characters that can’t be saved using the \(enc) encoding."
        case .notInRepository(let url):
            return "“\(url.lastPathComponent)” is not inside a git repository."
        case .noRepository:
            return "The open folder is not a git repository."
        case .unreadable(let url, let reason):
            return "“\(url.lastPathComponent)” couldn’t be read. \(reason)"
        }
    }
}
