import Foundation

/// User-adjustable preferences shared by all modules. Persisted by the app via UserDefaults keys below.
public enum AppearancePreference: String, CaseIterable, Codable, Sendable { case system, light, dark }

public enum DiffLayout: String, CaseIterable, Codable, Sendable { case sideBySide, unified }

public enum PreviewMode: String, CaseIterable, Codable, Sendable {
    case editor, split, preview
}

public enum SettingsKey {
    public static let editorFontName = "editorFontName"         // String, default "SF Mono" / Menlo fallback
    public static let editorFontSize = "editorFontSize"         // Double, default 13
    public static let showLineNumbers = "showLineNumbers"       // Bool, default true
    public static let wrapLines = "wrapLines"                   // Bool, default false for code, true for markdown
    public static let tabWidth = "tabWidth"                     // Int, default 4
    public static let appearance = "appearance"                 // AppearancePreference
    public static let diffLayout = "diffLayout"                 // DiffLayout
    public static let diffIgnoreWhitespace = "diffIgnoreWhitespace"
    public static let diffContextLines = "diffContextLines"     // Int, default 3
    public static let markdownPreviewMode = "markdownPreviewMode" // PreviewMode
    public static let markdownSyncScroll = "markdownSyncScroll"   // Bool, default true
}
