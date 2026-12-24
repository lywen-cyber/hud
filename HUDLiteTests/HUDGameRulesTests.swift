import XCTest
@testable import HUDLite

/// Game rules: numbers follow real actions (see GameRules in HUDStore).
/// Rewards are computed from before/after diffs, so each test builds a
/// HUDData value, applies a change, and asserts the numbers.
@MainActor
final class HUDGameRulesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // Default-path tests must see the default 04:00 end, not a
        // value left in the test host's defaults by another run.
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    /// Noon local time: unambiguous in any time zone (well past the
    /// 04:00 window boundary, well before midnight).
    private func noon(_ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    /// A DailyCheck whose counts total `total` sets, filled in
    /// exercise order so totals are exact.
    private func checkWithCounts(_ total: Int) -> DailyCheck {
        var left = total
        var counts: [String: Int] = [:]
        for exercise in TrainingSession.exercises {
            let take = min(left, exercise.sets)
            counts[exercise.name] = take
            left -= take
        }
        var check = DailyCheck()
        check.exerciseCounts = counts
        check.plan = .training
        return check
    }

    func testFirstSetEarnsFirstActionPlusSetGold() {
        var data = HUDData()
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, GameRules.firstActionGold + GameRules.goldPerSet)
        XCTAssertEqual(data.days[HUDStore.dayKey(noon(21))]?.exerciseCounts?["深蹲"], 1)
    }

    func testSecondSetSameDayEarnsOnlySetGold() {
        var data = HUDData()
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, GameRules.firstActionGold + 2 * GameRules.goldPerSet)
    }

    func testTapAtCapEarnsNothing() {
        var data = HUDData()
        let key = HUDStore.dayKey(noon(21))
        data.days[key] = checkWithCounts(4) // 深蹲 already full
        let goldBefore = data.gold
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, goldBefore)
        XCTAssertEqual(data.days[key]?.exerciseCounts?["深蹲"], 4)
    }

    func testRoutineCompletionPaysBonusOnce() {
        var data = HUDData()
        var session = TrainingSession()
        for _ in 0..<16 {
            let name = session.exercise!.name
            TrainingSession.recordSet(name, at: noon(21), in: &data)
            session.finishSet(at: noon(21))
            if session.phase == .resting { session.skipRest() }
        }
        let key = HUDStore.dayKey(noon(21))
        XCTAssertEqual(data.gold,
                       GameRules.firstActionGold
                       + 16 * GameRules.goldPerSet
                       + GameRules.routineGoldBonus)
        XCTAssertEqual(data.days[key]?.energy, 4)
        XCTAssertEqual(data.days[key]?.focus, 4)
        XCTAssertEqual(data.willFilled, 1)
        XCTAssertTrue(data.rewardedRoutineDays.contains(key))
    }

    func testRoutineBonusNotPaidTwiceAfterEditDownAndUp() {
        var data = HUDData()
        let key = HUDStore.dayKey(noon(21))
        data.gold = 47
        data.willFilled = 1
        data.rewardedRoutineDays = [key]
        let oldCheck = checkWithCounts(15)
        let newCheck = checkWithCounts(16)
        data.days[key] = newCheck
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: oldCheck, newCheck: newCheck)
        // Only the one added set pays; the routine bonus does not repeat,
        // and the stats do not move again.
        XCTAssertEqual(data.gold, 47 + GameRules.goldPerSet)
        XCTAssertEqual(data.willFilled, 1)
        XCTAssertEqual(data.days[key]?.energy, 3)
    }

    func testEditorAddingSeveralSetsPaysEach() {
        var data = HUDData()
        let key = HUDStore.dayKey(noon(21))
        data.days[key] = checkWithCounts(2)
        let oldCheck = checkWithCounts(2)
        let newCheck = checkWithCounts(5)
        data.days[key] = newCheck
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: oldCheck, newCheck: newCheck)
        XCTAssertEqual(data.gold, 3 * GameRules.goldPerSet)
    }

    func testEditorRemovingSetsEarnsNothing() {
        var data = HUDData()
        data.gold = 20
        let key = HUDStore.dayKey(noon(21))
        let oldCheck = checkWithCounts(5)
        let newCheck = checkWithCounts(2)
        data.days[key] = newCheck
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: oldCheck, newCheck: newCheck)
        XCTAssertEqual(data.gold, 20)
    }

    func testMissionCompletionPaysOnce() {
        var data = HUDData()
        let id = UUID()
        GameRules.applyMissionCompletion(to: &data, missionID: id)
        XCTAssertEqual(data.gold, GameRules.missionGold)
        XCTAssertEqual(data.willFilled, GameRules.missionWillBonus)
        GameRules.applyMissionCompletion(to: &data, missionID: id)
        XCTAssertEqual(data.gold, GameRules.missionGold)
        XCTAssertEqual(data.willFilled, GameRules.missionWillBonus)
    }

    func testIdleDayDecaysWill() {
        var data = HUDData()
        data.willFilled = 3
        data.lastSettledDay = "2026-12-19"
        GameRules.settleIdleDay(&data, todayKey: "2026-12-21", yesterdayKey: "2026-12-20")
        XCTAssertEqual(data.willFilled, 2)
        XCTAssertEqual(data.lastSettledDay, "2026-12-21")
    }

    func testActiveYesterdayNoDecay() {
        var data = HUDData()
        data.willFilled = 3
        data.lastSettledDay = "2026-12-19"
        data.days["2026-12-20"] = DailyCheck()
        GameRules.settleIdleDay(&data, todayKey: "2026-12-21", yesterdayKey: "2026-12-20")
        XCTAssertEqual(data.willFilled, 3)
        XCTAssertEqual(data.lastSettledDay, "2026-12-21")
    }

    func testFirstLaunchMarksDayWithoutDecay() {
        var data = HUDData()
        data.willFilled = 3
        GameRules.settleIdleDay(&data, todayKey: "2026-12-21", yesterdayKey: "2026-12-20")
        XCTAssertEqual(data.willFilled, 3)
        XCTAssertEqual(data.lastSettledDay, "2026-12-21")
    }

    func testAlreadySettledIsNoOp() {
        var data = HUDData()
        data.willFilled = 3
        data.lastSettledDay = "2026-12-21"
        GameRules.settleIdleDay(&data, todayKey: "2026-12-21", yesterdayKey: "2026-12-20")
        XCTAssertEqual(data.willFilled, 3)
    }

    func testWillDecayFloorsAtZero() {
        var data = HUDData()
        data.willFilled = 0
        data.lastSettledDay = "2026-12-19"
        GameRules.settleIdleDay(&data, todayKey: "2026-12-21", yesterdayKey: "2026-12-20")
        XCTAssertEqual(data.willFilled, 0)
    }

    func testGoldClampsAtWalletCap() {
        var data = HUDData()
        data.gold = 99998
        let key = HUDStore.dayKey(noon(21))
        data.days[key] = checkWithCounts(0)
        let oldCheck = checkWithCounts(0)
        let newCheck = checkWithCounts(1)
        data.days[key] = newCheck
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: oldCheck, newCheck: newCheck)
        XCTAssertEqual(data.gold, 99999)
    }

    func testOldFileDecodesWithoutGameFields() throws {
        let json = """
        {"missions": [], "days": {}, "ideas": [], "crew": [],
         "reserve": 0, "monthlyCost": 0, "readIDs": []}
        """
        let data = try JSONDecoder().decode(HUDData.self, from: Data(json.utf8))
        XCTAssertNil(data.lastSettledDay)
        XCTAssertTrue(data.rewardedRoutineDays.isEmpty)
        XCTAssertTrue(data.rewardedMissionIDs.isEmpty)
        XCTAssertEqual(data.gold, 0)
    }

    func testStoreSettleDayIfNeededDecaysOnce() {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-game-test-\(UUID().uuidString)")
        let store = HUDStore(file: dir.appending(path: "state.json"))
        let now = noon(21)
        XCTAssertEqual(HUDStore.dayKey(now), "2026-12-21")
        _ = store.update { $0.willFilled = 2; $0.lastSettledDay = "2026-12-19" }
        store.settleDayIfNeeded(now: now)
        XCTAssertEqual(store.data.willFilled, 1)
        XCTAssertEqual(store.data.lastSettledDay, "2026-12-21")
        // Second call the same day is a no-op.
        store.settleDayIfNeeded(now: now)
        XCTAssertEqual(store.data.willFilled, 1)
    }
}
