import SwiftUI
import AideCore
import AideSyntax

/// A markdown formatting action that can be applied to a `CodeEditorController`.
///
/// Used by the editor toolbar and exposed for app menus (see `MarkdownCommands`,
/// `FocusedValues.markdownCommands` and `MarkdownFormatMenuCommands`).
public enum MarkdownFormatting: String, CaseIterable, Identifiable, Sendable {
    case bold, italic, strikethrough, inlineCode, link, image
    case heading1, heading2, heading3
    case bulletList, numberedList, taskList, quote
    case codeBlock, table, horizontalRule

    public var id: String { rawValue }

    /// Human-readable title for menus and tooltips.
    public var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strikethrough: "Strikethrough"
        case .inlineCode: "Inline Code"
        case .link: "Link"
        case .image: "Image"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .bulletList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .taskList: "Task List"
        case .quote: "Quote"
        case .codeBlock: "Code Block"
        case .table: "Table"
        case .horizontalRule: "Horizontal Rule"
        }
    }

    /// SF Symbol name.
    public var systemImage: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strikethrough: "strikethrough"
        case .inlineCode: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        case .image: "photo"
        case .heading1: "1.square"
        case .heading2: "2.square"
        case .heading3: "3.square"
        case .bulletList: "list.bullet"
        case .numberedList: "list.number"
        case .taskList: "checklist"
        case .quote: "text.quote"
        case .codeBlock: "curlybraces.square"
        case .table: "tablecells"
        case .horizontalRule: "minus"
        }
    }

    /// Suggested menu keyboard shortcut (nil when none).
    public var keyboardShortcut: KeyboardShortcut? {
        switch self {
        case .bold: KeyboardShortcut("b", modifiers: .command)
        case .italic: KeyboardShortcut("i", modifiers: .command)
        case .strikethrough: KeyboardShortcut("x", modifiers: [.command, .shift])
        case .inlineCode: KeyboardShortcut("c", modifiers: [.command, .shift])
        case .link: KeyboardShortcut("k", modifiers: .command)
        case .image: KeyboardShortcut("k", modifiers: [.command, .shift])
        case .heading1: KeyboardShortcut("1", modifiers: [.command, .option])
        case .heading2: KeyboardShortcut("2", modifiers: [.command, .option])
        case .heading3: KeyboardShortcut("3", modifiers: [.command, .option])
        case .bulletList: KeyboardShortcut("8", modifiers: [.command, .shift])
        case .numberedList: KeyboardShortcut("7", modifiers: [.command, .shift])
        case .taskList: KeyboardShortcut("9", modifiers: [.command, .shift])
        case .quote: KeyboardShortcut("'", modifiers: .command)
        case .codeBlock: KeyboardShortcut("c", modifiers: [.command, .option])
        case .table, .horizontalRule: nil
        }
    }

    /// Template inserted by `.table`.
    public static let tableTemplate = """

    | Column 1 | Column 2 | Column 3 |
    | -------- | :------: | -------: |
    | Cell     | Cell     | Cell     |

    """

    /// Applies this formatting to the controller's text view (selection-aware).
    @MainActor
    public func apply(to controller: CodeEditorController) {
        switch self {
        case .bold: controller.wrapSelection(prefix: "**", suffix: "**")
        case .italic: controller.wrapSelection(prefix: "*", suffix: "*")
        case .strikethrough: controller.wrapSelection(prefix: "~~", suffix: "~~")
        case .inlineCode: controller.wrapSelection(prefix: "`", suffix: "`")
        case .link:
            let sel = controller.selectedText
            if Self.looksLikeURL(sel) {
                controller.wrapSelection(prefix: "[](", suffix: ")")
            } else {
                controller.wrapSelection(prefix: "[", suffix: "](https://)")
            }
        case .image:
            controller.wrapSelection(prefix: "![", suffix: "](image.png)")
        case .heading1: controller.toggleLinePrefix("# ")
        case .heading2: controller.toggleLinePrefix("## ")
        case .heading3: controller.toggleLinePrefix("### ")
        case .bulletList: controller.toggleLinePrefix("- ")
        case .numberedList: controller.toggleLinePrefix("1. ")
        case .taskList: controller.toggleLinePrefix("- [ ] ")
        case .quote: controller.toggleLinePrefix("> ")
        case .codeBlock:
            let sel = controller.selectedText
            let lead = sel.isEmpty || sel.hasPrefix("\n") ? "" : "\n"
            controller.wrapSelection(prefix: "\(lead)```\n", suffix: sel.hasSuffix("\n") ? "```\n" : "\n```\n")
        case .table: controller.insert(Self.tableTemplate)
        case .horizontalRule: controller.insert("\n\n---\n\n")
        }
    }

    static func looksLikeURL(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("http://") || t.hasPrefix("https://") || t.hasPrefix("mailto:")
    }
}

/// Commands the app shell can send to the focused markdown editor (via `@FocusedValue(\.markdownCommands)`).
@MainActor
public final class MarkdownCommands: ObservableObject {
    /// The editor's text controller.
    public let editor: CodeEditorController
    /// The editor's preview controller.
    public let preview: MarkdownPreviewController
    var setMode: (PreviewMode) -> Void
    var getMode: () -> PreviewMode

    init(editor: CodeEditorController, preview: MarkdownPreviewController,
         getMode: @escaping () -> PreviewMode, setMode: @escaping (PreviewMode) -> Void) {
        self.editor = editor; self.preview = preview; self.getMode = getMode; self.setMode = setMode
    }

    /// Current editor/split/preview mode.
    public var mode: PreviewMode {
        get { getMode() }
        set { setMode(newValue) }
    }

    /// Whether formatting can be applied (not in preview-only mode).
    public var canFormat: Bool { getMode() != .preview }

    /// Applies a formatting action to the editor.
    public func perform(_ formatting: MarkdownFormatting) {
        guard canFormat else { return }
        formatting.apply(to: editor)
    }

    /// Scrolls the editor (and preview, when visible) to an outline item.
    public func reveal(_ item: OutlineItem) {
        if getMode() != .preview { editor.scrollTo(line: item.sourceLine, select: false) }
        preview.scrollTo(anchor: item.anchor)
    }

    /// Shows the editor's find bar.
    public func showFind() { editor.showFindBar() }
}

private struct MarkdownCommandsKey: FocusedValueKey {
    typealias Value = MarkdownCommands
}

public extension FocusedValues {
    /// Commands for the markdown editor in the focused window/scene (nil when none is shown).
    var markdownCommands: MarkdownCommands? {
        get { self[MarkdownCommandsKey.self] }
        set { self[MarkdownCommandsKey.self] = newValue }
    }
}

/// Ready-made "Format" menu with every `MarkdownFormatting` action and its shortcut.
///
/// Usage in the app: `.commands { MarkdownFormatMenuCommands() }`.
public struct MarkdownFormatMenuCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandMenu("Format") {
            MarkdownFormatMenuContent()
        }
    }
}

/// Menu items for markdown formatting; embeddable in a custom `CommandMenu`.
public struct MarkdownFormatMenuContent: View {
    @FocusedValue(\.markdownCommands) private var commands

    public init() {}

    public var body: some View {
        Group {
            item(.bold); item(.italic); item(.strikethrough); item(.inlineCode)
            Divider()
            item(.link); item(.image)
            Divider()
            item(.heading1); item(.heading2); item(.heading3)
            Divider()
            item(.bulletList); item(.numberedList); item(.taskList); item(.quote)
            Divider()
            item(.codeBlock); item(.table); item(.horizontalRule)
        }
    }

    @ViewBuilder
    private func item(_ f: MarkdownFormatting) -> some View {
        let button = Button(f.title) { commands?.perform(f) }
            .disabled(commands?.canFormat != true)
        if let shortcut = f.keyboardShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }
}
