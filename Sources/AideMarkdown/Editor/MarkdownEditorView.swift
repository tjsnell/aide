import SwiftUI
import AppKit
import AideCore
import AideSyntax

/// Full markdown editor: highlighted source + live preview (editor/split/preview modes),
/// formatting toolbar, synchronized scrolling and a status bar.
///
/// Publishes a `MarkdownCommands` object as the focused scene value `\.markdownCommands`,
/// so app menus can apply formatting (`MarkdownFormatMenuCommands`) or switch modes.
public struct MarkdownEditorView: View {
    @Binding private var text: String
    @Binding private var mode: PreviewMode
    private let fileURL: URL?
    private let showsToolbar: Bool
    private let showsStatusBar: Bool
    private let storeImage: ((Data) async -> String?)?

    @StateObject private var editor: CodeEditorController
    @StateObject private var preview: MarkdownPreviewController
    @StateObject private var commands: MarkdownCommands

    @State private var previewText: String
    @State private var stats = MarkdownStatistics(words: 0, characters: 0, lines: 0, readingMinutes: 0)
    @AppStorage(SettingsKey.markdownSyncScroll) private var syncScroll = true

    /// - Parameters:
    ///   - text: The markdown source (edited in place).
    ///   - fileURL: The document's file URL; relative links/images in the preview resolve against it.
    ///   - mode: Editor / split / preview.
    ///   - showsToolbar: Show the built-in formatting + mode bar.
    ///   - showsStatusBar: Show the word count / cursor footer.
    ///   - storeImage: Stores a pasted picture (PNG data) and returns the link destination to
    ///     insert for it, or nil if nothing was stored. Without it, pictures cannot be pasted.
    public init(text: Binding<String>, fileURL: URL?, mode: Binding<PreviewMode>,
                showsToolbar: Bool = true, showsStatusBar: Bool = true,
                storeImage: ((Data) async -> String?)? = nil) {
        self.storeImage = storeImage
        self._text = text
        self._mode = mode
        self.fileURL = fileURL
        self.showsToolbar = showsToolbar
        self.showsStatusBar = showsStatusBar
        let editorController = CodeEditorController()
        let previewController = MarkdownPreviewController()
        self._editor = StateObject(wrappedValue: editorController)
        self._preview = StateObject(wrappedValue: previewController)
        self._commands = StateObject(wrappedValue: MarkdownCommands(
            editor: editorController, preview: previewController,
            getMode: { mode.wrappedValue }, setMode: { mode.wrappedValue = $0 }))
        self._previewText = State(initialValue: text.wrappedValue)
    }

    public var body: some View {
        let _ = bindCommands()
        VStack(spacing: 0) {
            if showsToolbar {
                MarkdownFormattingBar(mode: $mode, onFormat: { commands.perform($0) })
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsStatusBar {
                Divider()
                MarkdownStatusBar(stats: stats, line: editor.cursorLine, column: editor.cursorColumn,
                                  showsCursor: mode != .preview)
            }
        }
        .focusedSceneValue(\.markdownCommands, commands)
        .task(id: text) {
            // Debounce preview rendering and statistics while typing.
            if previewText != text {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
                previewText = text
            }
            let snapshot = text
            let newStats = await Task.detached(priority: .utility) {
                MarkdownRenderer.shared.statistics(of: snapshot)
            }.value
            if !Task.isCancelled { stats = newStats }
        }
        .onReceive(editor.$topVisibleLine.removeDuplicates()) { line in
            guard mode == .split, syncScroll else { return }
            preview.scrollTo(line: line)
        }
        .onChange(of: mode) { oldMode, newMode in
            previewText = text
            let editorLine = editor.topVisibleLine
            let previewLine = preview.topVisibleLine
            // Wait a runloop turn so the newly shown views exist.
            DispatchQueue.main.async {
                if oldMode == .preview, newMode != .preview {
                    editor.scrollTo(line: previewLine)
                } else if oldMode == .editor {
                    preview.scrollTo(line: editorLine)
                }
            }
        }
    }

    private func bindCommands() {
        let binding = $mode
        commands.getMode = { binding.wrappedValue }
        commands.setMode = { binding.wrappedValue = $0 }
        guard let storeImage else { editor.imagePasteHandler = nil; return }
        editor.imagePasteHandler = { [weak editor] data in
            Task { @MainActor in
                guard let destination = await storeImage(data), let editor else { return }
                editor.textView?.window?.makeFirstResponder(editor.textView)
                editor.insert(ImagePaste.markdown(destination: destination))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .editor:
            sourceView
        case .split:
            HSplitView {
                sourceView
                    .frame(minWidth: 220, idealWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                previewView
                    .frame(minWidth: 220, idealWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
        case .preview:
            previewView
        }
    }

    private var sourceView: some View {
        CodeTextView(text: $text, language: .markdown, isEditable: true, wrapLines: true, controller: editor)
    }

    private var previewView: some View {
        MarkdownPreviewView(markdown: previewText, baseURL: fileURL, controller: preview)
    }
}

/// Formatting toolbar + mode picker.
struct MarkdownFormattingBar: View {
    @Binding var mode: PreviewMode
    var onFormat: (MarkdownFormatting) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Group {
                button(.bold); button(.italic); button(.strikethrough); button(.inlineCode)
                separator
                Menu {
                    ForEach([MarkdownFormatting.heading1, .heading2, .heading3]) { f in
                        Button(f.title) { onFormat(f) }
                    }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .fixedSize()
                .help("Heading")
                separator
                button(.link); button(.image)
                separator
                button(.bulletList); button(.numberedList); button(.taskList); button(.quote)
                separator
                button(.codeBlock); button(.table); button(.horizontalRule)
            }
            .disabled(mode == .preview)

            Spacer(minLength: 8)

            Picker("Mode", selection: $mode) {
                Image(systemName: "doc.plaintext").help("Editor").tag(PreviewMode.editor)
                Image(systemName: "rectangle.split.2x1").help("Split").tag(PreviewMode.split)
                Image(systemName: "eye").help("Preview").tag(PreviewMode.preview)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private var separator: some View {
        Divider().frame(height: 16).padding(.horizontal, 4)
    }

    private func button(_ f: MarkdownFormatting) -> some View {
        Button { onFormat(f) } label: {
            Image(systemName: f.systemImage)
                .frame(width: 22, height: 20)
        }
        .buttonStyle(.borderless)
        .help(f.title + (f.keyboardShortcut.map { " (\(Self.describe($0)))" } ?? ""))
        .accessibilityLabel(f.title)
    }

    static func describe(_ shortcut: KeyboardShortcut) -> String {
        var s = ""
        if shortcut.modifiers.contains(.control) { s += "⌃" }
        if shortcut.modifiers.contains(.option) { s += "⌥" }
        if shortcut.modifiers.contains(.shift) { s += "⇧" }
        if shortcut.modifiers.contains(.command) { s += "⌘" }
        return s + String(shortcut.key.character).uppercased()
    }
}

/// Footer with document statistics and cursor position.
struct MarkdownStatusBar: View {
    var stats: MarkdownStatistics
    var line: Int
    var column: Int
    var showsCursor: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text("\(stats.words) \(stats.words == 1 ? "word" : "words")")
            Text("\(stats.characters) characters")
            Text(stats.readingMinutes == 0 ? "No reading time" : "\(stats.readingMinutes) min read")
            Spacer()
            if showsCursor {
                Text("Ln \(line), Col \(column)")
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(.bar)
    }
}
