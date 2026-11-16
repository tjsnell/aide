import Foundation

/// Myers O(ND) difference algorithm over interned sequences (linear-space, bidirectional
/// "middle snake" variant, modelled on git's xdiff `xdl_recs_cmp` / `xdl_split`).
///
/// The output is a pair of "changed" flag arrays, one per input: `old[i] == true` means
/// element `i` of `a` is deleted, `new[j] == true` means element `j` of `b` is inserted.
/// Unchanged elements of `a` and `b` correspond 1:1 in order.
enum Myers {
    /// Minimum cost after which the search stops insisting on a minimal edit script and
    /// accepts the furthest-reaching split (keeps pathological inputs fast).
    static let minimumMaxCost = 256

    /// Computes change flags for two sequences of interned keys.
    /// - Parameters:
    ///   - discardUnmatched: when true, elements that never occur in the other sequence are
    ///     marked changed up front and excluded from the O(ND) search (as xdiff does). This makes
    ///     heavily rewritten inputs cheap.
    ///   - minimal: when true, never fall back to the approximate split.
    static func diff(_ a: [Int], _ b: [Int], discardUnmatched: Bool = true, minimal: Bool = false) -> (old: [Bool], new: [Bool]) {
        var oldChanged = [Bool](repeating: false, count: a.count)
        var newChanged = [Bool](repeating: false, count: b.count)

        // Trim common prefix and suffix.
        var start = 0
        var endA = a.count, endB = b.count
        while start < endA, start < endB, a[start] == b[start] { start += 1 }
        while endA > start, endB > start, a[endA - 1] == b[endB - 1] { endA -= 1; endB -= 1 }

        if start == endA {
            for j in start..<endB { newChanged[j] = true }
            return (oldChanged, newChanged)
        }
        if start == endB {
            for i in start..<endA { oldChanged[i] = true }
            return (oldChanged, newChanged)
        }

        // Optionally discard elements that do not appear on the other side at all.
        var ra: [Int] = [], rb: [Int] = []
        var ia: [Int] = [], ib: [Int] = []
        ra.reserveCapacity(endA - start); ia.reserveCapacity(endA - start)
        rb.reserveCapacity(endB - start); ib.reserveCapacity(endB - start)
        if discardUnmatched {
            var inB = Set<Int>(minimumCapacity: endB - start)
            for j in start..<endB { inB.insert(b[j]) }
            var inA = Set<Int>(minimumCapacity: endA - start)
            for i in start..<endA { inA.insert(a[i]) }
            for i in start..<endA {
                if inB.contains(a[i]) { ra.append(a[i]); ia.append(i) } else { oldChanged[i] = true }
            }
            for j in start..<endB {
                if inA.contains(b[j]) { rb.append(b[j]); ib.append(j) } else { newChanged[j] = true }
            }
        } else {
            ra = Array(a[start..<endA]); ia = Array(start..<endA)
            rb = Array(b[start..<endB]); ib = Array(start..<endB)
        }

        let (rcA, rcB) = compare(ra, rb, minimal: minimal)
        for (k, changed) in rcA.enumerated() where changed { oldChanged[ia[k]] = true }
        for (k, changed) in rcB.enumerated() where changed { newChanged[ib[k]] = true }
        return (oldChanged, newChanged)
    }

    // MARK: - Core

    private struct Range4 { var off1, lim1, off2, lim2: Int; var needMin: Bool }

    /// Divide-and-conquer Myers over the full sequences (no discarding).
    private static func compare(_ a: [Int], _ b: [Int], minimal: Bool) -> ([Bool], [Bool]) {
        let n1 = a.count, n2 = b.count
        var rcA = [Bool](repeating: false, count: n1)
        var rcB = [Bool](repeating: false, count: n2)
        if n1 == 0 || n2 == 0 {
            for i in 0..<n1 { rcA[i] = true }
            for j in 0..<n2 { rcB[j] = true }
            return (rcA, rcB)
        }

        let ndiags = n1 + n2 + 3
        let maxCost = max(minimumMaxCost, bogoSqrt(ndiags))
        let offset = n2 + 1
        var kvdf = [Int](repeating: 0, count: ndiags)
        var kvdb = [Int](repeating: 0, count: ndiags)

        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                kvdf.withUnsafeMutableBufferPointer { fbuf in
                    kvdb.withUnsafeMutableBufferPointer { bbuf in
                        let kf = fbuf.baseAddress! + offset
                        let kb = bbuf.baseAddress! + offset
                        var stack: [Range4] = [Range4(off1: 0, lim1: n1, off2: 0, lim2: n2, needMin: minimal)]
                        while var r = stack.popLast() {
                            while r.off1 < r.lim1, r.off2 < r.lim2, pa[r.off1] == pb[r.off2] { r.off1 += 1; r.off2 += 1 }
                            while r.off1 < r.lim1, r.off2 < r.lim2, pa[r.lim1 - 1] == pb[r.lim2 - 1] { r.lim1 -= 1; r.lim2 -= 1 }
                            if r.off1 == r.lim1 {
                                for j in r.off2..<r.lim2 { rcB[j] = true }
                                continue
                            }
                            if r.off2 == r.lim2 {
                                for i in r.off1..<r.lim1 { rcA[i] = true }
                                continue
                            }
                            let s = split(pa, pb, r, kf, kb, maxCost)
                            let degenerate = (s.i1 == r.off1 && s.i2 == r.off2) || (s.i1 == r.lim1 && s.i2 == r.lim2)
                                || s.i1 < r.off1 || s.i1 > r.lim1 || s.i2 < r.off2 || s.i2 > r.lim2
                            if degenerate {
                                // Should not happen; stay correct by treating the block as replaced.
                                for i in r.off1..<r.lim1 { rcA[i] = true }
                                for j in r.off2..<r.lim2 { rcB[j] = true }
                                continue
                            }
                            stack.append(Range4(off1: s.i1, lim1: r.lim1, off2: s.i2, lim2: r.lim2, needMin: s.minHi))
                            stack.append(Range4(off1: r.off1, lim1: s.i1, off2: r.off2, lim2: s.i2, needMin: s.minLo))
                        }
                    }
                }
            }
        }
        return (rcA, rcB)
    }

    private struct SplitPoint { var i1: Int; var i2: Int; var minLo: Bool; var minHi: Bool }

    /// Finds the middle snake of the box, or an approximate split once the cost exceeds `maxCost`.
    /// Diagonals are indexed by `k = x - y` in absolute coordinates.
    private static func split(_ a: UnsafeBufferPointer<Int>, _ b: UnsafeBufferPointer<Int>, _ r: Range4,
                              _ kvdf: UnsafeMutablePointer<Int>, _ kvdb: UnsafeMutablePointer<Int>,
                              _ maxCost: Int) -> SplitPoint {
        let off1 = r.off1, lim1 = r.lim1, off2 = r.off2, lim2 = r.lim2
        let dmin = off1 - lim2, dmax = lim1 - off2
        let fmid = off1 - off2, bmid = lim1 - lim2
        let odd = ((fmid - bmid) & 1) != 0
        var fmin = fmid, fmax = fmid
        var bmin = bmid, bmax = bmid
        kvdf[fmid] = off1
        kvdb[bmid] = lim1
        let lineMax = Int.max / 4

        var ec = 1
        while true {
            // Forward step.
            if fmin > dmin { fmin -= 1; kvdf[fmin - 1] = -1 } else { fmin += 1 }
            if fmax < dmax { fmax += 1; kvdf[fmax + 1] = -1 } else { fmax -= 1 }
            var d = fmax
            while d >= fmin {
                var i1 = kvdf[d - 1] >= kvdf[d + 1] ? kvdf[d - 1] + 1 : kvdf[d + 1]
                var i2 = i1 - d
                while i1 < lim1, i2 < lim2, a[i1] == b[i2] { i1 += 1; i2 += 1 }
                kvdf[d] = i1
                if odd, bmin <= d, d <= bmax, kvdb[d] <= i1 {
                    return SplitPoint(i1: i1, i2: i2, minLo: true, minHi: true)
                }
                d -= 2
            }

            // Backward step.
            if bmin > dmin { bmin -= 1; kvdb[bmin - 1] = lineMax } else { bmin += 1 }
            if bmax < dmax { bmax += 1; kvdb[bmax + 1] = lineMax } else { bmax -= 1 }
            d = bmax
            while d >= bmin {
                var i1 = kvdb[d - 1] < kvdb[d + 1] ? kvdb[d - 1] : kvdb[d + 1] - 1
                var i2 = i1 - d
                while i1 > off1, i2 > off2, a[i1 - 1] == b[i2 - 1] { i1 -= 1; i2 -= 1 }
                kvdb[d] = i1
                if !odd, fmin <= d, d <= fmax, i1 <= kvdf[d] {
                    return SplitPoint(i1: i1, i2: i2, minLo: true, minHi: true)
                }
                d -= 2
            }

            if !r.needMin && ec >= maxCost {
                // Too expensive: split at the furthest-reaching point found so far.
                var fbest = -1, fbest1 = -1
                d = fmax
                while d >= fmin {
                    var i1 = min(kvdf[d], lim1)
                    var i2 = i1 - d
                    if lim2 < i2 { i1 = lim2 + d; i2 = lim2 }
                    if fbest < i1 + i2 { fbest = i1 + i2; fbest1 = i1 }
                    d -= 2
                }
                var bbest = lineMax, bbest1 = lineMax
                d = bmax
                while d >= bmin {
                    var i1 = max(off1, kvdb[d])
                    var i2 = i1 - d
                    if i2 < off2 { i1 = off2 + d; i2 = off2 }
                    if i1 + i2 < bbest { bbest = i1 + i2; bbest1 = i1 }
                    d -= 2
                }
                if (lim1 + lim2) - bbest < fbest - (off1 + off2) {
                    return SplitPoint(i1: fbest1, i2: fbest - fbest1, minLo: true, minHi: false)
                } else {
                    return SplitPoint(i1: bbest1, i2: bbest - bbest1, minLo: false, minHi: true)
                }
            }
            ec += 1
        }
    }

    /// Cheap integer square root approximation (power of two), as in xdiff.
    private static func bogoSqrt(_ n: Int) -> Int {
        var i = 1
        while n > 0 && i * i < n { i *= 2 }
        return i
    }
}

/// Interns hashable values into dense integer keys so the diff core compares ints.
struct Interner<T: Hashable> {
    private var table: [T: Int] = [:]
    mutating func key(_ value: T) -> Int {
        if let k = table[value] { return k }
        let k = table.count
        table[value] = k
        return k
    }
}
