import SwiftUI
import AppKit

/// Sidebar: lazily loaded folder tree with git badges, plus a Git section when the folder is a repo.
struct SidebarView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        List(selection: Binding(
            get: { workspace.sidebarSelection },
            set: { item in
                workspace.sidebarSelection = item
                workspace.sidebarSelectionChanged(item)
            })
        ) {
            if let repo = workspace.repository {
                Section("Git") {
                    Label("Repository History", systemImage: "point.3.connected.trianglepath.dotted")
                        .tag(SidebarItem.repositoryHistory)
                    Label {
                        HStack {
                            Text("Working Changes")
                            Spacer()
                            if !workspace.gitStatus.files.isEmpty {
                                Text("\(workspace.gitStatus.files.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "plusminus")
                    }
                    .tag(SidebarItem.workingChanges)
                }
                .help(repo.rootURL.abbreviatedPath)
            }

            if let root = workspace.rootNode {
                Section {
                    if let children = root.children {
                        ForEach(children) { FileTreeRow(node: $0, workspace: workspace) }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } header: {
                    HStack {
                        Text(root.name)
                        Spacer()
                        Button {
                            workspace.refreshFileTree()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Refresh")
                    }
                }
                .contextMenu { folderMenu(root.url) }
            } else {
                Section("Folder") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No folder open")
                            .foregroundStyle(.secondary)
                        Button("Open Folder…") { workspace.showOpenPanel(foldersOnly: true) }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func folderMenu(_ url: URL) -> some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Copy Path") { copyPath(url) }
        Button("Refresh") { workspace.refreshFileTree() }
    }
}

/// One file or folder row; folders expand lazily.
struct FileTreeRow: View {
    @ObservedObject var node: FileNode
    @ObservedObject var workspace: Workspace

    var body: some View {
        if node.isDirectory {
            DisclosureGroup(isExpanded: $node.isExpanded) {
                if let children = node.children {
                    ForEach(children) { FileTreeRow(node: $0, workspace: workspace) }
                    if let error = node.loadError {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            } label: {
                label
                    .contentShape(Rectangle())
                    .onTapGesture { node.isExpanded.toggle() }
            }
            .contextMenu { folderMenu }
        } else {
            label
                .tag(SidebarItem.file(node.url))
                .contextMenu { fileMenu }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            Label {
                Text(node.name).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(nsImage: icon)
            }
            Spacer(minLength: 4)
            if node.isDirectory {
                if workspace.folderHasChanges(node.url) {
                    Circle().fill(Color.orange.opacity(0.8)).frame(width: 6, height: 6)
                        .help("Contains changes")
                }
            } else if let badge = workspace.gitBadge(for: node.url) {
                Text(badge.rawValue)
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(badge.color)
                    .help(badge.help)
            }
        }
        .help(node.url.abbreviatedPath)
    }

    private var icon: NSImage {
        let image = NSWorkspace.shared.icon(forFile: node.url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @ViewBuilder
    private var fileMenu: some View {
        Button("Open") { workspace.openFile(node.url) }
        Button("Open With Default App") { NSWorkspace.shared.open(node.url) }
        Divider()
        Button("Show File History") { workspace.showFileHistory(for: node.url) }
            .disabled(workspace.repository == nil)
        if let candidate = workspace.compareCandidate, candidate != node.url {
            Button("Compare with “\(candidate.lastPathComponent)”") {
                workspace.compareFiles(candidate, node.url)
                workspace.compareCandidate = nil
            }
        }
        Button("Select for Compare") { workspace.compareCandidate = node.url }
        Button("Compare With…") { workspace.compareTwoFilesInteractively(first: node.url) }
        Divider()
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        Button("Copy Path") { copyPath(node.url) }
    }

    @ViewBuilder
    private var folderMenu: some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
        Button("Copy Path") { copyPath(node.url) }
        Button("Refresh") { node.refresh() }
    }
}

extension GitBadge {
    var color: Color {
        switch self {
        case .modified: return .orange
        case .added, .untracked: return .green
        case .deleted, .conflicted: return .red
        case .renamed: return .blue
        }
    }
}

@MainActor
func copyPath(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(url.path, forType: .string)
}
