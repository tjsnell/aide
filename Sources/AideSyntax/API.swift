// CONTRACT STUBS — owned by the Syntax agent. Keep these public signatures
// (you may add parameters WITH default values, and add new API).
import AppKit
import SwiftUI
import AideCore

/// Regex/state-machine based tokenizer for all `Language` cases.
public final class SyntaxHighlighter: SyntaxTokenizing, @unchecked Sendable {
    public static let shared = SyntaxHighlighter()
    public init() {}
    public func tokens(in text: String, language: Language) -> [SyntaxToken] { [] }
    /// Escaped HTML with `<span class="tok-<kind>">` wrappers (no <pre>/<code> wrapper).
    public func highlightedHTML(_ code: String, language: Language) -> String {
        code.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
    /// Attributed string colored with `theme`, using `font` as base.
    public func attributedString(_ code: String, language: Language, theme: SyntaxTheme, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: code, attributes: [.font: font, .foregroundColor: theme.foreground])
    }
}

/// Color theme for tokens. Light & dark variants.
public struct SyntaxTheme: Sendable {
    public var name: String
    public var isDark: Bool
    public var background: NSColor
    public var foreground: NSColor
    public var lineNumber: NSColor
    public var currentLine: NSColor
    public var selection: NSColor
    public var addedBackground: NSColor
    public var removedBackground: NSColor
    public var addedInline: NSColor
    public var removedInline: NSColor
    public var colors: [TokenKind: NSColor]

    public func color(for kind: TokenKind) -> NSColor { colors[kind] ?? foreground }

    public static let light = SyntaxTheme(name: "Light", isDark: false, background: .textBackgroundColor, foreground: .textColor, lineNumber: .secondaryLabelColor, currentLine: .quaternaryLabelColor, selection: .selectedTextBackgroundColor, addedBackground: .systemGreen.withAlphaComponent(0.15), removedBackground: .systemRed.withAlphaComponent(0.15), addedInline: .systemGreen.withAlphaComponent(0.35), removedInline: .systemRed.withAlphaComponent(0.35), colors: [:])
    public static let dark = light
    /// Theme for the effective appearance.
    public static func current(for appearance: NSAppearance? = NSApp?.effectiveAppearance) -> SyntaxTheme {
        appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    }
    /// CSS rules for `.tok-*` classes for this theme (used by markdown preview).
    public func css() -> String { "" }
}

/// Default monospaced editor font honoring user settings.
public enum EditorFont {
    public static func font(size: CGFloat? = nil) -> NSFont {
        let s = size ?? CGFloat(UserDefaults.standard.double(forKey: SettingsKey.editorFontSize).nonZero ?? 13)
        return NSFont.monospacedSystemFont(ofSize: s, weight: .regular)
    }
}

extension Double { var nonZero: Double? { self == 0 ? nil : self } }

/// Imperative handle to a CodeTextView (formatting commands, scrolling, selection).
@MainActor
public final class CodeEditorController: ObservableObject {
    public init() {}
    /// 1-based first visible line; updated as the user scrolls.
    @Published public var topVisibleLine: Int = 1
    /// 1-based cursor line/column.
    @Published public var cursorLine: Int = 1
    @Published public var cursorColumn: Int = 1
    public weak var textView: NSTextView?

    public func scrollTo(line: Int, select: Bool = false) {}
    /// Wraps the selection (or inserts prefix+suffix with caret between).
    public func wrapSelection(prefix: String, suffix: String) {}
    /// Toggles `prefix` at the start of each selected line (e.g. "- ", "> ", "# ").
    public func toggleLinePrefix(_ prefix: String) {}
    public func insert(_ text: String) {}
    public func showFindBar() {}
    public var selectedText: String { "" }
}

/// Syntax-highlighted text view with optional line-number gutter.
public struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: Language
    var isEditable: Bool
    var showLineNumbers: Bool
    var wrapLines: Bool
    var controller: CodeEditorController?
    /// Per-line background highlights, 1-based line -> color (used for diff/blame marking).
    var lineHighlights: [Int: NSColor]

    public init(text: Binding<String>, language: Language, isEditable: Bool = true,
                showLineNumbers: Bool = true, wrapLines: Bool = false,
                controller: CodeEditorController? = nil, lineHighlights: [Int: NSColor] = [:]) {
        self._text = text; self.language = language; self.isEditable = isEditable
        self.showLineNumbers = showLineNumbers; self.wrapLines = wrapLines
        self.controller = controller; self.lineHighlights = lineHighlights
    }

    public func makeNSView(context: Context) -> NSScrollView { NSTextView.scrollableTextView() }
    public func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
