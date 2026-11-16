import SwiftUI
import AideCore

/// Choices offered in revision pickers.
struct RevisionSuggestions: Sendable {
    var branches: [Branch] = []
    var recentCommits: [Commit] = []
    var tags: [String] = []

    static func load(from repository: any GitRepositoryService) async -> RevisionSuggestions {
        async let branches = try? repository.branches()
        async let commits = try? repository.log(limit: 25, skip: 0)
        async let tags = try? repository.tags()
        return await RevisionSuggestions(branches: branches ?? [], recentCommits: commits ?? [], tags: tags ?? [])
    }
}

/// Parsing of user-typed revisions. Anything git understands (sha, branch, tag,
/// `HEAD~3`, `main@{yesterday}`) becomes `.symbolic`.
enum RevisionInput {
    static let workingTree = "Working Tree"
    static let staged = "Staged"

    static func parse(_ text: String) -> RevisionRef? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "working tree", "working", "worktree", "work tree", "wt": return .workingTree
        case "staged", "index", "stage": return .index
        default: return .symbolic(trimmed)
        }
    }

    /// Validates symbolic revisions with `resolve`; returns an error message or nil.
    static func validate(_ revision: RevisionRef, in repository: any GitRepositoryService) async -> String? {
        guard case .symbolic(let name) = revision else { return nil }
        do {
            _ = try await repository.resolve(name)
            return nil
        } catch {
            return "“\(name)” is not a known revision."
        }
    }
}

/// Text field for any revision, with a menu of branches, special revisions and recent commits.
struct RevisionField: View {
    let label: String
    @Binding var text: String
    let suggestions: RevisionSuggestions
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 4) {
            TextField(label, text: $text, prompt: Text("commit, branch, tag, HEAD~2…"))
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit(onSubmit)
                .frame(minWidth: 140)
            Menu {
                Section("Special") {
                    Button(RevisionInput.workingTree) { text = RevisionInput.workingTree }
                    Button("Staged (Index)") { text = RevisionInput.staged }
                    Button("HEAD") { text = "HEAD" }
                    Button("HEAD~1") { text = "HEAD~1" }
                }
                let local = suggestions.branches.filter { !$0.isRemote }
                if !local.isEmpty {
                    Section("Branches") {
                        ForEach(local) { branch in
                            Button(branch.isCurrent ? "\(branch.name) (current)" : branch.name) { text = branch.name }
                        }
                    }
                }
                let remote = suggestions.branches.filter(\.isRemote).prefix(30)
                if !remote.isEmpty {
                    Section("Remote Branches") {
                        ForEach(Array(remote)) { branch in
                            Button(branch.name) { text = branch.name }
                        }
                    }
                }
                if !suggestions.tags.isEmpty {
                    Section("Tags") {
                        ForEach(Array(suggestions.tags.prefix(30)), id: \.self) { tag in
                            Button(tag) { text = tag }
                        }
                    }
                }
                if !suggestions.recentCommits.isEmpty {
                    Section("Recent Commits") {
                        ForEach(suggestions.recentCommits) { commit in
                            Button("\(commit.id.short)  \(commit.subject.prefix(60))") { text = commit.id.short }
                        }
                    }
                }
            } label: {
                Image(systemName: "list.bullet")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose a branch, tag, commit or the working tree")
        }
    }
}
