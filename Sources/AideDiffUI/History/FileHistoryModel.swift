import Foundation
import SwiftUI
import AideCore

/// A row of the file history list.
enum HistoryItem: Hashable, Sendable {
    /// Pseudo-row for uncommitted changes (shown only when the file differs from HEAD).
    case workingTree
    case commit(CommitID)
}

/// What a single selected commit is compared against.
enum SingleCompareMode: String, CaseIterable, Identifiable {
    case previous, workingTree, head
    var id: String { rawValue }
    var title: String {
        switch self {
        case .previous: "Previous Revision"
        case .workingTree: "Working Tree"
        case .head: "HEAD"
        }
    }
}

/// How the selected revision(s) are presented.
enum HistoryDisplayMode: String, CaseIterable, Identifiable {
    case diff, file, blame
    var id: String { rawValue }
    var title: String {
        switch self {
        case .diff: "Diff"
        case .file: "File"
        case .blame: "Blame"
        }
    }
    var systemImage: String {
        switch self {
        case .diff: "plus.forwardslash.minus"
        case .file: "doc.text"
        case .blame: "person.text.rectangle"
        }
    }
}

/// Two arbitrary revisions chosen in the "Compare…" popover.
struct CustomComparison: Hashable {
    var from: RevisionRef
    var to: RevisionRef
    var fromPath: String
    var toPath: String
}

/// A resolved comparison ready for display.
struct HistoryComparison: Equatable {
    var request: DiffRequest
    /// Commit whose details are shown above the diff.
    var commit: Commit?
    /// Second commit when comparing a pair.
    var olderCommit: Commit?
    var summary: String?
}

/// State of `FileHistoryView`: the file's history, selection and derived comparison.
@MainActor
final class FileHistoryModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case failed(title: String, message: String)
        case loaded
    }

    let repository: any GitRepositoryService
    private(set) var fileURL: URL
    @Published var workingText: String?
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var relativePath = ""
    @Published private(set) var entries: [FileHistoryEntry] = [] {
        didSet { entryIndex = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    @Published private(set) var workingTreeDiffers = false
    @Published var selection: Set<HistoryItem> = [] {
        didSet { if selection != oldValue { custom = nil } }
    }
    @Published var compareMode: SingleCompareMode = .previous
    @Published var display: HistoryDisplayMode = .diff
    @Published var custom: CustomComparison?
    @Published private(set) var suggestions = RevisionSuggestions()

    private var entryIndex: [CommitID: Int] = [:]
    static let historyLimit = 2000

    init(repository: any GitRepositoryService, fileURL: URL, workingText: String?) {
        self.repository = repository
        self.fileURL = fileURL
        self.workingText = workingText
    }

    var fileName: String { fileURL.lastPathComponent }

    // MARK: Loading

    func load(fileURL newURL: URL? = nil) async {
        if let newURL, newURL != fileURL {
            fileURL = newURL
            selection = []
            entries = []
        }
        phase = .loading
        guard let path = repository.relativePath(for: fileURL) else {
            phase = .failed(title: "Not in a Repository",
                            message: "\(fileURL.lastPathComponent) is not inside the git repository at \(repository.rootURL.path).")
            return
        }
        relativePath = path
        do {
            let history = try await repository.fileHistory(path: path, limit: Self.historyLimit)
            guard !Task.isCancelled else { return }
            entries = history
            workingTreeDiffers = await computeWorkingTreeDiffers()
            guard !Task.isCancelled else { return }
            phase = .loaded
            let valid = Set(items)
            if selection.isEmpty || !selection.isSubset(of: valid) {
                selection = items.first.map { [$0] } ?? []
            }
            suggestions = await RevisionSuggestions.load(from: repository)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(title: "Couldn't Load History", message: RevisionLoader.message(for: error))
        }
    }

    /// Re-evaluates whether the working tree differs from HEAD (e.g. after edits).
    func refreshWorkingTreeState() async {
        guard phase == .loaded else { return }
        let differs = await computeWorkingTreeDiffers()
        guard !Task.isCancelled, differs != workingTreeDiffers else { return }
        workingTreeDiffers = differs
        if !differs { selection.remove(.workingTree) }
        if selection.isEmpty, let first = items.first { selection = [first] }
    }

    private func computeWorkingTreeDiffers() async -> Bool {
        let path = relativePath
        let working = (try? await RevisionLoader.load(RevisionFile(revision: .workingTree, path: path),
                                                      repository: repository, workingText: workingText,
                                                      workingTextPath: path)) ?? .absent
        let headPath = entries.first?.path ?? path
        let head = (try? await RevisionLoader.load(RevisionFile(revision: .symbolic("HEAD"), path: headPath),
                                                   repository: repository)) ?? .absent
        if working == .absent && head == .absent { return false }
        return working != head
    }

    // MARK: Items

    var items: [HistoryItem] {
        (workingTreeDiffers ? [.workingTree] : []) + entries.map { .commit($0.id) }
    }

    func entry(_ id: CommitID) -> FileHistoryEntry? {
        entryIndex[id].map { entries[$0] }
    }

    /// Selected items, newest first.
    var orderedSelection: [HistoryItem] {
        items.filter(selection.contains)
    }

    func revisionFile(for item: HistoryItem) -> RevisionFile? {
        switch item {
        case .workingTree:
            return RevisionFile(revision: .workingTree, path: relativePath)
        case .commit(let id):
            guard let entry = entry(id), entry.changeKind != .deleted else { return nil }
            return RevisionFile(revision: .commit(id), path: entry.path)
        }
    }

    func title(for item: HistoryItem) -> String {
        switch item {
        case .workingTree:
            return sideTitle(path: relativePath, revision: .workingTree)
        case .commit(let id):
            return sideTitle(path: entry(id)?.path ?? relativePath, revision: .commit(id))
        }
    }

    /// The revision of the file before `id` changed it (previous entry in the file history).
    private func previousItem(of id: CommitID) -> HistoryItem? {
        guard let index = entryIndex[id], entries[index].changeKind != .added,
              let previous = entries[safe: index + 1] else { return nil }
        return .commit(previous.id)
    }

    // MARK: Comparison

    private func request(old: HistoryItem?, new: HistoryItem?, oldTitle: String? = nil, newTitle: String? = nil) -> DiffRequest {
        DiffRequest(old: old.flatMap(revisionFile(for:)), new: new.flatMap(revisionFile(for:)),
                    oldTitle: oldTitle ?? old.map(title(for:)) ?? "(none)",
                    newTitle: newTitle ?? new.map(title(for:)) ?? "(none)",
                    workingText: workingText, workingTextPath: relativePath)
    }

    private var headFile: RevisionFile {
        RevisionFile(revision: .symbolic("HEAD"), path: entries.first?.path ?? relativePath)
    }

    /// The current comparison, or nil with `promptMessage` explaining what to select.
    var comparison: HistoryComparison? {
        if let custom {
            let request = DiffRequest(
                old: RevisionFile(revision: custom.from, path: custom.fromPath),
                new: RevisionFile(revision: custom.to, path: custom.toPath),
                oldTitle: sideTitle(path: custom.fromPath, revision: custom.from),
                newTitle: sideTitle(path: custom.toPath, revision: custom.to),
                workingText: workingText, workingTextPath: relativePath)
            return HistoryComparison(request: request, summary: "\(custom.from) → \(custom.to)")
        }
        let selected = orderedSelection
        switch selected.count {
        case 1:
            switch selected[0] {
            case .workingTree:
                var request = request(old: nil, new: .workingTree)
                request.old = headFile
                request.oldTitle = sideTitle(path: headFile.path, revision: .symbolic("HEAD"))
                return HistoryComparison(request: request, summary: "Uncommitted changes compared with HEAD")
            case .commit(let id):
                let commit = entry(id)?.commit
                switch compareMode {
                case .previous:
                    let previous = previousItem(of: id)
                    let r = request(old: previous, new: .commit(id),
                                    oldTitle: previous == nil ? "(file added)" : nil)
                    return HistoryComparison(request: r, commit: commit)
                case .workingTree:
                    return HistoryComparison(request: request(old: .commit(id), new: .workingTree), commit: commit)
                case .head:
                    var r = request(old: .commit(id), new: nil)
                    r.new = headFile
                    r.newTitle = sideTitle(path: headFile.path, revision: .symbolic("HEAD"))
                    return HistoryComparison(request: r, commit: commit)
                }
            }
        case 2:
            let newer = selected[0], older = selected[1]
            func commit(_ item: HistoryItem) -> Commit? {
                if case .commit(let id) = item { return entry(id)?.commit }
                return nil
            }
            return HistoryComparison(request: request(old: older, new: newer),
                                     commit: commit(newer), olderCommit: commit(older))
        default:
            return nil
        }
    }

    var promptMessage: String {
        selection.count > 2
            ? "Select one or two revisions to compare."
            : "Select a revision to see its changes, or ⌘-click two revisions to compare them."
    }

    /// File shown in File / Blame mode: the custom "to", or the newest selected revision.
    var focusedFile: (file: RevisionFile, title: String)? {
        if let custom {
            return (RevisionFile(revision: custom.to, path: custom.toPath), sideTitle(path: custom.toPath, revision: custom.to))
        }
        guard let item = orderedSelection.first, let file = revisionFile(for: item) else { return nil }
        return (file, title(for: item))
    }

    var singleSelectedCommit: CommitID? {
        guard custom == nil, selection.count == 1, case .commit(let id)? = selection.first else { return nil }
        return id
    }

    // MARK: Stepping

    private var anchorIndex: Int? {
        guard custom == nil else { return nil }
        return items.firstIndex(where: selection.contains)
    }

    var canStepOlder: Bool {
        guard let index = anchorIndex else { return !items.isEmpty }
        return index + 1 < items.count
    }

    var canStepNewer: Bool {
        guard let index = anchorIndex else { return false }
        return index > 0
    }

    /// Selects the next older/newer revision, showing that revision's own change.
    func step(older: Bool) {
        let all = items
        let index = anchorIndex ?? -1
        let target = older ? index + 1 : index - 1
        guard all.indices.contains(target) else { return }
        compareMode = .previous
        custom = nil
        selection = [all[target]]
    }

    // MARK: Custom comparison

    /// Validates and applies a custom comparison. Returns an error message on failure.
    func applyCustom(fromText: String, toText: String) async -> String? {
        guard let from = RevisionInput.parse(fromText), let to = RevisionInput.parse(toText) else {
            return "Enter two revisions to compare."
        }
        if let error = await RevisionInput.validate(from, in: repository) { return error }
        if let error = await RevisionInput.validate(to, in: repository) { return error }
        let fromPath = await path(at: from)
        let toPath = await path(at: to)
        let comparison = CustomComparison(from: from, to: to, fromPath: fromPath, toPath: toPath)
        custom = comparison
        return nil
    }

    /// Best-effort path of the file at an arbitrary revision (follows renames via history).
    private func path(at revision: RevisionRef) async -> String {
        let id: CommitID?
        switch revision {
        case .workingTree, .index: return relativePath
        case .commit(let commit): id = commit
        case .symbolic(let name): id = try? await repository.resolve(name)
        }
        guard let id else { return relativePath }
        if let entry = entry(id) { return entry.path }
        guard let commit = try? await repository.commit(id) else { return relativePath }
        // Newest history entry not newer than the commit carries the path valid at that point.
        return entries.first { $0.commit.authorDate <= commit.authorDate }?.path ?? relativePath
    }
}
