import XCTest
@testable import HUDLite

/// Fitness check-in fixes (2026-12-24): pick a starting exercise,
/// cancel a set by tapping its cell again, and the per-set gold
/// reversal that goes with the cancel. Editor corrections still go
/// through GameRules.applyExerciseChange and never claw back.
@MainActor
final class HUDFitnessCheckinTests: XCTestCase {

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    /// Noon local time: unambiguous in any time zone (well past the
    /// 04:00 window boundary, well before midnight).
    private func noon(_ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    private func counts(_ pairs: (String, Int)...) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: pairs)
    }

    // MARK: - Starting exercise

    func testStartingAtPicksChosenExercise() {
        let session = TrainingSession(counts: [:], startingAt: 2)
        XCTAssertEqual(session.phase, .active)
        XCTAssertEqual(session.exercise?.name, "俯卧撑")
        XCTAssertEqual(session.setNumber, 1)
    }

    func testStartingAtSkipsCompletedExercise() {
        // 俯卧撑 already full: starting there falls through to the
        // next incomplete exercise.
        let session = TrainingSession(counts: counts(("俯卧撑", 4)), startingAt: 2)
        XCTAssertEqual(session.exercise?.name, "单臂划船")
    }

    func testStartingAtWrapsAround() {
        // Last two exercises full: starting at the last one wraps
        // back to the first incomplete exercise.
        let session = TrainingSession(counts: counts(("俯卧撑", 4), ("单臂划船", 4)), startingAt: 3)
        XCTAssertEqual(session.exercise?.name, "深蹲")
    }

    func testDefaultStartIsStillFirstIncomplete() {
        let session = TrainingSession(counts: counts(("深蹲", 4)))
        XCTAssertEqual(session.exercise?.name, "推肩")
    }

    // MARK: - Cancel a set (board toggle)

    func testUnrecordSetReversesOnlySetGold() {
        var data = HUDData()
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, GameRules.firstActionGold + GameRules.goldPerSet)
        XCTAssertTrue(TrainingSession.unrecordSet("深蹲", at: noon(21), in: &data))
        // The set's gold goes back; the first-record bonus stays
        // (showing up still counts).
        XCTAssertEqual(data.gold, GameRules.firstActionGold)
        XCTAssertEqual(data.days[HUDStore.dayKey(noon(21))]?.exerciseCounts?["深蹲"], 0)
    }

    func testUnrecordSetAtZeroDoesNothing() {
        var data = HUDData()
        XCTAssertFalse(TrainingSession.unrecordSet("深蹲", at: noon(21), in: &data))
        XCTAssertEqual(data.gold, 0)
    }

    func testRecordThenUnrecordRoundTrip() {
        var data = HUDData()
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        TrainingSession.recordSet("深蹲", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, GameRules.firstActionGold + 2 * GameRules.goldPerSet)
        XCTAssertTrue(TrainingSession.unrecordSet("深蹲", at: noon(21), in: &data))
        XCTAssertTrue(TrainingSession.unrecordSet("深蹲", at: noon(21), in: &data))
        XCTAssertEqual(data.gold, GameRules.firstActionGold)
        XCTAssertEqual(data.days[HUDStore.dayKey(noon(21))]?.exerciseCounts?["深蹲"], 0)
    }

    func testUnrecordKeepsRoutineBonusSticky() {
        var data = HUDData()
        // Fill the whole routine: first action + 16 sets + routine.
        for exercise in TrainingSession.exercises {
            for _ in 0..<exercise.sets {
                TrainingSession.recordSet(exercise.name, at: noon(21), in: &data)
            }
        }
        let fullGold = GameRules.firstActionGold
            + TrainingSession.totalSets * GameRules.goldPerSet
            + GameRules.routineGoldBonus
        XCTAssertEqual(data.gold, fullGold)
        // Cancel one set: only its gold goes back.
        XCTAssertTrue(TrainingSession.unrecordSet("单臂划船", at: noon(21), in: &data))
        XCTAssertEqual(data.gold, fullGold - GameRules.goldPerSet)
        // Re-do it: the routine bonus is not paid twice.
        TrainingSession.recordSet("单臂划船", at: noon(21), in: &data)
        XCTAssertEqual(data.gold, fullGold)
    }

    // MARK: - Editor corrections still do not claw back

    func testEditorDecreaseDoesNotClawBackGold() {
        var data = HUDData()
        let key = HUDStore.dayKey(noon(21))
        var after = DailyCheck()
        after.exerciseCounts = counts(("深蹲", 4))
        after.plan = .training
        data.days[key] = after
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: nil, newCheck: after)
        let goldAfterAdding = data.gold
        XCTAssertGreaterThan(goldAfterAdding, 0)
        // Correct 4 down to 2 in the editor: count drops, gold stays.
        var corrected = DailyCheck()
        corrected.exerciseCounts = counts(("深蹲", 2))
        corrected.plan = .training
        data.days[key] = corrected
        GameRules.applyExerciseChange(to: &data, dayKey: key, oldCheck: after, newCheck: corrected)
        XCTAssertEqual(data.gold, goldAfterAdding)
        XCTAssertEqual(data.days[key]?.exerciseCounts?["深蹲"], 2)
    }
}
