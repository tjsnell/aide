import Foundation

/// One batch of file-system change events for an open folder, sorted into what each part of
/// the app has to redo: which folder listings changed, whether git's state moved (commit,
/// checkout, staging), and whether everything must be re-read. Value object; no I/O.
public struct FileChangeBatch: Equatable, Sendable {
    /// Changed paths outside `.git` and outside ignored folders (absolute, standardized).
    public var changedPaths: Set<String> = []
    /// Folders whose listing may have changed: the parent of each changed path.
    public var directories: Set<String> = []
    /// HEAD, the index or a ref changed.
    public var gitStateChanged = false
    /// The OS dropped events or the watched folder itself moved; re-read everything.
    public var needsFullRescan = false

    public var isEmpty: Bool { changedPaths.isEmpty && !gitStateChanged && !needsFullRescan }

    /// Git status depends on working-tree files as well as on git's own state.
    public var refreshesGitStatus: Bool { gitStateChanged || needsFullRescan || !changedPaths.isEmpty }

    public init() {}

    /// - Parameters:
    ///   - paths: absolute paths reported by the watcher.
    ///   - root: the watched folder.
    ///   - gitDirectory: the repository's `.git` folder, if the folder is in a repository.
    ///   - ignoredNames: folder and file names never shown (e.g. `node_modules`); changes
    ///     inside them are dropped so builds don't churn the tree.
    ///   - rescan: the watcher asked for a full rescan.
    public init(paths: [String], root: String, gitDirectory: String?, ignoredNames: Set<String>,
                rescan: Bool = false) {
        needsFullRescan = rescan
        let root = Self.trimmed(root)
        let gitDir = gitDirectory.map(Self.trimmed)
        for raw in paths {
            let path = Self.trimmed(raw)
            if path == root {
                continue
            }
            if let gitDir, path == gitDir || path.hasPrefix(gitDir + "/") {
                if Self.isGitStatePath(String(path.dropFirst(gitDir.count))) { gitStateChanged = true }
                continue
            }
            let relative = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : (path as NSString).lastPathComponent
            let components = relative.split(separator: "/")
            if components.contains(where: { $0 == ".git" || ignoredNames.contains(String($0)) }) { continue }
            changedPaths.insert(path)
            directories.insert((path as NSString).deletingLastPathComponent)
        }
    }

    /// `rest` is the path inside `.git`, starting with "/" (or empty for `.git` itself).
    static func isGitStatePath(_ rest: String) -> Bool {
        let inside = rest.hasPrefix("/") ? String(rest.dropFirst()) : rest
        if inside.hasSuffix(".lock") { return false }
        switch inside {
        case "HEAD", "index", "packed-refs", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "ORIG_HEAD":
            return true
        default:
            return inside.hasPrefix("refs/")
        }
    }

    private static func trimmed(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

/// Menu shortcut text in the Mac style, e.g. "⇧⌘P".
public enum ShortcutLabel {
    public static func describe(key: String, command: Bool, shift: Bool, option: Bool, control: Bool) -> String {
        guard !key.isEmpty else { return "" }
        var shift = shift
        var keyText: String
        switch key {
        case "\u{1B}": keyText = "⎋"
        case "\r", "\u{3}": keyText = "↩"
        case "\t": keyText = "⇥"
        case " ": keyText = "Space"
        case "\u{8}", "\u{7F}": keyText = "⌫"
        case "\u{F728}": keyText = "⌦"
        case "\u{F700}": keyText = "↑"
        case "\u{F701}": keyText = "↓"
        case "\u{F702}": keyText = "←"
        case "\u{F703}": keyText = "→"
        case "\u{F72C}": keyText = "⇞"
        case "\u{F72D}": keyText = "⇟"
        case "\u{F729}": keyText = "↖"
        case "\u{F72B}": keyText = "↘"
        default:
            // An upper-case letter as the key equivalent means Shift is part of the shortcut.
            if key.count == 1, let ch = key.first, ch.isLetter, ch.isUppercase { shift = true }
            if let scalar = key.unicodeScalars.first, (0xF704...0xF70F).contains(scalar.value) {
                keyText = "F\(scalar.value - 0xF704 + 1)"
            } else {
                keyText = key.uppercased()
            }
        }
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        return text + keyText
    }
}
