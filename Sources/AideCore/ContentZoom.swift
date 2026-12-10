import Foundation

/// App-wide zoom for document content (editor text, previews, Word and Excel views, diffs).
/// Separate from the preferred editor font size: Actual Size returns to 100% without touching it.
/// Steps match Safari's. Persisted as a Double under `SettingsKey.contentZoom`.
public enum ContentZoom {
    public static let steps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    public static let actualSize = 1.0

    public static func current(in defaults: UserDefaults = .standard) -> Double {
        // double(forKey:) also accepts the value written as text (`defaults write`, launch arguments).
        guard defaults.object(forKey: SettingsKey.contentZoom) != nil else { return actualSize }
        return clamp(defaults.double(forKey: SettingsKey.contentZoom))
    }

    /// The next step above `zoom`, or nil at the maximum.
    public static func zoomedIn(from zoom: Double) -> Double? {
        steps.first { $0 > zoom + 0.001 }
    }

    /// The next step below `zoom`, or nil at the minimum.
    public static func zoomedOut(from zoom: Double) -> Double? {
        steps.last { $0 < zoom - 0.001 }
    }

    public static func clamp(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return actualSize }
        return min(max(zoom, steps.first!), steps.last!)
    }

    /// "125%".
    public static func percent(_ zoom: Double) -> String { "\(Int((zoom * 100).rounded()))%" }
}
