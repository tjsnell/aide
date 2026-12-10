import XCTest
@testable import AideCore

final class ContentZoomTests: XCTestCase {
    func testStepsInAndOut() {
        XCTAssertEqual(ContentZoom.zoomedIn(from: 1.0), 1.1)
        XCTAssertEqual(ContentZoom.zoomedOut(from: 1.0), 0.9)
        XCTAssertEqual(ContentZoom.zoomedIn(from: 0.67), 0.75)
        XCTAssertNil(ContentZoom.zoomedIn(from: 3.0))
        XCTAssertNil(ContentZoom.zoomedOut(from: 0.5))
    }

    func testOffStepValuesSnapToNeighbours() {
        XCTAssertEqual(ContentZoom.zoomedIn(from: 1.2), 1.25)
        XCTAssertEqual(ContentZoom.zoomedOut(from: 1.2), 1.1)
    }

    func testRoundTripReturnsToActualSize() {
        var zoom = ContentZoom.actualSize
        for _ in 0..<3 { zoom = ContentZoom.zoomedIn(from: zoom)! }
        for _ in 0..<3 { zoom = ContentZoom.zoomedOut(from: zoom)! }
        XCTAssertEqual(zoom, ContentZoom.actualSize)
    }

    func testCurrentClampsStoredValue() {
        let defaults = UserDefaults(suiteName: "ContentZoomTests-\(UUID())")!
        XCTAssertEqual(ContentZoom.current(in: defaults), 1.0)
        defaults.set(9.0, forKey: SettingsKey.contentZoom)
        XCTAssertEqual(ContentZoom.current(in: defaults), 3.0)
        defaults.set(0.1, forKey: SettingsKey.contentZoom)
        XCTAssertEqual(ContentZoom.current(in: defaults), 0.5)
        XCTAssertEqual(ContentZoom.clamp(.nan), 1.0)
        defaults.set("1.5", forKey: SettingsKey.contentZoom)
        XCTAssertEqual(ContentZoom.current(in: defaults), 1.5, "text values are read too")
    }

    func testPercent() {
        XCTAssertEqual(ContentZoom.percent(1.25), "125%")
        XCTAssertEqual(ContentZoom.percent(0.67), "67%")
    }
}
