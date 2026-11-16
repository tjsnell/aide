import SwiftUI
import AppKit
import AideCore

/// Aide: markdown editor/viewer, source viewer and git diff tool.
@main
struct AideApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        AppSettings.registerDefaults()
    }

    var body: some Scene {
        WindowGroup("Aide", id: WindowID.workspace) {
            WorkspaceWindow()
        }
        // Files opened from Finder/Dock are routed by AppDelegate.application(_:open:);
        // don't let SwiftUI spawn an extra window for each external event.
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 1200, height: 780)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands { AideCommands() }

        Settings {
            SettingsView()
        }
    }
}

/// Default values for every `SettingsKey`, registered at launch so `@AppStorage`
/// and other modules reading `UserDefaults` see consistent values.
enum AppSettings {
    static let defaultFontSize = 13.0
    static let minFontSize = 8.0
    static let maxFontSize = 36.0

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.editorFontSize: defaultFontSize,
            SettingsKey.showLineNumbers: true,
            SettingsKey.wrapLines: false,
            SettingsKey.tabWidth: 4,
            SettingsKey.appearance: AppearancePreference.system.rawValue,
            SettingsKey.diffLayout: DiffLayout.sideBySide.rawValue,
            SettingsKey.diffIgnoreWhitespace: false,
            SettingsKey.diffContextLines: 3,
            SettingsKey.markdownPreviewMode: PreviewMode.split.rawValue,
            SettingsKey.markdownSyncScroll: true,
        ])
    }

    /// Applies the appearance preference to the whole app.
    @MainActor
    static func applyAppearance() {
        let raw = UserDefaults.standard.string(forKey: SettingsKey.appearance) ?? ""
        let appearance: NSAppearance?
        switch AppearancePreference(rawValue: raw) ?? .system {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
    }
}
