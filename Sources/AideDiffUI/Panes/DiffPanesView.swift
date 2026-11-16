import AppKit
import SwiftUI
import AideCore
import AideSyntax

/// One or two `LinePaneView`s side by side with vertical scrolling locked together.
final class DiffPanesView: NSView {
    let left = LinePaneView(frame: .zero)
    let right = LinePaneView(frame: .zero)
    private let divider = NSBox()
    private var isSynchronizing = false
    private(set) var isSplit = true
    private var appliedPrimary: PaneContent?
    private var appliedSecondary: PaneContent?

    var onExpandGap: ((Int) -> Void)? {
        didSet {
            left.textView.onExpandGap = onExpandGap
            right.textView.onExpandGap = onExpandGap
        }
    }
    /// Called when the effective appearance changes (to refresh theme colors).
    var onAppearanceChange: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        divider.boxType = .separator
        addSubview(left)
        addSubview(divider)
        addSubview(right)
        left.onScroll = { [weak self] in self?.synchronize(from: self?.left, to: self?.right) }
        right.onScroll = { [weak self] in self?.synchronize(from: self?.right, to: self?.left) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let size = bounds.size
        if isSplit {
            let half = floor((size.width - 1) / 2)
            left.frame = NSRect(x: 0, y: 0, width: half, height: size.height)
            divider.frame = NSRect(x: half, y: 0, width: 1, height: size.height)
            right.frame = NSRect(x: half + 1, y: 0, width: max(0, size.width - half - 1), height: size.height)
        } else {
            left.frame = bounds
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    /// Shows `primary` (and `secondary` in a second, synchronized pane when non-nil).
    func apply(primary: PaneContent, secondary: PaneContent?, metrics: PaneMetrics, theme: SyntaxTheme,
               preserveScroll: Bool) {
        let contentChanged = primary !== appliedPrimary || secondary !== appliedSecondary
        let previousY = left.clipOriginY
        let split = secondary != nil
        if split != isSplit {
            isSplit = split
            right.isHidden = !split
            divider.isHidden = !split
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        left.setContent(primary, metrics: metrics, theme: theme)
        if let secondary { right.setContent(secondary, metrics: metrics, theme: theme) }
        appliedPrimary = primary
        appliedSecondary = secondary
        if contentChanged {
            if preserveScroll { left.setClipOriginY(previousY) } else { left.setClipOriginY(0) }
            synchronize(from: left, to: right)
        }
    }

    func setHighlight(_ lines: Range<Int>?) {
        left.setHighlight(lines)
        right.setHighlight(isSplit ? lines : nil)
    }

    func scrollToLine(_ line: Int) {
        left.scrollToLine(line)
        synchronize(from: left, to: right)
    }

    private func synchronize(from source: LinePaneView?, to target: LinePaneView?) {
        guard isSplit, !isSynchronizing, let source, let target else { return }
        isSynchronizing = true
        defer { isSynchronizing = false }
        target.setClipOriginY(source.clipOriginY)
    }
}

/// Imperative bridge from SwiftUI controls (next/previous change) to the AppKit panes.
@MainActor
final class DiffPaneController: ObservableObject {
    weak var view: DiffPanesView?
    /// Index into `changeBlocks` of the last navigated change.
    private(set) var currentChange: Int?
    private var lastNavigationOriginY: CGFloat?

    func reset() {
        currentChange = nil
        lastNavigationOriginY = nil
        view?.setHighlight(nil)
    }

    /// Moves to the next (`forward`) or previous change block. Returns false at the ends.
    @discardableResult
    func navigate(_ blocks: [Range<Int>], forward: Bool) -> Bool {
        guard let view, !blocks.isEmpty else { return false }
        let target: Int?
        if let current = currentChange, let origin = lastNavigationOriginY, abs(origin - view.left.clipOriginY) < 1 {
            // User has not scrolled since the last jump: step by index.
            let next = forward ? current + 1 : current - 1
            target = blocks.indices.contains(next) ? next : nil
        } else {
            // Relative to the first visible line: "next" is the first change starting on or
            // below it, "previous" the last one starting above it.
            let top = max(0, view.left.lineAtVisibleFraction(0))
            target = forward ? blocks.firstIndex { $0.lowerBound >= top }
                             : blocks.lastIndex { $0.lowerBound < top }
        }
        guard let target else { NSSound.beep(); return false }
        currentChange = target
        view.scrollToLine(blocks[target].lowerBound)
        view.setHighlight(blocks[target])
        lastNavigationOriginY = view.left.clipOriginY
        return true
    }

    func revealFirstChangeIfOffscreen(_ blocks: [Range<Int>]) {
        guard let view, let first = blocks.first else { return }
        let visibleLines = Int(view.left.scrollView.contentSize.height / max(1, view.left.textView.lineHeight))
        if first.lowerBound > visibleLines - 3 {
            currentChange = 0
            view.scrollToLine(first.lowerBound)
            view.setHighlight(first)
            lastNavigationOriginY = view.left.clipOriginY
        }
    }
}

/// SwiftUI wrapper around `DiffPanesView`.
struct DiffPanesRepresentable: NSViewRepresentable {
    let primary: PaneContent
    let secondary: PaneContent?
    let metrics: PaneMetrics
    let theme: SyntaxTheme
    var preserveScroll = false
    var controller: DiffPaneController?
    /// When content changes without `preserveScroll`, the first of these is revealed if offscreen.
    var changeBlocks: [Range<Int>] = []
    var onExpandGap: ((Int) -> Void)?

    func makeNSView(context: Context) -> DiffPanesView {
        let view = DiffPanesView(frame: .zero)
        controller?.view = view
        return view
    }

    func updateNSView(_ view: DiffPanesView, context: Context) {
        controller?.view = view
        view.onExpandGap = onExpandGap
        let isNewContent = view.left.content !== primary
        view.apply(primary: primary, secondary: secondary, metrics: metrics, theme: theme, preserveScroll: preserveScroll)
        if isNewContent, !preserveScroll, !changeBlocks.isEmpty, let controller {
            let blocks = changeBlocks
            DispatchQueue.main.async { [weak controller] in
                controller?.revealFirstChangeIfOffscreen(blocks)
            }
        }
    }
}
