import AppKit
import AideCore
import AideSyntax

// MARK: - Drawing helpers

enum LinePaneDrawing {
    static func background(for style: LineStyle, theme: SyntaxTheme) -> NSColor? {
        switch style {
        case .plain, .blameEven: nil
        case .added: theme.addedBackground
        case .removed: theme.removedBackground
        case .padding: NSColor.secondaryLabelColor.withAlphaComponent(0.06)
        case .separator: NSColor.controlAccentColor.withAlphaComponent(0.09)
        case .blameOdd: NSColor.labelColor.withAlphaComponent(0.035)
        }
    }

    /// Fills one line's background; padding lines get a diagonal hatch anchored to
    /// absolute coordinates so stripes line up across redraws.
    static func fill(style: LineStyle, rect: NSRect, theme: SyntaxTheme) {
        guard let color = background(for: style, theme: theme) else { return }
        color.setFill()
        rect.fill(using: .sourceOver)
        switch style {
        case .padding:
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            let path = NSBezierPath()
            let spacing: CGFloat = 7
            var x = floor((rect.minX - rect.height) / spacing) * spacing
            while x < rect.maxX {
                path.move(to: NSPoint(x: x, y: rect.maxY))
                path.line(to: NSPoint(x: x + rect.height, y: rect.minY))
                x += spacing
            }
            path.lineWidth = 1
            NSColor.secondaryLabelColor.withAlphaComponent(0.16).setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        case .separator:
            NSColor.separatorColor.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 0.5).fill(using: .sourceOver)
            NSRect(x: rect.minX, y: rect.maxY - 0.5, width: rect.width, height: 0.5).fill(using: .sourceOver)
        default:
            break
        }
    }
}

// MARK: - Text view

/// Read-only, selectable NSTextView whose lines all have the same height, drawing
/// full-width per-line backgrounds (added/removed/padding/separator).
final class LinePaneTextView: NSTextView {
    var styles: [LineStyle] = [] { didSet { needsDisplay = true } }
    var lineHeight: CGFloat = 16
    var theme: SyntaxTheme = .light { didSet { needsDisplay = true } }
    var highlightedLines: Range<Int>? { didSet { if oldValue != highlightedLines { needsDisplay = true } } }
    var expandableLines: [Int: Int] = [:]
    var onExpandGap: ((Int) -> Void)?
    var onAppearanceChange: (() -> Void)?

    func lineIndex(atY y: CGFloat) -> Int {
        Int(floor((y - textContainerOrigin.y) / max(lineHeight, 1)))
    }

    func lineMinY(_ index: Int) -> CGFloat {
        textContainerOrigin.y + CGFloat(index) * lineHeight
    }

    var contentHeight: CGFloat {
        CGFloat(styles.count) * lineHeight + textContainerInset.height * 2
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !styles.isEmpty, lineHeight > 0 else { return }
        let first = max(0, lineIndex(atY: rect.minY))
        let last = min(styles.count - 1, lineIndex(atY: rect.maxY))
        guard first <= last else { return }
        for index in first...last {
            let lineRect = NSRect(x: rect.minX, y: lineMinY(index), width: rect.width, height: lineHeight)
            LinePaneDrawing.fill(style: styles[index], rect: lineRect, theme: theme)
        }
        if let highlight = highlightedLines, !highlight.isEmpty {
            let top = lineMinY(highlight.lowerBound)
            let band = NSRect(x: rect.minX, y: top, width: rect.width, height: CGFloat(highlight.count) * lineHeight)
            if band.intersects(rect) {
                NSColor.controlAccentColor.withAlphaComponent(0.06).setFill()
                band.fill(using: .sourceOver)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 {
            let point = convert(event.locationInWindow, from: nil)
            if let gap = expandableLines[lineIndex(atY: point.y)] {
                onExpandGap?(gap)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for line in expandableLines.keys {
            let rect = NSRect(x: visibleRect.minX, y: lineMinY(line), width: visibleRect.width, height: lineHeight)
            if rect.intersects(visibleRect) { addCursorRect(rect, cursor: .pointingHand) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}

// MARK: - Gutter

/// Vertical ruler drawing line numbers / markers / annotations for each display line.
final class LinePaneGutterView: NSRulerView {
    var columns: [GutterColumn] = [] { didSet { updateThickness() } }
    var metrics: PaneMetrics? { didSet { updateThickness() } }
    weak var paneTextView: LinePaneTextView?
    var highlightedLines: Range<Int>? { didSet { if oldValue != highlightedLines { needsDisplay = true } } }

    private let columnPadding: CGFloat = 6

    override var isFlipped: Bool { true }
    override var requiredThickness: CGFloat { ruleThickness }

    private func updateThickness() {
        let charWidth = metrics?.characterWidth ?? 7
        let total = columns.reduce(CGFloat(0)) { $0 + CGFloat($1.width) * charWidth + columnPadding * 2 } + 4
        let thickness = ceil(max(total, 12))
        if ruleThickness != thickness { ruleThickness = thickness }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        let theme = paneTextView?.theme ?? .light
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        theme.background.withAlphaComponent(0.5).setFill()
        bounds.fill(using: .sourceOver)

        guard let textView = paneTextView, let metrics, !columns.isEmpty, !textView.styles.isEmpty else {
            drawEdge()
            return
        }
        let lineHeight = textView.lineHeight
        let visible = textView.visibleRect
        let first = max(0, textView.lineIndex(atY: visible.minY))
        let last = min(textView.styles.count - 1, textView.lineIndex(atY: visible.maxY))
        guard first <= last else { drawEdge(); return }

        let numberAttributes: [NSAttributedString.Key: Any] = [.font: metrics.font, .foregroundColor: theme.lineNumber]
        let strongNumberAttributes: [NSAttributedString.Key: Any] = [.font: metrics.font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.75)]
        let annotationFont = NSFont.monospacedSystemFont(ofSize: max(9, metrics.font.pointSize - 1), weight: .regular)
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let annotationAttributes: [NSAttributedString.Key: Any] = [.font: annotationFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: truncating]

        for index in first...last {
            let y = convert(NSPoint(x: 0, y: textView.lineMinY(index)), from: textView).y
            let rowRect = NSRect(x: 0, y: y, width: bounds.width, height: lineHeight)
            guard rowRect.intersects(rect) else { continue }
            let style = textView.styles[index]
            if let color = LinePaneDrawing.background(for: style, theme: theme) {
                color.setFill()
                rowRect.fill(using: .sourceOver)
            }
            var x: CGFloat = 2
            for column in columns {
                let width = CGFloat(column.width) * metrics.characterWidth + columnPadding * 2
                let value = column.values[safe: index] ?? ""
                if !value.isEmpty {
                    let cell = NSRect(x: x + columnPadding, y: y, width: width - columnPadding * 2, height: lineHeight)
                    switch column.role {
                    case .lineNumber:
                        let attributes = style == .added || style == .removed ? strongNumberAttributes : numberAttributes
                        let size = (value as NSString).size(withAttributes: attributes)
                        (value as NSString).draw(at: NSPoint(x: cell.maxX - size.width, y: y + (lineHeight - size.height) / 2), withAttributes: attributes)
                    case .marker:
                        let color: NSColor = value == "+" ? .systemGreen : (value == "−" || value == "-" ? .systemRed : .secondaryLabelColor)
                        let attributes: [NSAttributedString.Key: Any] = [.font: metrics.font, .foregroundColor: color]
                        let size = (value as NSString).size(withAttributes: attributes)
                        (value as NSString).draw(at: NSPoint(x: cell.minX, y: y + (lineHeight - size.height) / 2), withAttributes: attributes)
                    case .annotation:
                        let size = (value as NSString).size(withAttributes: annotationAttributes)
                        (value as NSString).draw(with: NSRect(x: cell.minX, y: y + (lineHeight - size.height) / 2, width: cell.width, height: size.height),
                                                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                                 attributes: annotationAttributes)
                    }
                }
                x += width
            }
        }
        if let highlight = highlightedLines, !highlight.isEmpty {
            let top = convert(NSPoint(x: 0, y: textView.lineMinY(highlight.lowerBound)), from: textView).y
            NSColor.controlAccentColor.setFill()
            NSRect(x: 0, y: top, width: 3, height: CGFloat(highlight.count) * lineHeight).fill()
        }
        drawEdge()
    }

    private func drawEdge() {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
    }
}

// MARK: - Scroll view

/// Keeps the text view at least as large as the visible area (so line backgrounds span
/// the full width) and exactly as tall as its fixed-height lines.
final class LinePaneScrollView: NSScrollView {
    override func tile() {
        super.tile()
        // Guard against AppKit leaving the clip view underneath the vertical ruler
        // (observed on macOS 27): text would be hidden behind the line-number gutter.
        if rulersVisible, let ruler = verticalRulerView, !ruler.isHidden {
            let rulerMaxX = ruler.frame.maxX
            var clip = contentView.frame
            if clip.minX < rulerMaxX {
                clip.size.width = max(0, clip.maxX - rulerMaxX)
                clip.origin.x = rulerMaxX
                contentView.frame = clip
                if let scroller = horizontalScroller, !scroller.isHidden {
                    var f = scroller.frame
                    f.size.width = max(0, f.maxX - rulerMaxX)
                    f.origin.x = rulerMaxX
                    scroller.frame = f
                }
            }
        }
        (documentView as? LinePaneTextView).map(fitDocument)
    }

    func fitDocument(_ textView: LinePaneTextView) {
        let size = contentSize
        let height = max(size.height, textView.contentHeight)
        textView.minSize = NSSize(width: size.width, height: height)
        var frame = textView.frame.size
        frame.width = max(frame.width, size.width)
        frame.height = height
        if frame != textView.frame.size { textView.setFrameSize(frame) }
    }
}

// MARK: - Pane

/// One scrollable text pane with gutter. Content is replaced wholesale via `setContent`.
final class LinePaneView: NSView {
    let scrollView = LinePaneScrollView()
    let textView: LinePaneTextView
    let gutter: LinePaneGutterView
    private(set) var content: PaneContent = .empty
    private var metrics: PaneMetrics?
    /// Called whenever the pane scrolls (used for synchronization).
    var onScroll: (() -> Void)?

    override init(frame frameRect: NSRect) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        // Contiguous layout: non-contiguous layout places far-away fragments at *estimated*
        // positions, which would misalign text with the fixed-height line backgrounds/gutter.
        // Fixed line heights and no wrapping keep full layout cheap (~20k lines is fast).
        layoutManager.allowsNonContiguousLayout = false
        layoutManager.backgroundLayoutEnabled = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 6
        layoutManager.addTextContainer(container)
        textView = LinePaneTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        gutter = LinePaneGutterView(scrollView: scrollView, orientation: .verticalRuler)
        super.init(frame: frameRect)

        textView.isRichText = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.drawsBackground = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.displaysLinkToolTips = false
        textView.setAccessibilityLabel("Diff text")

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.verticalScrollElasticity = .none
        scrollView.drawsBackground = true
        gutter.paneTextView = textView
        gutter.clientView = textView
        gutter.reservedThicknessForMarkers = 0
        gutter.reservedThicknessForAccessoryView = 0
        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        addSubview(scrollView)

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func clipBoundsChanged(_ note: Notification) {
        gutter.needsDisplay = true
        onScroll?()
    }

    /// Replaces the displayed content (no-op if identical).
    func setContent(_ newContent: PaneContent, metrics newMetrics: PaneMetrics, theme: SyntaxTheme) {
        textView.theme = theme
        textView.backgroundColor = theme.background
        scrollView.backgroundColor = theme.background
        guard newContent !== content || newMetrics != metrics else { return }
        content = newContent
        metrics = newMetrics
        textView.lineHeight = newMetrics.lineHeight
        textView.typingAttributes = [.font: newMetrics.font, .paragraphStyle: newMetrics.paragraphStyle,
                                     .foregroundColor: theme.foreground]
        textView.styles = newContent.styles
        textView.expandableLines = newContent.expandableLines
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.textStorage?.setAttributedString(newContent.text)
        gutter.metrics = newMetrics
        gutter.columns = newContent.gutter
        textView.setFrameSize(NSSize(width: scrollView.contentSize.width, height: textView.frame.height))
        scrollView.fitDocument(textView)
        scrollView.tile()
        window?.invalidateCursorRects(for: textView)
        gutter.needsDisplay = true
    }

    func setHighlight(_ lines: Range<Int>?) {
        textView.highlightedLines = lines
        gutter.highlightedLines = lines
    }

    var clipOriginY: CGFloat { scrollView.contentView.bounds.origin.y }

    func setClipOriginY(_ y: CGFloat) {
        let clip = scrollView.contentView
        guard abs(clip.bounds.origin.y - y) > 0.25 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Scrolls so `line` sits at `fraction` of the visible height from the top.
    func scrollToLine(_ line: Int, fraction: CGFloat = 0.25) {
        let visibleHeight = scrollView.contentSize.height
        let maxY = max(0, textView.frame.height - visibleHeight)
        let target = textView.lineMinY(line) - visibleHeight * fraction
        setClipOriginY(min(max(0, target), maxY))
    }

    /// Display line at `fraction` of the visible height.
    func lineAtVisibleFraction(_ fraction: CGFloat) -> Int {
        let y = clipOriginY + scrollView.contentSize.height * fraction
        return textView.lineIndex(atY: y)
    }

    var isScrolledToBottom: Bool {
        clipOriginY + scrollView.contentSize.height >= textView.frame.height - 1
    }
}
