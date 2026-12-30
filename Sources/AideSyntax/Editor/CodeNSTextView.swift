import AppKit
import AideCore

/// NSTextView (TextKit 1) specialised for code: line index, current-line and per-line
/// background highlights, auto-indent, soft tabs, appearance-change callback.
final class CodeNSTextView: NSTextView, NSTextStorageDelegate {
    /// Line starts of the current text; kept in sync with every character edit.
    private(set) var lineIndex = LineIndex()

    var theme: SyntaxTheme = .light { didSet { needsDisplay = true } }
    /// 1-based line -> background color.
    var lineHighlights: [Int: NSColor] = [:] { didSet { if oldValue != lineHighlights { needsDisplay = true } } }
    var highlightsCurrentLine = true
    /// Columns per tab stop.
    var tabWidth = 4
    /// Tab key inserts spaces (soft tabs).
    var insertsSpacesForTab = true

    /// Called after a character edit (line index already updated).
    var onTextStorageEdit: ((NSRange, Int) -> Void)?
    var onAppearanceChange: (() -> Void)?
    /// Receives a pasted picture as PNG data instead of the paste inserting text. Nil (the
    /// default) leaves Paste as plain text only.
    var imagePasteHandler: ((Data) -> Void)?

    // MARK: Text storage observation

    func attachStorageDelegate() {
        textStorage?.delegate = self
        rebuildLineIndex()
    }

    func rebuildLineIndex() {
        lineIndex = LineIndex(textStorage?.string as NSString? ?? "")
        (enclosingScrollView?.verticalRulerView as? LineNumberRulerView)?.updateThickness()
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        rebuildLineIndex()
        onTextStorageEdit?(editedRange, delta)
        enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    // MARK: Drawing

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let oldLine = currentLineIndex
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if highlightsCurrentLine && currentLineIndex != oldLine {
            needsDisplay = true
            enclosingScrollView?.verticalRulerView?.needsDisplay = true
        }
    }

    private var currentLineIndex: Int {
        lineIndex.line(at: min(selectedRange().location, lineIndex.length))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let lm = layoutManager, let tc = textContainer else { return }
        let length = lineIndex.length

        // Visible line span.
        let origin = textContainerOrigin
        let glyphRange = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let firstLine = lineIndex.line(at: charRange.location)
        let lastLine = lineIndex.line(at: NSMaxRange(charRange))

        if !lineHighlights.isEmpty {
            for line in firstLine...lastLine {
                guard let color = lineHighlights[line + 1] else { continue }
                fillLine(line, color: color, lm: lm, length: length)
            }
        }
        if highlightsCurrentLine && selectedRange().length == 0 && window?.firstResponder === self {
            let line = currentLineIndex
            if line >= firstLine && line <= lastLine && lineHighlights[line + 1] == nil {
                fillLine(line, color: theme.currentLine, lm: lm, length: length)
            }
        }
    }

    /// Fills the full-width band behind all fragments of 0-based `line`.
    private func fillLine(_ line: Int, color: NSColor, lm: NSLayoutManager, length: Int) {
        let range = lineIndex.range(ofLine: line, includingTerminator: true)
        let origin = textContainerOrigin
        var band = NSRect.null
        if range.location >= length {
            // Empty last line (after trailing newline) or empty document.
            let extra = lm.extraLineFragmentRect
            if !extra.isEmpty { band = extra }
            else if length == 0, let font { band = NSRect(x: 0, y: 0, width: 1, height: lm.defaultLineHeight(for: font)) }
        } else {
            let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            lm.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
                band = band.union(rect)
            }
        }
        guard !band.isNull else { return }
        color.setFill()
        NSRect(x: bounds.minX, y: band.minY + origin.y, width: bounds.width, height: band.height).fill()
    }

    // MARK: Pasting pictures

    override func paste(_ sender: Any?) {
        if isEditable, let handler = imagePasteHandler, let png = Self.pastedImage(from: .general) {
            handler(png)
            return
        }
        super.paste(sender)
    }

    /// A plain-text view turns Paste off when the clipboard holds only a picture.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable, imagePasteHandler != nil,
           Self.holdsImage(.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    private static func holdsImage(_ pasteboard: NSPasteboard) -> Bool {
        let hasImage = pasteboard.availableType(from: [.png, .tiff]) != nil
        let hasFile = pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return ImagePaste.isImagePaste(hasImage: hasImage, hasFile: hasFile, text: pasteboard.string(forType: .string))
    }

    /// The clipboard's picture as PNG data, when the paste is a picture (see `ImagePaste`).
    static func pastedImage(from pasteboard: NSPasteboard) -> Data? {
        guard holdsImage(pasteboard) else { return nil }
        if let png = pasteboard.data(forType: .png) { return png }
        guard let tiff = pasteboard.data(forType: .tiff), let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    // MARK: Editing behaviour

    /// Newline keeps the current line's leading whitespace.
    override func insertNewline(_ sender: Any?) {
        guard isEditable, let storage = textStorage else { super.insertNewline(sender); return }
        let sel = selectedRange()
        let ns = storage.string as NSString
        let lineStart = lineIndex.lineStarts[lineIndex.line(at: min(sel.location, ns.length))]
        var p = lineStart
        while p < sel.location, p < ns.length {
            let c = ns.character(at: p)
            if c != 32 && c != 9 { break }
            p += 1
        }
        let indent = ns.substring(with: NSRange(location: lineStart, length: p - lineStart))
        insertText("\n" + indent, replacementRange: sel)
        scrollRangeToVisible(selectedRange())
    }

    /// Tab: soft tab to the next stop, or indent all selected lines for a multi-line selection.
    override func insertTab(_ sender: Any?) {
        guard isEditable, let storage = textStorage else { super.insertTab(sender); return }
        let sel = selectedRange()
        let ns = storage.string as NSString
        if sel.length > 0 && ns.substring(with: sel).contains(where: \.isNewline) {
            shiftLines(in: sel, outdent: false); return
        }
        guard insertsSpacesForTab else { super.insertTab(sender); return }
        let lineStart = lineIndex.lineStarts[lineIndex.line(at: min(sel.location, ns.length))]
        var column = 0
        for k in lineStart..<sel.location { column += ns.character(at: k) == 9 ? tabWidth - column % tabWidth : 1 }
        let count = tabWidth - column % tabWidth
        insertText(String(repeating: " ", count: count), replacementRange: sel)
    }

    /// Shift-Tab outdents the selected lines.
    override func insertBacktab(_ sender: Any?) {
        guard isEditable else { super.insertBacktab(sender); return }
        shiftLines(in: selectedRange(), outdent: true)
    }

    /// Indents or outdents every line touched by `sel` by one tab stop, as one undo step.
    func shiftLines(in sel: NSRange, outdent: Bool) {
        guard let storage = textStorage else { return }
        let ns = storage.string as NSString
        let first = lineIndex.line(at: sel.location)
        var last = lineIndex.line(at: NSMaxRange(sel))
        if last > first && sel.length > 0 && lineIndex.lineStarts[last] == NSMaxRange(sel) { last -= 1 }
        let start = lineIndex.lineStarts[first]
        let block = NSRange(location: start, length: NSMaxRange(lineIndex.range(ofLine: last)) - start)
        let unit = insertsSpacesForTab ? String(repeating: " ", count: tabWidth) : "\t"
        var lines = ns.substring(with: block).components(separatedBy: "\n")
        for k in lines.indices {
            if outdent {
                var line = lines[k]
                if line.hasPrefix("\t") { line.removeFirst() }
                else {
                    var n = 0
                    while n < tabWidth, line.hasPrefix(" ") { line.removeFirst(); n += 1 }
                }
                lines[k] = line
            } else if !lines[k].trimmingCharacters(in: .whitespaces).isEmpty {
                lines[k] = unit + lines[k]
            }
        }
        let replacement = lines.joined(separator: "\n")
        guard replacement != ns.substring(with: block) else { return }
        if shouldChangeText(in: block, replacementString: replacement) {
            storage.replaceCharacters(in: block, with: replacement)
            didChangeText()
            undoManager?.setActionName(outdent ? "Shift Left" : "Shift Right")
            setSelectedRange(NSRange(location: block.location, length: (replacement as NSString).length))
        }
    }
}
