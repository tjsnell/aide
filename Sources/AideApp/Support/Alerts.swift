import AppKit

/// Helpers for presenting AppKit alerts as window sheets from async code.
@MainActor
enum Alerts {
    /// Runs `alert` as a sheet on `window` if possible, otherwise app-modally.
    static func run(_ alert: NSAlert, for window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window, window.isVisible, window.attachedSheet == nil {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }

    /// Shows an error with its localized description.
    static func show(_ error: Error, for window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if let recovery = (error as? LocalizedError)?.recoverySuggestion ?? (error as? LocalizedError)?.failureReason {
            alert.informativeText = recovery
        } else {
            let ns = error as NSError
            if ns.domain != NSCocoaErrorDomain || ns.localizedDescription != alert.messageText,
               let reason = ns.localizedFailureReason {
                alert.informativeText = reason
            }
        }
        Task { _ = await run(alert, for: window) }
    }

    /// "Do you want to save the changes…" with Save / Don't Save / Cancel.
    enum SaveDecision { case save, discard, cancel }

    static func askToSave(documentName: String, for window: NSWindow?) async -> SaveDecision {
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(documentName)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        let dontSave = alert.addButton(withTitle: "Don’t Save")
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = [.command]
        alert.addButton(withTitle: "Cancel")
        switch await run(alert, for: window) {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    /// Simple two-button confirmation. Returns true for the first (confirming) button.
    static func confirm(_ message: String, info: String, confirmTitle: String,
                        cancelTitle: String = "Cancel", for window: NSWindow?) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: cancelTitle)
        return await run(alert, for: window) == .alertFirstButtonReturn
    }
}
