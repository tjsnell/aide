import XCTest
@testable import AideCore

final class LanguageTests: XCTestCase {
    func testDetectByExtension() {
        XCTAssertEqual(Language.detect(fileName: "README.md"), .markdown)
        XCTAssertEqual(Language.detect(fileName: "/a/b/main.swift"), .swift)
        XCTAssertEqual(Language.detect(fileName: "x.TSX"), .typescript)
        XCTAssertEqual(Language.detect(fileName: "config.yml"), .yaml)
        XCTAssertEqual(Language.detect(fileName: "unknown.zzz"), .plainText)
    }

    func testDetectByFilename() {
        XCTAssertEqual(Language.detect(fileName: "Dockerfile"), .dockerfile)
        XCTAssertEqual(Language.detect(fileName: "Dockerfile.prod"), .dockerfile)
        XCTAssertEqual(Language.detect(fileName: "Makefile"), .makefile)
        XCTAssertEqual(Language.detect(fileName: "Package.swift"), .swift)
    }

    func testFenceInfo() {
        XCTAssertEqual(Language.fromFenceInfo("swift"), .swift)
        XCTAssertEqual(Language.fromFenceInfo("js title=x"), .javascript)
        XCTAssertEqual(Language.fromFenceInfo("Objective-C"), .objc)
        XCTAssertNil(Language.fromFenceInfo(""))
        XCTAssertNil(Language.fromFenceInfo("brainfuck"))
    }
}

final class DocumentTests: XCTestCase {
    func testDescriptorKind() {
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/a.md")).kind, .markdown)
        XCTAssertEqual(DocumentDescriptor(url: URL(fileURLWithPath: "/tmp/a.py")).kind, .source)
    }

    func testLinesHandlesAllTerminators() {
        XCTAssertEqual(TextContent.lines(of: ""), [])
        XCTAssertEqual(TextContent.lines(of: "a\nb\n"), ["a", "b"])
        XCTAssertEqual(TextContent.lines(of: "a\r\nb"), ["a", "b"])
        XCTAssertEqual(TextContent.lines(of: "a\rb\r"), ["a", "b"])
        XCTAssertEqual(TextContent.lines(of: "a\n\nb"), ["a", "", "b"])
        XCTAssertEqual(TextContent.lines(of: "\n"), [""])
    }

    func testDecode() {
        let crlf = TextContent.decode(Data("x\r\ny\r\n".utf8))
        XCTAssertEqual(crlf?.lineEnding, .crlf)
        XCTAssertEqual(TextContent.decode(Data("x\ny".utf8))?.lineEnding, .lf)
        XCTAssertNil(TextContent.decode(Data([0x50, 0x00, 0x01])))
    }
}

final class GitModelTests: XCTestCase {
    func testRevisionRef() {
        XCTAssertNil(RevisionRef.workingTree.gitRevision)
        XCTAssertEqual(RevisionRef.index.gitRevision, "")
        let id = CommitID("0123456789abcdef0123456789abcdef01234567")
        XCTAssertEqual(RevisionRef.commit(id).gitRevision, id.rawValue)
        XCTAssertEqual(id.short, "0123456")
    }

    func testHunkHeader() {
        let h = DiffHunk(id: 0, oldStart: 1, oldCount: 3, newStart: 1, newCount: 4, lines: [])
        XCTAssertEqual(h.header, "@@ -1,3 +1,4 @@")
        XCTAssertTrue(FileDiff.empty.isIdentical)
    }
}
