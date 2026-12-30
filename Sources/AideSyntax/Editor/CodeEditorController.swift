import AppKit
import SwiftUI
import AideCore

/// Where `CodeEditorController.scrollTo(line:select:position:)` places the line.
public enum CodeScrollPosition: Sendable {
    /// Line at the top of the viewport (used for scroll sync).
    case top
    /// Line vertically centred (go-to-line).
    case center
    /// Scroll only as far as needed to make the line visible.
    case visible
}

/// Imperative handle to a `CodeTextView`: formatting commands, scrolling, selection.
///
/// Pass one to `CodeTextView(controller:)`; the view attaches its `NSTextView`. Published
/// position properties are updated (throttled to ~20 Hz) as the user scrolls and moves
/// the caret, and only change when their value actually changes. All editing commands
/// go through the text view so they are undoable and update the text binding.
@MainActor
public final class CodeEditorController: ObservableObject {
    public init() {}

    /// 1-based first visible line; updated as the user scrolls.
    @Published public var topVisibleLine: Int = 1
    /// 1-based cursor line/column. The column counts UTF-16 units from the line start.
    @Published public var cursorLine: Int = 1
    @Published public var cursorColumn: Int = 1

    public weak var textView: NSTextView?

    /// Set to take pasted pictures (as PNG data) instead of leaving Paste as text only.
    public var imagePasteHandler: ((Data) -> Void)? {
        didSet { (textView as? CodeNSTextView)?.imagePasteHandler = imagePasteHandler }
    }

    /// True while the controller itself is scrolling (e.g. scroll-sync from a preview),
    /// so observers of `topVisibleLine` can avoid feedback loops.
    public private(set) var isProgrammaticScroll = false

    private var scrollUpdatePending = false
    private var selectionUpdatePending = false
    private static let throttleInterval: TimeInterval = 0.05

    // MARK: - Queries

    /// Number of lines in the document (a trailing newline counts as an extra empty line).
    public var lineCount: Int { lineIndex()?.lineCount ?? 0 }

    /// The selected text ("" when the selection is empty or no view is attached).
    public var selectedText: String {
        guard let tv = textView else { return "" }
        let r = tv.selectedRange()
        guard r.length > 0, NSMaxRange(r) <= (tv.string as NSString).length else { return "" }
        return (tv.string as NSString).substring(with: r)
    }

    // MARK: - Scrolling

    /// Scrolls so 1-based `line` (clamped) is shown per `position` (`.top` by default, which
    /// suits preview scroll sync; use `.center` for go-to-line). With `select`, the line's
    /// text is selected and the view focused; otherwise the selection is left unchanged.
    public func scrollTo(line: Int, select: Bool = false, position: CodeScrollPosition = .top) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer,
              let index = lineIndex() else { return }
        let l = max(0, min(line - 1, index.lineCount - 1))
        let range = index.range(ofLine: l)
        let length = (tv.string as NSString).length

        var lineRect: NSRect
        if range.location >= length {
            lm.ensureLayout(for: tc)
            lineRect = lm.extraLineFragmentRect
            if lineRect.isEmpty { lineRect = NSRect(x: 0, y: tv.bounds.maxY, width: 1, height: 1) }
        } else {
            let glyph = lm.glyphIndexForCharacter(at: range.location)
            lineRect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        lineRect = lineRect.offsetBy(dx: tv.textContainerOrigin.x, dy: tv.textContainerOrigin.y)

        isProgrammaticScroll = true
        defer {
            DispatchQueue.main.async { [weak self] in self?.isProgrammaticScroll = false }
        }
        let visible = tv.visibleRect
        switch position {
        case .top:
            tv.scroll(NSPoint(x: visible.minX, y: lineRect.minY))
        case .center:
            tv.scroll(NSPoint(x: visible.minX, y: max(0, lineRect.midY - visible.height / 2)))
        case .visible:
            tv.scrollToVisible(lineRect)
        }
        if select {
            tv.setSelectedRange(range)
            tv.window?.makeFirstResponder(tv)
        }
        noteScroll()
    }

    // MARK: - Editing commands

    /// Wraps the selection in `prefix`/`suffix` (or inserts both with the caret between).
    /// If the selection is already wrapped — inside or just outside — the markers are removed,
    /// so e.g. repeated ⌘B toggles `**bold**`.
    public func wrapSelection(prefix: String, suffix: String) {
        guard let tv = textView, tv.isEditable else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let p = (prefix as NSString).length, s = (suffix as NSString).length
        let selected = ns.substring(with: sel)

        // Already wrapped inside the selection: unwrap.
        if sel.length >= p + s, selected.hasPrefix(prefix), selected.hasSuffix(suffix), p + s > 0 {
            let inner = (selected as NSString).substring(with: NSRange(location: p, length: sel.length - p - s))
            replace(sel, with: inner, select: NSRange(location: sel.location, length: (inner as NSString).length), action: "Unwrap")
            return
        }
        // Markers just outside the selection: unwrap.
        if sel.location >= p, NSMaxRange(sel) + s <= ns.length,
           ns.substring(with: NSRange(location: sel.location - p, length: p)) == prefix,
           ns.substring(with: NSRange(location: NSMaxRange(sel), length: s)) == suffix, p + s > 0 {
            let outer = NSRange(location: sel.location - p, length: sel.length + p + s)
            replace(outer, with: selected, select: NSRange(location: outer.location, length: sel.length), action: "Unwrap")
            return
        }
        let replacement = prefix + selected + suffix
        let newSel = NSRange(location: sel.location + p, length: sel.length)
        replace(sel, with: replacement, select: newSel, action: "Wrap")
    }

    /// Toggles `prefix` at the start of each selected line (after its indentation), e.g.
    /// `"- "`, `"> "`, `"# "`, `"// "`. If every non-blank line already has it, it is removed
    /// from all of them; otherwise it is added to those that lack it.
    public func toggleLinePrefix(_ prefix: String) {
        guard let tv = textView, tv.isEditable, let index = lineIndex(), !prefix.isEmpty else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let first = index.line(at: sel.location)
        var last = index.line(at: NSMaxRange(sel))
        if last > first, sel.length > 0, index.lineStarts[last] == NSMaxRange(sel) { last -= 1 }

        var lines: [String] = []
        for l in first...last { lines.append(ns.substring(with: index.range(ofLine: l))) }
        func split(_ line: String) -> (indent: Substring, rest: Substring) {
            let i = line.firstIndex(where: { $0 != " " && $0 != "\t" }) ?? line.endIndex
            return (line[..<i], line[i...])
        }
        let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
        let allHave = !nonBlank.isEmpty && nonBlank.allSatisfy {
            let rest = split($0).rest
            return rest.hasPrefix(prefix) || (!trimmedPrefix.isEmpty && rest == trimmedPrefix[...])
        }
        let singleEmptyLine = lines.count == 1 && nonBlank.isEmpty

        var newLines: [String] = []
        for line in lines {
            let (indent, rest) = split(line)
            if allHave {
                if rest.hasPrefix(prefix) { newLines.append(String(indent) + rest.dropFirst(prefix.count)) }
                else if rest == trimmedPrefix[...] { newLines.append(String(indent)) }
                else { newLines.append(line) }
            } else if rest.isEmpty && !singleEmptyLine {
                newLines.append(line)
            } else if rest.hasPrefix(prefix) {
                newLines.append(line)
            } else {
                newLines.append(String(indent) + prefix + rest)
            }
        }

        let blockStart = index.lineStarts[first]
        let blockEnd = NSMaxRange(index.range(ofLine: last))
        let block = NSRange(location: blockStart, length: blockEnd - blockStart)
        // Preserve the original line terminators between lines.
        var replacement = ""
        for (k, l) in (first...last).enumerated() {
            replacement += newLines[k]
            if l < last {
                let full = index.range(ofLine: l, includingTerminator: true)
                let content = index.range(ofLine: l)
                replacement += ns.substring(with: NSRange(location: NSMaxRange(content), length: NSMaxRange(full) - NSMaxRange(content)))
            }
        }
        let delta = (replacement as NSString).length - block.length
        let newSel: NSRange
        if sel.length == 0 && first == last {
            let lineDelta = (newLines[0] as NSString).length - (lines[0] as NSString).length
            newSel = NSRange(location: max(blockStart, sel.location + lineDelta), length: 0)
        } else {
            newSel = NSRange(location: blockStart, length: block.length + delta)
        }
        replace(block, with: replacement, select: newSel, action: "Toggle Prefix")
    }

    /// Inserts `text` at the caret, replacing the selection.
    public func insert(_ text: String) {
        guard let tv = textView, tv.isEditable else { return }
        tv.insertText(text, replacementRange: tv.selectedRange())
    }

    /// Shows the find bar (focusing its search field).
    public func showFindBar() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        tv.performTextFinderAction(item)
    }

    // MARK: - Internal hooks (called by CodeTextView)

    func attach(_ tv: NSTextView) {
        if textView !== tv {
            textView = tv
            (tv as? CodeNSTextView)?.imagePasteHandler = imagePasteHandler
            noteScroll(); noteSelection()
        }
    }

    func noteScroll() {
        guard !scrollUpdatePending else { return }
        scrollUpdatePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.throttleInterval) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scrollUpdatePending = false
                self.updateTopVisibleLine()
            }
        }
    }

    func noteSelection() {
        guard !selectionUpdatePending else { return }
        selectionUpdatePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.throttleInterval) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.selectionUpdatePending = false
                self.updateCursor()
            }
        }
    }

    private func updateTopVisibleLine() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, let index = lineIndex() else { return }
        let visible = tv.visibleRect
        let point = NSPoint(x: 0, y: max(0, visible.minY - tv.textContainerOrigin.y + 1))
        let length = (tv.string as NSString).length
        var line = 1
        if length > 0 {
            let glyph = lm.glyphIndex(for: point, in: tc)
            let char = lm.characterIndexForGlyph(at: glyph)
            line = index.line(at: char) + 1
        }
        if line != topVisibleLine { topVisibleLine = line }
    }

    private func updateCursor() {
        guard let tv = textView, let index = lineIndex() else { return }
        let loc = min(tv.selectedRange().location, index.length)
        let l = index.line(at: loc)
        let line = l + 1
        let column = loc - index.lineStarts[l] + 1
        if line != cursorLine { cursorLine = line }
        if column != cursorColumn { cursorColumn = column }
    }

    private func lineIndex() -> LineIndex? {
        guard let tv = textView else { return nil }
        if let code = tv as? CodeNSTextView { return code.lineIndex }
        return LineIndex(tv.string as NSString)
    }

    /// Replaces `range` through the text view's undo-aware editing path.
    private func replace(_ range: NSRange, with string: String, select: NSRange, action: String) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        guard tv.shouldChangeText(in: range, replacementString: string) else { return }
        storage.replaceCharacters(in: range, with: string)
        tv.didChangeText()
        tv.undoManager?.setActionName(action)
        let length = storage.length
        let loc = min(select.location, length)
        tv.setSelectedRange(NSRange(location: loc, length: min(select.length, length - loc)))
        tv.scrollRangeToVisible(tv.selectedRange())
    }
}
