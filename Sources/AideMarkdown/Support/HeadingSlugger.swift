import Foundation

/// Generates GitHub-style heading anchors, deduplicating repeats with `-1`, `-2`, ...
///
/// Algorithm (matches github-slugger): lowercase, drop every character that is not a
/// letter, mark, number, connector punctuation, space or hyphen, then turn each space into `-`.
public struct HeadingSlugger: Sendable {
    private var occurrences: [String: Int] = [:]

    public init() {}

    /// Returns the base slug for `text` without deduplication.
    public static func slug(_ text: String) -> String {
        var out = ""
        for scalar in text.lowercased().unicodeScalars {
            let props = scalar.properties
            switch props.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .nonspacingMark, .spacingMark, .enclosingMark,
                 .decimalNumber, .letterNumber, .otherNumber,
                 .connectorPunctuation:
                out.unicodeScalars.append(scalar)
            default:
                if scalar == " " { out += "-" } else if scalar == "-" { out += "-" }
            }
        }
        return out
    }

    /// Returns a unique slug for `text` within this slugger's document.
    public mutating func uniqueSlug(_ text: String) -> String {
        var base = Self.slug(text)
        if base.isEmpty { base = "section" }
        var candidate = base
        if let count = occurrences[base] {
            var n = count
            repeat {
                n += 1
                candidate = "\(base)-\(n)"
            } while occurrences[candidate] != nil
            occurrences[base] = n
        } else {
            occurrences[base] = 0
        }
        if candidate != base { occurrences[candidate] = 0 }
        return candidate
    }
}
