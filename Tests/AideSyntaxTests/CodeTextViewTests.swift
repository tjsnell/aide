import XCTest
import AppKit
import SwiftUI
import AideCore
@testable import AideSyntax

/// Hosts the real `CodeTextView` in a window to exercise the NSViewRepresentable lifecycle.
@MainActor
final class CodeTextViewTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    private struct Host: View {
        @ObservedObject var model: Model
        let language: Language
        let controller: CodeEditorController
        var wrap = false
        var body: some View {
            CodeTextView(text: $model.text, language: language, showLineNumbers: true,
                         wrapLines: wrap, controller: controller, lineHighlights: [2: .systemGreen])
                .frame(width: 600, height: 400)
        }
    }

    private func host(_ model: Model, _ language: Language, _ controller: CodeEditorController) -> (NSWindow, NSHostingView<Host>) {
        let view = NSHostingView(rootView: Host(model: model, language: language, controller: controller))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    private func spin(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testDisplaysTextHighlightsAndSyncsBinding() throws {
        let model = Model("let x = 1\nfunc f() {}\n")
        let controller = CodeEditorController()
        let (window, _) = host(model, .swift, controller)
        defer { window.close() }
        spin()

        let tv = try XCTUnwrap(controller.textView as? CodeNSTextView)
        XCTAssertEqual(tv.string, model.text)
        XCTAssertEqual(tv.lineHighlights[2], .systemGreen)
        XCTAssertNotNil(tv.enclosingScrollView?.verticalRulerView as? LineNumberRulerView)
        XCTAssertFalse(tv.isAutomaticQuoteSubstitutionEnabled)

        // Keyword colored via temporary attributes.
        let color = tv.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, SyntaxTheme.current(for: tv.effectiveAppearance).color(for: .keyword))

        // User edit -> binding.
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.insertText("// hi\n", replacementRange: tv.selectedRange())
        XCTAssertEqual(model.text, "// hi\nlet x = 1\nfunc f() {}\n")
        spin()
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 6, length: 0), "binding echo must not move the caret")
        XCTAssertEqual(controller.cursorLine, 2)

        // External change -> view.
        model.text = "SELECT 1"
        spin()
        XCTAssertEqual(tv.string, "SELECT 1")

        controller.scrollTo(line: 1, select: true)
        XCTAssertEqual(controller.selectedText, "SELECT 1")
    }

    func testLargeDocumentDoesNotBlock() throws {
        let line = "let value = compute(\"string\", 0x1F) // comment\n"
        let model = Model(String(repeating: line, count: 6_000))   // ~300 KB: background path
        let controller = CodeEditorController()
        let (window, _) = host(model, .swift, controller)
        defer { window.close() }
        let tv = try XCTUnwrap(controller.textView as? CodeNSTextView)
        let start = Date()
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.insertText("x", replacementRange: tv.selectedRange())
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        spin(2.0)
        XCTAssertEqual(model.text.count, line.count * 6_000 + 1, "debounced binding flushed")
        let color = tv.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 22, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(color, "highlighting applied in the background")
        XCTAssertEqual(tv.lineIndex.lineCount, 6_001)
    }
}
