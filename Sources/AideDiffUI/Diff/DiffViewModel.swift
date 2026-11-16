import AppKit
import SwiftUI
import AideCore
import AideSyntax

/// Drives `DiffView`: computes the diff off the main thread and turns it into
/// display-ready panes for the current layout / appearance / expanded gaps.
@MainActor
final class DiffViewModel: ObservableObject {
    struct Input: Equatable {
        var old: String
        var new: String
        var language: Language
        var options: DiffOptions
        var isBinary: Bool
    }

    struct RenderKey: Equatable {
        var analysisID: UUID?
        var layout: DiffLayout
        var expandedGaps: Set<Int>
        var isDark: Bool
        var fontSize: Double
        var tabWidth: Int
    }

    @Published private(set) var analysis: DiffAnalysis?
    @Published private(set) var render: DiffRender?
    @Published private(set) var isComputing = false
    /// Becomes true only when a computation takes noticeably long (avoids spinner flicker).
    @Published private(set) var showsSpinner = false
    @Published var expandedGaps: Set<Int> = []
    /// Whether the latest render should keep the current scroll position.
    private(set) var renderPreservesScroll = false

    let engine: any DiffComputing
    let tokenizer: any SyntaxTokenizing

    init(engine: any DiffComputing, tokenizer: any SyntaxTokenizing) {
        self.engine = engine
        self.tokenizer = tokenizer
    }

    /// Recomputes the diff for `input`. Superseded runs (task cancelled) are discarded.
    func analyze(_ input: Input) async {
        isComputing = true
        let spinnerDelay = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, self.isComputing else { return }
            self.showsSpinner = true
        }
        let engine = engine
        let tokenizer = tokenizer
        let result = await Task.detached(priority: .userInitiated) {
            DiffAnalysis.compute(old: input.old, new: input.new, language: input.language,
                                 options: input.options, isBinary: input.isBinary,
                                 engine: engine, tokenizer: tokenizer)
        }.value
        spinnerDelay.cancel()
        guard !Task.isCancelled else { return }
        expandedGaps = []
        analysis = result
        isComputing = false
        showsSpinner = false
    }

    /// Rebuilds the display panes for the current analysis.
    func rerender(layout: DiffLayout, theme: SyntaxTheme, metrics: PaneMetrics) async {
        guard let analysis, analysis.hasChanges else {
            render = nil
            return
        }
        let expanded = expandedGaps
        let result = await Task.detached(priority: .userInitiated) {
            DiffRender.build(analysis: analysis, layout: layout, expandedGaps: expanded, theme: theme, metrics: metrics)
        }.value
        guard !Task.isCancelled else { return }
        renderPreservesScroll = render?.analysisID == result.analysisID
        render = result
    }

    func expand(gap: Int) {
        expandedGaps.insert(gap)
    }

    /// Standard unified patch for the current diff (empty when there is none).
    func patch(oldName: String, newName: String) -> String {
        guard let analysis, analysis.hasChanges else { return "" }
        return engine.unifiedPatch(for: analysis.diff, oldName: oldName, newName: newName)
    }
}
