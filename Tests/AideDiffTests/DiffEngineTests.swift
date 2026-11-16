import XCTest
import AideCore
@testable import AideDiff

final class DiffEngineTests: XCTestCase {
    let engine = DiffEngine()

    // MARK: Helpers

    private func lines(_ s: [String]) -> String { s.map { $0 + "\n" }.joined() }

    /// Hunk bodies (from the first "@@") of `git diff --no-index` with given extra args.
    static func gitDiff(_ old: String, _ new: String, args: [String] = ["-U3"]) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aide-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("old"), b = dir.appendingPathComponent("new")
        try old.write(to: a, atomically: true, encoding: .utf8)
        try new.write(to: b, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-c", "core.quotepath=false", "diff", "--no-index", "--no-color", "--no-ext-diff"] + args + [a.path, b.path]
        var env = ProcessInfo.processInfo.environment
        env["GIT_CONFIG_NOSYSTEM"] = "1"; env["HOME"] = dir.path; env["XDG_CONFIG_HOME"] = dir.path
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: "\n@@") else { return "" }
        // Drop git's function-context suffix ("@@ -1,2 +1,2 @@ func foo").
        let body = String(text[text.index(after: r.lowerBound)...])
        return body.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix("@@ "), let end = line.range(of: " @@", range: line.index(line.startIndex, offsetBy: 2)..<line.endIndex) else { return String(line) }
            return String(line[..<end.upperBound])
        }.joined(separator: "\n")
    }

    private func ourBody(_ old: String, _ new: String, options: DiffOptions = DiffOptions(inlineChanges: false)) -> String {
        let patch = engine.unifiedPatch(for: engine.diff(old: old, new: new, options: options), oldName: "x", newName: "x")
        guard let r = patch.range(of: "\n@@") else { return "" }
        return String(patch[patch.index(after: r.lowerBound)...])
    }

    private func assertMatchesGit(_ old: String, _ new: String, context: Int = 3, file: StaticString = #filePath, line: UInt = #line) throws {
        let expected = try Self.gitDiff(old, new, args: ["-U\(context)"])
        let actual = ourBody(old, new, options: DiffOptions(contextLines: context, inlineChanges: false))
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func assertContiguousIDs(_ d: FileDiff, file: StaticString = #filePath, line: UInt = #line) {
        let ids = d.hunks.flatMap { $0.lines.map(\.id) }
        XCTAssertEqual(ids, Array(0..<ids.count), file: file, line: line)
        XCTAssertEqual(d.hunks.map(\.id), Array(0..<d.hunks.count), file: file, line: line)
    }

    /// Checks hunk counts and line numbering are internally consistent.
    private func assertConsistent(_ d: FileDiff, file: StaticString = #filePath, line: UInt = #line) {
        assertContiguousIDs(d, file: file, line: line)
        for h in d.hunks {
            let oldLines = h.lines.filter { $0.kind != .added }
            let newLines = h.lines.filter { $0.kind != .removed }
            XCTAssertEqual(oldLines.count, h.oldCount, file: file, line: line)
            XCTAssertEqual(newLines.count, h.newCount, file: file, line: line)
            let firstOld = h.oldCount == 0 ? h.oldStart + 1 : h.oldStart
            XCTAssertEqual(oldLines.map { $0.oldLineNumber! }, Array(firstOld..<(firstOld + h.oldCount)), file: file, line: line)
            let firstNew = h.newCount == 0 ? h.newStart + 1 : h.newStart
            XCTAssertEqual(newLines.map { $0.newLineNumber! }, Array(firstNew..<(firstNew + h.newCount)), file: file, line: line)
        }
    }

    /// Applying the diff to old must yield new.
    private func assertRoundTrip(_ old: String, _ new: String, options: DiffOptions = DiffOptions(contextLines: 0), file: StaticString = #filePath, line: UInt = #line) {
        let o = TextContent.lines(of: old), n = TextContent.lines(of: new)
        let d = engine.diff(old: old, new: new, options: options)
        var result: [String] = []
        var oi = 0
        for h in d.hunks {
            let start = h.oldCount == 0 ? h.oldStart : h.oldStart - 1
            while oi < start { result.append(o[oi]); oi += 1 }
            for l in h.lines {
                switch l.kind {
                case .context: result.append(o[oi]); oi += 1
                case .removed: XCTAssertEqual(o[oi], l.text, file: file, line: line); oi += 1
                case .added: result.append(l.text)
                }
            }
        }
        while oi < o.count { result.append(o[oi]); oi += 1 }
        XCTAssertEqual(result, n, file: file, line: line)
    }

    // MARK: Basics

    func testIdentical() {
        let t = lines(["a", "b", "c"])
        let d = engine.diff(old: t, new: t, options: .default)
        XCTAssertTrue(d.isIdentical)
        XCTAssertTrue(d.hunks.isEmpty)
        XCTAssertEqual(engine.unifiedPatch(for: d, oldName: "f", newName: "f"), "")
    }

    func testIdenticalWholeFileGivesContextHunk() {
        let t = lines(["a", "b"])
        let d = engine.diff(old: t, new: t, options: DiffOptions(contextLines: .max))
        XCTAssertTrue(d.isIdentical)
        XCTAssertEqual(d.hunks.count, 1)
        XCTAssertEqual(d.hunks[0].lines.map(\.kind), [.context, .context])
        XCTAssertEqual(engine.unifiedPatch(for: d, oldName: "f", newName: "f"), "")
    }

    func testBothEmpty() {
        XCTAssertEqual(engine.diff(old: "", new: "", options: .default), .empty)
        XCTAssertEqual(engine.diff(old: "", new: "", options: DiffOptions(contextLines: .max)), .empty)
    }

    func testEmptyOld() throws {
        let new = lines(["a", "b"])
        let d = engine.diff(old: "", new: new, options: .default)
        XCTAssertEqual(d.additions, 2); XCTAssertEqual(d.deletions, 0)
        XCTAssertEqual(d.hunks.count, 1)
        XCTAssertEqual(d.hunks[0].header, "@@ -0,0 +1,2 @@")
        assertConsistent(d)
        try assertMatchesGit("", new)
    }

    func testEmptyNew() throws {
        let old = lines(["a", "b", "c"])
        let d = engine.diff(old: old, new: "", options: .default)
        XCTAssertEqual(d.deletions, 3)
        XCTAssertEqual(d.hunks[0].header, "@@ -1,3 +0,0 @@")
        assertConsistent(d)
        try assertMatchesGit(old, "")
    }

    func testPureAddInMiddle() throws {
        let old = lines((1...10).map { "line \($0)" })
        var n = (1...10).map { "line \($0)" }
        n.insert(contentsOf: ["new A", "new B"], at: 5)
        let d = engine.diff(old: old, new: lines(n), options: .default)
        XCTAssertEqual(d.additions, 2); XCTAssertEqual(d.deletions, 0)
        XCTAssertEqual(d.hunks[0].header, "@@ -3,6 +3,8 @@")
        assertConsistent(d)
        try assertMatchesGit(old, lines(n))
    }

    func testZeroCountStartRule() throws {
        let old = lines(["a", "b", "c", "d", "e", "f", "g", "h"])
        let new = lines(["a", "b", "c", "d", "X", "e", "f", "g", "h"])
        let d = engine.diff(old: old, new: new, options: DiffOptions(contextLines: 0))
        XCTAssertEqual(d.hunks.count, 1)
        XCTAssertEqual(d.hunks[0].oldStart, 4)
        XCTAssertEqual(d.hunks[0].oldCount, 0)
        XCTAssertEqual(d.hunks[0].newStart, 5)
        XCTAssertEqual(d.hunks[0].newCount, 1)
        try assertMatchesGit(old, new, context: 0)
        // Deletion with zero context.
        let d2 = engine.diff(old: new, new: old, options: DiffOptions(contextLines: 0))
        XCTAssertEqual(d2.hunks[0].header, "@@ -5,1 +4,0 @@")
        try assertMatchesGit(new, old, context: 0)
        // Insertion at start of file with zero context.
        try assertMatchesGit(old, "Z\n" + old, context: 0)
        XCTAssertEqual(engine.diff(old: old, new: "Z\n" + old, options: DiffOptions(contextLines: 0)).hunks[0].header, "@@ -0,0 +1,1 @@")
    }

    func testPureDelete() throws {
        let old = lines((1...20).map { "l\($0)" })
        let new = lines((1...20).filter { !(8...10).contains($0) }.map { "l\($0)" })
        let d = engine.diff(old: old, new: new, options: .default)
        XCTAssertEqual(d.deletions, 3); XCTAssertEqual(d.additions, 0)
        assertConsistent(d)
        try assertMatchesGit(old, new)
    }

    func testHunkHeadersMatchGit() throws {
        let base = (1...60).map { "row \($0)" }
        var changed = base
        changed[2] = "row 3 changed"
        changed.remove(at: 20)
        changed.insert("inserted", at: 40)
        changed[55] = "changed 57"
        changed.append("tail")
        try assertMatchesGit(lines(base), lines(changed))
        try assertMatchesGit(lines(base), lines(changed), context: 1)
        try assertMatchesGit(lines(base), lines(changed), context: 0)
        try assertMatchesGit(lines(base), lines(changed), context: 10)
    }

    func testContextMergingOfNearbyHunks() throws {
        let base = (1...30).map { "x\($0)" }
        var near = base
        near[5] = "A"; near[11] = "B"   // gap of 5 unchanged lines <= 2*3 -> one hunk
        let d = engine.diff(old: lines(base), new: lines(near), options: .default)
        XCTAssertEqual(d.hunks.count, 1)
        try assertMatchesGit(lines(base), lines(near))
        var far = base
        far[5] = "A"; far[13] = "B"     // gap of 7 > 6 -> two hunks
        let d2 = engine.diff(old: lines(base), new: lines(far), options: .default)
        XCTAssertEqual(d2.hunks.count, 2)
        assertConsistent(d2)
        try assertMatchesGit(lines(base), lines(far))
        // Gap of exactly 6 merges (git merges when gap <= 2*context).
        var six = base
        six[5] = "A"; six[12] = "B"
        XCTAssertEqual(engine.diff(old: lines(base), new: lines(six), options: .default).hunks.count, 1)
        try assertMatchesGit(lines(base), lines(six))
    }

    func testWholeFileContext() {
        let base = (1...50).map { "x\($0)" }
        var c = base
        c[3] = "A"; c[40] = "B"
        let d = engine.diff(old: lines(base), new: lines(c), options: DiffOptions(contextLines: .max))
        XCTAssertEqual(d.hunks.count, 1)
        XCTAssertEqual(d.hunks[0].oldStart, 1); XCTAssertEqual(d.hunks[0].oldCount, 50)
        XCTAssertEqual(d.hunks[0].newCount, 50)
        XCTAssertEqual(d.hunks[0].lines.count, 52)
        assertConsistent(d)
    }

    func testIndentHeuristicMatchesGit() throws {
        // Classic slider: adding a function after another; git puts the blank line sensibly.
        let old = """
        func a() {
            one()
        }

        func c() {
            three()
        }

        """
        let new = """
        func a() {
            one()
        }

        func b() {
            two()
        }

        func c() {
            three()
        }

        """
        try assertMatchesGit(old, new)
        let d = engine.diff(old: old, new: new, options: DiffOptions(inlineChanges: false))
        let added = d.hunks[0].lines.filter { $0.kind == .added }.map(\.text)
        XCTAssertEqual(added, ["func b() {", "    two()", "}", ""])

        let old2 = "if x {\n    a\n}\n"
        let new2 = "if x {\n    a\n}\nif y {\n    a\n}\n"
        try assertMatchesGit(old2, new2)
        try assertMatchesGit(lines(["{", "  a", "}", "{", "  b", "}"]), lines(["{", "  a", "}", "{", "  c", "}", "{", "  b", "}"]))
    }

    func testRandomizedAgainstGitAndRoundTrip() throws {
        var rng = SplitMix(seed: 42)
        var mismatches = 0
        let trials = 60
        for _ in 0..<trials {
            let vocab = ["", "a", "b", "c", "{", "}", "  x", "  y", "foo", "bar"]
            let n = Int(rng.next() % 40)
            let old = (0..<n).map { _ in vocab[Int(rng.next() % UInt64(vocab.count))] }
            var new = old
            for _ in 0..<Int(rng.next() % 6) {
                let op = rng.next() % 3
                let pos = new.isEmpty ? 0 : Int(rng.next() % UInt64(new.count))
                switch op {
                case 0: new.insert(vocab[Int(rng.next() % UInt64(vocab.count))], at: pos)
                case 1: if !new.isEmpty { new.remove(at: pos) }
                default: if !new.isEmpty { new[pos] = "changed\(rng.next() % 3)" }
                }
            }
            let o = lines(old), nw = lines(new)
            assertRoundTrip(o, nw)
            assertRoundTrip(o, nw, options: DiffOptions(contextLines: 3))
            let d = engine.diff(old: o, new: nw, options: .default)
            assertConsistent(d)
            if try Self.gitDiff(o, nw) != ourBody(o, nw) { mismatches += 1 }
        }
        // Different (but equally minimal) choices are possible on very repetitive input; most must match.
        XCTAssertLessThanOrEqual(mismatches, trials / 20, "too many differences from git diff")
    }

    // MARK: Options

    func testIgnoreWhitespace() {
        let old = lines(["int x = 1;", "  if (a) {", "b"])
        let new = lines(["int  x=1;", "\tif (a)  {", "c"])
        let d = engine.diff(old: old, new: new, options: DiffOptions(ignoreWhitespace: true))
        XCTAssertEqual(d.additions, 1); XCTAssertEqual(d.deletions, 1)
        let ctx = d.hunks[0].lines.filter { $0.kind == .context }
        XCTAssertEqual(ctx.map(\.text), ["int  x=1;", "\tif (a)  {"]) // new text displayed
        XCTAssertEqual(ctx.map(\.oldLineNumber), [1, 2])
        let all = engine.diff(old: old, new: new, options: .default)
        XCTAssertEqual(all.additions, 3)
    }

    func testIgnoreCase() {
        let d = engine.diff(old: lines(["Hello", "World"]), new: lines(["hello", "WORLD", "!"]), options: DiffOptions(ignoreCase: true))
        XCTAssertEqual(d.additions, 1); XCTAssertEqual(d.deletions, 0)
    }

    func testCRLFInput() {
        let old = "a\r\nb\r\nc\r\n"
        let new = "a\nb\nc\nd\n"
        let d = engine.diff(old: old, new: new, options: .default)
        XCTAssertEqual(d.additions, 1); XCTAssertEqual(d.deletions, 0)
        XCTAssertFalse(d.hunks.flatMap(\.lines).contains { $0.text.contains("\r") })
        XCTAssertEqual(engine.diff(old: "a\rb\r", new: "a\r\nb\r\n", options: .default), .empty)
    }

    // MARK: Inline

    private func substrings(_ text: String, _ ranges: [InlineChange]) -> [String] {
        let ns = text as NSString
        return ranges.map { ns.substring(with: $0.nsRange) }
    }

    func testInlineWordChanges() {
        let d = engine.diff(old: lines(["let total = price * quantity"]), new: lines(["let total = cost * quantity + tax"]), options: .default)
        let l = d.hunks[0].lines
        XCTAssertEqual(l.map(\.kind), [.removed, .added])
        XCTAssertEqual(substrings(l[0].text, l[0].inlineChanges), ["price"])
        XCTAssertEqual(substrings(l[1].text, l[1].inlineChanges), ["cost", " + tax"])
    }

    func testInlineCharRefinementAndUTF16() {
        let d = engine.diff(old: lines(["😀 colour = 1"]), new: lines(["😀 color = 2"]), options: .default)
        let l = d.hunks[0].lines
        XCTAssertEqual(substrings(l[0].text, l[0].inlineChanges), ["u", "1"])
        XCTAssertEqual(substrings(l[1].text, l[1].inlineChanges), ["2"])
        // UTF-16 offsets: emoji is 2 units, so "u" in "colour" is at 2+1+4 = 7.
        XCTAssertEqual(l[0].inlineChanges.first, InlineChange(location: 7, length: 1))
    }

    func testInlineSkippedForDissimilarLines() {
        let d = engine.diff(old: lines(["completely different text here"]), new: lines(["0123 xyzzy !!"]), options: .default)
        XCTAssertTrue(d.hunks[0].lines.allSatisfy { $0.inlineChanges.isEmpty })
    }

    func testInlineDisabled() {
        let d = engine.diff(old: lines(["a b c"]), new: lines(["a x c"]), options: DiffOptions(inlineChanges: false))
        XCTAssertTrue(d.hunks[0].lines.allSatisfy { $0.inlineChanges.isEmpty })
    }

    func testInlinePairingBySimilarity() {
        // 1 removed vs 3 added; the similar one must be paired, not the first.
        let old = lines(["start", "return computeValue(x, y)", "end"])
        let new = lines(["start", "// comment", "let z = 0", "return computeValue(x, z)", "end"])
        let d = engine.diff(old: old, new: new, options: .default)
        let l = d.hunks[0].lines
        let removed = l.first { $0.kind == .removed }!
        XCTAssertEqual(substrings(removed.text, removed.inlineChanges), ["y"])
        let pairedAdd = l.first { $0.text == "return computeValue(x, z)" }!
        XCTAssertEqual(substrings(pairedAdd.text, pairedAdd.inlineChanges), ["z"])
        XCTAssertTrue(l.first { $0.text == "// comment" }!.inlineChanges.isEmpty)

        let rows = engine.sideBySideRows(for: d)
        let row = rows.first { $0.left?.kind == .removed }!
        XCTAssertEqual(row.right?.text, "return computeValue(x, z)")
    }

    // MARK: Side by side

    func testSideBySideAlignment() {
        let old = lines(["a", "b", "c", "d", "e"])
        let new = lines(["a", "B", "c", "x1", "x2", "e"])
        let d = engine.diff(old: old, new: new, options: DiffOptions(contextLines: .max))
        let rows = engine.sideBySideRows(for: d)
        XCTAssertEqual(rows.map(\.id), Array(0..<rows.count))
        let desc = rows.map { "\($0.left?.text ?? "_")|\($0.right?.text ?? "_")" }
        XCTAssertEqual(desc, ["a|a", "b|B", "c|c", "d|x1", "_|x2", "e|e"])
        for r in rows where r.left?.kind == .context { XCTAssertEqual(r.left, r.right) }
    }

    func testSideBySidePureDeletion() {
        let d = engine.diff(old: lines(["a", "b", "c"]), new: lines(["a"]), options: .default)
        let rows = engine.sideBySideRows(for: d)
        XCTAssertEqual(rows.map { "\($0.left?.text ?? "_")|\($0.right?.text ?? "_")" }, ["a|a", "b|_", "c|_"])
    }

    // MARK: Patch & binary

    func testUnifiedPatchFormat() {
        let d = engine.diff(old: lines(["a", "b"]), new: lines(["a", "c"]), options: .default)
        XCTAssertEqual(engine.unifiedPatch(for: d, oldName: "f.txt", newName: "f.txt"),
                       "--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,2 @@\n a\n-b\n+c\n")
        let added = engine.diff(old: "", new: "x\n", options: .default)
        XCTAssertEqual(engine.unifiedPatch(for: added, oldName: "/dev/null", newName: "n"),
                       "--- /dev/null\n+++ b/n\n@@ -0,0 +1 @@\n+x\n")
    }

    func testBinary() {
        XCTAssertTrue(DiffEngine.isBinary(Data([0x50, 0x00, 0x01])))
        XCTAssertFalse(DiffEngine.isBinary(Data("hello".utf8)))
        let d = engine.diff(oldData: Data([1, 0, 2]), newData: Data("x".utf8))
        XCTAssertTrue(d.isBinary); XCTAssertFalse(d.isIdentical)
        let t = engine.diff(oldData: Data("a\n".utf8), newData: Data("b\n".utf8))
        XCTAssertFalse(t.isBinary); XCTAssertEqual(t.additions, 1)
    }

    // MARK: Performance

    func testLargeFilePerformance() {
        let base = (0..<20_000).map { "    let value\($0) = compute(\($0 % 97), \"\($0 % 13)\")" }
        var changed = base
        for k in stride(from: 100, to: 20_000, by: 500) { changed[k] = changed[k] + " // edited" }
        changed.insert(contentsOf: (0..<50).map { "inserted \($0)" }, at: 10_000)
        changed.removeSubrange(15_000..<15_040)
        let o = lines(base), n = lines(changed)
        let start = Date()
        let d = engine.diff(old: o, new: n, options: .default)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(d.additions, 40 + 50)
        XCTAssertEqual(d.deletions, 40 + 40)
        XCTAssertLessThan(elapsed, 3.0, "20k-line diff took \(elapsed)s")
    }

    func testCompletelyDifferentLargeInput() {
        let o = lines((0..<10_000).map { "old \($0)" })
        let n = lines((0..<10_000).map { "new \($0)" })
        let start = Date()
        let d = engine.diff(old: o, new: n, options: DiffOptions(inlineChanges: false))
        XCTAssertEqual(d.additions, 10_000); XCTAssertEqual(d.deletions, 10_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3.0)
    }

    func testRepetitiveLargeInputStaysFast() {
        // Many duplicate lines defeat the unique-line discard; the cost limit must keep this fast.
        var rng = SplitMix(seed: 7)
        let o = (0..<10_000).map { _ in ["a", "b", "c", "}"][Int(rng.next() % 4)] }
        let n = (0..<10_000).map { _ in ["a", "b", "c", "}"][Int(rng.next() % 4)] }
        let start = Date()
        let d = engine.diff(old: lines(o), new: lines(n), options: DiffOptions(contextLines: 0, inlineChanges: false))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5.0)
        assertRoundTrip(lines(o), lines(n))
        XCTAssertGreaterThan(d.additions, 0)
    }
}

/// Deterministic PRNG for tests.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
