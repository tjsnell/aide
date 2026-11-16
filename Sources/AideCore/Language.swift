import Foundation

/// A programming / markup language known to Aide. Drives syntax highlighting
/// and which editor/viewer a file opens in.
public enum Language: String, CaseIterable, Codable, Sendable, Hashable {
    case markdown, swift, python, javascript, typescript, json, yaml, toml
    case html, css, xml, shell, c, cpp, objc, java, kotlin, go, rust, ruby
    case php, sql, csharp, dockerfile, makefile, plainText

    public var displayName: String {
        switch self {
        case .markdown: "Markdown"
        case .swift: "Swift"
        case .python: "Python"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .json: "JSON"
        case .yaml: "YAML"
        case .toml: "TOML"
        case .html: "HTML"
        case .css: "CSS"
        case .xml: "XML"
        case .shell: "Shell"
        case .c: "C"
        case .cpp: "C++"
        case .objc: "Objective-C"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .go: "Go"
        case .rust: "Rust"
        case .ruby: "Ruby"
        case .php: "PHP"
        case .sql: "SQL"
        case .csharp: "C#"
        case .dockerfile: "Dockerfile"
        case .makefile: "Makefile"
        case .plainText: "Plain Text"
        }
    }

    /// Identifier used for fenced code blocks (```swift) and CSS classes.
    public var identifier: String { rawValue }

    private static let extensionMap: [String: Language] = [
        "md": .markdown, "markdown": .markdown, "mdown": .markdown, "mkd": .markdown, "mdx": .markdown,
        "swift": .swift,
        "py": .python, "pyw": .python, "pyi": .python,
        "js": .javascript, "mjs": .javascript, "cjs": .javascript, "jsx": .javascript,
        "ts": .typescript, "tsx": .typescript, "mts": .typescript, "cts": .typescript,
        "json": .json, "jsonc": .json, "geojson": .json,
        "yml": .yaml, "yaml": .yaml,
        "toml": .toml,
        "html": .html, "htm": .html, "xhtml": .html,
        "css": .css, "scss": .css, "less": .css,
        "xml": .xml, "plist": .xml, "svg": .xml, "xib": .xml, "storyboard": .xml,
        "sh": .shell, "bash": .shell, "zsh": .shell, "fish": .shell, "ksh": .shell,
        "c": .c, "h": .c,
        "cc": .cpp, "cpp": .cpp, "cxx": .cpp, "hpp": .cpp, "hh": .cpp, "hxx": .cpp,
        "m": .objc, "mm": .objc,
        "java": .java,
        "kt": .kotlin, "kts": .kotlin,
        "go": .go,
        "rs": .rust,
        "rb": .ruby, "rake": .ruby, "gemspec": .ruby,
        "php": .php,
        "sql": .sql,
        "cs": .csharp,
        "txt": .plainText, "text": .plainText, "log": .plainText,
    ]

    private static let filenameMap: [String: Language] = [
        "dockerfile": .dockerfile, "containerfile": .dockerfile,
        "makefile": .makefile, "gnumakefile": .makefile,
        "gemfile": .ruby, "rakefile": .ruby, "podfile": .ruby,
        ".bashrc": .shell, ".zshrc": .shell, ".profile": .shell, ".bash_profile": .shell,
        "package.swift": .swift,
    ]

    /// Detects the language for a file name or path. Falls back to `.plainText`.
    public static func detect(fileName: String) -> Language {
        let name = (fileName as NSString).lastPathComponent.lowercased()
        if let lang = filenameMap[name] { return lang }
        if name.hasPrefix("dockerfile") { return .dockerfile }
        let ext = (name as NSString).pathExtension
        return extensionMap[ext] ?? .plainText
    }

    public static func detect(url: URL) -> Language { detect(fileName: url.lastPathComponent) }

    /// Resolves a fenced-code-block info string (e.g. "js", "objective-c", "sh").
    public static func fromFenceInfo(_ info: String) -> Language? {
        let key = info.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        if key.isEmpty { return nil }
        if let lang = Language(rawValue: key) { return lang }
        let aliases: [String: Language] = [
            "js": .javascript, "ts": .typescript, "py": .python, "rb": .ruby, "sh": .shell,
            "bash": .shell, "zsh": .shell, "console": .shell, "yml": .yaml, "c++": .cpp,
            "objective-c": .objc, "objectivec": .objc, "cs": .csharp, "c#": .csharp,
            "golang": .go, "rs": .rust, "kt": .kotlin, "md": .markdown, "htm": .html,
            "docker": .dockerfile, "make": .makefile, "text": .plainText, "txt": .plainText,
            "jsx": .javascript, "tsx": .typescript, "jsonc": .json, "plist": .xml, "svg": .xml,
        ]
        return aliases[key]
    }
}
