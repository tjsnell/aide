// CONTRACT STUBS — owned by the Engine agent.
import Foundation
import AideCore

/// Myers O(ND) line diff with intra-line word/char refinement.
public struct DiffEngine: DiffComputing {
    public init() {}
    public func diff(old: String, new: String, options: DiffOptions) -> FileDiff { .empty }
    public func sideBySideRows(for diff: FileDiff) -> [SideBySideRow] { [] }
    public func unifiedPatch(for diff: FileDiff, oldName: String, newName: String) -> String { "" }
}
