import Foundation

/// Post-processing of a line diff that slides ambiguous change groups to more readable
/// positions. A port of git's `xdl_change_compact` including the indent heuristic
/// (`--indent-heuristic`, git's default since 2.14), so results usually match `git diff`.
struct Compactor {
    /// One side of the diff: keys (for equality), text (for indentation) and change flags with
    /// sentinels at both ends (`flags[0]` and `flags[n + 1]` are always false).
    struct Side {
        let keys: [Int]
        let texts: [String]
        var flags: [Bool]
        var count: Int { keys.count }

        init(keys: [Int], texts: [String], changed: [Bool]) {
            self.keys = keys; self.texts = texts
            flags = [false] + changed + [false]
        }

        func changed(_ i: Int) -> Bool { flags[i + 1] }
        mutating func setChanged(_ i: Int, _ v: Bool) { flags[i + 1] = v }
        var changedFlags: [Bool] { Array(flags[1..<(count + 1)]) }
    }

    struct Group { var start: Int; var end: Int }

    // MARK: Group navigation (mirrors xdiff's helpers)

    static func groupInit(_ s: Side) -> Group {
        var g = Group(start: 0, end: 0)
        while s.changed(g.end) { g.end += 1 }
        return g
    }

    /// Moves to the next group; returns false at end of file.
    static func groupNext(_ s: Side, _ g: inout Group) -> Bool {
        if g.end == s.count { return false }
        g.start = g.end + 1
        g.end = g.start
        while s.changed(g.end) { g.end += 1 }
        return true
    }

    /// Moves to the previous group; returns false at start of file.
    static func groupPrevious(_ s: Side, _ g: inout Group) -> Bool {
        if g.start == 0 { return false }
        g.end = g.start - 1
        g.start = g.end
        while s.changed(g.start - 1) { g.start -= 1 }
        return true
    }

    static func slideDown(_ s: inout Side, _ g: inout Group) -> Bool {
        if g.end < s.count && s.keys[g.start] == s.keys[g.end] {
            s.setChanged(g.start, false)
            s.setChanged(g.end, true)
            g.start += 1; g.end += 1
            while s.changed(g.end) { g.end += 1 }
            return true
        }
        return false
    }

    static func slideUp(_ s: inout Side, _ g: inout Group) -> Bool {
        if g.start > 0 && s.keys[g.start - 1] == s.keys[g.end - 1] {
            g.start -= 1; g.end -= 1
            s.setChanged(g.start, true)
            s.setChanged(g.end, false)
            while s.changed(g.start - 1) { g.start -= 1 }
            return true
        }
        return false
    }

    // MARK: Compaction

    /// Compacts both sides (first `old` against `new`, then `new` against `old`), as git does.
    static func compact(old: inout Side, new: inout Side) {
        compact(&old, other: &new)
        compact(&new, other: &old)
    }

    private static func compact(_ s: inout Side, other o: inout Side) {
        var g = groupInit(s)
        var go = groupInit(o)

        while true {
            if g.end != g.start {
                var groupSize = 0
                var earliestEnd = 0
                var endMatchingOther = -1
                repeat {
                    groupSize = g.end - g.start
                    endMatchingOther = -1
                    // Shift up as far as possible.
                    while slideUp(&s, &g) {
                        guard groupPrevious(o, &go) else { return } // group sync broken; bail out safely
                    }
                    earliestEnd = g.end
                    if go.end > go.start { endMatchingOther = g.end }
                    // Shift down as far as possible.
                    while slideDown(&s, &g) {
                        guard groupNext(o, &go) else { return }
                        if go.end > go.start { endMatchingOther = g.end }
                    }
                } while groupSize != g.end - g.start

                if g.end == earliestEnd {
                    // No shifting was possible.
                } else if endMatchingOther != -1 {
                    // Align with a change group in the other file.
                    while go.end == go.start {
                        guard slideUp(&s, &g), groupPrevious(o, &go) else { return }
                    }
                } else {
                    // Indent heuristic: choose the best-scoring position.
                    var shift = earliestEnd
                    if g.end - groupSize - 1 > shift { shift = g.end - groupSize - 1 }
                    if g.end - maxSliding > shift { shift = g.end - maxSliding }
                    var bestShift = -1
                    var best = SplitScore()
                    while shift <= g.end {
                        var score = SplitScore()
                        score.add(measure(s, split: shift))
                        score.add(measure(s, split: shift - groupSize))
                        if bestShift == -1 || score.compare(best) <= 0 {
                            best = score
                            bestShift = shift
                        }
                        shift += 1
                    }
                    while g.end > bestShift {
                        guard slideUp(&s, &g), groupPrevious(o, &go) else { return }
                    }
                }
            }
            guard groupNext(s, &g) else { break }
            guard groupNext(o, &go) else { break }
        }
    }

    // MARK: Indent heuristic

    static let maxIndent = 200
    static let maxBlanks = 20
    static let maxSliding = 100

    struct SplitMeasurement {
        var endOfFile = false
        var indent = -1
        var preBlank = 0
        var preIndent = -1
        var postBlank = 0
        var postIndent = -1
    }

    struct SplitScore {
        var effectiveIndent = 0
        var penalty = 0

        static let startOfFilePenalty = 1
        static let endOfFilePenalty = 21
        static let totalBlankWeight = -30
        static let postBlankWeight = 6
        static let relativeIndentPenalty = -4
        static let relativeIndentWithBlankPenalty = 10
        static let relativeOutdentPenalty = 24
        static let relativeOutdentWithBlankPenalty = 17
        static let relativeDedentPenalty = 23
        static let relativeDedentWithBlankPenalty = 17
        static let indentWeight = 60

        mutating func add(_ m: SplitMeasurement) {
            if m.preIndent == -1 && m.preBlank == 0 { penalty += Self.startOfFilePenalty }
            if m.endOfFile { penalty += Self.endOfFilePenalty }
            let postBlank = m.indent == -1 ? 1 + m.postBlank : 0
            let totalBlank = m.preBlank + postBlank
            penalty += Self.totalBlankWeight * totalBlank
            penalty += Self.postBlankWeight * postBlank
            let indent = m.indent != -1 ? m.indent : m.postIndent
            let anyBlanks = totalBlank != 0
            effectiveIndent += indent
            if indent == -1 || m.preIndent == -1 {
                // No adjustment.
            } else if indent > m.preIndent {
                penalty += anyBlanks ? Self.relativeIndentWithBlankPenalty : Self.relativeIndentPenalty
            } else if indent == m.preIndent {
                // No adjustment.
            } else if m.postIndent != -1 && m.postIndent > indent {
                penalty += anyBlanks ? Self.relativeOutdentWithBlankPenalty : Self.relativeOutdentPenalty
            } else {
                penalty += anyBlanks ? Self.relativeDedentWithBlankPenalty : Self.relativeDedentPenalty
            }
        }

        func compare(_ other: SplitScore) -> Int {
            let cmpIndents = (effectiveIndent > other.effectiveIndent ? 1 : 0) - (effectiveIndent < other.effectiveIndent ? 1 : 0)
            return Self.indentWeight * cmpIndents + (penalty - other.penalty)
        }
    }

    /// Indentation width of a line (tabs to multiples of 8), or -1 if the line is blank.
    static func indent(of line: String) -> Int {
        var ret = 0
        for u in line.utf8 {
            switch u {
            case 0x20: ret += 1
            case 0x09: ret += 8 - ret % 8
            case 0x0B, 0x0C, 0x0D, 0x0A: break
            default: return ret
            }
            if ret >= maxIndent { return maxIndent }
        }
        return -1
    }

    static func measure(_ s: Side, split: Int) -> SplitMeasurement {
        var m = SplitMeasurement()
        if split >= s.count {
            m.endOfFile = true
            m.indent = -1
        } else {
            m.indent = indent(of: s.texts[split])
        }
        var i = split - 1
        while i >= 0 {
            m.preIndent = indent(of: s.texts[i])
            if m.preIndent != -1 { break }
            m.preBlank += 1
            if m.preBlank == maxBlanks { m.preIndent = 0; break }
            i -= 1
        }
        i = split + 1
        while i < s.count {
            m.postIndent = indent(of: s.texts[i])
            if m.postIndent != -1 { break }
            m.postBlank += 1
            if m.postBlank == maxBlanks { m.postIndent = 0; break }
            i += 1
        }
        return m
    }
}
