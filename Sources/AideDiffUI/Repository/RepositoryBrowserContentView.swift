import SwiftUI
import AideCore

/// Implementation behind the public `RepositoryBrowserView`.
struct RepositoryBrowserContentView: View {
    @StateObject private var model: RepositoryBrowserModel

    init(repository: any GitRepositoryService) {
        _model = StateObject(wrappedValue: RepositoryBrowserModel(repository: repository))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            switch model.mode {
            case .history: historyMode
            case .compare: compareMode
            }
        }
        .frame(minWidth: 820, minHeight: 360)
        .task { await model.reload() }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Picker("Mode", selection: $model.mode) {
                ForEach(RepositoryBrowserModel.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Label(model.currentBranch ?? "Detached HEAD", systemImage: "arrow.triangle.branch")
                .font(.callout.weight(.medium))
                .foregroundStyle(model.currentBranch == nil ? .orange : .primary)
                .help("Current branch")

            Text(model.repository.rootURL.lastPathComponent)
                .font(.callout)
                .foregroundStyle(.secondary)
                .help(model.repository.rootURL.path)

            Spacer()

            Button {
                Task { await model.reload() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .help("Reload the log")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    // MARK: History

    private var historyMode: some View {
        HSplitView {
            commitList
                .frame(minWidth: 260, idealWidth: 340, maxWidth: 560)
            commitFilesColumn
                .frame(minWidth: 220, idealWidth: 280, maxWidth: 480)
            commitDiff
                .frame(minWidth: 400, maxWidth: .infinity)
                .layoutPriority(1)
        }
    }

    private var commitList: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Commits") {
                if model.isLoadingPage { ProgressView().controlSize(.mini) }
                Text("\(model.commits.count)\(model.reachedEnd ? "" : "+")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Divider()
            if let error = model.logError, model.commits.isEmpty {
                ErrorStateView(title: "Couldn't Load History", message: error) {
                    Task { await model.reload() }
                }
            } else if model.commits.isEmpty && model.isLoadingPage {
                LoadingView(title: "Loading commits…")
            } else if model.commits.isEmpty {
                ContentUnavailableView("No Commits", systemImage: "clock",
                                       description: Text("This repository has no commits yet."))
            } else {
                List(selection: $model.selectedCommitID) {
                    ForEach(model.commits) { commit in
                        CommitRowView(commit: commit)
                            .tag(commit.id)
                            .contextMenu {
                                Button("Copy Commit Hash") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(commit.id.rawValue, forType: .string)
                                }
                                Button("Compare with Working Tree") {
                                    model.fromText = commit.id.short
                                    model.toText = RevisionInput.workingTree
                                    model.mode = .compare
                                    Task { await model.runCompare() }
                                }
                            }
                    }
                    if !model.reachedEnd {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Text("Loading more…").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .onAppear { Task { await model.loadMore() } }
                        .selectionDisabled()
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var commitFilesColumn: some View {
        VStack(spacing: 0) {
            if let commit = model.selectedCommit {
                CommitDetailView(commit: commit, compact: true)
                Divider()
            }
            PaneHeader(title: "Changed Files") {
                if let files = model.commitFiles.value {
                    FilesSummary(files: files)
                }
            }
            Divider()
            Group {
                switch model.commitFiles {
                case .idle:
                    ContentUnavailableView("No Commit Selected", systemImage: "point.3.connected.trianglepath.dotted",
                                           description: Text("Select a commit to see the files it changed."))
                case .loading:
                    LoadingView(title: "Loading files…")
                case .failed(let message):
                    ErrorStateView(title: "Couldn't Load Files", message: message)
                case .loaded(let files):
                    ChangedFilesList(files: files, selection: $model.selectedFile)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .task(id: model.selectedCommitID) { await model.loadFiles(for: model.selectedCommitID) }
    }

    @ViewBuilder
    private var commitDiff: some View {
        if let path = model.selectedFile, let request = model.commitDiffRequest(for: path) {
            RevisionDiffView(repository: model.repository, request: request)
        } else {
            ContentUnavailableView("No File Selected", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Select a changed file to see its diff."))
        }
    }

    // MARK: Compare

    private var compareMode: some View {
        HSplitView {
            VStack(spacing: 0) {
                compareForm
                Divider()
                PaneHeader(title: "Changed Files") {
                    if let files = model.compareFiles.value { FilesSummary(files: files) }
                }
                Divider()
                Group {
                    switch model.compareFiles {
                    case .idle:
                        ContentUnavailableView("Choose Two Revisions", systemImage: "arrow.left.arrow.right",
                                               description: Text("Pick any commits, branches, tags or the working tree, then click Compare."))
                    case .loading:
                        LoadingView(title: "Comparing…")
                    case .failed(let message):
                        ErrorStateView(title: "Couldn't Compare", message: message)
                    case .loaded(let files):
                        if files.isEmpty {
                            ContentUnavailableView("No Differences", systemImage: "checkmark.circle",
                                                   description: Text("The two revisions have identical contents."))
                        } else {
                            ChangedFilesList(files: files, selection: $model.compareSelectedFile)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(minWidth: 280, idealWidth: 340, maxWidth: 560)

            Group {
                if let path = model.compareSelectedFile, let request = model.compareDiffRequest(for: path) {
                    RevisionDiffView(repository: model.repository, request: request)
                } else {
                    ContentUnavailableView("No File Selected", systemImage: "doc.text.magnifyingglass",
                                           description: Text("Select a file to see its diff between the two revisions."))
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
    }

    private var compareForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Text("From").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    RevisionField(label: "From", text: $model.fromText, suggestions: model.suggestions) {
                        Task { await model.runCompare() }
                    }
                }
                GridRow {
                    Text("To").foregroundStyle(.secondary)
                    RevisionField(label: "To", text: $model.toText, suggestions: model.suggestions) {
                        Task { await model.runCompare() }
                    }
                }
            }
            if let error = model.compareError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Button {
                    model.swapCompareRevisions()
                } label: {
                    Label("Swap", systemImage: "arrow.up.arrow.down")
                }
                Spacer()
                if model.isComparing { ProgressView().controlSize(.small) }
                Button("Compare") {
                    Task { await model.runCompare() }
                }
                .disabled(model.isComparing)
            }
        }
        .controlSize(.small)
        .padding(10)
    }
}

/// "12 files  +340 −25"
struct FilesSummary: View {
    let files: [ChangedFile]

    var body: some View {
        let additions = files.compactMap(\.additions).reduce(0, +)
        let deletions = files.compactMap(\.deletions).reduce(0, +)
        HStack(spacing: 6) {
            Text("\(files.count) \(files.count == 1 ? "file" : "files")")
                .foregroundStyle(.secondary)
            if additions + deletions > 0 {
                DiffStatsView(additions: additions, deletions: deletions)
            }
        }
        .font(.caption.monospacedDigit())
    }
}

/// Selectable list of changed files.
struct ChangedFilesList: View {
    let files: [ChangedFile]
    @Binding var selection: String?

    var body: some View {
        List(selection: $selection) {
            ForEach(files) { file in
                ChangedFileRow(path: file.path, oldPath: file.oldPath, kind: file.kind,
                               additions: file.additions, deletions: file.deletions)
                    .tag(file.path)
                    .contextMenu {
                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(file.path, forType: .string)
                        }
                    }
            }
        }
        .listStyle(.inset)
    }
}
