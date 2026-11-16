import Foundation
import SwiftUI
import AideCore

/// Two revisions being compared in the repository browser.
struct RevisionPair: Hashable, Sendable {
    var from: RevisionRef
    var to: RevisionRef
}

/// State of `RepositoryBrowserView`: paginated log, selected commit's files, ref comparison.
@MainActor
final class RepositoryBrowserModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case history, compare
        var id: String { rawValue }
        var title: String { self == .history ? "History" : "Compare" }
    }

    static let pageSize = 200

    let repository: any GitRepositoryService

    @Published var mode: Mode = .history
    @Published private(set) var currentBranch: String?
    @Published private(set) var suggestions = RevisionSuggestions()

    // History
    @Published private(set) var commits: [Commit] = []
    @Published private(set) var isLoadingPage = false
    @Published private(set) var reachedEnd = false
    @Published private(set) var logError: String?
    @Published var selectedCommitID: CommitID? {
        didSet { if selectedCommitID != oldValue { selectedFile = nil } }
    }
    @Published private(set) var commitFiles: LoadState<[ChangedFile]> = .idle
    @Published var selectedFile: String?
    private var commitIndex: [CommitID: Int] = [:]

    // Compare
    @Published var fromText = "HEAD"
    @Published var toText = RevisionInput.workingTree
    @Published private(set) var comparedPair: RevisionPair?
    @Published private(set) var compareFiles: LoadState<[ChangedFile]> = .idle
    @Published var compareSelectedFile: String?
    @Published private(set) var compareError: String?
    @Published private(set) var isComparing = false

    init(repository: any GitRepositoryService) {
        self.repository = repository
    }

    // MARK: Log

    /// Reloads branch info and the first page of the log.
    func reload() async {
        logError = nil
        reachedEnd = false
        commits = []
        commitIndex = [:]
        currentBranch = try? await repository.currentBranch()
        await loadMore()
        if selectedCommitID.flatMap({ commitIndex[$0] }) == nil {
            selectedCommitID = commits.first?.id
        }
        suggestions = await RevisionSuggestions.load(from: repository)
    }

    /// Appends the next page of commits (no-op while a page is loading or at the end).
    func loadMore() async {
        guard !isLoadingPage, !reachedEnd else { return }
        isLoadingPage = true
        defer { isLoadingPage = false }
        do {
            let page = try await repository.log(limit: Self.pageSize, skip: commits.count)
            var added: [Commit] = []
            for commit in page where commitIndex[commit.id] == nil {
                commitIndex[commit.id] = commits.count + added.count
                added.append(commit)
            }
            commits.append(contentsOf: added)
            reachedEnd = page.count < Self.pageSize
            logError = nil
        } catch {
            logError = RevisionLoader.message(for: error)
            reachedEnd = true
        }
    }

    var selectedCommit: Commit? {
        selectedCommitID.flatMap { commitIndex[$0] }.map { commits[$0] }
    }

    func loadFiles(for id: CommitID?) async {
        guard let id else {
            commitFiles = .idle
            return
        }
        commitFiles = .loading
        do {
            let files = try await repository.changedFiles(in: id)
            guard !Task.isCancelled else { return }
            commitFiles = .loaded(files)
            if selectedFile == nil { selectedFile = files.first?.path }
        } catch {
            guard !Task.isCancelled else { return }
            commitFiles = .failed(RevisionLoader.message(for: error))
        }
    }

    /// Diff of `file` between the selected commit's first parent and the commit.
    func commitDiffRequest(for path: String) -> DiffRequest? {
        guard let commit = selectedCommit, let file = commitFiles.value?.first(where: { $0.path == path }) else { return nil }
        let parent = commit.parents.first
        let oldPath = file.oldPath ?? file.path
        let old: RevisionFile? = file.kind == .added ? nil : parent.map { RevisionFile(revision: .commit($0), path: oldPath) }
        let new: RevisionFile? = file.kind == .deleted ? nil : RevisionFile(revision: .commit(commit.id), path: file.path)
        return DiffRequest(old: old, new: new,
                           oldTitle: parent.map { sideTitle(path: oldPath, revision: .commit($0)) } ?? "(no parent)",
                           newTitle: sideTitle(path: file.path, revision: .commit(commit.id)))
    }

    // MARK: Compare

    func swapCompareRevisions() {
        swap(&fromText, &toText)
    }

    /// Validates both revisions and loads the files changed between them.
    func runCompare() async {
        compareError = nil
        guard let from = RevisionInput.parse(fromText), let to = RevisionInput.parse(toText) else {
            compareError = "Enter two revisions to compare."
            return
        }
        isComparing = true
        defer { isComparing = false }
        if let error = await RevisionInput.validate(from, in: repository) { compareError = error; return }
        if let error = await RevisionInput.validate(to, in: repository) { compareError = error; return }
        comparedPair = RevisionPair(from: from, to: to)
        compareFiles = .loading
        do {
            let files = try await repository.changedFiles(from: from, to: to)
            guard !Task.isCancelled else { return }
            compareFiles = .loaded(files)
            if compareSelectedFile.map({ path in !files.contains { $0.path == path } }) ?? true {
                compareSelectedFile = files.first?.path
            }
        } catch {
            guard !Task.isCancelled else { return }
            compareFiles = .failed(RevisionLoader.message(for: error))
        }
    }

    func compareDiffRequest(for path: String) -> DiffRequest? {
        guard let pair = comparedPair, let file = compareFiles.value?.first(where: { $0.path == path }) else { return nil }
        let oldPath = file.oldPath ?? file.path
        let old: RevisionFile? = (file.kind == .added || file.kind == .untracked) ? nil : RevisionFile(revision: pair.from, path: oldPath)
        let new: RevisionFile? = file.kind == .deleted ? nil : RevisionFile(revision: pair.to, path: file.path)
        return DiffRequest(old: old, new: new,
                           oldTitle: sideTitle(path: oldPath, revision: pair.from),
                           newTitle: sideTitle(path: file.path, revision: pair.to))
    }
}
