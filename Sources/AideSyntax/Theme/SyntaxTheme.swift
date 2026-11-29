import AppKit
import AideCore

/// Color theme for tokens and editor chrome, with light and dark variants modelled on
/// Xcode's default palettes. All colors are fixed sRGB values (not dynamic system colors)
/// so a theme renders identically in AppKit and in exported CSS.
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
    /// Token kinds rendered bold (in attributed strings, the editor and CSS).
    public var boldKinds: Set<TokenKind> = [.heading, .strong]
    /// Token kinds rendered italic.
    public var italicKinds: Set<TokenKind> = [.emphasis, .quote]
    /// Background of the line-number gutter.
    public var gutterBackground: NSColor? = nil
    /// Line number color for the line containing the caret.
    public var currentLineNumber: NSColor? = nil

    public func color(for kind: TokenKind) -> NSColor { colors[kind] ?? foreground }

    /// Light theme (Xcode "Default (Light)"-like).
    public static let light: SyntaxTheme = {
        let keyword = hex(0x9B2393), type = hex(0x0B4F79), string = hex(0xC41A16)
        let number = hex(0x1C00CF), comment = hex(0x5D6C79), function = hex(0x326D74)
        let attribute = hex(0x815F03), preprocessor = hex(0x643820), property = hex(0x3E8087)
        let fg = hex(0x1F1F24)
        var t = SyntaxTheme(
            name: "Light", isDark: false,
            background: hex(0xFFFFFF), foreground: fg,
            lineNumber: hex(0xA6A6AB), currentLine: hex(0xE8F2FF),
            selection: hex(0xB4D8FD),
            addedBackground: hex(0x2DA44E, alpha: 0.12), removedBackground: hex(0xCF222E, alpha: 0.10),
            addedInline: hex(0x2DA44E, alpha: 0.32), removedInline: hex(0xCF222E, alpha: 0.28),
            colors: [
                .keyword: keyword, .type: type, .string: string, .number: number, .comment: comment,
                .function: function, .variable: property, .constant: hex(0x6C36A9),
                .operator: fg, .punctuation: fg, .attribute: attribute, .tag: hex(0x0F68A0),
                .property: property, .preprocessor: preprocessor, .regex: hex(0xA0310E),
                .heading: hex(0x0F68A0), .emphasis: fg, .strong: fg, .link: hex(0x0E0EFF),
                .codeSpan: string, .codeBlock: hex(0x3F4A54), .listMarker: keyword,
                .quote: comment, .rule: hex(0x8A8A8E),
                .diffAdded: hex(0x1A7F37), .diffRemoved: hex(0xCF222E),
                .plain: fg,
            ])
        t.gutterBackground = hex(0xFFFFFF)
        t.currentLineNumber = hex(0x1F1F24)
        return t
    }()

    /// Dark theme (Xcode "Default (Dark)"-like).
    public static let dark: SyntaxTheme = {
        let keyword = hex(0xFC5FA3), type = hex(0x5DD8FF), string = hex(0xFC6A5D)
        let number = hex(0xD0BF69), comment = hex(0x7F8C98), function = hex(0x67B7A4)
        let attribute = hex(0xFD8F3F), preprocessor = hex(0xFD8F3F), property = hex(0x67B7A4)
        let fg = hex(0xDFDFE0)
        var t = SyntaxTheme(
            name: "Dark", isDark: true,
            background: hex(0x1F1F24), foreground: fg,
            lineNumber: hex(0x747478), currentLine: hex(0x2A2C33),
            selection: hex(0x515B70),
            addedBackground: hex(0x3FB950, alpha: 0.16), removedBackground: hex(0xF85149, alpha: 0.16),
            addedInline: hex(0x3FB950, alpha: 0.38), removedInline: hex(0xF85149, alpha: 0.38),
            colors: [
                .keyword: keyword, .type: type, .string: string, .number: number, .comment: comment,
                .function: function, .variable: property, .constant: hex(0xD0A8FF),
                .operator: fg, .punctuation: fg, .attribute: attribute, .tag: hex(0x5DD8FF),
                .property: property, .preprocessor: preprocessor, .regex: hex(0xFF8170),
                .heading: hex(0x6BDFFF), .emphasis: fg, .strong: fg, .link: hex(0x6699FF),
                .codeSpan: string, .codeBlock: hex(0xB4BAC2), .listMarker: keyword,
                .quote: comment, .rule: hex(0x8A8A8E),
                .diffAdded: hex(0x56D364), .diffRemoved: hex(0xFF7B72),
                .plain: fg,
            ])
        t.gutterBackground = hex(0x1F1F24)
        t.currentLineNumber = hex(0xDFDFE0)
        return t
    }()

    /// Theme for the given (or the app's effective) appearance.
    public static func current(for appearance: NSAppearance? = nil) -> SyntaxTheme {
        if let appearance {
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
        return appIsDark() ? dark : light
    }

    private static func appIsDark() -> Bool {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                (NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing())
                    .bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
        }
        return NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - CSS

    /// CSS rules for the `.tok-*` classes (class = `tok-` + `TokenKind.rawValue`), for HTML
    /// produced by `SyntaxHighlighter.highlightedHTML`.
    ///
    /// Output is flat rules such as `.tok-keyword { color: #9b2393; }`, plus `font-weight` /
    /// `font-style` for bold/italic kinds. It never includes backgrounds or `pre`/`body` rules.
    ///
    /// - Parameters:
    ///   - adaptive: when true, the light rules are followed by the dark theme's rules inside
    ///     `@media (prefers-color-scheme: dark) { … }`, so one stylesheet follows the system
    ///     appearance. Defaults to `true` for a light theme and `false` for a dark one, so
    ///     `SyntaxTheme.light.css()` is adaptive and `SyntaxTheme.dark.css()` is flat dark rules.
    ///   - selectorPrefix: optional ancestor selector to scope the rules (e.g. `".markdown-body"`).
    public func css(adaptive: Bool? = nil, selectorPrefix: String = "") -> String {
        var out = rules(prefix: selectorPrefix, indent: "")
        if adaptive ?? !isDark, !isDark {
            out += "@media (prefers-color-scheme: dark) {\n"
            out += SyntaxTheme.dark.rules(prefix: selectorPrefix, indent: "  ")
            out += "}\n"
        }
        return out
    }

    private func rules(prefix: String, indent: String) -> String {
        let scope = prefix.isEmpty ? "" : prefix + " "
        var out = ""
        for kind in TokenKind.allCases where kind != .plain {
            var decl = "color: \(Self.cssColor(color(for: kind)));"
            decl += boldKinds.contains(kind) ? " font-weight: 600;" : ""
            decl += italicKinds.contains(kind) ? " font-style: italic;" : ""
            out += "\(indent)\(scope).tok-\(kind.rawValue) { \(decl) }\n"
        }
        return out
    }

    /// `#rrggbb` or `rgba(...)` for an NSColor (converted to sRGB).
    public static func cssColor(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "inherit" }
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        if c.alphaComponent < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r, g, b, c.alphaComponent)
        }
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    static func hex(_ rgb: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}
