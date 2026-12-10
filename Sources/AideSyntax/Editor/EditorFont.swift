import AppKit
import AideCore

/// Default monospaced editor font honoring user settings
/// (`SettingsKey.editorFontName`, `SettingsKey.editorFontSize`).
public enum EditorFont {
    /// Default point size when no setting is stored.
    public static let defaultSize: CGFloat = 13
    /// Default tab width when no setting is stored.
    public static let defaultTabWidth = 4

    /// The editor font, scaled by the View ▸ Zoom level (`ContentZoom`). `size` overrides the stored
    /// size setting. Uses the font named by `SettingsKey.editorFontName` if installed, else the system monospaced font.
    public static func font(size: CGFloat? = nil) -> NSFont {
        let defaults = UserDefaults.standard
        let base = size ?? CGFloat(defaults.double(forKey: SettingsKey.editorFontSize).nonZero ?? Double(defaultSize))
        let s = (base * CGFloat(ContentZoom.current(in: defaults))).rounded()
        if let name = defaults.string(forKey: SettingsKey.editorFontName), !name.isEmpty,
           name != "SF Mono", let f = NSFont(name: name, size: s) {
            return f
        }
        return NSFont.monospacedSystemFont(ofSize: s, weight: .regular)
    }

    /// Tab width in columns from `SettingsKey.tabWidth` (1...16, default 4).
    public static var tabWidth: Int {
        let w = UserDefaults.standard.integer(forKey: SettingsKey.tabWidth)
        return w > 0 ? min(w, 16) : defaultTabWidth
    }
}

extension Double { var nonZero: Double? { self == 0 ? nil : self } }
