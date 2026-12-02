import XCTest
@testable import AideCore

final class PathUtilitiesTests: XCTestCase {
    func testRelativePath() {
        let root = URL(fileURLWithPath: "/tmp/aide-proj", isDirectory: true)
        let file = URL(fileURLWithPath: "/tmp/aide-proj/docs/usage.md")
        XCTAssertEqual(file.relativePath(inAnyOf: [root]), "docs/usage.md")
        XCTAssertEqual(URL(fileURLWithPath: "/tmp/aide-proj/a/../b.txt").relativePath(inAnyOf: [root]), "b.txt")
    }

    func testFirstContainingRootWins() {
        let other = URL(fileURLWithPath: "/tmp/elsewhere")
        let repo = URL(fileURLWithPath: "/tmp/aide-proj")
        let file = URL(fileURLWithPath: "/tmp/aide-proj/x.swift")
        XCTAssertEqual(file.relativePath(inAnyOf: [other, repo]), "x.swift")
    }

    func testOutsideOrRootItself() {
        let root = URL(fileURLWithPath: "/tmp/aide-proj")
        XCTAssertNil(URL(fileURLWithPath: "/tmp/aide-project2/x").relativePath(inAnyOf: [root]), "prefix of a sibling name")
        XCTAssertNil(root.relativePath(inAnyOf: [root]))
        XCTAssertNil(URL(fileURLWithPath: "/etc/hosts").relativePath(inAnyOf: []))
    }
}
