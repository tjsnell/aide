import SwiftUI
import AppKit
import AideCore
import AideSyntax
import AideMarkdown
import AideDiffUI
import AideGit

/// Routes a tab's `TabContent` to the view from the owning module.
struct TabHostView: View {
    @ObservedObject var tab: EditorTab
    @ObservedObject var workspace: Workspace

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar { toolbarContent }
    }

    @ViewBuilder
    private var content: some View {
        switch tab.content {
        case .document:
            documentContent
        case .fileHistory(let url):
            if let repo = tab.repository {
                FileHistoryView(repository: repo, fileURL: url, workingText: workspace.openText(for: url))
            } else {
                ContentUnavailableView("Not in a Git Repository", systemImage: "clock.badge.questionmark",
                                       description: Text(url.abbreviatedPath))
            }
        case .compareFiles(let a, let b):
            CompareFilesView(left: a, right: b, workspace: workspace)
        case .repository:
            if let repo = tab.repository ?? workspace.repository {
                RepositoryBrowserView(repository: repo)
            } else {
                ContentUnavailableView("No Repository", systemImage: "externaldrive.badge.questionmark")
            }
        case .workingChanges:
            if let repo = tab.repository ?? workspace.repository {
                WorkingChangesView(repository: repo)
            } else {
                ContentUnavailableView("No Repository", systemImage: "externaldrive.badge.questionmark")
            }
        }
    }

    @ViewBuilder
    private var documentContent: some View {
        switch tab.loadState {
        case .loading:
            ProgressView("Loading…").controlSize(.small)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t Open “\(tab.title)”", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await workspace.load(tab) } }
            }
        case .binary(let size, let tooLarge):
            BinaryFileView(url: tab.fileURL, size: size, tooLarge: tooLarge)
        case .richText(let text):
            RichTextDocumentView(text: text, url: tab.fileURL)
        case .spreadsheet(let workbook):
            SpreadsheetDocumentView(workbook: workbook, tab: tab)
        case .loaded:
            VStack(spacing: 0) {
                if tab.fileMissing { missingBanner }
                if tab.isMarkdown {
                    // INTEGRATION: the real MarkdownEditorView has its own toolbar and status bar
                    // (`showsToolbar:` / `showsStatusBar:`, default true). DocumentStatusBar below adds
                    // language / encoding / line endings; if the two bars look redundant, pass
                    // `showsStatusBar: false` here or hide DocumentStatusBar for markdown tabs.
                    MarkdownEditorView(text: $tab.text, fileURL: tab.fileURL, mode: $tab.previewMode,
                                       storeImage: { [weak workspace, weak tab] data in
                                           guard let workspace, let tab else { return nil }
                                           return await workspace.storePastedImage(data, for: tab)
                                       })
                } else {
                    SourceEditorView(tab: tab)
                }
                if !tab.isMarkdown {
                    Divider()
                    DocumentStatusBar(tab: tab, controller: tab.editorController)
                }
            }
        }
    }

    private var missingBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("This file was moved or deleted on disk.")
            Spacer()
            Button("Save") { Task { await workspace.save(tab) } }
            Button("Save As…") { Task { await workspace.saveAs(tab) } }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.yellow.opacity(0.12))
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if tab.isMarkdown {
                Picker("Mode", selection: $tab.previewMode) {
                    Label("Editor", systemImage: "doc.plaintext").tag(PreviewMode.editor)
                    Label("Split", systemImage: "rectangle.split.2x1").tag(PreviewMode.split)
                    Label("Preview", systemImage: "eye").tag(PreviewMode.preview)
                }
                .pickerStyle(.segmented)
                .help("Editor ⌘1 · Split ⌘2 · Preview ⌘3")
            }
            if let url = tab.fileURL {
                Button {
                    workspace.showFileHistory(for: url)
                } label: {
                    Label("File History", systemImage: "clock.arrow.circlepath")
                }
                .help("Show File History (⌥⌘H)")
                Button {
                    workspace.compareTwoFilesInteractively(first: url)
                } label: {
                    Label("Compare With…", systemImage: "arrow.left.arrow.right")
                }
                .help("Compare this file with another file")
            }
        }
    }
}

/// Code / plain-text editor (AideSyntax `CodeTextView`) honoring view settings.
struct SourceEditorView: View {
    @ObservedObject var tab: EditorTab
    @AppStorage(SettingsKey.showLineNumbers) private var showLineNumbers = true
    @AppStorage(SettingsKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.editorFontSize) private var fontSize = AppSettings.defaultFontSize
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4

    var body: some View {
        // Font size / tab width are read so the text view is updated when they change;
        // AideSyntax picks them up from UserDefaults (`EditorFont`).
        let _ = (fontSize, tabWidth)
        CodeTextView(text: $tab.text, language: tab.effectiveLanguage, isEditable: tab.mode == .edit,
                     showLineNumbers: showLineNumbers, wrapLines: wrapLines,
                     controller: tab.editorController)
            .onAppear {
                // Restore the scroll position when switching back to this tab.
                let line = tab.editorController.topVisibleLine
                if line > 1 {
                    DispatchQueue.main.async { tab.editorController.scrollTo(line: line) }
                }
            }
    }
}

/// Bottom bar: cursor position, language, encoding, line endings, read-only toggle.
struct DocumentStatusBar: View {
    @ObservedObject var tab: EditorTab
    @ObservedObject var controller: CodeEditorController

    var body: some View {
        HStack(spacing: 14) {
            if !tab.isMarkdown {
                Text("Ln \(controller.cursorLine), Col \(controller.cursorColumn)")
                    .monospacedDigit()
            }
            Spacer()
            if !tab.isMarkdown {
                Button {
                    tab.mode = tab.mode == .edit ? .view : .edit
                } label: {
                    Label(tab.mode == .edit ? "Editable" : "Read Only",
                          systemImage: tab.mode == .edit ? "lock.open" : "lock")
                }
                .buttonStyle(.borderless)
                .help(tab.mode == .edit ? "Make read-only" : "Allow editing")
            }
            Menu {
                Button("Auto-Detect") { tab.languageOverride = nil }
                Divider()
                ForEach(Language.allCases, id: \.self) { lang in
                    Button {
                        tab.languageOverride = lang
                    } label: {
                        if lang == tab.effectiveLanguage { Label(lang.displayName, systemImage: "checkmark") }
                        else { Text(lang.displayName) }
                    }
                }
            } label: {
                Text(tab.effectiveLanguage.displayName)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Language")
            Text(tab.encodingName)
                .help("Text encoding")
            Menu {
                Picker("Line Endings", selection: $tab.lineEnding) {
                    Text("LF (macOS / Unix)").tag(TextContent.LineEnding.lf)
                    Text("CRLF (Windows)").tag(TextContent.LineEnding.crlf)
                    Text("CR (Classic Mac)").tag(TextContent.LineEnding.cr)
                }
                .pickerStyle(.inline)
            } label: {
                Text(tab.lineEnding.label)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Line endings")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(.bar)
    }
}

extension TextContent.LineEnding {
    var label: String {
        switch self {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

/// Placeholder for files that aren't shown as text. Images are previewed.
struct BinaryFileView: View {
    let url: URL?
    let size: Int64
    let tooLarge: Bool

    var body: some View {
        if !tooLarge, let url, let image = NSImage(contentsOf: url) {
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .padding()
            }
            .safeAreaInset(edge: .bottom) {
                Text("\(Int(image.size.width)) × \(Int(image.size.height)) · \(formattedSize)")
                    .font(.caption).foregroundStyle(.secondary).padding(6)
            }
        } else {
            ContentUnavailableView {
                Label(tooLarge ? "File Too Large" : "Binary File", systemImage: tooLarge ? "doc.badge.ellipsis" : "doc.questionmark")
            } description: {
                Text(tooLarge
                     ? "“\(url?.lastPathComponent ?? "")” (\(formattedSize)) is too large to open in the editor."
                     : "“\(url?.lastPathComponent ?? "")” (\(formattedSize)) isn’t a text file.")
            } actions: {
                if let url {
                    Button("Open With Default App") { NSWorkspace.shared.open(url) }
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
        }
    }

    private var formattedSize: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

/// Diff of two files on disk (using unsaved editor text when the file is open).
struct CompareFilesView: View {
    let left: URL
    let right: URL
    @ObservedObject var workspace: Workspace
    @AppStorage(SettingsKey.diffLayout) private var layout: DiffLayout = .sideBySide
    @State private var texts: (String, String)?
    @State private var error: String?

    var body: some View {
        Group {
            if let texts {
                DiffView(oldText: texts.0, newText: texts.1, language: Language.detect(url: right),
                         oldTitle: left.lastPathComponent, newTitle: right.lastPathComponent,
                         layout: $layout)
            } else if let error {
                ContentUnavailableView("Can’t Compare", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task { await load() }
    }

    private func load() async {
        let leftOpen = workspace.openText(for: left)
        let rightOpen = workspace.openText(for: right)
        let (l, r) = (left, right)
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(String, String), ShellErrorBox> in
            func read(_ url: URL, _ open: String?) throws -> String {
                if let open { return open }
                let data = try Data(contentsOf: url)
                guard let content = TextContent.decode(data) else {
                    throw ShellError.unreadable(url, "It isn’t a text file.")
                }
                return content.text
            }
            do { return .success((try read(l, leftOpen), try read(r, rightOpen))) }
            catch { return .failure(ShellErrorBox(message: error.localizedDescription)) }
        }.value
        switch result {
        case .success(let pair): texts = pair
        case .failure(let box): error = box.message
        }
    }
}

struct ShellErrorBox: Error, Sendable { let message: String }
