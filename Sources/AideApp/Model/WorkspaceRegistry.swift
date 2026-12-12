import SwiftUI
import AppKit

/// Identifiers of the app's scenes.
enum WindowID {
    static let workspace = "workspace"
}

/// A request that can be delivered to a workspace window, possibly one not yet created.
/// The type-to-find overlays.
enum PickerKind: Equatable {
    /// Go to File (⌘T).
    case files
    /// Command palette (⇧⌘P).
    case commands
}

enum WorkspaceAction {
    case open([URL])
    case newDocument
    case compare(URL, URL)
    case openFilePanel
    case openFolderPanel
}

/// Tracks live workspace windows so app-level events (Finder "Open With", dock drops,
/// links from the markdown preview, termination) reach the right window.
@MainActor
final class WorkspaceRegistry {
    static let shared = WorkspaceRegistry()

    private struct Entry { weak var workspace: Workspace? }
    private var entries: [Entry] = []
    private weak var lastActive: Workspace?
    /// Actions waiting for a window to appear.
    private var pending: [WorkspaceAction] = []
    /// Captured from any window's environment so non-view code can open windows.
    var openWindowAction: OpenWindowAction?

    private init() {}

    var workspaces: [Workspace] { entries.compactMap(\.workspace) }

    func register(_ workspace: Workspace) {
        entries.removeAll { $0.workspace == nil || $0.workspace === workspace }
        entries.append(Entry(workspace: workspace))
        lastActive = workspace
    }

    func unregister(_ workspace: Workspace) {
        entries.removeAll { $0.workspace == nil || $0.workspace === workspace }
    }

    func noteActive(_ workspace: Workspace) { lastActive = workspace }

    /// Workspace of the key/main window, else the most recently active one.
    var frontmost: Workspace? {
        let live = workspaces
        for window in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) {
            if let ws = live.first(where: { $0.window === window }) { return ws }
        }
        if let last = lastActive, live.contains(where: { $0 === last }) { return last }
        return live.last
    }

    /// Delivers `action` to the frontmost window, or opens a new window to handle it.
    func route(_ action: WorkspaceAction) {
        if let ws = frontmost {
            ws.perform(action)
            ws.window?.makeKeyAndOrderFront(nil)
        } else {
            openInNewWindow(action)
        }
    }

    /// Queues `action` and opens a new window that will pick it up when it appears.
    func openInNewWindow(_ action: WorkspaceAction) {
        pending.append(action)
        if let open = openWindowAction {
            open(id: WindowID.workspace)
        } else {
            // No window has ever appeared; SwiftUI will create the first one and drain the queue.
        }
    }

    func takePending() -> [WorkspaceAction] {
        defer { pending.removeAll() }
        return pending
    }

    var hasPending: Bool { !pending.isEmpty }
}
