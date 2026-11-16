import XCTest
import AideCore
@testable import AideMarkdown

@MainActor
final class LinkAndFormattingTests: XCTestCase {
    func testLocalFileLinksPostOpenNotification() {
        let url = URL(fileURLWithPath: "/tmp/docs/other.md")
        let expectation = expectation(forNotification: .aideOpenURL, object: nil) { note in
            (note.object as? URL) == url
        }
        MarkdownLinkRouter.open(url, currentPage: URL(fileURLWithPath: "/tmp/preview.html"))
        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(Notification.Name.aideOpenURL.rawValue, "AideOpenURL")
    }

    func testFormattingMetadata() {
        for f in MarkdownFormatting.allCases {
            XCTAssertFalse(f.title.isEmpty)
            XCTAssertFalse(f.systemImage.isEmpty)
        }
        let shortcuts = MarkdownFormatting.allCases.compactMap { $0.keyboardShortcut }
        let keys = shortcuts.map { "\($0.key.character)-\($0.modifiers.rawValue)" }
        XCTAssertEqual(Set(keys).count, keys.count, "shortcuts must be unique")
        XCTAssertTrue(MarkdownFormatting.looksLikeURL("https://x.y"))
        XCTAssertFalse(MarkdownFormatting.looksLikeURL("hello"))
        // The table template must render as a table.
        XCTAssertTrue(MarkdownRenderer.shared.renderFragment(MarkdownFormatting.tableTemplate).contains("<table"))
    }
}
