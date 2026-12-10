import AppKit
import AideCore

/// View ▸ Zoom In / Zoom Out / Actual Size. Changes the app-wide `ContentZoom`; every content view follows it.
@MainActor
enum Zoom {
    static var current: Double { ContentZoom.current() }

    static func zoomIn() { set(ContentZoom.zoomedIn(from: current)) }
    static func zoomOut() { set(ContentZoom.zoomedOut(from: current)) }
    static func actualSize() { set(ContentZoom.actualSize) }

    private static func set(_ zoom: Double?) {
        guard let zoom else { NSSound.beep(); return }
        UserDefaults.standard.set(zoom, forKey: SettingsKey.contentZoom)
    }

    /// ⌘= zooms in too, as in Safari and other Mac apps: the menu shows ⌘+, which needs Shift on most layouts.
    static func installEqualsShortcut() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard modifiers == .command, event.charactersIgnoringModifiers == "=",
                  NSApp.keyWindow?.attachedSheet == nil else { return event }
            MainActor.assumeIsolated { zoomIn() }
            return nil
        }
    }
}
