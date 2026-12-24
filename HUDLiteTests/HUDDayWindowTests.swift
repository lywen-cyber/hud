import XCTest
@testable import HUDLite

/// DayWindow.describe coverage: the same function feeds the Appearance
/// page and the assistant context pack, so both must agree on same-day
/// vs overnight windows.
final class DayWindowTests: XCTestCase {
    func testDescribeSameDayWindow() {
        XCTAssertEqual(DayWindow.describe(start: 9, end: 17), "09:00 → 17:00")
    }

    func testDescribeOvernightWindow() {
        XCTAssertEqual(DayWindow.describe(start: 12, end: 4), "12:00 → 次日 04:00")
    }

    func testDescribeFullDayWindow() {
        // end == start is a full 24h window, so it ends the next day.
        XCTAssertEqual(DayWindow.describe(start: 9, end: 9), "09:00 → 次日 09:00")
    }

    func testIsOvernight() {
        XCTAssertFalse(DayWindow.isOvernight(start: 9, end: 17))
        XCTAssertTrue(DayWindow.isOvernight(start: 12, end: 4))
        XCTAssertTrue(DayWindow.isOvernight(start: 9, end: 9))
    }
}

/// The context pack's window line must use the same wording as the
/// Appearance page: a same-day window (09:00-17:00) must not say 次日.
@MainActor
final class DayWindowContextTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-daywindow-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: DayWindow.startKey)
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func tempStore() -> HUDStore {
        HUDStore(file: dir.appending(path: "state.json"))
    }

    func testContextWindowLineSameDay() {
        UserDefaults.standard.set(9, forKey: DayWindow.startKey)
        UserDefaults.standard.set(17, forKey: DayWindow.endKey)
        let context = AssistantContext.build(store: tempStore())
        XCTAssertTrue(context.now.contains("09:00 → 17:00"))
        XCTAssertFalse(context.now.contains("次日"))
    }

    func testContextWindowLineOvernight() {
        UserDefaults.standard.set(12, forKey: DayWindow.startKey)
        UserDefaults.standard.set(4, forKey: DayWindow.endKey)
        let context = AssistantContext.build(store: tempStore())
        XCTAssertTrue(context.now.contains("12:00 → 次日 04:00"))
    }
}
