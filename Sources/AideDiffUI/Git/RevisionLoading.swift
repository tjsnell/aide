import Foundation
import SwiftUI
import AideCore
import AideDiff
import AideSyntax

// MARK: - Engine injection

private struct DiffEngineKey: EnvironmentKey {
    static let defaultValue: any DiffComputing = DiffEngine()
}

extension EnvironmentValues {
    /// Diff engine used by the git views' embedded diffs. Production uses `DiffEngine()`;
    /// previews inject a local test double.
    var diffEngine: any DiffComputing {
        get { self[DiffEngineKey.self] }
        set { self[DiffEngineKey.self] = newValue }
    }
}

// MARK: - Model

/// Asynchronous load state for view models.
enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

/// A file at a revision. Paths are repo-relative and per revision (renames).
struct RevisionFile: Hashable, Sendable {
    var revision: RevisionRef
    var path: String
}

/// What to compare. A nil side means the file does not exist there (added / deleted).
struct DiffRequest: Hashable, Sendable {
    var old: RevisionFile?
    var new: RevisionFile?
    var oldTitle: String
    var newTitle: String
    /// Unsaved editor text substituted for `.workingTree` reads of `workingTextPath`.
    var workingText: String?
    var workingTextPath: String?

    var displayPath: String { new?.path ?? old?.path ?? "" }
}

/// One side of a comparison after loading.
enum LoadedSide: Sendable, Equatable {
    case text(String)
    case binary
    case absent

    var text: String {
        if case .text(let text) = self { return text }
        return ""
    }
}

enum RevisionLoader {
    /// Reads and decodes a file at a revision. Missing files load as `.absent`.
    static func load(_ file: RevisionFile?, repository: any GitRepositoryService,
                     workingText: String? = nil, workingTextPath: String? = nil) async throws -> LoadedSide {
        guard let file else { return .absent }
        if file.revision == .workingTree, let workingText, workingTextPath == nil || workingTextPath == file.path {
            return .text(workingText)
        }
        do {
            let data = try await repository.contents(of: file.path, at: file.revision)
            guard let content = TextContent.decode(data) else { return .binary }
            return .text(content.text)
        } catch GitError.fileNotInRevision {
            return .absent
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .absent
        } catch let error as POSIXError where error.code == .ENOENT {
            return .absent
        }
    }

    /// User-facing description of a load error.
    static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// Title for one side: "Name.swift @ a1b2c3d", "Name.swift (Working Tree)".
func sideTitle(path: String?, revision: RevisionRef?, fallback: String = "") -> String {
    guard let path else { return fallback }
    let name = (path as NSString).lastPathComponent
    switch revision {
    case .workingTree?: return "\(name) (Working Tree)"
    case .index?: return "\(name) (Staged)"
    case .commit(let id)?: return "\(name) @ \(id.short)"
    case .symbolic(let s)?: return "\(name) @ \(s)"
    case nil: return name
    }
}

// MARK: - View

/// Loads both sides of a `DiffRequest` from the repository and shows a `DiffView`.
/// Reloads (cancelling the previous load) whenever the request changes.
struct RevisionDiffView: View {
    let repository: any GitRepositoryService
    let request: DiffRequest

    @AppStorage(SettingsKey.diffLayout) private var layout: DiffLayout = .sideBySide
    @Environment(\.diffEngine) private var engine
    @State private var state: LoadState<(old: LoadedSide, new: LoadedSide)> = .idle
    @State private var loadedRequest: DiffRequest?

    var body: some View {
        Group {
            switch state {
            case .idle, .loading:
                LoadingView(title: "Loading revisions…")
            case .failed(let message):
                ErrorStateView(title: "Couldn't Load File", message: message)
            case .loaded(let sides):
                loaded(old: sides.old, new: sides.new)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) { await load() }
    }

    @ViewBuilder
    private func loaded(old: LoadedSide, new: LoadedSide) -> some View {
        if old == .absent && new == .absent {
            ContentUnavailableView("File Not Found", systemImage: "doc.questionmark",
                                   description: Text("\(request.displayPath) doesn't exist in either revision."))
        } else {
            let language = Language.detect(fileName: request.displayPath)
            DiffView(oldText: old.text, newText: new.text, language: language,
                     oldTitle: request.oldTitle + (old == .absent ? " (absent)" : ""),
                     newTitle: request.newTitle + (new == .absent ? " (absent)" : ""),
                     layout: $layout, isBinary: old == .binary || new == .binary,
                     engine: engine, tokenizer: SyntaxHighlighter.shared)
                // New identity per request so scroll/expansion state starts fresh.
                .id(loadedRequest)
        }
    }

    private func load() async {
        if loadedRequest != request { state = .loading }
        let repository = repository
        let request = request
        do {
            async let old = RevisionLoader.load(request.old, repository: repository,
                                                workingText: request.workingText, workingTextPath: request.workingTextPath)
            async let new = RevisionLoader.load(request.new, repository: repository,
                                                workingText: request.workingText, workingTextPath: request.workingTextPath)
            let sides = try await (old: old, new: new)
            guard !Task.isCancelled else { return }
            loadedRequest = request
            state = .loaded(sides)
        } catch {
            guard !Task.isCancelled else { return }
            loadedRequest = request
            state = .failed(RevisionLoader.message(for: error))
        }
    }
}
