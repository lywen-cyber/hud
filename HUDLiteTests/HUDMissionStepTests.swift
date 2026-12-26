import XCTest
@testable import HUDLite

/// Mission step chain, second gap-fill: steps are editable data —
/// create / edit / delete / status must round-trip through the store,
/// and the progress helpers must follow the step states.
/// @MainActor because the store is MainActor-isolated, same as the
/// other store tests.
@MainActor
final class MissionStepTests: XCTestCase {

    actor Attempts {
        private(set) var count = 0
        func increment() -> Int { count += 1; return count }
    }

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
        first.tool = .readMission
        first.needsConfirmation = true
        var second = MissionStep()
        second.title = "第二步"
        mission.steps = [first, second]
        return mission
    }

    func testStepStatesCoverAllFive() {
        XCTAssertEqual(MissionStep.State.allCases.map(\.rawValue),
                       ["待处理", "进行中", "等确认", "做完", "卡住"])
    }

    func testDoneCountAndCurrentStepFollowStates() {
        var mission = missionWithSteps()
        mission.steps[0].state = .done
        mission.steps[1].state = .blocked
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
        XCTAssertEqual(saved?.steps[0].tool, .readMission)
        XCTAssertEqual(saved?.steps[0].needsConfirmation, true)
        XCTAssertEqual(saved?.steps[0].state, .pending)
        XCTAssertEqual(saved?.steps[1].title, "第二步")
        XCTAssertEqual(saved?.steps[1].state, .pending)
        XCTAssertEqual(reloaded.current?.id, mission.id)
    }

    func testStepStateChangePersists() {
        let file = tempFile()
        let store = HUDStore(file: file)
        let mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        XCTAssertTrue(store.transitionStep(missionID: mission.id, stepID: mission.steps[1].id,
                                           expectedRevision: 1, to: .running))
        XCTAssertTrue(store.transitionStep(missionID: mission.id, stepID: mission.steps[1].id,
                                           expectedRevision: 2, to: .blocked))
        store.flushPendingWrites()
        let reloaded = HUDStore(file: file)
        XCTAssertEqual(reloaded.data.missions.first?.steps[1].state, .blocked)
        XCTAssertEqual(reloaded.data.missions.first?.currentStep?.title, "第二步")
    }

    func testRemovingStepPersists() {
        let file = tempFile()
        let store = HUDStore(file: file)
        var mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        mission.revision = store.current?.revision ?? 0
        mission.steps.removeFirst()
        XCTAssertTrue(store.save(mission, select: true))
        store.flushPendingWrites()
        let reloaded = HUDStore(file: file)
        XCTAssertEqual(reloaded.data.missions.first?.steps.count, 1)
        XCTAssertEqual(reloaded.data.missions.first?.steps[0].title, "第二步")
    }

    func testLegacyUnknownToolCannotRun() throws {
        let data = Data("{\"title\":\"旧步骤\",\"tool\":\"邮件\"}".utf8)
        let step = try JSONDecoder().decode(MissionStep.self, from: data)
        XCTAssertEqual(step.tool, .none)
        XCTAssertFalse(step.allows(.done))
        let unknown = try JSONDecoder().decode(MissionStep.self, from: Data(
            "{\"title\":\"旧步骤\",\"state\":\"unknown\"}".utf8))
        XCTAssertEqual(unknown.state, .blocked)
    }

    func testStaleMissionCannotOverwriteExecutorResult() {
        let store = HUDStore(file: tempFile())
        let mission = missionWithSteps()
        XCTAssertTrue(store.save(mission, select: true))
        let stale = store.current!
        XCTAssertTrue(store.transitionStep(missionID: mission.id, stepID: mission.steps[0].id,
                                           expectedRevision: stale.revision, to: .running))
        let run = MissionRun(missionID: mission.id, currentStepID: mission.steps[0].id)
        XCTAssertTrue(store.update { $0.runs.append(run) })
        XCTAssertTrue(store.commitStepResult(runID: run.id, stepID: mission.steps[0].id,
                                             expectedRevision: 2, output: "已读取"))
        XCTAssertFalse(store.commitStepResult(runID: run.id, stepID: mission.steps[0].id,
                                              expectedRevision: 3, output: "重复"))
        XCTAssertFalse(store.save(stale, select: true))
        store.flushPendingWrites()
        let restored = HUDStore(file: store.stateFileURL)
        XCTAssertEqual(restored.current?.steps[0].note, "已读取")
        XCTAssertEqual(restored.data.runs.first?.results.count, 1)
    }

    func testMissionContextExcludesUnrelatedData() {
        let store = HUDStore(file: tempFile())
        var first = missionWithSteps()
        first.title = "只看这个目标"
        var other = Mission()
        other.title = "别的主线秘密"
        let source = Idea(text: "相关灵感")
        first.sourceIdeaID = source.id
        _ = store.update { data in
            data.missions = [first, other]
            data.selectedMissionID = first.id
            data.ideas = [source, Idea(text: "无关灵感")]
            data.reserve = 123_456
            data.monthlyCost = 3_456
        }
        let context = AssistantContext.build(store: store, missionID: first.id)
        XCTAssertEqual(context.mission?.title, first.title)
        XCTAssertEqual(context.ideas, ["相关灵感"])
        XCTAssertTrue(context.now.contains(first.steps[0].id.uuidString))
        XCTAssertFalse(context.now.contains(other.title))
        XCTAssertTrue(context.signals.isEmpty)
        XCTAssertTrue(context.recent.isEmpty)
        XCTAssertTrue(context.memories.isEmpty)
        XCTAssertTrue(context.profile.isEmpty)
    }

    func testAIProposesStepsAndCannotSkipState() throws {
        let json = """
        {"type":"create_mission","title":"核对目标","steps":[
          {"title":"读取主线","detail":"核对步骤","tool":"readMission","needsConfirmation":false}
        ]}
        """
        let action = try JSONDecoder().decode(ProposedAction.self, from: Data(json.utf8))
        let store = HUDStore(file: tempFile())
        XCTAssertNotNil(action.apply(to: store))
        let mission = try XCTUnwrap(store.current)
        XCTAssertEqual(mission.steps.count, 1)
        XCTAssertEqual(mission.steps[0].tool, .readMission)
        XCTAssertFalse(store.transitionStep(missionID: mission.id, stepID: mission.steps[0].id,
                                            expectedRevision: mission.revision, to: .done))
    }

    func testAIAddsAndTargetsOneStep() throws {
        let store = HUDStore(file: tempFile())
        XCTAssertTrue(store.save(Mission(title: "目标"), select: true))
        let add = try JSONDecoder().decode(ProposedAction.self, from: Data(
            "{\"type\":\"add_step\",\"title\":\"核对\",\"tool\":\"readMission\"}".utf8))
        XCTAssertNotNil(add.apply(to: store))
        let id = try XCTUnwrap(store.current?.steps.first?.id)
        let update = try JSONDecoder().decode(ProposedAction.self, from: Data(
            "{\"type\":\"update_step\",\"stepID\":\"\(id.uuidString)\",\"detail\":\"核对目标\"}".utf8))
        XCTAssertNotNil(update.apply(to: store))
        XCTAssertEqual(store.current?.steps.first?.detail, "核对目标")
        XCTAssertEqual(store.current?.steps.first?.tool, .readMission)
    }

    private func waitForRun(_ store: HUDStore, state: MissionRun.State) async -> MissionRun? {
        for _ in 0..<200 {
            if let run = store.data.runs.last, run.state == state { return run }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return nil
    }

    func testExecutorPersistsReadResultOnce() async throws {
        let file = tempFile()
        let store = HUDStore(file: file)
        var mission = Mission(title: "完成目标")
        var step = MissionStep()
        step.title = "读取主线"
        step.tool = .readMission
        mission.steps = [step]
        XCTAssertTrue(store.save(mission, select: true))
        let executor = MissionExecutor(store: store)
        executor.startIfNeeded(missionID: mission.id)
        let completed = await waitForRun(store, state: .completed)
        let run = try XCTUnwrap(completed)
        XCTAssertEqual(run.results.count, 1)
        XCTAssertEqual(store.current?.steps[0].state, .done)
        store.flushPendingWrites()
        let restored = HUDStore(file: file)
        XCTAssertEqual(restored.data.runs.first?.results.count, 1)
        XCTAssertEqual(restored.current?.steps[0].state, .done)
    }

    func testExecutorResumesSavedRunningStepAfterRestart() async throws {
        let file = tempFile()
        let first = HUDStore(file: file)
        var mission = Mission(title: "恢复目标")
        var step = MissionStep()
        step.title = "读取主线"
        step.tool = .readMission
        mission.steps = [step]
        XCTAssertTrue(first.save(mission, select: true))
        XCTAssertTrue(first.transitionStep(missionID: mission.id, stepID: step.id,
                                           expectedRevision: 1, to: .running))
        let run = MissionRun(missionID: mission.id, currentStepID: step.id,
                             stepDeadline: Date().addingTimeInterval(30))
        XCTAssertTrue(first.update { $0.runs.append(run) })
        first.flushPendingWrites()
        let restarted = HUDStore(file: file)
        let executor = MissionExecutor(store: restarted)
        executor.resumeAll()
        let completed = await waitForRun(restarted, state: .completed)
        XCTAssertEqual(try XCTUnwrap(completed).results.map(\.stepID), [step.id])
        XCTAssertEqual(restarted.current?.steps[0].state, .done)
    }

    func testExecutorRetriesOnceThenBlocks() async throws {
        let store = HUDStore(file: tempFile())
        var mission = Mission(title: "失败案例")
        var step = MissionStep()
        step.title = "读取"
        step.tool = .readMission
        mission.steps = [step]
        XCTAssertTrue(store.save(mission, select: true))
        let attempts = Attempts()
        let executor = MissionExecutor(store: store) { _, _ in
            _ = await attempts.increment()
            throw MissionToolError.unavailable
        }
        executor.startIfNeeded(missionID: mission.id)
        let blocked = await waitForRun(store, state: .blocked)
        let run = try XCTUnwrap(blocked)
        let attemptCount = await attempts.count
        XCTAssertEqual(attemptCount, 2)
        XCTAssertEqual(run.attemptCount, 2)
        XCTAssertEqual(store.current?.steps[0].state, .blocked)
        XCTAssertTrue((run.blockedReason ?? "").contains("重试一次"))
    }

    func testExecutorWaitsForConfirmation() async throws {
        let store = HUDStore(file: tempFile())
        var mission = Mission(title: "确认案例")
        var step = MissionStep()
        step.title = "读取"
        step.tool = .readMission
        step.needsConfirmation = true
        mission.steps = [step]
        XCTAssertTrue(store.save(mission, select: true))
        let executor = MissionExecutor(store: store)
        executor.startIfNeeded(missionID: mission.id)
        let pendingApproval = await waitForRun(store, state: .waitingConfirm)
        let waiting = try XCTUnwrap(pendingApproval)
        XCTAssertTrue(waiting.results.isEmpty)
        executor.approve(runID: waiting.id, stepID: step.id)
        let completed = await waitForRun(store, state: .completed)
        let done = try XCTUnwrap(completed)
        XCTAssertEqual(done.approvals.map(\.stepID), [step.id])
        XCTAssertEqual(done.results.count, 1)
    }

    func testExecutorTimesOutAndNamesStep() async throws {
        let store = HUDStore(file: tempFile())
        var mission = Mission(title: "超时案例")
        var step = MissionStep()
        step.title = "慢步骤"
        step.tool = .readMission
        mission.steps = [step]
        XCTAssertTrue(store.save(mission, select: true))
        let executor = MissionExecutor(store: store, timeoutSeconds: 0.02) { _, _ in
            try await Task.sleep(nanoseconds: 500_000_000)
            return "不应写入"
        }
        executor.startIfNeeded(missionID: mission.id)
        let timeout = await waitForRun(store, state: .timedOut)
        let run = try XCTUnwrap(timeout)
        XCTAssertTrue((run.blockedReason ?? "").contains("慢步骤"))
        XCTAssertEqual(store.current?.steps[0].state, .blocked)
        XCTAssertTrue(run.results.isEmpty)
    }
}
