import Foundation
import AideCore

/// Preview stylesheets: the built-in GitHub style, plus any `.css` files the user puts in
/// `~/Library/Application Support/Aide/Styles`. A custom style is applied on top of the
/// built-in one, so it only needs the rules it changes.
public enum MarkdownStyles {
    public static let builtIn = "GitHub"

    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        return base.appendingPathComponent("Aide/Styles", isDirectory: true)
    }

    /// Style names for the picker: the built-in style first, then custom styles A–Z.
    public static func available() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let custom = files.filter { $0.pathExtension.lowercased() == "css" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0 != builtIn }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return [builtIn] + custom
    }

    public static func selected(in defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: SettingsKey.markdownStyle) ?? builtIn
    }

    /// CSS of the selected custom style, or "" for the built-in style (or a missing file).
    static func selectedCustomCSS(in defaults: UserDefaults = .standard) -> String {
        let name = selected(in: defaults)
        guard name != builtIn else { return "" }
        let url = directory.appendingPathComponent(name + ".css")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// Creates the styles folder with a commented starter stylesheet if it doesn't exist.
    @discardableResult
    public static func ensureDirectory() -> URL {
        let dir = directory
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let sample = """
            /* Example Aide preview style. Save copies of this file in this folder, then choose them
               in Preferences ▸ Rendering ▸ CSS. Rules here are applied on top of the built-in
               GitHub style; the article element is .markdown-body. */
            .markdown-body {
              font-family: "Iowan Old Style", Georgia, serif;
              font-size: 17px;
              max-width: 720px;
            }
            .markdown-body h1, .markdown-body h2 { border-bottom: none; }
            """
            try? sample.write(to: dir.appendingPathComponent("Example.css"), atomically: true, encoding: .utf8)
        }
        return dir
    }
}
