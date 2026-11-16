import Foundation

/// Options controlling diff computation.
public struct DiffOptions: Hashable, Sendable {
    public var ignoreWhitespace: Bool
    public var ignoreCase: Bool
    /// Lines of unchanged context around each hunk. `Int.max` = whole file.
    public var contextLines: Int
    /// Compute intra-line (word/character) changes for modified line pairs.
    public var inlineChanges: Bool

    public init(ignoreWhitespace: Bool = false, ignoreCase: Bool = false, contextLines: Int = 3, inlineChanges: Bool = true) {
        self.ignoreWhitespace = ignoreWhitespace; self.ignoreCase = ignoreCase
        self.contextLines = contextLines; self.inlineChanges = inlineChanges
    }

    public static let `default` = DiffOptions()
}

/// A changed character range within a line (UTF-16 offsets, NSRange-compatible).
public struct InlineChange: Hashable, Sendable {
    public var location: Int
    public var length: Int
    public init(location: Int, length: Int) { self.location = location; self.length = length }
    public var nsRange: NSRange { NSRange(location: location, length: length) }
}

public enum DiffLineKind: String, Hashable, Sendable {
    case context, added, removed
}

/// One line of a unified diff. Line numbers are 1-based; nil when not applicable.
public struct DiffLine: Hashable, Sendable, Identifiable {
    public var id: Int        // stable index within the FileDiff
    public var kind: DiffLineKind
    public var text: String
    public var oldLineNumber: Int?
    public var newLineNumber: Int?
    /// Changed ranges inside `text` (only for added/removed lines paired with a counterpart).
    public var inlineChanges: [InlineChange]

    public init(id: Int, kind: DiffLineKind, text: String, oldLineNumber: Int?, newLineNumber: Int?, inlineChanges: [InlineChange] = []) {
        self.id = id; self.kind = kind; self.text = text
        self.oldLineNumber = oldLineNumber; self.newLineNumber = newLineNumber
        self.inlineChanges = inlineChanges
    }
}

/// A contiguous group of changes with surrounding context.
public struct DiffHunk: Hashable, Sendable, Identifiable {
    public var id: Int
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    public var lines: [DiffLine]

    public init(id: Int, oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, lines: [DiffLine]) {
        self.id = id; self.oldStart = oldStart; self.oldCount = oldCount
        self.newStart = newStart; self.newCount = newCount; self.lines = lines
    }

    /// "@@ -a,b +c,d @@"
    public var header: String { "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@" }
}

/// One row of a side-by-side diff. Either side may be empty (padding).
public struct SideBySideRow: Hashable, Sendable, Identifiable {
    public var id: Int
    public var left: DiffLine?
    public var right: DiffLine?
    public init(id: Int, left: DiffLine?, right: DiffLine?) { self.id = id; self.left = left; self.right = right }
}

/// Result of comparing two versions of a text.
public struct FileDiff: Hashable, Sendable {
    public var hunks: [DiffHunk]
    public var additions: Int
    public var deletions: Int
    public var isBinary: Bool

    public init(hunks: [DiffHunk], additions: Int, deletions: Int, isBinary: Bool = false) {
        self.hunks = hunks; self.additions = additions; self.deletions = deletions; self.isBinary = isBinary
    }

    public var isIdentical: Bool { !isBinary && additions == 0 && deletions == 0 }
    public static let empty = FileDiff(hunks: [], additions: 0, deletions: 0)
}

/// Describes the two sides of a comparison for display.
public struct DiffSide: Hashable, Sendable {
    public var revision: RevisionRef
    public var path: String
    public var title: String
    public init(revision: RevisionRef, path: String, title: String) {
        self.revision = revision; self.path = path; self.title = title
    }
}

/// Computes diffs between texts. Implemented in AideDiff (`DiffEngine`).
public protocol DiffComputing: Sendable {
    func diff(old: String, new: String, options: DiffOptions) -> FileDiff
    /// Converts hunks into aligned rows for side-by-side display.
    func sideBySideRows(for diff: FileDiff) -> [SideBySideRow]
    /// Renders a standard unified diff patch text.
    func unifiedPatch(for diff: FileDiff, oldName: String, newName: String) -> String
}
