import Foundation
import AideCore

/// Intra-line refinement: pairs removed/added lines within a change block and computes
/// word-level (with char-level refinement) changed ranges in UTF-16 offsets.
enum InlineDiff {
    /// Pairs below this similarity are not paired / not highlighted (avoids "confetti").
    static let similarityThreshold = 0.3
    /// Lines longer than this (UTF-16 units) are not refined.
    static let maxLineLength = 10_000
    /// Above this many candidate pairs, fall back to positional pairing.
    static let maxPairingCells = 4_096

    // MARK: Pairing

    /// Pairs removed lines with added lines (monotone, each line used at most once).
    /// Equal-sized blocks of similar lines pair by position; otherwise pairs are chosen to
    /// maximise total similarity. Pairs below `similarityThreshold` are never formed.
    static func pairLines(removed: [String], added: [String]) -> [(Int, Int)] {
        let r = removed.count, a = added.count
        if r == 0 || a == 0 { return [] }
        let rp = removed.map(Profile.init), ap = added.map(Profile.init)

        if r * a > maxPairingCells {
            var pairs: [(Int, Int)] = []
            for i in 0..<min(r, a) where rp[i].similarity(to: ap[i]) >= similarityThreshold {
                pairs.append((i, i))
            }
            return pairs
        }

        // DP for the maximum-weight monotone matching.
        var sim = [Double](repeating: 0, count: r * a)
        for i in 0..<r { for j in 0..<a { sim[i * a + j] = rp[i].similarity(to: ap[j]) } }
        let w = a + 1
        var dp = [Double](repeating: 0, count: (r + 1) * w)
        for i in 1...r {
            for j in 1...a {
                var best = max(dp[(i - 1) * w + j], dp[i * w + j - 1])
                let s = sim[(i - 1) * a + (j - 1)]
                if s >= similarityThreshold { best = max(best, dp[(i - 1) * w + j - 1] + s) }
                dp[i * w + j] = best
            }
        }
        var pairs: [(Int, Int)] = []
        var i = r, j = a
        while i > 0 && j > 0 {
            let s = sim[(i - 1) * a + (j - 1)]
            if s >= similarityThreshold && dp[i * w + j] == dp[(i - 1) * w + j - 1] + s {
                pairs.append((i - 1, j - 1)); i -= 1; j -= 1
            } else if dp[i * w + j] == dp[(i - 1) * w + j] {
                i -= 1
            } else {
                j -= 1
            }
        }
        return pairs.reversed()
    }

    /// Character-bigram profile used for the Dice similarity between two lines.
    struct Profile {
        let bigrams: [UInt32]   // sorted
        let isEmpty: Bool
        let trimmed: String

        init(_ line: String) {
            let t = line.trimmingCharacters(in: .whitespaces)
            trimmed = t
            let units = Array(t.utf16.prefix(2_000))
            isEmpty = units.isEmpty
            var grams: [UInt32] = []
            if units.count == 1 {
                grams = [UInt32(units[0])]
            } else if units.count > 1 {
                grams.reserveCapacity(units.count - 1)
                for k in 0..<(units.count - 1) { grams.append(UInt32(units[k]) << 16 | UInt32(units[k + 1])) }
            }
            bigrams = grams.sorted()
        }

        /// Dice coefficient over character bigrams of the whitespace-trimmed line, 0...1.
        func similarity(to other: Profile) -> Double {
            if isEmpty && other.isEmpty { return 1 }
            if isEmpty || other.isEmpty { return 0 }
            if trimmed == other.trimmed { return 1 }
            var i = 0, j = 0, common = 0
            let x = bigrams, y = other.bigrams
            while i < x.count && j < y.count {
                if x[i] == y[j] { common += 1; i += 1; j += 1 } else if x[i] < y[j] { i += 1 } else { j += 1 }
            }
            return Double(2 * common) / Double(x.count + y.count)
        }
    }

    // MARK: Tokens

    struct Token {
        enum Kind { case word, space, other }
        var text: String
        var kind: Kind
        var start: Int   // UTF-16 offset
        var length: Int  // UTF-16 length
    }

    /// Splits a line into words (letters, digits, `_`), whitespace runs and single other characters.
    static func tokenize(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var offset = 0
        var current = ""
        var currentKind: Token.Kind? = nil
        var currentStart = 0
        func flush() {
            if let k = currentKind, !current.isEmpty {
                tokens.append(Token(text: current, kind: k, start: currentStart, length: offset - currentStart))
            }
            current = ""; currentKind = nil
        }
        for ch in line {
            let kind: Token.Kind = (ch.isLetter || ch.isNumber || ch == "_") ? .word : (ch.isWhitespace ? .space : .other)
            let len = ch.utf16.count
            if kind == .other || kind != currentKind {
                flush()
                currentStart = offset
                currentKind = kind
            }
            current.append(ch)
            offset += len
            if kind == .other { flush() }
        }
        flush()
        return tokens
    }

    static func characters(_ s: String, base: Int = 0) -> [Token] {
        var tokens: [Token] = []
        var offset = base
        for ch in s {
            let len = ch.utf16.count
            tokens.append(Token(text: String(ch), kind: ch.isWhitespace ? .space : .other, start: offset, length: len))
            offset += len
        }
        return tokens
    }

    // MARK: Changes

    /// Computes changed ranges for a removed/added line pair, or nil if the lines are too
    /// dissimilar to highlight meaningfully.
    static func changes(old: String, new: String, ignoreCase: Bool, ignoreWhitespace: Bool) -> (old: [InlineChange], new: [InlineChange])? {
        let oldUnits = Array(old.utf16), newUnits = Array(new.utf16)
        if oldUnits.count > maxLineLength || newUnits.count > maxLineLength { return nil }

        var ot = tokenize(old), nt = tokenize(new)
        if ignoreWhitespace {
            ot.removeAll { $0.kind == .space }
            nt.removeAll { $0.kind == .space }
        }
        var interner = Interner<String>()
        let ok = ot.map { interner.key(ignoreCase ? $0.text.lowercased() : $0.text) }
        let nk = nt.map { interner.key(ignoreCase ? $0.text.lowercased() : $0.text) }
        let (oc, nc) = Myers.diff(ok, nk, discardUnmatched: false, minimal: true)

        // Similarity on non-whitespace content.
        func weight(_ t: [Token], _ flags: [Bool], unchangedOnly: Bool) -> Int {
            var total = 0
            for (k, tok) in t.enumerated() where tok.kind != .space && (!unchangedOnly || !flags[k]) { total += tok.length }
            return total
        }
        let total = weight(ot, oc, unchangedOnly: false) + weight(nt, nc, unchangedOnly: false)
        let same = weight(ot, oc, unchangedOnly: true) + weight(nt, nc, unchangedOnly: true)
        if total > 0, Double(same) / Double(total) < similarityThreshold {
            // Allow a lone token changing (e.g. "foo" -> "food") to be refined char-wise below;
            // otherwise the lines are too different.
            if !(ot.filter({ $0.kind != .space }).count <= 1 && nt.filter({ $0.kind != .space }).count <= 1) {
                return nil
            }
        }

        var oldRanges: [InlineChange] = []
        var newRanges: [InlineChange] = []
        // Walk change blocks of the token script.
        var i = 0, j = 0
        while i < ot.count || j < nt.count {
            if i < ot.count, j < nt.count, !oc[i], !nc[j] { i += 1; j += 1; continue }
            let bi = i, bj = j
            while i < ot.count && oc[i] { i += 1 }
            while j < nt.count && nc[j] { j += 1 }
            if i == bi && j == bj { break } // defensive
            let rem = Array(ot[bi..<i]), add = Array(nt[bj..<j])
            if rem.count == 1, add.count == 1, rem[0].kind == .word, add[0].kind == .word,
               let (ro, ad) = charRefine(rem[0], add[0], ignoreCase: ignoreCase) {
                oldRanges += ro; newRanges += ad
            } else {
                for t in rem { oldRanges.append(InlineChange(location: t.start, length: t.length)) }
                for t in add { newRanges.append(InlineChange(location: t.start, length: t.length)) }
            }
        }
        let ro = merge(oldRanges, units: oldUnits, dropWhitespaceOnly: ignoreWhitespace)
        let rn = merge(newRanges, units: newUnits, dropWhitespaceOnly: ignoreWhitespace)
        return (ro, rn)
    }

    /// Character-level diff of two words; nil when they share too little to be worth it.
    private static func charRefine(_ a: Token, _ b: Token, ignoreCase: Bool) -> ([InlineChange], [InlineChange])? {
        let ac = characters(a.text, base: a.start), bc = characters(b.text, base: b.start)
        var interner = Interner<String>()
        let ak = ac.map { interner.key(ignoreCase ? $0.text.lowercased() : $0.text) }
        let bk = bc.map { interner.key(ignoreCase ? $0.text.lowercased() : $0.text) }
        let (af, bf) = Myers.diff(ak, bk, discardUnmatched: false, minimal: true)
        let common = af.filter { !$0 }.count
        let longest = max(ac.count, bc.count)
        guard longest > 0, Double(common) / Double(longest) >= 0.5 else { return nil }
        var ra: [InlineChange] = [], rb: [InlineChange] = []
        for (k, t) in ac.enumerated() where af[k] { ra.append(InlineChange(location: t.start, length: t.length)) }
        for (k, t) in bc.enumerated() where bf[k] { rb.append(InlineChange(location: t.start, length: t.length)) }
        return (ra, rb)
    }

    /// Sorts and merges touching ranges, and ranges separated only by whitespace.
    static func merge(_ ranges: [InlineChange], units: [UInt16], dropWhitespaceOnly: Bool) -> [InlineChange] {
        let sorted = ranges.filter { $0.length > 0 }.sorted { $0.location < $1.location }
        var out: [InlineChange] = []
        func isSpace(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 || u == 0x0B || u == 0x0C || u == 0xA0 || u == 0x3000 }
        for r in sorted {
            if dropWhitespaceOnly {
                let slice = units[r.location..<min(units.count, r.location + r.length)]
                if slice.allSatisfy(isSpace) { continue }
            }
            if var last = out.last {
                let lastEnd = last.location + last.length
                if r.location <= lastEnd {
                    last.length = max(lastEnd, r.location + r.length) - last.location
                    out[out.count - 1] = last
                    continue
                }
                let gap = units[lastEnd..<r.location]
                if gap.allSatisfy(isSpace) {
                    last.length = r.location + r.length - last.location
                    out[out.count - 1] = last
                    continue
                }
            }
            out.append(r)
        }
        return out
    }
}
