import XCTest
@testable import AideCore

final class ImagePasteTests: XCTestCase {
    func testScreenshotIsImagePaste() {
        XCTAssertTrue(ImagePaste.isImagePaste(hasImage: true, hasFile: false, text: nil))
        XCTAssertTrue(ImagePaste.isImagePaste(hasImage: true, hasFile: false, text: "  \n"))
    }

    func testBrowserImageWithItsAddressIsImagePaste() {
        XCTAssertTrue(ImagePaste.isImagePaste(hasImage: true, hasFile: false, text: "https://example.com/a.png"))
    }

    func testTextOrFileWins() {
        XCTAssertFalse(ImagePaste.isImagePaste(hasImage: true, hasFile: false, text: "Quarterly totals"))
        XCTAssertFalse(ImagePaste.isImagePaste(hasImage: true, hasFile: true, text: nil))
        XCTAssertFalse(ImagePaste.isImagePaste(hasImage: false, hasFile: false, text: nil))
        XCTAssertFalse(ImagePaste.isImagePaste(hasImage: true, hasFile: false, text: "see https://example.com/a.png"))
    }

    func testFileNameSkipsTakenNames() {
        XCTAssertEqual(ImagePaste.fileName(forDocument: "notes.md", existing: []), "notes-1.png")
        XCTAssertEqual(ImagePaste.fileName(forDocument: "notes.md", existing: ["Notes-1.PNG", "notes-2.png", "other.png"]),
                       "notes-3.png")
        XCTAssertEqual(ImagePaste.fileName(forDocument: nil, existing: []), "image-1.png")
        XCTAssertEqual(ImagePaste.fileName(forDocument: "my.plan.v2.md", existing: []), "my.plan.v2-1.png")
    }

    func testRelativePath() {
        XCTAssertEqual(ImagePaste.relativePath(to: "/a/b/pic.png", from: "/a/b"), "pic.png")
        XCTAssertEqual(ImagePaste.relativePath(to: "/a/b/img/pic.png", from: "/a/b/"), "img/pic.png")
        XCTAssertEqual(ImagePaste.relativePath(to: "/a/pics/pic.png", from: "/a/b/c"), "../../pics/pic.png")
        XCTAssertEqual(ImagePaste.relativePath(to: "/x/pic.png", from: "/a/b"), "../../x/pic.png")
    }

    func testDestinationEncodesWhatWouldBreakTheLink() {
        XCTAssertEqual(ImagePaste.destination(forPath: "notes-1.png"), "notes-1.png")
        XCTAssertEqual(ImagePaste.destination(forPath: "/Users/me/My Pics/shot (1).png"),
                       "/Users/me/My%20Pics/shot%20%281%29.png")
        XCTAssertEqual(ImagePaste.destination(forPath: "50%.png"), "50%25.png")
        XCTAssertEqual(ImagePaste.destination(forPath: "../img/a.png"), "../img/a.png")
    }

    func testMarkdown() {
        XCTAssertEqual(ImagePaste.markdown(destination: "notes-1.png"), "![](notes-1.png)")
    }

    func testRelinking() {
        let text = "Intro\n![](/tmp/pics/a.png)\n![x](/tmp/pics/a.png.bak)\n[link](/tmp/pics/a.png)\n"
        let out = ImagePaste.relinking(text, ["/tmp/pics/a.png": "pics/a.png"])
        XCTAssertEqual(out, "Intro\n![](pics/a.png)\n![x](/tmp/pics/a.png.bak)\n[link](pics/a.png)\n")
        XCTAssertEqual(ImagePaste.relinking(text, [:]), text)
    }
}
