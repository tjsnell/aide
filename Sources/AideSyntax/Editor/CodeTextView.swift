import AppKit
import SwiftUI
import AideCore

/// Syntax-highlighted text view with an optional line-number gutter.
///
/// - Highlighting is debounced after edits; small documents are tokenized on the main
///   thread, large ones (> 200 KB) in the background, so typing is never blocked. Colors are
///   applied as layout-manager temporary attributes (no re-layout); only bold/italic kinds
///   (markdown headings/emphasis) touch the text storage.
/// - Re-themes automatically when the effective appearance changes.
/// - The text binding is two-way but never echoes: the view only replaces its text when the
///   binding changes to something other than what the view itself last published.
/// - Font, size and tab width follow `EditorFont` / `SettingsKey` (live), unless overridden.
public struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: Language
    var isEditable: Bool
    var showLineNumbers: Bool
    var wrapLines: Bool
    var controller: CodeEditorController?
    /// Per-line background highlights, 1-based line -> color (used for diff/blame marking).
    var lineHighlights: [Int: NSColor]
    var fontSize: CGFloat?
    var tabWidth: Int?
    var highlightCurrentLine: Bool

    /// - Parameters:
    ///   - fontSize: overrides `SettingsKey.editorFontSize`.
    ///   - tabWidth: overrides `SettingsKey.tabWidth`.
    ///   - highlightCurrentLine: draws the caret line background.
    public init(text: Binding<String>, language: Language, isEditable: Bool = true,
                showLineNumbers: Bool = true, wrapLines: Bool = false,
                controller: CodeEditorController? = nil, lineHighlights: [Int: NSColor] = [:],
                fontSize: CGFloat? = nil, tabWidth: Int? = nil, highlightCurrentLine: Bool = true) {
        self._text = text; self.language = language; self.isEditable = isEditable
        self.showLineNumbers = showLineNumbers; self.wrapLines = wrapLines
        self.controller = controller; self.lineHighlights = lineHighlights
        self.fontSize = fontSize; self.tabWidth = tabWidth; self.highlightCurrentLine = highlightCurrentLine
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 4
        layoutManager.addTextContainer(container)

        let textView = CodeNSTextView(frame: .zero, textContainer: container)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.inlinePredictionType = .no
        textView.isSelectable = true
        textView.isEditable = isEditable
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 2, height: 6)
        textView.delegate = coordinator

        let scrollView = NSScrollView()
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true

        let ruler = LineNumberRulerView(textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = showLineNumbers

        textView.attachStorageDelegate()
        coordinator.attach(textView: textView, scrollView: scrollView, ruler: ruler)
        coordinator.applyFontAndTabs(force: true)
        coordinator.applyTheme()
        coordinator.applyWrap(wrapLines)
        coordinator.setTextFromBinding(text, initial: true)
        textView.lineHighlights = lineHighlights
        textView.highlightsCurrentLine = highlightCurrentLine
        controller?.attach(textView)
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }

        if text != coordinator.lastSyncedText {
            coordinator.setTextFromBinding(text, initial: false)
        }
        if language != coordinator.language {
            coordinator.language = language
            coordinator.rehighlight(immediately: true)
        }
        if textView.isEditable != isEditable { textView.isEditable = isEditable }
        if scrollView.rulersVisible != showLineNumbers { scrollView.rulersVisible = showLineNumbers }
        if coordinator.wrapLines != wrapLines { coordinator.applyWrap(wrapLines) }
        textView.lineHighlights = lineHighlights
        if textView.highlightsCurrentLine != highlightCurrentLine {
            textView.highlightsCurrentLine = highlightCurrentLine
            textView.needsDisplay = true
        }
        coordinator.applyFontAndTabs(force: false)
        controller?.attach(textView)
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    // MARK: - Coordinator

    /// Bridges NSTextView events to SwiftUI and owns highlighting state.
    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        var language: Language
        weak var textView: CodeNSTextView?
        weak var scrollView: NSScrollView?
        weak var ruler: LineNumberRulerView?

        /// The text this view last published to (or accepted from) the binding.
        var lastSyncedText: String = ""
        private(set) var wrapLines = false

        private var theme: SyntaxTheme = .light
        private var font: NSFont = EditorFont.font()
        private var fontVariants: FontVariants?
        private var tabWidth = 4
        private var isApplyingExternalText = false
        private var appliedFontTraits = false

        private var editGeneration = 0
        private var cachedTokens: [SyntaxToken] = []
        private var highlightWork: DispatchWorkItem?
        private var bindingWork: DispatchWorkItem?
        private var observers: [NSObjectProtocol] = []

        /// Documents above this size (UTF-16 units) tokenize off the main thread and
        /// publish binding updates with a debounce.
        static let largeDocumentThreshold = 200_000

        init(parent: CodeTextView) {
            self.parent = parent
            self.language = parent.language
        }

        func attach(textView: CodeNSTextView, scrollView: NSScrollView, ruler: LineNumberRulerView) {
            self.textView = textView
            self.scrollView = scrollView
            self.ruler = ruler
            textView.onAppearanceChange = { [weak self] in self?.applyTheme() }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification,
                                                object: scrollView.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.parent.controller?.noteScroll()
                    self?.ruler?.needsDisplay = true
                }
            })
            observers.append(center.addObserver(forName: UserDefaults.didChangeNotification,
                                                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyFontAndTabs(force: false) }
            })
        }

        func teardown() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            highlightWork?.cancel()
            flushBinding()
        }

        // MARK: Text sync

        /// Replaces the view's text with a value coming from the binding.
        func setTextFromBinding(_ newText: String, initial: Bool) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            bindingWork?.cancel(); bindingWork = nil
            lastSyncedText = newText
            if tv.string == newText { return }

            isApplyingExternalText = true
            defer { isApplyingExternalText = false }
            let oldSelection = tv.selectedRange()
            let oldOrigin = scrollView?.contentView.bounds.origin

            if !initial && tv.isEditable && tv.window != nil,
               tv.shouldChangeText(in: NSRange(location: 0, length: storage.length), replacementString: newText) {
                // Undoable replacement (e.g. revert / reload from disk).
                storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: newText)
                tv.didChangeText()
            } else {
                tv.string = newText
                if initial { tv.undoManager?.removeAllActions(withTarget: storage) }
            }
            applyBaseAttributes()

            let length = storage.length
            let loc = min(oldSelection.location, length)
            tv.setSelectedRange(NSRange(location: loc, length: min(oldSelection.length, length - loc)))
            if !initial, let oldOrigin { scrollView?.contentView.scroll(to: oldOrigin); scrollView?.reflectScrolledClipView(scrollView!.contentView) }
            ruler?.updateThickness()
            ruler?.needsDisplay = true
            rehighlight(immediately: true)
        }

        public func textDidChange(_ notification: Notification) {
            editGeneration += 1
            rehighlight(immediately: false)
            parent.controller?.noteSelection()
            guard !isApplyingExternalText, let tv = textView else { return }
            if (tv.string as NSString).length > Self.largeDocumentThreshold {
                bindingWork?.cancel()
                let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.flushBinding() } }
                bindingWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            } else {
                pushBinding()
            }
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            parent.controller?.noteSelection()
        }

        private func pushBinding() {
            guard let tv = textView else { return }
            let s = tv.string
            lastSyncedText = s
            if parent.text != s { parent.text = s }
        }

        private func flushBinding() {
            guard bindingWork != nil else { return }
            bindingWork?.cancel(); bindingWork = nil
            pushBinding()
        }

        // MARK: Appearance

        func applyTheme() {
            guard let tv = textView else { return }
            theme = SyntaxTheme.current(for: tv.effectiveAppearance)
            tv.theme = theme
            tv.backgroundColor = theme.background
            tv.drawsBackground = true
            tv.insertionPointColor = theme.foreground
            tv.textColor = theme.foreground
            tv.selectedTextAttributes = [.backgroundColor: theme.selection]
            scrollView?.backgroundColor = theme.background
            ruler?.theme = theme
            applyBaseAttributes()
            applyTokens(cachedTokens)
        }

        func applyFontAndTabs(force: Bool) {
            guard let tv = textView else { return }
            let newFont = EditorFont.font(size: parent.fontSize)
            let newTab = parent.tabWidth ?? EditorFont.tabWidth
            guard force || newFont != font || newTab != tabWidth else { return }
            font = newFont
            tabWidth = newTab
            fontVariants = FontVariants(base: newFont)
            tv.tabWidth = newTab
            tv.font = newFont
            applyBaseAttributes()
            ruler?.invalidateMetrics()
            if !force { applyTokens(cachedTokens) }
        }

        private var paragraphStyle: NSParagraphStyle {
            let ps = NSMutableParagraphStyle()
            let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
            ps.tabStops = []
            ps.defaultTabInterval = spaceWidth * CGFloat(tabWidth)
            return ps
        }

        /// Font, paragraph style and base color for the whole document and for typing.
        private func applyBaseAttributes() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let ps = paragraphStyle
            tv.defaultParagraphStyle = ps
            tv.typingAttributes = [.font: font, .foregroundColor: theme.foreground, .paragraphStyle: ps]
            let full = NSRange(location: 0, length: storage.length)
            guard full.length > 0 else { return }
            storage.beginEditing()
            storage.addAttributes([.font: font, .foregroundColor: theme.foreground, .paragraphStyle: ps], range: full)
            storage.endEditing()
            appliedFontTraits = false
        }

        func applyWrap(_ wrap: Bool) {
            wrapLines = wrap
            guard let tv = textView, let sv = scrollView, let tc = tv.textContainer else { return }
            if wrap {
                sv.hasHorizontalScroller = false
                tv.isHorizontallyResizable = false
                tv.autoresizingMask = [.width]
                tc.widthTracksTextView = true
                let width = sv.contentSize.width
                tc.containerSize = NSSize(width: max(width - tv.textContainerInset.width * 2, 0), height: CGFloat.greatestFiniteMagnitude)
                tv.setFrameSize(NSSize(width: width, height: tv.frame.height))
            } else {
                sv.hasHorizontalScroller = true
                tc.widthTracksTextView = false
                tc.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                tv.isHorizontallyResizable = true
                tv.autoresizingMask = [.width, .height]
            }
            tv.sizeToFit()
            tv.needsDisplay = true
        }

        // MARK: Highlighting

        /// Schedules (or runs) a re-highlight of the whole document.
        func rehighlight(immediately: Bool) {
            highlightWork?.cancel()
            guard let tv = textView else { return }
            let length = (tv.string as NSString).length
            let large = length > Self.largeDocumentThreshold
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.performHighlight() } }
            highlightWork = work
            if immediately && !large {
                performHighlight()
            } else {
                let delay: TimeInterval = immediately ? 0 : (large ? 0.3 : (length > 50_000 ? 0.12 : 0.05))
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }

        private func performHighlight() {
            highlightWork = nil
            guard let tv = textView, let storage = tv.textStorage else { return }
            if tv.hasMarkedText() { rehighlight(immediately: false); return }   // IME composition in progress
            let language = self.language
            let generation = editGeneration
            if storage.length <= Self.largeDocumentThreshold {
                applyTokens(SyntaxHighlighter.shared.tokens(in: storage.string as NSString, language: language))
                return
            }
            // An immutable copy, safe to read from another thread.
            let snapshot = ImmutableText((storage.string as NSString).copy() as! NSString)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let tokens = SyntaxHighlighter.shared.tokens(in: snapshot.value, language: language)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.editGeneration == generation, self.language == language else { return }
                        self.applyTokens(tokens)
                    }
                }
            }
        }

        private func applyTokens(_ tokens: [SyntaxToken]) {
            cachedTokens = tokens
            guard let tv = textView, let lm = tv.layoutManager, let storage = tv.textStorage else { return }
            let length = storage.length
            let full = NSRange(location: 0, length: length)
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            guard length > 0 else { return }

            let theme = self.theme
            var colorCache: [TokenKind: NSColor?] = [:]
            var traitTokens: [SyntaxToken] = []
            for t in tokens {
                guard t.location + t.length <= length else { break }
                let color: NSColor?
                if let cached = colorCache[t.kind] { color = cached } else {
                    let c = theme.color(for: t.kind)
                    color = c == theme.foreground ? nil : c
                    colorCache[t.kind] = color
                }
                if let color { lm.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: t.nsRange) }
                if theme.boldKinds.contains(t.kind) || theme.italicKinds.contains(t.kind) { traitTokens.append(t) }
            }

            // Bold/italic need real font attributes (layout-affecting); only touch storage when needed.
            if !traitTokens.isEmpty || appliedFontTraits, let variants = fontVariants {
                storage.beginEditing()
                if appliedFontTraits { storage.addAttribute(.font, value: font, range: full) }
                for t in traitTokens {
                    if let f = variants.font(for: t.kind, theme: theme) {
                        storage.addAttribute(.font, value: f, range: t.nsRange)
                    }
                }
                storage.endEditing()
                appliedFontTraits = !traitTokens.isEmpty
            }
        }
    }
}

/// Immutable NSString snapshot handed to a background tokenizer.
private struct ImmutableText: @unchecked Sendable {
    let value: NSString
    init(_ value: NSString) { self.value = value }
}
