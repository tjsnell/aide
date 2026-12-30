import Foundation

/// Rules for pasting a picture into a markdown document: when a paste counts as a picture,
/// what the stored file is called, and how the document refers to it. Value logic; no I/O.
public enum ImagePaste {
    /// Whether a paste should store a picture rather than insert text.
    ///
    /// A copied file (Finder) carries its icon as a picture, and text copied from an office app
    /// carries a rendering of itself, so a picture only wins when nothing else was meant: no
    /// file, and no text other than the address the picture came from (browsers add that).
    public static func isImagePaste(hasImage: Bool, hasFile: Bool, text: String?) -> Bool {
        guard hasImage, !hasFile else { return false }
        let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        if text.contains(where: \.isWhitespace) { return false }
        let lower = text.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:image/")
    }

    /// A file name for a picture pasted into the document named `documentName`, not used by
    /// any of `existing` (compared without case): `notes-1.png`, `notes-2.png`, …
    public static func fileName(forDocument documentName: String?, existing: some Sequence<String>,
                                fileExtension: String = "png") -> String {
        var stem = ((documentName ?? "") as NSString).deletingPathExtension
        if stem.isEmpty { stem = "image" }
        let taken = Set(existing.map { $0.lowercased() })
        var n = 1
        while taken.contains("\(stem)-\(n).\(fileExtension)".lowercased()) { n += 1 }
        return "\(stem)-\(n).\(fileExtension)"
    }

    /// The path of `file` as seen from `directory` (both absolute), using `..` where needed.
    public static func relativePath(to file: String, from directory: String) -> String {
        let target = (file as NSString).standardizingPath.split(separator: "/").map(String.init)
        let base = (directory as NSString).standardizingPath.split(separator: "/").map(String.init)
        var common = 0
        while common < min(target.count, base.count), target[common] == base[common] { common += 1 }
        let up = Array(repeating: "..", count: base.count - common)
        let parts = up + target[common...]
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

    /// `path` written as a markdown link destination: spaces, brackets and other characters
    /// that would end the link early are percent-encoded.
    public static func destination(forPath path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "()<>[]%\"'`\\")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    /// The markdown that shows the picture at `destination`.
    public static func markdown(destination: String, alt: String = "") -> String {
        "![\(alt)](\(destination))"
    }

    /// `text` with links to `destinations` (as inserted earlier) pointing at `replacements`
    /// instead. Used when an untitled document gets a folder, to turn full paths into paths
    /// relative to it.
    public static func relinking(_ text: String, _ replacements: [String: String]) -> String {
        var result = text
        // Longest first, so one destination that begins with another is not cut short.
        for (old, new) in replacements.sorted(by: { $0.key.count > $1.key.count }) where old != new {
            result = result.replacingOccurrences(of: "](\(old))", with: "](\(new))")
        }
        return result
    }
}
