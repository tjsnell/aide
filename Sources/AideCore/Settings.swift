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
    /// Preview stylesheet: `MarkdownStyleName.builtIn` or the base name of a .css file in the styles folder.
    public static let markdownStyle = "markdownStyle"
    /// Bumped by Preferences ▸ Rendering ▸ Reload so previews re-read the stylesheet.
    public static let markdownStyleRevision = "markdownStyleRevision"
    /// Code block colors in the preview: `CodeBlockTheme` raw value.
    public static let markdownCodeTheme = "markdownCodeTheme"
    /// Folder that Open / Save panels start in when no document or folder suggests one.
    public static let defaultFolder = "defaultFolder"
    /// Sidebar file tree: `FileSortKey` raw value.
    public static let fileTreeSortKey = "fileTreeSortKey"
    /// Bool; when absent, the key's `defaultAscending`.
    public static let fileTreeSortAscending = "fileTreeSortAscending"
    /// Bool, default true.
    public static let fileTreeFoldersFirst = "fileTreeFoldersFirst"
    /// Bool, default false: show each entry's modification date in the tree.
    public static let fileTreeShowDates = "fileTreeShowDates"
    /// Double, default 1.0: View ▸ Zoom In / Zoom Out / Actual Size (`ContentZoom`).
    public static let contentZoom = "contentZoom"
    /// Bool, default true: the Recent list on the welcome screen.
    public static let welcomeShowsRecents = "welcomeShowsRecents"
}

/// Token colors for fenced code in the preview.
public enum CodeBlockTheme: String, CaseIterable, Codable, Sendable {
    /// Follow the preview's light/dark appearance.
    case automatic, light, dark

    public var title: String {
        switch self {
        case .automatic: return "Default (match appearance)"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public static func current(in defaults: UserDefaults = .standard) -> CodeBlockTheme {
        defaults.string(forKey: SettingsKey.markdownCodeTheme).flatMap(CodeBlockTheme.init(rawValue:)) ?? .automatic
    }
}

public enum DefaultFolder {
    /// The folder chosen in Preferences, if it still exists.
    public static func url(in defaults: UserDefaults = .standard) -> URL? {
        guard let path = defaults.string(forKey: SettingsKey.defaultFolder), !path.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// Optional markdown syntax extensions, each toggled in Preferences ▸ Markdown.
public enum MarkdownExtension: String, CaseIterable, Codable, Sendable {
    // Document formatting
    case smartypants
    // Block formatting
    case tables, fencedCode
    // Inline formatting
    case intraWordEmphasis, strikethrough, underline, quote, highlight, superscript, autolink, footnotes
    // Rendering
    case codeHighlighting, math, mathDollar, mermaid, taskLists, frontMatter, newlineBreaks

    public enum Group: String, CaseIterable, Sendable { case document, block, inline, rendering }

    public var group: Group {
        switch self {
        case .smartypants: return .document
        case .tables, .fencedCode: return .block
        case .codeHighlighting, .math, .mathDollar, .mermaid, .taskLists, .frontMatter, .newlineBreaks: return .rendering
        default: return .inline
        }
    }

    public var title: String {
        switch self {
        case .smartypants: return "Smartypants"
        case .tables: return "Tables"
        case .fencedCode: return "Fenced code block"
        case .intraWordEmphasis: return "Intra-word emphasis"
        case .strikethrough: return "Strikethrough"
        case .underline: return "Underline"
        case .quote: return "Quote"
        case .highlight: return "Highlight"
        case .superscript: return "Superscript"
        case .autolink: return "Autolink"
        case .footnotes: return "Footnotes"
        case .codeHighlighting: return "Syntax highlighting in code blocks"
        case .math: return "TeX-like math syntax"
        case .mathDollar: return "Use dollar sign ($) as inline delimiter"
        case .mermaid: return "Mermaid diagrams"
        case .taskLists: return "Task list syntax"
        case .frontMatter: return "Detect Jekyll front-matter"
        case .newlineBreaks: return "Translate newlines to <br> tags"
        }
    }

    /// What the extension does, for tooltips.
    public var help: String {
        switch self {
        case .smartypants: return "Curly quotes, -- en dash, --- em dash, ... ellipsis"
        case .tables: return "GitHub-style pipe tables"
        case .fencedCode: return "``` and ~~~ code blocks with syntax highlighting"
        case .intraWordEmphasis: return "Allow emphasis inside words, e.g. foo*bar*baz"
        case .strikethrough: return "~~deleted~~"
        case .underline: return "_text_ renders underlined instead of italic"
        case .quote: return "\"text\" renders as an inline <q> quotation"
        case .highlight: return "==marked text=="
        case .superscript: return "x^2 and x^(a+b)"
        case .autolink: return "Bare URLs such as https://example.com become links"
        case .footnotes: return "References [^1] with definitions [^1]: Note"
        case .codeHighlighting: return "Color fenced code by language"
        case .math: return "$$…$$ and \\[…\\] display math, \\(…\\) inline math, typeset with KaTeX"
        case .mathDollar: return "Also treat $…$ as inline math"
        case .mermaid: return "```mermaid code blocks are drawn as flowcharts, sequence diagrams and other charts"
        case .taskLists: return "- [ ] and - [x] list items render as checkboxes"
        case .frontMatter: return "YAML between --- lines at the top is shown as a table, not as text"
        case .newlineBreaks: return "A single line break in a paragraph becomes a visible line break"
        }
    }

    public var settingsKey: String { "markdownExtension." + rawValue }

    public var enabledByDefault: Bool {
        switch self {
        case .tables, .fencedCode, .intraWordEmphasis, .strikethrough, .footnotes,
             .codeHighlighting, .math, .mathDollar, .mermaid, .taskLists, .frontMatter: return true
        default: return false
        }
    }

    /// Extensions enabled in `defaults` (unset keys use `enabledByDefault`).
    public static func enabled(in defaults: UserDefaults = .standard) -> Set<MarkdownExtension> {
        Set(allCases.filter { defaults.object(forKey: $0.settingsKey) as? Bool ?? $0.enabledByDefault })
    }

    public static var defaultSet: Set<MarkdownExtension> { Set(allCases.filter(\.enabledByDefault)) }
}
