import XCTest
@testable import AideCore

final class RichTextFormatTests: XCTestCase {
    func testWordFilesAreRichText() {
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/Report.DOCX")).kind, .richText)
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/old.doc")).kind, .richText)
        XCTAssertEqual(RichTextFormat(url: URL(fileURLWithPath: "/tmp/a.docx")), .docx)
    }

    func testOtherFilesAreUnchanged() {
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/notes.md")).kind, .markdown)
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/main.swift")).kind, .source)
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/docs")).kind, .source)
        XCTAssertNil(RichTextFormat(url: URL(fileURLWithPath: "/tmp/a.docm")))
    }
}
