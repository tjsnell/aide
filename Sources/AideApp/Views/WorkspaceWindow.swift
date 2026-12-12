import SwiftUI
import AppKit

/// Root view of a workspace window: folder/git sidebar + tab bar + active tab content.
struct WorkspaceWindow: View {
    @StateObject private var workspace = Workspace()
    @SceneStorage("aide.workspaceState") private var savedState = ""
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var didAppear = false
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(workspace: workspace)
                .navigationSplitViewColumnWidth(min: 180, ideal: 250, max: 450)
        } detail: {
            DetailView(workspace: workspace)
        }
        .frame(minWidth: 900, minHeight: 600)
        .navigationTitle(workspace.windowTitle)
        .navigationSubtitle(workspace.windowSubtitle)
        .focusedSceneObject(workspace)
        .background(WindowAccessor { window in
            workspace.attach(window)
            if window.isKeyWindow { WorkspaceRegistry.shared.noteActive(workspace) }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === workspace.window {
                WorkspaceRegistry.shared.noteActive(workspace)
            }
        }
        .onAppear(perform: appeared)
        .onDisappear { WorkspaceRegistry.shared.unregister(workspace) }
        .onChange(of: workspace.persistentState) { _, state in savedState = state }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            workspace.open(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if let kind = workspace.activePicker {
                QuickPickerOverlay(workspace: workspace, kind: kind)
                    .id(kind)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
    }

    private func appeared() {
        guard !didAppear else { return }
        didAppear = true
        let registry = WorkspaceRegistry.shared
        registry.openWindowAction = openWindow
        registry.register(workspace)
        let pending = registry.takePending()
        if pending.isEmpty { workspace.restore(from: savedState) }
        pending.forEach(workspace.perform)
    }
}

/// Tab bar + content of the selected tab, or the welcome screen.
struct DetailView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            if !workspace.tabs.isEmpty {
                TabBarView(workspace: workspace)
                Divider()
            }
            if let tab = workspace.selectedTab {
                TabHostView(tab: tab, workspace: workspace)
                    .id(tab.id)
            } else {
                WelcomeView(workspace: workspace)
            }
        }
    }
}
