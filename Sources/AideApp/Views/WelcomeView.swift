import SwiftUI
import AppKit
import AideCore

/// Shown when a window has no open tab.
struct WelcomeView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject private var recents = RecentItems.shared
    @AppStorage(SettingsKey.welcomeShowsRecents) private var showsRecents = true

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                VStack(spacing: 4) {
                    Text("Aide").font(.system(size: 34, weight: .semibold))
                    Text("Markdown · Source · Git Diffs")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    action("Open File…", "doc", "⌘O") { workspace.showOpenPanel(foldersOnly: false) }
                    action("Open Folder…", "folder", "⇧⌘O") { workspace.showOpenPanel(foldersOnly: true) }
                    action("New Markdown Document", "square.and.pencil", "⌘N") { workspace.newUntitledDocument() }
                    if workspace.repository != nil {
                        action("Working Changes", "plusminus", "") { workspace.showWorkingChanges() }
                        action("Repository History", "point.3.connected.trianglepath.dotted", "") {
                            workspace.showRepositoryHistory()
                        }
                    }
                    action("Compare Two Files…", "arrow.left.arrow.right", "⌥⇧⌘D") {
                        workspace.compareTwoFilesInteractively()
                    }
                }
                .padding(.top, 8)
                Text("Drop files or folders here to open them.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                if !showsRecents && !recents.urls.isEmpty {
                    Button("Show Recent") { withAnimation { showsRecents = true } }
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsRecents && !recents.urls.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Recent")
                            .font(.headline)
                        Spacer()
                        Button {
                            withAnimation { showsRecents = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Hide Recent")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 16)
                    .padding(.bottom, 6)
                    List(recents.urls, id: \.self) { url in
                        RecentRow(url: url) { workspace.open([url]) }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
                .frame(width: 300)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.4))
    }

    private func action(_ title: String, _ symbol: String, _ shortcut: String,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer(minLength: 24)
                Text(shortcut).foregroundStyle(.secondary).font(.callout)
            }
            .frame(width: 280)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }
}

private struct RecentRow: View {
    let url: URL
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).lineLimit(1)
                    Text(url.deletingLastPathComponent().abbreviatedPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.path)
    }
}
