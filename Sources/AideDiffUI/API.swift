// CONTRACT STUBS — owned by the DiffUI agent. Keep these public signatures
// (you may add parameters WITH default values, and add new API).
import SwiftUI
import AideCore

/// Compares two texts (side-by-side or unified), with syntax highlighting,
/// inline change marks, change navigation (next/prev), whitespace toggle, stats.
public struct DiffView: View {
    public init(oldText: String, newText: String, language: Language,
                oldTitle: String, newTitle: String, layout: Binding<DiffLayout>) {}
    public var body: some View { EmptyView() }
}

/// History of one file: commit list with multi-select. Selecting two commits diffs them;
/// one commit diffs it against the working tree (or its parent — user toggle). Supports
/// stepping through consecutive revisions, viewing the file at a revision, and blame.
public struct FileHistoryView: View {
    /// `workingText` is the current (possibly unsaved) editor text, used for working-tree comparisons.
    public init(repository: any GitRepositoryService, fileURL: URL, workingText: String?) {}
    public var body: some View { EmptyView() }
}

/// Repository-wide view: commit log, branches; pick a commit to see its changed files & diffs,
/// or choose any two refs (commit/branch/tag/working tree) and browse changed files between them.
public struct RepositoryBrowserView: View {
    public init(repository: any GitRepositoryService) {}
    public var body: some View { EmptyView() }
}

/// Working-tree changes (git status) with per-file diff against HEAD / index.
public struct WorkingChangesView: View {
    public init(repository: any GitRepositoryService) {}
    public var body: some View { EmptyView() }
}
