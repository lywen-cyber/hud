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
        // Default-path tests must see the default 12:00 -> 04:00
        // window, not values left in the test host's defaults by
        // another run.
        UserDefaults.standard.removeObject(forKey: DayWindow.startKey)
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

@MainActor
final class TrainingSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    func testSetAndExerciseProgression() {
        var session = TrainingSession()
        XCTAssertEqual(TrainingSession.exercises.map(\.name),
                       ["深蹲", "推肩", "俯卧撑", "单臂划船"])
        XCTAssertTrue(TrainingSession.exercises.allSatisfy { $0.sets == 4 && $0.repetitions == 50 })
        XCTAssertEqual(TrainingSession.totalSets, 16)
        XCTAssertEqual(session.exercise?.name, "深蹲")
        XCTAssertEqual(session.setNumber, 1)
        XCTAssertEqual(session.repetitionsLeft, 50)
        session.finishSet(at: start)
        XCTAssertEqual(session.phase, .resting)
        session.skipRest()
        XCTAssertEqual(session.exercise?.name, "深蹲")
        XCTAssertEqual(session.setNumber, 2)
        for _ in 1..<4 {
            session.finishSet(at: start)
            if session.phase == .resting { session.skipRest() }
        }
        XCTAssertEqual(session.exercise?.name, "推肩")
        XCTAssertEqual(session.setNumber, 1)
        for _ in 4..<16 {
            session.finishSet(at: start)
            if session.phase == .resting { session.skipRest() }
        }
        XCTAssertEqual(session.phase, .finished)
        XCTAssertEqual(session.completedCount, 16)
    }

    func testRecordsAllSetsInExistingDailyCheck() {
        var data = HUDData()
        var session = TrainingSession()
        for _ in 0..<16 {
            let name = session.exercise!.name
            TrainingSession.recordSet(name, at: start, in: &data)
            session.finishSet(at: start)
            if session.phase == .resting { session.skipRest() }
        }
        let check = data.days[HUDStore.dayKey(start)]
        XCTAssertEqual(check?.plan, .training)
        for exercise in TrainingSession.exercises {
            XCTAssertEqual(check?.exerciseCounts?[exercise.name], exercise.sets)
        }
    }

    func testOneAMSessionWriteUsesPreviousDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let oneAM = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 1))!
        var data = HUDData()
        TrainingSession.recordSet("深蹲", at: oneAM, in: &data)
        XCTAssertEqual(HUDStore.dayKey(oneAM), "2026-12-20")
        XCTAssertEqual(data.days["2026-12-20"]?.exerciseCounts?["深蹲"], 1)
    }

    func testRestDefaultsToSixtySecondsAndCanSkip() {
        var session = TrainingSession()
        session.finishSet(at: start)
        XCTAssertEqual(session.restSecondsLeft(at: start), 60)
        XCTAssertFalse(session.updateRest(at: start.addingTimeInterval(59)))
        session.skipRest()
        XCTAssertEqual(session.phase, .active)
        XCTAssertEqual(session.setNumber, 2)
    }

    func testResumesAtFirstIncompleteSet() {
        let session = TrainingSession(counts: ["深蹲": 4, "推肩": 2])
        XCTAssertEqual(session.exercise?.name, "推肩")
        XCTAssertEqual(session.setNumber, 3)
    }

    func testOldBoxingAndFifthSetsDoNotCount() {
        let session = TrainingSession(counts: ["深蹲": 5, "推肩": 5,
                                               "俯卧撑": 5, "单臂划船": 5, "空击": 1])
        XCTAssertEqual(session.phase, .finished)
        XCTAssertEqual(session.completedCount, 16)
    }
}

// MARK: - Window shapes (P1-13): same-day, overnight, 24h

@MainActor
final class DayWindowShapeTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: DayWindow.startKey)
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                           hour: hour, minute: minute))!
    }

    /// The pre-fix rule: subtract the end hour, take the calendar day.
    private func oldDayKey(_ date: Date, endHour: Int) -> String {
        let shifted = calendar.date(byAdding: .hour, value: -endHour, to: date)!
        let c = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func testSameDayWindowTenAMStaysOnSameDay() {
        // P1-13: a 09:00-17:00 window must not shift a 10:00 check-in
        // to the previous day. Before start the day's window is still
        // ahead; at/after end the next day's window is ahead.
        let window = (startHour: 9, endHour: 17)
        XCTAssertEqual(HUDStore.dayKey(date(21, 0, 30), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 8, 59), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 9), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 10), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 16, 59), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 17), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-22")
        XCTAssertEqual(HUDStore.dayKey(date(21, 23, 30), startHour: window.startHour,
                                       endHour: window.endHour, calendar: calendar),
                       "2026-12-22")
    }

    func testOvernightWindowWithLaterStart() {
        // 20:00 -> 06:00: before 06:00 is the previous day's window;
        // the 06:00-20:00 gap belongs to the day ahead; 20:00 onward
        // is that day.
        XCTAssertEqual(HUDStore.dayKey(date(21, 5, 59), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-20")
        XCTAssertEqual(HUDStore.dayKey(date(21, 6), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 12), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 19, 59), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 20), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-21")
        XCTAssertEqual(HUDStore.dayKey(date(21, 23), startHour: 20, endHour: 6,
                                       calendar: calendar), "2026-12-21")
    }

    func testFullDayWindow() {
        // end == start is a 24h window starting at startHour.
        XCTAssertEqual(HUDStore.dayKey(date(21, 8, 59), startHour: 9, endHour: 9,
                                       calendar: calendar), "2026-12-20")
        XCTAssertEqual(HUDStore.dayKey(date(21, 9), startHour: 9, endHour: 9,
                                       calendar: calendar), "2026-12-21")
    }

    func testDefaultWindowMatchesOldRuleEveryFifteenMinutes() {
        // Preservation: for the default 12:00 -> 04:00 window the new
        // start/end rule must produce exactly the old keys, so no
        // stored record moves when the fix lands.
        var current = date(20, 0)
        let end = date(23, 0)
        while current < end {
            XCTAssertEqual(HUDStore.dayKey(current, calendar: calendar),
                           oldDayKey(current, endHour: 4),
                           "key moved at \(current)")
            current = calendar.date(byAdding: .minute, value: 15, to: current)!
        }
    }

    func testChangedOvernightEndMatchesOldRule() {
        // Same preservation check for a moved overnight end (06:00).
        var current = date(20, 0)
        let end = date(23, 0)
        while current < end {
            XCTAssertEqual(HUDStore.dayKey(current, endHour: 6, calendar: calendar),
                           oldDayKey(current, endHour: 6),
                           "key moved at \(current)")
            current = calendar.date(byAdding: .minute, value: 15, to: current)!
        }
    }

    func testDayDateIsIdempotent() {
        // dayKey(dayDate(t)) == dayKey(t) for both window shapes, so
        // the "最近七天" walk and fitnessFireDate never drift a day.
        let windows = [(startHour: 12, endHour: 4), (startHour: 9, endHour: 17)]
        for window in windows {
            var current = date(20, 0)
            let end = date(22, 0)
            while current < end {
                let key = HUDStore.dayKey(current, startHour: window.startHour,
                                          endHour: window.endHour, calendar: calendar)
                let roundTrip = HUDStore.dayKey(
                    HUDStore.dayDate(current, startHour: window.startHour,
                                     endHour: window.endHour, calendar: calendar),
                    startHour: window.startHour, endHour: window.endHour,
                    calendar: calendar)
                XCTAssertEqual(roundTrip, key, "dayDate not idempotent at \(current)")
                current = calendar.date(byAdding: .minute, value: 30, to: current)!
            }
        }
    }
}

// MARK: - Window end (P1-2): the training countdown deadline

@MainActor
final class DayWindowEndTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: DayWindow.startKey)
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                           hour: hour, minute: minute))!
    }

    func testDefaultWindowEndsNextDayFourAM() {
        // P1-2: at 01:00 the deadline is 04:00 today, not midnight.
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 1), calendar: calendar),
                       date(21, 4))
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 5), calendar: calendar),
                       date(22, 4))
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 15), calendar: calendar),
                       date(22, 4))
    }

    func testSameDayWindowEndsSameDay() {
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 10), startHour: 9, endHour: 17,
                                            calendar: calendar), date(21, 17))
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 18), startHour: 9, endHour: 17,
                                            calendar: calendar), date(22, 17))
    }

    func testOvernightWindowEndsNextDay() {
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 23), startHour: 20, endHour: 6,
                                            calendar: calendar), date(22, 6))
        XCTAssertEqual(HUDStore.dayWindowEnd(for: date(21, 1), startHour: 20, endHour: 6,
                                            calendar: calendar), date(21, 6))
    }
}
