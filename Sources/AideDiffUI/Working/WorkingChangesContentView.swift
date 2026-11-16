import AppKit
import SwiftUI
import AideCore

/// Section of the working changes list.
enum WorkingGroup: String, CaseIterable, Sendable {
    case staged, changes, untracked

    var title: String {
        switch self {
        case .staged: "Staged"
        case .changes: "Changes"
        case .untracked: "Untracked"
        }
    }
}

/// One file in one group (a file can be both staged and changed).
struct WorkingItem: Hashable, Identifiable, Sendable {
    var group: WorkingGroup
    var status: FileStatus
    var id: String { "\(group.rawValue):\(status.path)" }

    var kind: FileChangeKind {
        switch group {
        case .staged: status.staged
        case .changes: status.unstaged == .unmodified ? status.staged : status.unstaged
        case .untracked: .untracked
        }
    }

    /// staged: HEAD → index; changes: index → working tree; untracked: nothing → working tree.
    var diffRequest: DiffRequest {
        let path = status.path
        let originalPath = status.originalPath ?? path
        switch group {
        case .staged:
            let old: RevisionFile? = status.staged == .added ? nil : RevisionFile(revision: .symbolic("HEAD"), path: originalPath)
            let new: RevisionFile? = status.staged == .deleted ? nil : RevisionFile(revision: .index, path: path)
            return DiffRequest(old: old, new: new,
                               oldTitle: sideTitle(path: originalPath, revision: .symbolic("HEAD")),
                               newTitle: sideTitle(path: path, revision: .index))
        case .changes:
            let isConflict = status.staged == .conflicted || status.unstaged == .conflicted
            let oldRevision: RevisionRef = isConflict ? .symbolic("HEAD") : .index
            let new: RevisionFile? = status.unstaged == .deleted ? nil : RevisionFile(revision: .workingTree, path: path)
            return DiffRequest(old: RevisionFile(revision: oldRevision, path: path), new: new,
                               oldTitle: sideTitle(path: path, revision: oldRevision),
                               newTitle: sideTitle(path: path, revision: .workingTree))
        case .untracked:
            return DiffRequest(old: nil, new: RevisionFile(revision: .workingTree, path: path),
                               oldTitle: "(untracked)", newTitle: sideTitle(path: path, revision: .workingTree))
        }
    }

    static func group(_ statuses: [FileStatus]) -> [WorkingGroup: [WorkingItem]] {
        var result: [WorkingGroup: [WorkingItem]] = [:]
        let inactive: Set<FileChangeKind> = [.unmodified, .untracked, .ignored]
        for status in statuses.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
            if status.staged == .ignored || status.unstaged == .ignored { continue }
            if status.staged == .untracked || status.unstaged == .untracked {
                result[.untracked, default: []].append(WorkingItem(group: .untracked, status: status))
                continue
            }
            if !inactive.contains(status.staged) && status.staged != .conflicted {
                result[.staged, default: []].append(WorkingItem(group: .staged, status: status))
            }
            if !inactive.contains(status.unstaged) || status.staged == .conflicted {
                result[.changes, default: []].append(WorkingItem(group: .changes, status: status))
            }
        }
        return result
    }
}

@MainActor
final class WorkingChangesModel: ObservableObject {
    let repository: any GitRepositoryService
    @Published private(set) var state: LoadState<[WorkingGroup: [WorkingItem]]> = .idle
    @Published private(set) var currentBranch: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastRefresh: Date?
    @Published var selection: WorkingItem.ID?

    init(repository: any GitRepositoryService) {
        self.repository = repository
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if state.value == nil { state = .loading }
        do {
            async let branch = try? repository.currentBranch()
            let statuses = try await repository.status()
            let groups = WorkingItem.group(statuses)
            currentBranch = await branch
            state = .loaded(groups)
            lastRefresh = Date()
            let all = WorkingGroup.allCases.flatMap { groups[$0] ?? [] }
            if selection.map({ id in !all.contains { $0.id == id } }) ?? true {
                selection = all.first?.id
            }
        } catch {
            state = .failed(RevisionLoader.message(for: error))
        }
    }

    var selectedItem: WorkingItem? {
        guard let selection, let groups = state.value else { return nil }
        return WorkingGroup.allCases.lazy.compactMap { groups[$0]?.first { $0.id == selection } }.first
    }
}

/// Implementation behind the public `WorkingChangesView`.
struct WorkingChangesContentView: View {
    @StateObject private var model: WorkingChangesModel

    init(repository: any GitRepositoryService) {
        _model = StateObject(wrappedValue: WorkingChangesModel(repository: repository))
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 520)
            detail
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
        }
        .frame(minWidth: 660, minHeight: 320)
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            PaneHeader(title: model.currentBranch.map { "Changes on \($0)" } ?? "Working Changes") {
                if model.isRefreshing { ProgressView().controlSize(.mini) }
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh status")
                .disabled(model.isRefreshing)
            }
            Divider()
            switch model.state {
            case .idle, .loading:
                LoadingView(title: "Reading status…")
            case .failed(let message):
                ErrorStateView(title: "Couldn't Read Status", message: message) {
                    Task { await model.refresh() }
                }
            case .loaded(let groups):
                if groups.values.allSatisfy(\.isEmpty) {
                    ContentUnavailableView("No Changes", systemImage: "checkmark.seal",
                                           description: Text("The working tree is clean."))
                } else {
                    List(selection: $model.selection) {
                        ForEach(WorkingGroup.allCases, id: \.self) { group in
                            if let items = groups[group], !items.isEmpty {
                                Section {
                                    ForEach(items) { item in
                                        ChangedFileRow(path: item.status.path, oldPath: item.status.originalPath, kind: item.kind)
                                            .tag(item.id)
                                            .contextMenu {
                                                Button("Copy Path") {
                                                    NSPasteboard.general.clearContents()
                                                    NSPasteboard.general.setString(item.status.path, forType: .string)
                                                }
                                                Button("Reveal in Finder") {
                                                    let url = model.repository.rootURL.appendingPathComponent(item.status.path)
                                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                                }
                                            }
                                    }
                                } header: {
                                    HStack {
                                        Text(group.title)
                                        Spacer()
                                        Text("\(items.count)").monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.sidebar)
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let item = model.selectedItem {
            VStack(spacing: 0) {
                PaneHeader(title: headerTitle(for: item))
                Divider()
                RevisionDiffView(repository: model.repository, request: item.diffRequest)
                    .id(model.lastRefresh)
            }
        } else {
            ContentUnavailableView("No File Selected", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Select a file to see its uncommitted changes."))
        }
    }

    private func headerTitle(for item: WorkingItem) -> String {
        switch item.group {
        case .staged: "\(item.status.path) — staged changes (HEAD → Index)"
        case .changes: "\(item.status.path) — unstaged changes (Index → Working Tree)"
        case .untracked: "\(item.status.path) — new untracked file"
        }
    }
}
