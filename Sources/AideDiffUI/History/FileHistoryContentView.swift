import SwiftUI
import AideCore

/// Implementation behind the public `FileHistoryView`.
struct FileHistoryContentView: View {
    let fileURL: URL
    let workingText: String?
    @StateObject private var model: FileHistoryModel
    @State private var showsComparePopover = false

    init(repository: any GitRepositoryService, fileURL: URL, workingText: String?) {
        self.fileURL = fileURL
        self.workingText = workingText
        _model = StateObject(wrappedValue: FileHistoryModel(repository: repository, fileURL: fileURL, workingText: workingText))
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                LoadingView(title: "Loading history…")
            case .failed(let title, let message):
                ErrorStateView(title: title, message: message) {
                    Task { await model.load() }
                }
            case .loaded:
                if model.items.isEmpty {
                    ContentUnavailableView("No History", systemImage: "clock.badge.questionmark",
                                           description: Text("\(model.fileName) is untracked or has not been committed yet."))
                } else {
                    split
                }
            }
        }
        .frame(minWidth: 640, minHeight: 320)
        .task(id: fileURL) { await model.load(fileURL: fileURL) }
        .task(id: workingText) {
            // Debounce: the editor may update the text on every keystroke.
            guard workingText != model.workingText else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            model.workingText = workingText
            await model.refreshWorkingTreeState()
        }
    }

    private var split: some View {
        HSplitView {
            historyList
                .frame(minWidth: 230, idealWidth: 300, maxWidth: 520)
            detail
                .frame(minWidth: 420, maxWidth: .infinity)
                .layoutPriority(1)
        }
    }

    // MARK: List

    private var historyList: some View {
        VStack(spacing: 0) {
            PaneHeader(title: model.fileName) {
                Text("\(model.entries.count) \(model.entries.count == 1 ? "revision" : "revisions")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await model.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Reload history")
            }
            Divider()
            List(selection: $model.selection) {
                if model.workingTreeDiffers {
                    WorkingTreeRowView()
                        .tag(HistoryItem.workingTree)
                }
                ForEach(model.entries) { entry in
                    CommitRowView(commit: entry.commit,
                                  pathNote: entry.path != model.relativePath ? entry.path : nil,
                                  changeKind: entry.changeKind)
                        .tag(HistoryItem.commit(entry.id))
                        .contextMenu { contextMenu(for: entry) }
                }
            }
            .listStyle(.inset)
            .accessibilityLabel("Revisions of \(model.fileName)")
            Divider()
            Text("⌘-click two revisions to compare them")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func contextMenu(for entry: FileHistoryEntry) -> some View {
        Button("Show Changes in This Revision") {
            model.selection = [.commit(entry.id)]
            model.compareMode = .previous
            model.display = .diff
        }
        Button("Compare with Working Tree") {
            model.selection = [.commit(entry.id)]
            model.compareMode = .workingTree
            model.display = .diff
        }
        Button("Compare with HEAD") {
            model.selection = [.commit(entry.id)]
            model.compareMode = .head
            model.display = .diff
        }
        Divider()
        Button("Show File at This Revision") {
            model.selection = [.commit(entry.id)]
            model.display = .file
        }
        Button("Blame at This Revision") {
            model.selection = [.commit(entry.id)]
            model.display = .blame
        }
        Divider()
        Button("Copy Commit Hash") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.id.rawValue, forType: .string)
        }
    }

    // MARK: Detail

    private var detail: some View {
        VStack(spacing: 0) {
            detailToolbar
            Divider()
            detailHeader
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var detailToolbar: some View {
        HStack(spacing: 10) {
            Picker("Display", selection: $model.display) {
                ForEach(HistoryDisplayMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Show the diff, the file as of the revision, or blame")

            if model.display == .diff, model.singleSelectedCommit != nil {
                Picker("Compare with", selection: $model.compareMode) {
                    ForEach(SingleCompareMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("What the selected revision is compared with")
            }

            Spacer(minLength: 8)

            ControlGroup {
                Button {
                    model.step(older: true)
                } label: {
                    Label("Older", systemImage: "chevron.left")
                }
                .disabled(!model.canStepOlder)
                .help("Show the next older revision (⌥⌘←)")
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

                Button {
                    model.step(older: false)
                } label: {
                    Label("Newer", systemImage: "chevron.right")
                }
                .disabled(!model.canStepNewer)
                .help("Show the next newer revision (⌥⌘→)")
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            }
            .labelStyle(.titleAndIcon)
            .fixedSize()

            Button {
                showsComparePopover.toggle()
            } label: {
                Label("Compare…", systemImage: "arrow.left.arrow.right")
            }
            .help("Compare any two revisions (commits, branches, tags, working tree)")
            .popover(isPresented: $showsComparePopover, arrowEdge: .bottom) {
                CompareRevisionsPopover(model: model, isPresented: $showsComparePopover)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var detailHeader: some View {
        if let custom = model.custom {
            HStack {
                Label("Comparing \(custom.from.description) → \(custom.to.description)", systemImage: "arrow.left.arrow.right")
                    .font(.callout.weight(.medium))
                Spacer()
                Button("Clear") { model.custom = nil }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.08))
            Divider()
        } else if let comparison = model.comparison {
            if let older = comparison.olderCommit, let newer = comparison.commit {
                VStack(alignment: .leading, spacing: 2) {
                    pairLine(label: "Older", commit: older)
                    pairLine(label: "Newer", commit: newer)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            } else if let commit = comparison.commit {
                CommitDetailView(commit: commit)
                Divider()
            } else if let summary = comparison.summary {
                Label(summary, systemImage: "pencil.circle")
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            }
        }
    }

    private func pairLine(label: String, commit: Commit) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(commit.id.short).font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(commit.subject).lineLimit(1)
            Spacer(minLength: 4)
            Text("\(commit.authorName), \(GitFormat.relative(commit.authorDate))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.callout)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.display {
        case .diff:
            if let comparison = model.comparison {
                RevisionDiffView(repository: model.repository, request: comparison.request)
            } else {
                ContentUnavailableView("No Comparison", systemImage: "arrow.left.arrow.right",
                                       description: Text(model.promptMessage))
            }
        case .file:
            if let focused = model.focusedFile {
                FileAtRevisionView(repository: model.repository, file: focused.file, title: focused.title,
                                   workingText: model.workingText)
            } else {
                ContentUnavailableView("No Revision Selected", systemImage: "doc.text",
                                       description: Text("Select a revision in which the file exists."))
            }
        case .blame:
            if let focused = model.focusedFile {
                BlameView(repository: model.repository, file: focused.file, title: focused.title)
            } else {
                ContentUnavailableView("No Revision Selected", systemImage: "person.text.rectangle",
                                       description: Text("Select a revision in which the file exists."))
            }
        }
    }
}

/// Popover to compare any two revisions of the file.
private struct CompareRevisionsPopover: View {
    @ObservedObject var model: FileHistoryModel
    @Binding var isPresented: Bool
    @State private var fromText = "HEAD"
    @State private var toText = RevisionInput.workingTree
    @State private var error: String?
    @State private var isApplying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare Revisions")
                .font(.headline)
            Text("Enter any commit, branch, tag or expression such as HEAD~3, or choose from the menu.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("From:").gridColumnAlignment(.trailing)
                    RevisionField(label: "From", text: $fromText, suggestions: model.suggestions, onSubmit: apply)
                }
                GridRow {
                    Text("To:")
                    RevisionField(label: "To", text: $toText, suggestions: model.suggestions, onSubmit: apply)
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            HStack {
                Button {
                    swap(&fromText, &toText)
                } label: {
                    Label("Swap", systemImage: "arrow.up.arrow.down")
                }
                Spacer()
                if isApplying { ProgressView().controlSize(.small) }
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Compare", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isApplying)
            }
        }
        .padding(16)
        .frame(width: 400)
        .onAppear {
            if let custom = model.custom {
                fromText = custom.from.description
                toText = custom.to == .workingTree ? RevisionInput.workingTree : custom.to.description
            } else if let older = model.orderedSelection.dropFirst().first, case .commit(let id) = older,
                      let newer = model.orderedSelection.first {
                fromText = id.short
                if case .commit(let newID) = newer { toText = newID.short } else { toText = RevisionInput.workingTree }
            } else if case .commit(let id)? = model.orderedSelection.first {
                fromText = id.short
            }
        }
    }

    private func apply() {
        isApplying = true
        error = nil
        Task {
            let message = await model.applyCustom(fromText: fromText, toText: toText)
            isApplying = false
            if let message {
                error = message
            } else {
                model.display = .diff
                isPresented = false
            }
        }
    }
}
