import AppKit
import SwiftUI
import AideCore
import AideDiff
import AideSyntax

/// Implementation behind the public `DiffView`.
struct DiffContentView: View {
    let oldText: String
    let newText: String
    let language: Language
    let oldTitle: String
    let newTitle: String
    @Binding var layout: DiffLayout
    let isBinary: Bool

    @StateObject private var model: DiffViewModel
    @StateObject private var controller = DiffPaneController()
    @AppStorage(SettingsKey.diffIgnoreWhitespace) private var ignoreWhitespace = false
    @AppStorage(SettingsKey.diffContextLines) private var contextLines = 3
    @AppStorage(SettingsKey.editorFontSize) private var fontSize: Double = 13
    /// Read so the view redraws when View ▸ Zoom changes; `EditorFont` applies it.
    @AppStorage(SettingsKey.contentZoom) private var zoom: Double = ContentZoom.actualSize
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4
    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedPatch = false

    init(oldText: String, newText: String, language: Language, oldTitle: String, newTitle: String,
         layout: Binding<DiffLayout>, isBinary: Bool, engine: any DiffComputing,
         tokenizer: any SyntaxTokenizing) {
        self.oldText = oldText
        self.newText = newText
        self.language = language
        self.oldTitle = oldTitle
        self.newTitle = newTitle
        self._layout = layout
        self.isBinary = isBinary
        self._model = StateObject(wrappedValue: DiffViewModel(engine: engine, tokenizer: tokenizer))
    }

    private var options: DiffOptions {
        DiffOptions(ignoreWhitespace: ignoreWhitespace, contextLines: contextLines < 0 ? Int.max : contextLines)
    }

    private var input: DiffViewModel.Input {
        .init(old: oldText, new: newText, language: language, options: options, isBinary: isBinary)
    }

    private var isDark: Bool { colorScheme == .dark }

    private var theme: SyntaxTheme {
        SyntaxTheme.current(for: NSAppearance(named: isDark ? .darkAqua : .aqua))
    }

    private var metrics: PaneMetrics {
        PaneMetrics(font: EditorFont.font(size: fontSize > 0 ? CGFloat(fontSize) : nil), tabWidth: tabWidth > 0 ? tabWidth : 4)
    }

    private var renderKey: DiffViewModel.RenderKey {
        .init(analysisID: model.analysis?.id, layout: layout, expandedGaps: model.expandedGaps,
              isDark: isDark, fontSize: fontSize, tabWidth: tabWidth)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            titles
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 360, minHeight: 200)
        .task(id: input) {
            controller.reset()
            await model.analyze(input)
        }
        .task(id: renderKey) {
            await model.rerender(layout: layout, theme: theme, metrics: metrics)
        }
    }

    // MARK: Header

    private var hasChanges: Bool { model.analysis?.hasChanges ?? false }

    /// Full toolbar when there is room; a compact icon-only variant in narrow columns.
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarContent(compact: false)
            toolbarContent(compact: true)
        }
    }

    private func toolbarContent(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            if let diff = model.analysis?.diff, !diff.isBinary {
                DiffStatsView(additions: diff.additions, deletions: diff.deletions)
                    .fixedSize()
                if !compact, let blocks = model.render?.changeBlocks, !blocks.isEmpty {
                    Text("\(blocks.count) \(blocks.count == 1 ? "change" : "changes")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            if model.showsSpinner {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 8)

            ControlGroup {
                Button {
                    controller.navigate(model.render?.changeBlocks ?? [], forward: false)
                } label: {
                    Label("Previous Change", systemImage: "chevron.up")
                }
                .help("Previous Change (⌥⌘↑)")
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])

                Button {
                    controller.navigate(model.render?.changeBlocks ?? [], forward: true)
                } label: {
                    Label("Next Change", systemImage: "chevron.down")
                }
                .help("Next Change (⌥⌘↓)")
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .disabled(!hasChanges)

            if compact {
                Toggle(isOn: $ignoreWhitespace) {
                    Label("Ignore Whitespace", systemImage: "space")
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .fixedSize()
                .help("Ignore whitespace differences")
            } else {
                Toggle("Ignore Whitespace", isOn: $ignoreWhitespace)
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("Ignore whitespace differences")
            }

            Picker("Context", selection: contextBinding) {
                Text("3 Lines").tag(3)
                Text("10 Lines").tag(10)
                if ![3, 10, Int.max].contains(contextLines), contextLines >= 0 {
                    Text("\(contextLines) Lines").tag(contextLines)
                }
                Divider()
                Text("Full File").tag(Int.max)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("Unchanged lines of context around each change")

            Picker("Layout", selection: $layout) {
                Label("Side by Side", systemImage: "rectangle.split.2x1").tag(DiffLayout.sideBySide)
                Label("Unified", systemImage: "rectangle.grid.1x2").tag(DiffLayout.unified)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            .fixedSize()
            .help("Side by side or unified layout")

            Button {
                copyPatch()
            } label: {
                Label(copiedPatch ? "Copied" : "Copy Patch", systemImage: copiedPatch ? "checkmark" : "doc.on.clipboard")
            }
            .labelStyle(.iconOnly)
            .help("Copy the diff as a unified patch")
            .disabled(!hasChanges)
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var contextBinding: Binding<Int> {
        Binding(get: { contextLines < 0 ? Int.max : contextLines }, set: { contextLines = $0 })
    }

    @ViewBuilder
    private var titles: some View {
        Group {
            if layout == .sideBySide {
                HStack(spacing: 0) {
                    SideTitle(title: oldTitle, systemImage: "minus.circle.fill", tint: .red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    SideTitle(title: newTitle, systemImage: "plus.circle.fill", tint: .green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: 6) {
                    SideTitle(title: oldTitle, systemImage: "minus.circle.fill", tint: .red)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    SideTitle(title: newTitle, systemImage: "plus.circle.fill", tint: .green)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 24)
        .background(.bar)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isBinary || model.analysis?.diff.isBinary == true {
            ContentUnavailableView("Binary Files Differ", systemImage: "doc.badge.ellipsis",
                                   description: Text("These files are not text and can't be compared line by line."))
        } else if let analysis = model.analysis, !analysis.hasChanges {
            ContentUnavailableView {
                Label("No Differences", systemImage: "checkmark.circle")
            } description: {
                Text(analysis.differsOnlyInIgnoredContent
                     ? "The two sides differ only in whitespace, which is being ignored."
                     : "Both sides are identical.")
            } actions: {
                if analysis.differsOnlyInIgnoredContent {
                    Button("Show Whitespace Changes") { ignoreWhitespace = false }
                }
            }
        } else if let render = model.render, render.analysisID == model.analysis?.id {
            DiffPanesRepresentable(primary: render.primary, secondary: render.secondary, metrics: render.metrics,
                                   theme: theme, preserveScroll: model.renderPreservesScroll,
                                   controller: controller, changeBlocks: render.changeBlocks,
                                   onExpandGap: { gap in model.expand(gap: gap) })
                .overlay {
                    if model.showsSpinner { ComputingOverlay() }
                }
        } else {
            ComputingOverlay()
        }
    }

    private func copyPatch() {
        let patch = model.patch(oldName: oldTitle, newName: newTitle)
        guard !patch.isEmpty else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(patch, forType: .string)
        copiedPatch = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedPatch = false
        }
    }
}

/// "+12 −4" summary.
struct DiffStatsView: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("+\(additions)").foregroundStyle(.green)
            Text("−\(deletions)").foregroundStyle(.red)
        }
        .font(.callout.monospacedDigit().weight(.semibold))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(additions) additions, \(deletions) deletions")
    }
}

private struct SideTitle: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label {
            Text(title).lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(tint)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .help(title)
    }
}

private struct ComputingOverlay: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background.opacity(0.6))
            ProgressView("Computing differences…")
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


/// Type-erased label style so the toolbar can switch styles by width.
struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
