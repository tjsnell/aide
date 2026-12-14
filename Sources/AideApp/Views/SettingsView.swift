import SwiftUI
import AppKit
import AideCore
import AideMarkdown

/// Preferences window (⌘,). All values live in UserDefaults under `SettingsKey`.
struct SettingsView: View {
    var body: some View {
        TabView {
            EditorSettings()
                .tabItem { Label("Editor", systemImage: "textformat") }
            AppearanceSettings()
                .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
            DiffSettings()
                .tabItem { Label("Diff", systemImage: "arrow.left.arrow.right") }
            MarkdownSettings()
                .tabItem { Label("Markdown", systemImage: "doc.richtext") }
            RenderingSettings()
                .tabItem { Label("Rendering", systemImage: "paintpalette") }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct EditorSettings: View {
    @AppStorage(SettingsKey.editorFontSize) private var fontSize = AppSettings.defaultFontSize
    @AppStorage(SettingsKey.showLineNumbers) private var showLineNumbers = true
    @AppStorage(SettingsKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4

    var body: some View {
        Form {
            LabeledContent("Font size") {
                HStack {
                    Slider(value: $fontSize, in: AppSettings.minFontSize...AppSettings.maxFontSize, step: 1)
                    Text("\(Int(fontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Picker("Tab width", selection: $tabWidth) {
                ForEach([2, 3, 4, 8], id: \.self) { Text("\($0) spaces").tag($0) }
            }
            Toggle("Show line numbers", isOn: $showLineNumbers)
            Toggle("Wrap long lines", isOn: $wrapLines)
            Text("Sample: func greet() { print(\"Hello\") }")
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettings: View {
    @AppStorage(SettingsKey.appearance) private var appearance: AppearancePreference = .system

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag(AppearancePreference.system)
                Text("Light").tag(AppearancePreference.light)
                Text("Dark").tag(AppearancePreference.dark)
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
        .onChange(of: appearance) { _, _ in AppSettings.applyAppearance() }
    }
}

private struct DiffSettings: View {
    @AppStorage(SettingsKey.diffLayout) private var layout: DiffLayout = .sideBySide
    @AppStorage(SettingsKey.diffIgnoreWhitespace) private var ignoreWhitespace = false
    @AppStorage(SettingsKey.diffContextLines) private var contextLines = 3

    var body: some View {
        Form {
            Picker("Default layout", selection: $layout) {
                Text("Side by Side").tag(DiffLayout.sideBySide)
                Text("Unified").tag(DiffLayout.unified)
            }
            Toggle("Ignore whitespace", isOn: $ignoreWhitespace)
            Stepper(value: $contextLines, in: 0...50) {
                LabeledContent("Context lines", value: "\(contextLines)")
            }
        }
        .formStyle(.grouped)
    }
}

private struct MarkdownSettings: View {
    @AppStorage(SettingsKey.markdownPreviewMode) private var mode: PreviewMode = .split
    @AppStorage(SettingsKey.markdownSyncScroll) private var syncScroll = true

    var body: some View {
        Form {
            Picker("Open documents in", selection: $mode) {
                Text("Editor").tag(PreviewMode.editor)
                Text("Split").tag(PreviewMode.split)
                Text("Preview").tag(PreviewMode.preview)
            }
            Toggle("Synchronize editor and preview scrolling", isOn: $syncScroll)

            Section {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        ExtensionGroup(title: "Document formatting", group: .document)
                        ExtensionGroup(title: "Block formatting", group: .block)
                    }
                    ExtensionGroup(title: "Inline formatting", group: .inline)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Extensions")
            } footer: {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        for ext in MarkdownExtension.allCases where ext.group != .rendering { UserDefaults.standard.removeObject(forKey: ext.settingsKey) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Checkboxes for one group of markdown extensions.
private struct ExtensionGroup: View {
    let title: String
    let group: MarkdownExtension.Group

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(MarkdownExtension.allCases.filter { $0.group == group }, id: \.self) { ext in
                ExtensionToggle(ext: ext)
            }
        }
    }
}

private struct ExtensionToggle: View {
    enum Style { case checkbox, `switch` }
    let ext: MarkdownExtension
    let style: Style
    @AppStorage private var isOn: Bool

    init(ext: MarkdownExtension, style: Style = .checkbox) {
        self.ext = ext
        self.style = style
        _isOn = AppStorage(wrappedValue: ext.enabledByDefault, ext.settingsKey)
    }

    var body: some View {
        if style == .checkbox {
            Toggle(ext.title, isOn: $isOn).toggleStyle(.checkbox).help(ext.help)
        } else {
            Toggle(ext.title, isOn: $isOn).help(ext.help)
        }
    }
}

private struct RenderingSettings: View {
    @AppStorage(SettingsKey.markdownStyle) private var style = MarkdownStyles.builtIn
    @AppStorage(SettingsKey.markdownStyleRevision) private var styleRevision = 0
    @AppStorage(SettingsKey.markdownCodeTheme) private var codeTheme: CodeBlockTheme = .automatic
    @AppStorage(MarkdownExtension.codeHighlighting.settingsKey) private var highlighting = true
    @AppStorage(MarkdownExtension.math.settingsKey) private var math = true
    @AppStorage(SettingsKey.defaultFolder) private var defaultFolder = ""
    @State private var styles = MarkdownStyles.available()

    var body: some View {
        Form {
            Section {
                LabeledContent("CSS") {
                    HStack {
                        Picker("CSS", selection: $style) {
                            ForEach(styles, id: \.self) { Text($0).tag($0) }
                            if !styles.contains(style) { Text("\(style) (missing)").tag(style) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([MarkdownStyles.ensureDirectory()])
                        }
                        .help("Show the styles folder in Finder. Add .css files there; they apply on top of the GitHub style.")
                        Button("Reload") {
                            styles = MarkdownStyles.available()
                            styleRevision += 1
                        }
                        .help("Re-read the styles folder and refresh open previews")
                    }
                }
            }

            Section {
                ExtensionToggle(ext: .codeHighlighting, style: .switch)
                Picker("Theme", selection: $codeTheme) {
                    ForEach(CodeBlockTheme.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!highlighting)
                .padding(.leading, 16)
            }

            Section {
                ExtensionToggle(ext: .math, style: .switch)
                ExtensionToggle(ext: .mathDollar, style: .switch)
                    .disabled(!math)
                    .padding(.leading, 16)
            } footer: {
                Text("Math support requires an Internet connection (KaTeX is loaded from cdn.jsdelivr.net).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ExtensionToggle(ext: .mermaid, style: .switch)
            } footer: {
                Text("Diagrams are drawn by Mermaid, built into Aide; no Internet connection needed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ExtensionToggle(ext: .taskLists, style: .switch)
                ExtensionToggle(ext: .frontMatter, style: .switch)
                ExtensionToggle(ext: .newlineBreaks, style: .switch)
            }

            Section {
                LabeledContent("Default path") {
                    HStack {
                        if let url = DefaultFolder.url() {
                            Label(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), systemImage: "folder")
                                .lineLimit(1).truncationMode(.middle)
                        } else {
                            Text("None").foregroundStyle(.secondary)
                        }
                        Button("Choose…", action: chooseFolder)
                        if !defaultFolder.isEmpty {
                            Button("Clear") { defaultFolder = "" }
                        }
                    }
                }
            } footer: {
                Text("Where Open and Save panels start when no document or folder suggests a location.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { styles = MarkdownStyles.available() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = DefaultFolder.url()
        if panel.runModal() == .OK, let url = panel.url { defaultFolder = url.path }
    }
}
