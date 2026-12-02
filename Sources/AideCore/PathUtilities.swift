import Foundation

public extension URL {
    /// This file's path relative to the first of `roots` that contains it, including the file
    /// name (e.g. `docs/usage.md`). Symlinks and `..` are resolved on both sides. Nil when no
    /// root contains it, or when it is a root itself.
    func relativePath(inAnyOf roots: [URL]) -> String? {
        let target = standardizedFileURL.resolvingSymlinksInPath().path
        for root in roots {
            var base = root.standardizedFileURL.resolvingSymlinksInPath().path
            if !base.hasSuffix("/") { base += "/" }
            if target.hasPrefix(base), target.count > base.count {
                return String(target.dropFirst(base.count))
            }
        }
        return nil
    }
}
