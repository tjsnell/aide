import SwiftUI
import AideCore

// MARK: - Formatting

@MainActor
enum GitFormat {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let absoluteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func relative(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func absolute(_ date: Date) -> String {
        absoluteFormatter.string(from: date)
    }
}

// MARK: - Ref badges

/// A decoration such as "HEAD -> main", "tag: v1.0" or "origin/main" as a colored capsule.
struct RefBadge: View {
    let ref: String

    private var parsed: (text: String, systemImage: String, color: Color) {
        if ref.hasPrefix("tag: ") {
            return (String(ref.dropFirst(5)), "tag.fill", .orange)
        }
        if ref.hasPrefix("HEAD -> ") {
            return (String(ref.dropFirst(8)), "arrow.triangle.branch", .green)
        }
        if ref == "HEAD" {
            return ("HEAD", "smallcircle.filled.circle", .green)
        }
        if ref.contains("/") {
            return (ref, "cloud", .purple)
        }
        return (ref, "arrow.triangle.branch", .blue)
    }

    var body: some View {
        let badge = parsed
        Label(badge.text, systemImage: badge.systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(badge.color)
            .background(badge.color.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(badge.color.opacity(0.35), lineWidth: 0.5))
            .help(ref)
    }
}

// MARK: - Commit rows

/// Two-line commit row: subject + badges; short sha, author, relative date.
struct CommitRowView: View {
    let commit: Commit
    /// Shown when the file had a different path in this commit (renames).
    var pathNote: String?
    var changeKind: FileChangeKind?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if let changeKind, changeKind != .modified {
                    ChangeKindIcon(kind: changeKind).font(.caption)
                }
                Text(commit.subject.isEmpty ? "(no message)" : commit.subject)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fontWeight(.medium)
                Spacer(minLength: 0)
            }
            if !commit.refs.isEmpty {
                HStack(spacing: 3) {
                    ForEach(commit.refs, id: \.self) { RefBadge(ref: $0) }
                }
            }
            HStack(spacing: 6) {
                Text(commit.id.short)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Text(commit.authorName)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(GitFormat.relative(commit.authorDate))
                    .help(GitFormat.absolute(commit.authorDate))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let pathNote {
                Label(pathNote, systemImage: "arrow.right.doc.on.clipboard")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Pseudo-row representing uncommitted changes.
struct WorkingTreeRowView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Working Tree", systemImage: "pencil.circle.fill")
                .fontWeight(.medium)
                .foregroundStyle(.orange)
            Text("Uncommitted changes")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Header with full commit details (subject, body, author, date, sha, refs).
struct CommitDetailView: View {
    let commit: Commit
    var compact = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if compact {
                Text(commit.subject.isEmpty ? "(no message)" : commit.subject)
                    .font(.headline)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .help(commit.subject)
                if !commit.refs.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(commit.refs, id: \.self) { RefBadge(ref: $0) }
                    }
                }
                Label("\(commit.authorName), \(GitFormat.relative(commit.authorDate))", systemImage: "person.crop.circle")
                    .help("\(commit.authorEmail)\n\(GitFormat.absolute(commit.authorDate))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(commit.id.short)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    copyHashButton
                }
                .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(commit.subject.isEmpty ? "(no message)" : commit.subject)
                        .font(.headline)
                        .lineLimit(expanded ? nil : 2)
                        .textSelection(.enabled)
                    Spacer()
                    ForEach(commit.refs, id: \.self) { RefBadge(ref: $0) }
                }
                HStack(spacing: 8) {
                    Label(commit.authorName, systemImage: "person.crop.circle")
                        .help(commit.authorEmail)
                    Label(GitFormat.absolute(commit.authorDate), systemImage: "calendar")
                    Text("(\(GitFormat.relative(commit.authorDate)))")
                    Spacer(minLength: 4)
                    Text(commit.id.rawValue)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .truncationMode(.middle)
                    copyHashButton
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            let body = commit.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty && !compact {
                Text(body)
                    .font(.callout)
                    .lineLimit(expanded ? nil : 3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if body.count > 160 || body.filter({ $0 == "\n" }).count > 2 {
                    Button(expanded ? "Show Less" : "Show More") { expanded.toggle() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var copyHashButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(commit.id.rawValue, forType: .string)
        } label: {
            Image(systemName: "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .help("Copy commit hash")
    }
}

// MARK: - Changed files

/// SF Symbol for a file change kind.
struct ChangeKindIcon: View {
    let kind: FileChangeKind

    var body: some View {
        let info = Self.info(for: kind)
        Image(systemName: info.symbol)
            .foregroundStyle(info.color)
            .help(info.label)
            .accessibilityLabel(info.label)
    }

    static func info(for kind: FileChangeKind) -> (symbol: String, color: Color, label: String) {
        switch kind {
        case .added: ("plus.square.fill", .green, "Added")
        case .modified: ("pencil.circle.fill", .orange, "Modified")
        case .deleted: ("minus.square.fill", .red, "Deleted")
        case .renamed: ("arrow.right.square.fill", .blue, "Renamed")
        case .copied: ("doc.on.doc.fill", .teal, "Copied")
        case .typeChanged: ("t.square.fill", .purple, "Type Changed")
        case .untracked: ("questionmark.square.fill", .gray, "Untracked")
        case .ignored: ("eye.slash", .gray, "Ignored")
        case .conflicted: ("exclamationmark.triangle.fill", .yellow, "Conflicted")
        case .unmodified: ("circle", .secondary, "Unmodified")
        }
    }
}

/// File row: kind icon, file name, directory, rename source and +/- counts.
struct ChangedFileRow: View {
    let path: String
    var oldPath: String?
    let kind: FileChangeKind
    var additions: Int?
    var deletions: Int?

    var body: some View {
        HStack(spacing: 6) {
            ChangeKindIcon(kind: kind)
            VStack(alignment: .leading, spacing: 1) {
                Text((path as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let directory = (path as NSString).deletingLastPathComponent
                if let oldPath, oldPath != path {
                    Text("from \(oldPath)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if !directory.isEmpty {
                    Text(directory)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 4)
            if let additions, let deletions, additions + deletions > 0 {
                DiffStatsView(additions: additions, deletions: deletions)
                    .font(.caption.monospacedDigit())
            }
        }
        .help(path)
    }
}

// MARK: - States

struct LoadingView: View {
    var title = "Loading…"

    var body: some View {
        ProgressView(title)
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorStateView: View {
    let title: String
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .textSelection(.enabled)
        } actions: {
            if let retry {
                Button("Try Again", action: retry)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small bar-styled header used above lists and panes.
struct PaneHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            trailing
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(.bar)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}
