// Public contract of the AideDiffUI module (diff & git history UI).
// Public signatures are stable; additions use default values.
import SwiftUI
import AideCore
import AideDiff
import AideSyntax

/// Compares two texts (side-by-side or unified), with syntax highlighting,
/// inline change marks, change navigation (next/prev), whitespace toggle, stats.
///
/// The diff is computed off the main thread with `DiffEngine` and recomputed whenever
/// the texts or options change. "Ignore whitespace" and the context-line count are read
/// from / written to `SettingsKey.diffIgnoreWhitespace` / `SettingsKey.diffContextLines`;
/// the layout is persisted by the caller through the `layout` binding.
public struct DiffView: View {
    private let oldText: String
    private let newText: String
    private let language: Language
    private let oldTitle: String
    private let newTitle: String
    @Binding private var layout: DiffLayout
    private let isBinary: Bool
    private let engine: any DiffComputing
    private let tokenizer: any SyntaxTokenizing

    /// Creates a diff of two texts.
    /// - Parameters:
    ///   - oldText: The original ("left") text.
    ///   - newText: The changed ("right") text.
    ///   - language: Language used for syntax highlighting of both sides.
    ///   - oldTitle: Label for the original side (e.g. a file name and revision).
    ///   - newTitle: Label for the changed side.
    ///   - layout: Side-by-side or unified layout; persisted by the caller.
    public init(oldText: String, newText: String, language: Language,
                oldTitle: String, newTitle: String, layout: Binding<DiffLayout>) {
        self.init(oldText: oldText, newText: newText, language: language, oldTitle: oldTitle,
                  newTitle: newTitle, layout: layout, isBinary: false,
                  engine: DiffEngine(), tokenizer: SyntaxHighlighter.shared)
    }

    /// Creates a diff of two raw file contents. Content that does not decode as text
    /// (see `TextContent.decode`) shows a "Binary files differ" state.
    public init(oldData: Data, newData: Data, language: Language,
                oldTitle: String, newTitle: String, layout: Binding<DiffLayout>) {
        let old = TextContent.decode(oldData)
        let new = TextContent.decode(newData)
        let binary = (old == nil || new == nil) && oldData != newData
        self.init(oldText: old?.text ?? "", newText: new?.text ?? "", language: language, oldTitle: oldTitle,
                  newTitle: newTitle, layout: layout, isBinary: binary,
                  engine: DiffEngine(), tokenizer: SyntaxHighlighter.shared)
    }

    /// Internal designated initializer (lets previews inject a test diff engine).
    init(oldText: String, newText: String, language: Language, oldTitle: String, newTitle: String,
         layout: Binding<DiffLayout>, isBinary: Bool, engine: any DiffComputing, tokenizer: any SyntaxTokenizing) {
        self.oldText = oldText
        self.newText = newText
        self.language = language
        self.oldTitle = oldTitle
        self.newTitle = newTitle
        self._layout = layout
        self.isBinary = isBinary
        self.engine = engine
        self.tokenizer = tokenizer
    }

    public var body: some View {
        DiffContentView(oldText: oldText, newText: newText, language: language, oldTitle: oldTitle,
                        newTitle: newTitle, layout: $layout, isBinary: isBinary, engine: engine, tokenizer: tokenizer)
    }
}

/// History of one file: commit list with multi-select. Selecting two commits diffs them;
/// one commit diffs it against the working tree (or its parent — user toggle). Supports
/// stepping through consecutive revisions, viewing the file at a revision, and blame.
public struct FileHistoryView: View {
    private let repository: any GitRepositoryService
    private let fileURL: URL
    private let workingText: String?

    /// `workingText` is the current (possibly unsaved) editor text, used for working-tree comparisons.
    public init(repository: any GitRepositoryService, fileURL: URL, workingText: String?) {
        self.repository = repository
        self.fileURL = fileURL
        self.workingText = workingText
    }

    public var body: some View {
        FileHistoryContentView(repository: repository, fileURL: fileURL, workingText: workingText)
    }
}

/// Repository-wide view: commit log, branches; pick a commit to see its changed files & diffs,
/// or choose any two refs (commit/branch/tag/working tree) and browse changed files between them.
public struct RepositoryBrowserView: View {
    private let repository: any GitRepositoryService

    /// Creates a browser for `repository`.
    public init(repository: any GitRepositoryService) {
        self.repository = repository
    }

    public var body: some View {
        RepositoryBrowserContentView(repository: repository)
    }
}

/// Working-tree changes (git status) with per-file diff against HEAD / index.
public struct WorkingChangesView: View {
    private let repository: any GitRepositoryService

    /// Creates a view of `repository`'s uncommitted changes.
    public init(repository: any GitRepositoryService) {
        self.repository = repository
    }

    public var body: some View {
        WorkingChangesContentView(repository: repository)
    }
}
