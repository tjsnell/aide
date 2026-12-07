import XCTest
@testable import AideCore

final class FileSortTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private lazy var base = Date(timeIntervalSince1970: 1_780_000_000)

    private lazy var items: [FileSortFields] = [
        FileSortFields(name: "b.md", isDirectory: false, modified: base),
        FileSortFields(name: "a10.md", isDirectory: false, modified: base.addingTimeInterval(2 * day)),
        FileSortFields(name: "a2.md", isDirectory: false, modified: nil),
        FileSortFields(name: "docs", isDirectory: true, modified: base.addingTimeInterval(-day)),
        FileSortFields(name: "Assets", isDirectory: true, modified: base.addingTimeInterval(3 * day)),
    ]

    private func names(_ order: FileSortOrder) -> [String] {
        order.sorted(items) { $0 }.map(\.name)
    }

    func testNameAscendingFoldersFirstIsFinderOrder() {
        XCTAssertEqual(names(.default), ["Assets", "docs", "a2.md", "a10.md", "b.md"])
    }

    func testNameDescending() {
        XCTAssertEqual(names(FileSortOrder(key: .name, ascending: false)), ["docs", "Assets", "b.md", "a10.md", "a2.md"])
    }

    func testNewestFirstKeepsFoldersOnTopAndUndatedLast() {
        XCTAssertEqual(names(FileSortOrder(key: .dateModified, ascending: false)),
                       ["Assets", "docs", "a10.md", "b.md", "a2.md"])
    }

    func testOldestFirstWithFoldersMixedIn() {
        XCTAssertEqual(names(FileSortOrder(key: .dateModified, ascending: true, foldersFirst: false)),
                       ["docs", "b.md", "a10.md", "Assets", "a2.md"])
    }

    func testEqualDatesFallBackToName() {
        let same = [FileSortFields(name: "z", isDirectory: false, modified: base),
                    FileSortFields(name: "a", isDirectory: false, modified: base)]
        XCTAssertEqual(FileSortOrder(key: .dateModified, ascending: false).sorted(same) { $0 }.map(\.name), ["a", "z"])
    }

    func testCurrentReadsDefaultsAndKeyDirection() {
        let defaults = UserDefaults(suiteName: "FileSortTests-\(UUID())")!
        XCTAssertEqual(FileSortOrder.current(in: defaults), .default)
        defaults.set(FileSortKey.dateModified.rawValue, forKey: SettingsKey.fileTreeSortKey)
        XCTAssertEqual(FileSortOrder.current(in: defaults), FileSortOrder(key: .dateModified, ascending: false))
        defaults.set(true, forKey: SettingsKey.fileTreeSortAscending)
        defaults.set(false, forKey: SettingsKey.fileTreeFoldersFirst)
        XCTAssertEqual(FileSortOrder.current(in: defaults),
                       FileSortOrder(key: .dateModified, ascending: true, foldersFirst: false))
    }

    func testShortDateFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15))!
        func short(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 5) -> String {
            FileDateFormat.short(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!,
                                 now: now, calendar: calendar, locale: locale)
        }
        XCTAssertEqual(short(2026, 12, 7).replacingOccurrences(of: "\u{202F}", with: " "), "9:05 AM")
        XCTAssertEqual(short(2026, 12, 6), "Yesterday")
        XCTAssertEqual(short(2026, 3, 14), "Mar 14")
        XCTAssertEqual(short(2025, 3, 14), "Mar 14, 2025")
    }
}
