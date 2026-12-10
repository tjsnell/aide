import AppKit
import SwiftUI

/// Handles app-level events SwiftUI doesn't expose: activation when run unbundled,
/// files opened from Finder / the Dock, links from the markdown preview, and
/// unsaved-changes confirmation on quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Posted by AideMarkdown's preview when a local link is clicked. The URL is the
    /// notification's `object` (or `userInfo["url"]`).
    /// INTEGRATION: same raw value as AideMarkdown's `Notification.Name.aideOpenURL`; can be replaced by it.
    static let openURLNotification = Notification.Name("AideOpenURL")

    private var observers: [NSObjectProtocol] = []
    private var zoomKeyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Ensure a Dock icon and menu bar even when launched as a bare executable (`swift run`).
        NSApplication.shared.setActivationPolicy(.regular)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        AppSettings.applyAppearance()
        zoomKeyMonitor = Zoom.installEqualsShortcut()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppSettings.applyAppearance() }
        })
        observers.append(center.addObserver(forName: Self.openURLNotification, object: nil, queue: .main) { note in
            let url = Self.url(from: note)
            MainActor.assumeIsolated { Self.handleOpenURL(url) }
        })
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        NSApp.activate()
        WorkspaceRegistry.shared.route(.open(files))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let dirty = WorkspaceRegistry.shared.workspaces.filter(\.hasDirtyTabs)
        guard !dirty.isEmpty else { return .terminateNow }
        let count = dirty.reduce(0) { $0 + $1.tabs.filter(\.isDirty).count }

        let alert = NSAlert()
        alert.messageText = count == 1
            ? "You have a document with unsaved changes."
            : "You have \(count) documents with unsaved changes."
        alert.informativeText = "Do you want to review these changes before quitting?"
        alert.addButton(withTitle: "Review Changes…")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor in
                for workspace in dirty {
                    workspace.window?.makeKeyAndOrderFront(nil)
                    guard await workspace.confirmCloseAll() else {
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    // MARK: AideOpenURL

    nonisolated private static func url(from note: Notification) -> URL? {
        if let url = note.object as? URL { return url }
        if let string = note.object as? String { return URL(string: string) }
        if let url = note.userInfo?["url"] as? URL { return url }
        if let string = note.userInfo?["url"] as? String { return URL(string: string) }
        return nil
    }

    private static func handleOpenURL(_ url: URL?) {
        guard let url else { return }
        guard url.isFileURL else {
            NSWorkspace.shared.open(url)
            return
        }
        // Drop any #fragment; the target opens at the top.
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        let fileURL = components?.url ?? url
        if FileManager.default.fileExists(atPath: fileURL.path) {
            WorkspaceRegistry.shared.route(.open([fileURL]))
        } else {
            Alerts.show(ShellError.fileNotFound(fileURL), for: NSApp.keyWindow)
        }
    }
}
