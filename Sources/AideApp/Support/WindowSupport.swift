import SwiftUI
import AppKit

/// Reports the NSWindow hosting a SwiftUI view.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> AccessorView {
        let view = AccessorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: AccessorView, context: Context) {
        view.onWindow = onWindow
        if let window = view.window { onWindow(window) }
    }

    final class AccessorView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}

/// Wraps SwiftUI's own window delegate so we can veto closing a window with unsaved tabs.
/// Every other delegate message is forwarded to the original delegate.
@MainActor
final class WindowDelegateProxy: NSObject, NSWindowDelegate {
    private weak var workspace: Workspace?
    nonisolated(unsafe) private weak var original: NSWindowDelegate?
    private var bypassConfirmation = false

    init(workspace: Workspace) {
        self.workspace = workspace
    }

    /// Installs (or re-installs, if SwiftUI replaced it) the proxy as `window.delegate`.
    func install(on window: NSWindow) {
        guard window.delegate !== self else { return }
        original = window.delegate
        window.delegate = self
    }

    override nonisolated func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return original?.responds(to: aSelector) ?? false
    }

    override nonisolated func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !bypassConfirmation, let workspace, workspace.hasDirtyTabs else {
            return original?.windowShouldClose?(sender) ?? true
        }
        Task { @MainActor in
            if await workspace.confirmCloseAll() {
                self.bypassConfirmation = true
                sender.performClose(nil)
                self.bypassConfirmation = false
            }
        }
        return false
    }
}

/// Transparent overlay that only intercepts middle-clicks (used to close tabs).
struct MiddleClickCatcher: NSViewRepresentable {
    var action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .otherMouseDown || event.type == .otherMouseUp else { return nil }
            return super.hitTest(point)
        }
        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { action?() } else { super.otherMouseUp(with: event) }
        }
        override func otherMouseDown(with event: NSEvent) {
            if event.buttonNumber != 2 { super.otherMouseDown(with: event) }
        }
    }
}
