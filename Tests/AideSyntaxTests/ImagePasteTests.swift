import XCTest
import AppKit
@testable import AideSyntax

@MainActor
final class ImagePasteboardTests: XCTestCase {
    private func pasteboard() -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("aide-test-\(UUID().uuidString)"))
        pb.clearContents()
        addTeardownBlock { pb.releaseGlobally() }
        return pb
    }

    private func bitmap() -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.setColor(.red, atX: 1, y: 1)
        return rep
    }

    private func isPNG(_ data: Data?) -> Bool { data?.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) }

    func testPNGIsPassedThrough() throws {
        let png = try XCTUnwrap(bitmap().representation(using: .png, properties: [:]))
        let pb = pasteboard()
        pb.setData(png, forType: .png)
        XCTAssertEqual(CodeNSTextView.pastedImage(from: pb), png)
    }

    func testTIFFBecomesPNG() throws {
        let pb = pasteboard()
        pb.setData(try XCTUnwrap(bitmap().tiffRepresentation), forType: .tiff)
        let data = CodeNSTextView.pastedImage(from: pb)
        XCTAssertTrue(isPNG(data))
        XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(data))?.pixelsWide, 4)
    }

    func testTextWinsOverItsPicture() throws {
        let pb = pasteboard()
        pb.declareTypes([.string, .tiff], owner: nil)
        pb.setString("Quarterly totals", forType: .string)
        pb.setData(try XCTUnwrap(bitmap().tiffRepresentation), forType: .tiff)
        XCTAssertNil(CodeNSTextView.pastedImage(from: pb))
    }

    func testCopiedFileIsNotAPicture() throws {
        let pb = pasteboard()
        pb.writeObjects([URL(fileURLWithPath: "/tmp/photo.png") as NSURL])
        pb.setData(try XCTUnwrap(bitmap().tiffRepresentation), forType: .tiff)
        XCTAssertNil(CodeNSTextView.pastedImage(from: pb))
    }

    func testNoPicture() {
        let pb = pasteboard()
        pb.setString("hello", forType: .string)
        XCTAssertNil(CodeNSTextView.pastedImage(from: pb))
    }
}
