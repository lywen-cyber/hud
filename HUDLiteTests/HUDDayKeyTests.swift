import XCTest
@testable import HUDLite

/// Day-key boundary coverage for the Today day window
/// (default 12:00 -> next day 04:00): 00:00-03:59 belongs to the
/// previous day's window, 04:00 onward to that day. A 01:00 check-in
/// must land on the previous day, matching the Today progress bar.
///
/// @MainActor because HUDStore (and its dayKey) is MainActor-isolated,
/// same as the store tests in HUDDataMigrationTests.
@MainActor
final class DayKeyTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    override func setUp() {
        super.setUp()
        // Default-path tests must see the default 04:00 end, not a
        // value left in the test host's defaults by another run.
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                           hour: hour, minute: minute))!
    }

    func testOneAMBelongsToPreviousDay() {
        XCTAssertEqual(HUDStore.dayKey(date(21, 1), calendar: calendar), "2026-12-20")
    }

    func testMidnightBelongsToPreviousDay() {
        XCTAssertEqual(HUDStore.dayKey(date(21, 0), calendar: calendar), "2026-12-20")
    }

    func testJustBeforeBoundaryBelongsToPreviousDay() {
        XCTAssertEqual(HUDStore.dayKey(date(21, 3, 59), calendar: calendar), "2026-12-20")
    }

    func testBoundaryBelongsToSameDay() {
        XCTAssertEqual(HUDStore.dayKey(date(21, 4), calendar: calendar), "2026-12-21")
    }

    func testDaytimeBelongsToSameDay() {
        XCTAssertEqual(HUDStore.dayKey(date(21, 12), calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 15, 30), calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 23, 59), calendar: calendar), "2026-12-21")
    }

    func testYearBoundary() {
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 2))!
        XCTAssertEqual(HUDStore.dayKey(newYear, calendar: calendar), "2026-12-31")
    }

    func testOneAMSaveLandsOnDaytimeRecord() {
        // A record written in the daytime, then edited again at 01:00:
        // both resolve to the same window-day key, so the 01:00 save
        // continues the daytime record instead of opening a new day.
        var data = HUDData()
        data.days["2026-12-20"] = DailyCheck(health: 4, energy: 3, focus: 5)
        let key = HUDStore.dayKey(date(21, 1), calendar: calendar)
        XCTAssertEqual(key, "2026-12-20")
        XCTAssertEqual(data.days[key]?.health, 4)
    }

    func testDayKeyFollowsConfiguredWindowEnd() {
        // A 06:00 window end moves the boundary with it.
        XCTAssertEqual(HUDStore.dayKey(date(21, 5), endHour: 6, calendar: calendar), "2026-12-20")
        XCTAssertEqual(HUDStore.dayKey(date(21, 6), endHour: 6, calendar: calendar), "2026-12-21")
    }
}
