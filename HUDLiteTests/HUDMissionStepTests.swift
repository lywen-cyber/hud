import XCTest
@testable import HUDLite

/// Mission step chain, second gap-fill: steps are editable data —
/// create / edit / delete / status must round-trip through the store,
/// and the progress helpers must follow the step states.
/// @MainActor because the store is MainActor-isolated, same as the
/// other store tests.
@MainActor
final class MissionStepTests: XCTestCase {

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "hud-step-test-\(UUID().uuidString)")
            .appending(path: "state.json")
    }

    private func missionWithSteps() -> Mission {
        var mission = Mission()
        mission.title = "主线"
        var first = MissionStep()
        first.title = "第一步"
        first.detail = "细节"
        first.tool = "聊天"
        first.needsConfirmation = true
        first.state = .done
        var second = MissionStep()
        second.title = "第二步"
        second.state = .blocked
        mission.steps = [first, second]
        return mission
    }

    func testStepStatesCoverAllFive() {
        XCTAssertEqual(MissionStep.State.allCases.map(\.rawValue),
                       ["待处理", "进行中", "等确认", "做完", "卡住"])
    }

    func testDoneCountAndCurrentStepFollowStates() {
        let mission = missionWithSteps()
        XCTAssertEqual(mission.doneStepCount, 1)
        XCTAssertEqual(mission.currentStep?.title, "第二步")
    }

    func testStepsRoundTripThroughStore() {
        let file = tempFile()
        let store = HUDStore(file: file)
        let mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        store.flushPendingWrites()
        let reloaded = HUDStore(file: file)
        let saved = reloaded.data.missions.first(where: { $0.id == mission.id })
        XCTAssertEqual(saved?.steps.count, 2)
        XCTAssertEqual(saved?.steps[0].title, "第一步")
        XCTAssertEqual(saved?.steps[0].detail, "细节")
        XCTAssertEqual(saved?.steps[0].tool, "聊天")
        XCTAssertEqual(saved?.steps[0].needsConfirmation, true)
        XCTAssertEqual(saved?.steps[0].state, .done)
        XCTAssertEqual(saved?.steps[1].title, "第二步")
        XCTAssertEqual(saved?.steps[1].state, .blocked)
        XCTAssertEqual(reloaded.current?.id, mission.id)
    }

    func testStepStateChangePersists() {
        let file = tempFile()
        let store = HUDStore(file: file)
        var mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        mission.steps[1].state = .running
        XCTAssertTrue(store.save(mission, select: true))
        store.flushPendingWrites()
        let reloaded = HUDStore(file: file)
        XCTAssertEqual(reloaded.data.missions.first?.steps[1].state, .running)
        XCTAssertEqual(reloaded.data.missions.first?.currentStep?.title, "第二步")
    }

    func testRemovingStepPersists() {
        let file = tempFile()
        let store = HUDStore(file: file)
        var mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        mission.steps.removeFirst()
        XCTAssertTrue(store.save(mission, select: true))
        store.flushPendingWrites()
        let reloaded = HUDStore(file: file)
        XCTAssertEqual(reloaded.data.missions.first?.steps.count, 1)
        XCTAssertEqual(reloaded.data.missions.first?.steps[0].title, "第二步")
    }
}
