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

/// Optional markdown syntax extensions, each toggled in Preferences ▸ Markdown.
public enum MarkdownExtension: String, CaseIterable, Codable, Sendable {
    // Document formatting
    case smartypants
    // Block formatting
    case tables, fencedCode
    // Inline formatting
    case intraWordEmphasis, strikethrough, underline, quote, highlight, superscript, autolink, footnotes

    public enum Group: String, CaseIterable, Sendable { case document, block, inline }

    public var group: Group {
        switch self {
        case .smartypants: return .document
        case .tables, .fencedCode: return .block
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
        }
    }

    public var settingsKey: String { "markdownExtension." + rawValue }

    public var enabledByDefault: Bool {
        switch self {
        case .tables, .fencedCode, .intraWordEmphasis, .strikethrough, .footnotes: return true
        default: return false
        }
    }

    /// Extensions enabled in `defaults` (unset keys use `enabledByDefault`).
    public static func enabled(in defaults: UserDefaults = .standard) -> Set<MarkdownExtension> {
        Set(allCases.filter { defaults.object(forKey: $0.settingsKey) as? Bool ?? $0.enabledByDefault })
    }

    public static var defaultSet: Set<MarkdownExtension> { Set(allCases.filter(\.enabledByDefault)) }
}
