import Foundation

/// Scores how well a typed query matches a candidate, as a subsequence: every query character
/// must appear in order, case ignored. Matches at word starts and runs of adjacent characters
/// score higher; gaps cost a little. Used by Go to File and the command palette. Value object.
public struct FuzzyMatch: Equatable, Sendable {
    public var score: Int
    /// Character offsets in the candidate that matched, ascending.
    public var positions: [Int]

    public init(score: Int, positions: [Int]) {
        self.score = score
        self.positions = positions
    }

    static let matchScore = 2
    static let consecutiveBonus = 6
    static let gapPenalty = 1
    static let maxLeadingPenalty = 6
    static let exactCaseBonus = 1

    /// The best match of `query` in `candidate`, or nil if some query character is missing.
    /// Whitespace in the query is ignored. An empty query matches everything with score 0.
    public static func match(_ query: String, in candidate: String) -> FuzzyMatch? {
        let q = Array(query.filter { !$0.isWhitespace })
        if q.isEmpty { return FuzzyMatch(score: 0, positions: []) }
        let c = Array(candidate)
        let n = c.count, m = q.count
        guard m <= n else { return nil }
        let ql = q.map(fold), cl = c.map(fold)

        // Quick subsequence check before the full alignment.
        var k = 0
        for ch in cl where k < m && ch == ql[k] { k += 1 }
        guard k == m else { return nil }

        let bonus = (0..<n).map { boundaryBonus(c, $0) }
        let none = Int.min / 4
        // score[i][j]: best score with q[i] matched at c[j]; from[i][j]: where q[i-1] matched.
        var score = [[Int]](repeating: [Int](repeating: none, count: n), count: m)
        var from = [[Int]](repeating: [Int](repeating: -1, count: n), count: m)

        for i in 0..<m {
            // Best earlier cell in row i-1, decayed by the gap to j.
            var runBest = none, runFrom = -1
            for j in 0..<n {
                if i > 0, j > 0 {
                    if runBest != none { runBest -= gapPenalty }
                    if score[i - 1][j - 1] > runBest { runBest = score[i - 1][j - 1]; runFrom = j - 1 }
                }
                guard cl[j] == ql[i] else { continue }
                // Smart case: a capital in the query rewards a capital in the candidate.
                let own = matchScore + bonus[j] + (q[i].isUppercase && c[j] == q[i] ? exactCaseBonus : 0)
                if i == 0 {
                    score[i][j] = own - min(j, maxLeadingPenalty)
                    continue
                }
                var best = none, origin = -1
                if j > 0, score[i - 1][j - 1] != none {
                    best = score[i - 1][j - 1] + consecutiveBonus
                    origin = j - 1
                }
                if runBest != none, runBest > best {
                    best = runBest
                    origin = runFrom
                }
                guard origin >= 0 else { continue }
                score[i][j] = best + own
                from[i][j] = origin
            }
        }

        var bestJ = -1, best = none
        for j in 0..<n where score[m - 1][j] > best { best = score[m - 1][j]; bestJ = j }
        guard bestJ >= 0 else { return nil }
        var positions = [Int](repeating: 0, count: m)
        var j = bestJ
        for i in stride(from: m - 1, through: 0, by: -1) {
            positions[i] = j
            j = from[i][j]
        }
        return FuzzyMatch(score: best, positions: positions)
    }

    private static func fold(_ c: Character) -> Character {
        c.lowercased().first ?? c
    }

    /// Extra score for matching at the start of a word: string start, after a separator,
    /// or a lower-to-upper case change (camelCase).
    static func boundaryBonus(_ c: [Character], _ j: Int) -> Int {
        guard j > 0 else { return 10 }
        let prev = c[j - 1], cur = c[j]
        if prev == "/" || prev == "\\" { return 10 }
        if prev == " " || prev == "_" || prev == "-" || prev == "." || prev == "▸" { return 8 }
        if prev.isLowercase && cur.isUppercase { return 7 }
        if !prev.isNumber && cur.isNumber { return 3 }
        return 0
    }
}

/// Ranks candidates for a query. Higher scores first; ties go to the shorter candidate,
/// then alphabetical.
public enum FuzzyRanker {
    public struct Result<Item>: Sendable where Item: Sendable {
        public var item: Item
        public var match: FuzzyMatch
    }

    public static func rank<Item: Sendable>(_ query: String, _ items: [Item], limit: Int,
                                            key: (Item) -> String) -> [Result<Item>] {
        var results: [(Result<Item>, String)] = []
        for item in items {
            let text = key(item)
            if let match = FuzzyMatch.match(query, in: text) { results.append((Result(item: item, match: match), text)) }
        }
        results.sort { a, b in
            if a.0.match.score != b.0.match.score { return a.0.match.score > b.0.match.score }
            if a.1.count != b.1.count { return a.1.count < b.1.count }
            return a.1.localizedStandardCompare(b.1) == .orderedAscending
        }
        return results.prefix(limit).map(\.0)
    }
}

/// A file offered by Go to File: its path relative to the open folder.
public struct QuickOpenFile: Equatable, Sendable {
    public var relativePath: String
    public var name: String { (relativePath as NSString).lastPathComponent }
    public var folder: String { (relativePath as NSString).deletingLastPathComponent }

    public init(relativePath: String) { self.relativePath = relativePath }
}

/// Go to File ranking: the file name counts most, the folder path breaks ties and lets
/// "src/app" style queries work.
public enum QuickOpenRanker {
    /// A ranked file with matched character offsets in its name and in its relative path.
    public struct Hit: Equatable, Sendable {
        public var file: QuickOpenFile
        public var score: Int
        /// Offsets into `file.name` (when the name alone matched).
        public var namePositions: [Int]
        /// Offsets into `file.relativePath` (when the match needed the folders).
        public var pathPositions: [Int]

        public init(file: QuickOpenFile, score: Int, namePositions: [Int], pathPositions: [Int]) {
            self.file = file
            self.score = score
            self.namePositions = namePositions
            self.pathPositions = pathPositions
        }
    }

    /// Bonus for a query found entirely in the file name.
    static let nameBonus = 25

    public static func rank(_ query: String, _ files: [QuickOpenFile], limit: Int) -> [Hit] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return files.prefix(limit).map { Hit(file: $0, score: 0, namePositions: [], pathPositions: []) }
        }
        var hits: [Hit] = []
        for file in files {
            let name = FuzzyMatch.match(trimmed, in: file.name)
            let path = FuzzyMatch.match(trimmed, in: file.relativePath)
            if let name, name.score + nameBonus >= (path?.score ?? Int.min) {
                hits.append(Hit(file: file, score: name.score + nameBonus, namePositions: name.positions, pathPositions: []))
            } else if let path {
                hits.append(Hit(file: file, score: path.score, namePositions: [], pathPositions: path.positions))
            }
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.file.name.count != b.file.name.count { return a.file.name.count < b.file.name.count }
            if a.file.relativePath.count != b.file.relativePath.count {
                return a.file.relativePath.count < b.file.relativePath.count
            }
            return a.file.relativePath < b.file.relativePath
        }
        return Array(hits.prefix(limit))
    }
}
