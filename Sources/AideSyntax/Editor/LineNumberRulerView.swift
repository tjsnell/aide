import AppKit

/// Vertical ruler drawing line numbers for a `CodeNSTextView` (TextKit 1).
/// Only visible lines are drawn; wrapped lines show their number on the first fragment.
final class LineNumberRulerView: NSRulerView {
    private weak var codeView: CodeNSTextView?
    private var digitCount = 0

    var theme: SyntaxTheme = .light { didSet { needsDisplay = true } }

    init(textView: CodeNSTextView) {
        self.codeView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        clipsToBounds = true
        updateThickness()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var requiredThickness: CGFloat { ruleThickness }

    private var numberFont: NSFont {
        let size = max(9, (codeView?.font?.pointSize ?? 13) - 2)
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    /// Resizes the gutter when the number of digits in the line count changes.
    func updateThickness() {
        let lines = codeView?.lineIndex.lineCount ?? 1
        let digits = max(3, String(lines).count)
        guard digits != digitCount else { return }
        digitCount = digits
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: numberFont]).width
        ruleThickness = ceil(CGFloat(digits) * digitWidth + 20)
    }

    /// Call after font changes.
    func invalidateMetrics() {
        digitCount = 0
        updateThickness()
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        let bg = theme.gutterBackground ?? theme.background
        bg.setFill()
        bounds.fill()

        guard let tv = codeView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let index = tv.lineIndex
        let font = numberFont
        let normalAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.lineNumber]
        let currentAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: theme.currentLineNumber ?? theme.foreground]
        let rightInset: CGFloat = 8

        let visible = tv.visibleRect
        let origin = tv.textContainerOrigin
        // Offset from text view coordinates to ruler coordinates.
        let yOffset = convert(NSPoint.zero, from: tv).y

        let length = (tv.string as NSString).length
        let caretLine = index.line(at: min(tv.selectedRange().location, length))
        let rectInContainer = visible.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = lm.glyphRange(forBoundingRect: rectInContainer, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        func draw(_ line: Int, atY y: CGFloat, height: CGFloat) {
            let label = String(line + 1) as NSString
            let attrs = line == caretLine ? currentAttrs : normalAttrs
            let size = label.size(withAttributes: attrs)
            let baselineAdjust = (height - size.height) / 2
            let point = NSPoint(x: ruleThickness - rightInset - size.width, y: y + baselineAdjust + yOffset)
            label.draw(at: point, withAttributes: attrs)
        }

        var line = index.line(at: charRange.location)
        let lastLine = index.line(at: NSMaxRange(charRange))
        while line <= lastLine && line < index.lineCount {
            let start = index.lineStarts[line]
            if start >= length && length > 0 && line > 0 {
                break   // trailing empty line is handled by the extra line fragment below
            }
            if start < length || length == 0 {
                let glyph = lm.glyphIndexForCharacter(at: start)
                var effective = NSRange()
                let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &effective, withoutAdditionalLayout: false)
                draw(line, atY: frag.minY + origin.y, height: frag.height)
            }
            line += 1
        }
        // Empty last line after a trailing newline (or an empty document).
        let extra = lm.extraLineFragmentRect
        if !extra.isEmpty || length == 0 {
            let frag = extra.isEmpty ? NSRect(x: 0, y: 0, width: 0, height: tv.font.map { lm.defaultLineHeight(for: $0) } ?? 16) : extra
            draw(index.lineCount - 1, atY: frag.minY + origin.y, height: frag.height)
        }

        // Separator.
        theme.lineNumber.withAlphaComponent(0.25).setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()
    }

    override func mouseDown(with event: NSEvent) {
        // Click in the gutter selects the line.
        guard let tv = codeView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let point = tv.convert(event.locationInWindow, from: nil)
        let containerPoint = NSPoint(x: 0, y: point.y - tv.textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: containerPoint, in: tc)
        let char = lm.characterIndexForGlyph(at: glyph)
        let line = tv.lineIndex.line(at: char)
        tv.window?.makeFirstResponder(tv)
        tv.setSelectedRange(tv.lineIndex.range(ofLine: line, includingTerminator: true))
    }
}
