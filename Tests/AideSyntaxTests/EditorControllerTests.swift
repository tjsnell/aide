import XCTest
import AppKit
import AideCore
@testable import AideSyntax

@MainActor
final class EditorControllerTests: XCTestCase {
    private func makeEditor(_ text: String, selection: NSRange) -> (CodeEditorController, CodeNSTextView) {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        lm.addTextContainer(tc)
        let tv = CodeNSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 400), textContainer: tc)
        tv.attachStorageDelegate()
        tv.string = text
        tv.setSelectedRange(selection)
        let c = CodeEditorController()
        c.attach(tv)
        return (c, tv)
    }

    func testWrapSelectionWrapsAndUnwraps() {
        let (c, tv) = makeEditor("hello world", selection: NSRange(location: 6, length: 5))
        c.wrapSelection(prefix: "**", suffix: "**")
        XCTAssertEqual(tv.string, "hello **world**")
        XCTAssertEqual(c.selectedText, "world")
        c.wrapSelection(prefix: "**", suffix: "**")   // toggles off (markers outside selection)
        XCTAssertEqual(tv.string, "hello world")
        XCTAssertEqual(c.selectedText, "world")
    }

    func testWrapEmptySelectionPlacesCaretBetween() {
        let (c, tv) = makeEditor("ab", selection: NSRange(location: 1, length: 0))
        c.wrapSelection(prefix: "`", suffix: "`")
        XCTAssertEqual(tv.string, "a``b")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 2, length: 0))
    }

    func testToggleLinePrefixAcrossLines() {
        let (c, tv) = makeEditor("one\n  two\n\nthree", selection: NSRange(location: 0, length: 15))
        c.toggleLinePrefix("- ")
        XCTAssertEqual(tv.string, "- one\n  - two\n\n- three")
        tv.setSelectedRange(NSRange(location: 0, length: (tv.string as NSString).length))
        c.toggleLinePrefix("- ")
        XCTAssertEqual(tv.string, "one\n  two\n\nthree")
    }

    func testToggleLinePrefixSingleLineKeepsCaret() {
        let (c, tv) = makeEditor("title\nbody", selection: NSRange(location: 2, length: 0))
        c.toggleLinePrefix("# ")
        XCTAssertEqual(tv.string, "# title\nbody")
        XCTAssertEqual(tv.selectedRange().location, 4)
        c.toggleLinePrefix("# ")
        XCTAssertEqual(tv.string, "title\nbody")
        XCTAssertEqual(tv.selectedRange().location, 2)
    }

    func testInsertAndSelectedText() {
        let (c, tv) = makeEditor("abc", selection: NSRange(location: 1, length: 1))
        XCTAssertEqual(c.selectedText, "b")
        c.insert("XY")
        XCTAssertEqual(tv.string, "aXYc")
        XCTAssertEqual(c.lineCount, 1)
    }

    func testAutoIndentAndSoftTabs() {
        let (_, tv) = makeEditor("    foo", selection: NSRange(location: 7, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "    foo\n    ")
        tv.tabWidth = 4
        tv.insertTab(nil)
        XCTAssertEqual(tv.string, "    foo\n        ")
        tv.setSelectedRange(NSRange(location: 0, length: (tv.string as NSString).length))
        tv.insertBacktab(nil)
        XCTAssertEqual(tv.string, "foo\n    ")
    }

    func testLineIndexTracksEdits() {
        let (_, tv) = makeEditor("a\nb", selection: NSRange(location: 3, length: 0))
        XCTAssertEqual(tv.lineIndex.lineCount, 2)
        tv.insertText("\nc\nd", replacementRange: tv.selectedRange())
        XCTAssertEqual(tv.lineIndex.lineCount, 4)
    }
}
