import SwiftUI
import AideCore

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
                        for ext in MarkdownExtension.allCases { UserDefaults.standard.removeObject(forKey: ext.settingsKey) }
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
    let ext: MarkdownExtension
    @AppStorage private var isOn: Bool

    init(ext: MarkdownExtension) {
        self.ext = ext
        _isOn = AppStorage(wrappedValue: ext.enabledByDefault, ext.settingsKey)
    }

    var body: some View {
        Toggle(ext.title, isOn: $isOn)
            .toggleStyle(.checkbox)
            .help(ext.help)
    }
}
