import AppKit
import SwiftUI
import AideCore
import AideSyntax

/// Read-only, highlighted view of a file as of a revision.
struct FileAtRevisionView: View {
    let repository: any GitRepositoryService
    let file: RevisionFile
    let title: String
    var workingText: String?

    @State private var state: LoadState<LoadedSide> = .idle

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: title) {
                Label("Read Only", systemImage: "lock")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider()
            Group {
                switch state {
                case .idle, .loading:
                    LoadingView(title: "Loading file…")
                case .failed(let message):
                    ErrorStateView(title: "Couldn't Load File", message: message)
                case .loaded(.absent):
                    ContentUnavailableView("File Not Present", systemImage: "doc.questionmark",
                                           description: Text("\(file.path) doesn't exist in this revision."))
                case .loaded(.binary):
                    ContentUnavailableView("Binary File", systemImage: "doc.badge.ellipsis",
                                           description: Text("This file can't be shown as text."))
                case .loaded(.text(let text)):
                    CodeTextView(text: .constant(text), language: Language.detect(fileName: file.path),
                                 isEditable: false, showLineNumbers: true, wrapLines: false)
                        .id(file)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: file) {
            state = .loading
            do {
                let side = try await RevisionLoader.load(file, repository: repository, workingText: workingText,
                                                         workingTextPath: file.path)
                guard !Task.isCancelled else { return }
                state = .loaded(side)
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(RevisionLoader.message(for: error))
            }
        }
    }
}

/// File at a revision with a per-line blame annotation column (sha, date, author).
struct BlameView: View {
    let repository: any GitRepositoryService
    let file: RevisionFile
    let title: String

    @AppStorage(SettingsKey.editorFontSize) private var fontSize: Double = 13
    /// Read so the view redraws when View ▸ Zoom changes; `EditorFont` applies it.
    @AppStorage(SettingsKey.contentZoom) private var zoom: Double = ContentZoom.actualSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var state: LoadState<(content: PaneContent, metrics: PaneMetrics, commits: Int)> = .idle

    private struct Key: Hashable {
        var file: RevisionFile
        var dark: Bool
        var fontSize: Double
        var zoom: Double
    }

    private var theme: SyntaxTheme {
        SyntaxTheme.current(for: NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua))
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Blame — \(title)") {
                if let commits = state.value?.commits {
                    Text("\(commits) \(commits == 1 ? "commit" : "commits")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Group {
                switch state {
                case .idle, .loading:
                    LoadingView(title: "Running git blame…")
                case .failed(let message):
                    ErrorStateView(title: "Couldn't Blame File", message: message)
                case .loaded(let value):
                    DiffPanesRepresentable(primary: value.content, secondary: nil, metrics: value.metrics, theme: theme)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: Key(file: file, dark: colorScheme == .dark, fontSize: fontSize, zoom: zoom)) { await load() }
    }

    private func load() async {
        if state.value == nil { state = .loading }
        let repository = repository
        let file = file
        let theme = theme
        let metrics = PaneMetrics(font: EditorFont.font(size: fontSize > 0 ? CGFloat(fontSize) : nil))
        do {
            // Blame reads the committed/on-disk file, so use repository content (not unsaved text).
            async let side = RevisionLoader.load(file, repository: repository)
            async let blame = repository.blame(path: file.path, at: file.revision)
            let (loadedSide, blameLines) = try await (side, blame)
            guard !Task.isCancelled else { return }
            switch loadedSide {
            case .absent:
                state = .failed("\(file.path) doesn't exist in this revision.")
                return
            case .binary:
                state = .failed("Binary files can't be blamed line by line.")
                return
            case .text(let text):
                let language = Language.detect(fileName: file.path)
                let content = await Task.detached(priority: .userInitiated) {
                    BlameRenderer.build(text: text, blame: blameLines, language: language, theme: theme,
                                        metrics: metrics, tokenizer: SyntaxHighlighter.shared)
                }.value
                guard !Task.isCancelled else { return }
                state = .loaded((content, metrics, Set(blameLines.map(\.commitID)).count))
            }
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(RevisionLoader.message(for: error))
        }
    }
}
