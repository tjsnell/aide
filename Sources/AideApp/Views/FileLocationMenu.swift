import SwiftUI
import AppKit
import AideCore

/// Context-menu items shared by the sidebar and tab bar: Reveal in Finder, Open in Terminal,
/// and copying the name, full path or relative path of a file or folder.
struct FileLocationMenuItems: View {
    let url: URL
    @ObservedObject var workspace: Workspace
    /// Extra folders a relative path may be taken from (e.g. a tab's own repository),
    /// tried after the workspace folder.
    var extraRoots: [URL] = []

    var body: some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Open in Terminal") { FileActions.openInTerminal(url) }
        Divider()
        Button("Copy Name") { FileActions.copy(url.lastPathComponent) }
        Button("Copy Path") { FileActions.copy(url.path) }
        let relative = FileActions.relativePath(of: url, roots: roots)
        Button("Copy Relative Path") { if let relative { FileActions.copy(relative) } }
            .disabled(relative == nil)
            .help(relative == nil ? "Not inside the open folder or a git repository" : relative!)
    }

    private var roots: [URL] {
        [workspace.rootURL, workspace.repository?.rootURL].compactMap { $0 } + extraRoots
    }
}

@MainActor
enum FileActions {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func relativePath(of url: URL, roots: [URL]) -> String? { url.relativePath(inAnyOf: roots) }

    /// Opens Terminal in the folder itself, or in a file's enclosing folder.
    static func openInTerminal(_ url: URL) {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let folder = isDirectory.boolValue ? url : url.deletingLastPathComponent()
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            NSSound.beep(); return
        }
        NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                Task { @MainActor in NSAlert(error: error).runModal() }
            }
        }
    }
}
