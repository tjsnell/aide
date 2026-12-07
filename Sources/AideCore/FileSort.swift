import Foundation

/// What the sidebar file tree is sorted by.
public enum FileSortKey: String, CaseIterable, Codable, Sendable {
    case name, dateModified

    public var title: String {
        switch self {
        case .name: return "Name"
        case .dateModified: return "Date Modified"
        }
    }

    /// The direction a key starts in when chosen: A to Z for names, newest first for dates.
    public var defaultAscending: Bool { self == .name }
}

/// The fields a tree entry is sorted on. Value object.
public struct FileSortFields: Sendable {
    public var name: String
    public var isDirectory: Bool
    public var modified: Date?

    public init(name: String, isDirectory: Bool, modified: Date?) {
        self.name = name
        self.isDirectory = isDirectory
        self.modified = modified
    }
}

/// How the sidebar file tree orders a folder's entries. Value object; persisted in UserDefaults.
public struct FileSortOrder: Equatable, Sendable {
    public var key: FileSortKey
    /// Name: A to Z when true. Date: oldest first when true.
    public var ascending: Bool
    /// Folders are listed before files whatever the key.
    public var foldersFirst: Bool

    public init(key: FileSortKey = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    public static let `default` = FileSortOrder()

    public static func current(in defaults: UserDefaults = .standard) -> FileSortOrder {
        let key = defaults.string(forKey: SettingsKey.fileTreeSortKey).flatMap(FileSortKey.init(rawValue:)) ?? .name
        let ascending = defaults.object(forKey: SettingsKey.fileTreeSortAscending) as? Bool ?? key.defaultAscending
        let foldersFirst = defaults.object(forKey: SettingsKey.fileTreeFoldersFirst) as? Bool ?? true
        return FileSortOrder(key: key, ascending: ascending, foldersFirst: foldersFirst)
    }

    /// Strict ordering. Ties on the chosen key fall back to name (A to Z), so the order is stable.
    /// Entries without a date sort after dated ones in either direction.
    public func areInIncreasingOrder(_ a: FileSortFields, _ b: FileSortFields) -> Bool {
        if foldersFirst, a.isDirectory != b.isDirectory { return a.isDirectory }
        if key == .dateModified {
            switch (a.modified, b.modified) {
            case let (x?, y?) where x != y: return ascending ? x < y : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
        }
        let byName = a.name.localizedStandardCompare(b.name)
        if byName == .orderedSame { return false }
        let nameAscending = key == .name ? ascending : true
        return nameAscending ? byName == .orderedAscending : byName == .orderedDescending
    }

    public func sorted<T>(_ items: [T], fields: (T) -> FileSortFields) -> [T] {
        items.sorted { areInIncreasingOrder(fields($0), fields($1)) }
    }
}

/// Short timestamps for the file tree: the time for today, "Yesterday", the date without year this year,
/// and the full short date before that.
public enum FileDateFormat {
    public static func short(_ date: Date, now: Date = Date(), calendar: Calendar = .current,
                             locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                                   timeZone: calendar.timeZone))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = calendar.isDate(date, equalTo: now, toGranularity: .year)
            ? style.month(.abbreviated).day()
            : style.month(.abbreviated).day().year()
        return date.formatted(style)
    }

    /// Full date and time for tooltips.
    public static func long(_ date: Date, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .standard, locale: locale))
    }
}
