import SwiftUI
import AppKit
import AideCore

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
                    FileTreeChildren(node: root, workspace: workspace)
                } header: {
                    HStack {
                        Text(root.name)
                        Spacer()
                        Menu {
                            FileTreeSortMenuItems()
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Sort and Show Dates")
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
        FileLocationMenuItems(url: url, workspace: workspace)
        Divider()
        Button("Refresh") { workspace.refreshFileTree() }
    }
}

/// A folder's loaded entries in the user's sort order, or a spinner while it lists.
struct FileTreeChildren: View {
    @ObservedObject var node: FileNode
    @ObservedObject var workspace: Workspace
    private let options = FileTreeOptions()

    var body: some View {
        if let children = node.sortedChildren(options.order) {
            ForEach(children) { FileTreeRow(node: $0, workspace: workspace) }
            if let error = node.loadError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

/// One file or folder row; folders expand lazily.
struct FileTreeRow: View {
    @ObservedObject var node: FileNode
    @ObservedObject var workspace: Workspace
    private let options = FileTreeOptions()

    var body: some View {
        if node.isDirectory {
            DisclosureGroup(isExpanded: $node.isExpanded) {
                FileTreeChildren(node: node, workspace: workspace)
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
            if options.showDates, let date = node.modificationDate {
                Text(FileDateFormat.short(date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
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
        .help(tooltip)
    }

    private var tooltip: String {
        guard let date = node.modificationDate else { return node.url.abbreviatedPath }
        return "\(node.url.abbreviatedPath)\nModified \(FileDateFormat.long(date))"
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
        FileLocationMenuItems(url: node.url, workspace: workspace)
    }

    @ViewBuilder
    private var folderMenu: some View {
        FileLocationMenuItems(url: node.url, workspace: workspace)
        Divider()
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
