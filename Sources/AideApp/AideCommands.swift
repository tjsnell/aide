import SwiftUI
import AppKit
import AideCore
import AideMarkdown

/// Menu bar commands. Routed to the key window's `Workspace` via `@FocusedObject`
/// (published with `.focusedSceneObject` in `WorkspaceWindow`).
struct AideCommands: Commands {
    @FocusedObject private var focusedWorkspace: Workspace?
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var recents = RecentItems.shared

    @AppStorage(SettingsKey.editorFontSize) private var fontSize = AppSettings.defaultFontSize
    @AppStorage(SettingsKey.showLineNumbers) private var showLineNumbers = true
    @AppStorage(SettingsKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.welcomeShowsRecents) private var welcomeShowsRecents = true
    @AppStorage(SettingsKey.contentZoom) private var zoom = ContentZoom.actualSize

    /// Focused workspace, falling back to the frontmost window's (e.g. while a panel is key).
    @MainActor private var workspace: Workspace? { focusedWorkspace ?? WorkspaceRegistry.shared.frontmost }
    @MainActor private var tab: EditorTab? { focusedWorkspace?.selectedTab }
    @MainActor private var documentTab: EditorTab? {
        guard let tab, tab.content.isDocument, tab.loadState == .loaded else { return nil }
        return tab
    }
    @MainActor private var markdownTab: EditorTab? { documentTab?.isMarkdown == true ? documentTab : nil }

    var body: some Commands {
        SidebarCommands()
        TextEditingCommands()
        ToolbarCommands()

        // MARK: File
        CommandGroup(replacing: .newItem) {
            Button("New Markdown Document") { perform(.newDocument) }
                .keyboardShortcut("n")
            Button("New Window") { openWindow(id: WindowID.workspace) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Open…") { perform(.openFilePanel) }
                .keyboardShortcut("o")
            Button("Open Folder…") { perform(.openFolderPanel) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Menu("Open Recent") {
                ForEach(recents.urls, id: \.self) { url in
                    Button(url.lastPathComponent) { perform(.open([url])) }
                }
                if !recents.urls.isEmpty { Divider() }
                Button("Clear Menu") { recents.clear() }
                    .disabled(recents.urls.isEmpty)
            }
            Button("Go to File…") { focusedWorkspace?.togglePicker(.files) }
                .keyboardShortcut("t")
                .disabled(focusedWorkspace?.rootURL == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                if let ws = focusedWorkspace { ws.closeSelectedTab() } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            Divider()
            Button("Save") { withDocument { ws, tab in Task { await ws.save(tab) } } }
                .keyboardShortcut("s")
                .disabled(documentTab == nil)
            Button("Save As…") { withDocument { ws, tab in Task { await ws.saveAs(tab) } } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(documentTab == nil)
            Button("Revert to Saved") { withDocument { ws, tab in Task { await ws.revert(tab) } } }
                .disabled(documentTab?.fileURL == nil)
        }

        exportAndPrint

        // MARK: View
        // ⌘1/⌘2/⌘3 set the selected tab's `previewMode`, which is bound to MarkdownEditorView's `mode`.
        // INTEGRATION (alternative): `@FocusedValue(\.markdownCommands) var md` then `md?.mode = .split`.
        CommandGroup(before: .sidebar) {
            Button("Command Palette…") { focusedWorkspace?.togglePicker(.commands) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(focusedWorkspace == nil)
            Divider()
            Picker("Markdown Mode", selection: previewModeBinding) {
                Text("Editor").tag(PreviewMode.editor).keyboardShortcut("1")
                Text("Split").tag(PreviewMode.split).keyboardShortcut("2")
                Text("Preview").tag(PreviewMode.preview).keyboardShortcut("3")
            }
            .pickerStyle(.inline)
            .disabled(markdownTab == nil)
            Divider()
            Toggle("Show Line Numbers", isOn: $showLineNumbers)
                .keyboardShortcut("l", modifiers: [.command, .option])
            Toggle("Wrap Lines", isOn: $wrapLines)
                .keyboardShortcut("z", modifiers: [.command, .option])
            Divider()
            Button("Zoom In") { Zoom.zoomIn() }
                .keyboardShortcut("+")
                .disabled(ContentZoom.zoomedIn(from: zoom) == nil)
            Button("Zoom Out") { Zoom.zoomOut() }
                .keyboardShortcut("-")
                .disabled(ContentZoom.zoomedOut(from: zoom) == nil)
            Button(zoom == ContentZoom.actualSize ? "Actual Size" : "Actual Size (now \(ContentZoom.percent(zoom)))") {
                Zoom.actualSize()
            }
            .keyboardShortcut("0")
            .disabled(zoom == ContentZoom.actualSize)
            Menu("Editor Font Size") {
                Button("Bigger") { fontSize = min(fontSize + 1, AppSettings.maxFontSize) }
                Button("Smaller") { fontSize = max(fontSize - 1, AppSettings.minFontSize) }
                Button("Default (\(Int(AppSettings.defaultFontSize)) pt)") { fontSize = AppSettings.defaultFontSize }
            }
            Divider()
            Button("Show Next Tab") { focusedWorkspace?.selectNextTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled((focusedWorkspace?.tabs.count ?? 0) < 2)
            Button("Show Previous Tab") { focusedWorkspace?.selectNextTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled((focusedWorkspace?.tabs.count ?? 0) < 2)
            Button("Refresh Folder") { focusedWorkspace?.refreshFileTree() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(focusedWorkspace?.rootURL == nil)
            Menu("Sort Files") { FileTreeSortMenuItems() }
            Toggle("Show Recent on Welcome Screen", isOn: $welcomeShowsRecents)
            Divider()
        }

        // MARK: Git
        CommandMenu("Git") {
            Button("Show File History") { focusedWorkspace?.showFileHistory() }
                .keyboardShortcut("h", modifiers: [.command, .option])
                .disabled(documentTab?.fileURL == nil)
            Button("Compare With Revision…") { focusedWorkspace?.showFileHistory() }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(documentTab?.fileURL == nil)
            Divider()
            Button("Repository History") { focusedWorkspace?.showRepositoryHistory() }
                .keyboardShortcut("h", modifiers: [.command, .option, .shift])
                .disabled(focusedWorkspace?.repository == nil)
            Button("Working Changes") { focusedWorkspace?.showWorkingChanges() }
                .keyboardShortcut("c", modifiers: [.command, .option, .shift])
                .disabled(focusedWorkspace?.repository == nil)
            Divider()
            Button("Compare Two Files…") { workspace?.compareTwoFilesInteractively() }
                .keyboardShortcut("d", modifiers: [.command, .option, .shift])
            Button("Compare Current File With…") {
                if let url = documentTab?.fileURL { focusedWorkspace?.compareTwoFilesInteractively(first: url) }
            }
            .disabled(documentTab?.fileURL == nil)
            Divider()
            Button("Refresh Status") { focusedWorkspace?.refreshGitStatus() }
                .disabled(focusedWorkspace?.repository == nil)
        }

        // MARK: Format
        // INTEGRATION: AideMarkdown provides the whole "Format" menu (⌘B, ⌘I, ⇧⌘X, ⇧⌘C, ⌘K, ⇧⌘K,
        // ⌥⌘1-3, ⇧⌘8/7/9, ⌘', ⌥⌘C), routed through its own `@FocusedValue(\.markdownCommands)`.
        // None of the shell's shortcuts collide with it. Enable at merge:
        MarkdownFormatMenuCommands()
    }

    // MARK: File > Export / Print

    @CommandsBuilder
    private var exportAndPrint: some Commands {
        CommandGroup(replacing: .printItem) {
            Button("Export as HTML…") {
                if let tab = markdownTab {
                    MarkdownExporter.exportHTML(markdown: tab.text, suggestedName: exportName(tab, "html"),
                                                baseURL: tab.fileURL?.deletingLastPathComponent())
                }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(markdownTab == nil)
            Button("Export as PDF…") {
                if let tab = markdownTab {
                    MarkdownExporter.exportPDF(markdown: tab.text, suggestedName: exportName(tab, "pdf"),
                                               baseURL: tab.fileURL?.deletingLastPathComponent())
                }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(markdownTab == nil)
            Divider()
            Button("Print…") { printCurrent() }
                .keyboardShortcut("p")
                .disabled(tab?.isPrintable != true)
        }
    }

    // MARK: Helpers

    @MainActor
    private var previewModeBinding: Binding<PreviewMode> {
        Binding(
            get: { markdownTab?.previewMode ?? .split },
            set: { markdownTab?.previewMode = $0 }
        )
    }

    @MainActor
    private func perform(_ action: WorkspaceAction) {
        if let ws = workspace {
            ws.perform(action)
        } else {
            WorkspaceRegistry.shared.openInNewWindow(action)
            if WorkspaceRegistry.shared.openWindowAction == nil { openWindow(id: WindowID.workspace) }
        }
    }

    @MainActor
    private func withDocument(_ body: (Workspace, EditorTab) -> Void) {
        guard let ws = focusedWorkspace, let tab = documentTab else { NSSound.beep(); return }
        body(ws, tab)
    }

    @MainActor
    private func exportName(_ tab: EditorTab, _ ext: String) -> String {
        let base = (tab.title as NSString).deletingPathExtension
        return "\(base).\(ext)"
    }

    @MainActor
    private func printCurrent() {
        guard let tab, tab.isPrintable else { return }
        switch tab.loadState {
        case .richText(let text):
            DocumentPrinting.printRichText(text, title: tab.title, window: focusedWorkspace?.window)
            return
        case .spreadsheet(let workbook):
            let sheet = workbook.sheets[min(tab.selectedSheet, workbook.sheets.count - 1)]
            DocumentPrinting.printSheet(sheet, title: tab.title)
            return
        default:
            break
        }
        if tab.isMarkdown {
            MarkdownExporter.print(markdown: tab.text, title: tab.title,
                                   baseURL: tab.fileURL?.deletingLastPathComponent())
        } else if let textView = tab.editorController.textView {
            let info = NSPrintInfo.shared
            info.horizontalPagination = .fit
            info.isVerticallyCentered = false
            let op = NSPrintOperation(view: textView, printInfo: info)
            op.jobTitle = tab.title
            if let window = focusedWorkspace?.window {
                op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                op.run()
            }
        } else {
            NSSound.beep()
        }
    }
}
