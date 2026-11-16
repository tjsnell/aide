import XCTest
import AideCore
@testable import AideGit

final class GitParsersTests: XCTestCase {
    func testCommitRecordsTolerateSeparatorInBody() throws {
        let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
        let raw = "\u{1E}\(a)\0\(b)\0N\0n@x\0100\0HEAD -> main\0subj\0body \u{1E} with RS\n\0\0\nM\0file one.txt\0"
            + "\u{1E}\(b)\0\0N\0n@x\050\0\0root\0\0\0\nA\0file one.txt\0"
        let recs = try GitParsers.parseCommits(Data(raw.utf8))
        XCTAssertEqual(recs.count, 2)
        XCTAssertEqual(recs[0].commit.body, "body \u{1E} with RS")
        XCTAssertEqual(recs[0].commit.parents, [CommitID(b)])
        XCTAssertEqual(recs[0].commit.refs, ["HEAD -> main"])
        XCTAssertEqual(recs[0].tokens, ["M", "file one.txt"])
        XCTAssertEqual(recs[1].commit.parents, [])
        XCTAssertEqual(GitParsers.parseNameStatus(tokens: recs[1].tokens).first?.kind, .added)
    }

    func testNumstatWithRename() {
        let raw = "1\t2\tplain.txt\0" + "0\t0\t\0old name.txt\0new name.txt\0" + "-\t-\tbin.dat\0"
        let n = GitParsers.parseNumstat(Data(raw.utf8))
        XCTAssertEqual(n["plain.txt"]?.0, 1)
        XCTAssertEqual(n["plain.txt"]?.1, 2)
        XCTAssertEqual(n["new name.txt"]?.0, 0)
        XCTAssertNotNil(n["bin.dat"])
        XCTAssertNil(n["bin.dat"]?.0 ?? nil)
    }
}
