import Foundation

struct MissionToolInput: Sendable {
    let missionID: UUID
    let stepID: UUID
    let goal: String
    let next: String
    let acceptance: String
    let stepTitles: [String]
}

enum MissionToolError: Error {
    case unavailable
    case timedOut
}

/// Executes only registered local read-only tools. Each checkpoint is
/// flushed before invocation and after a result, so restart can resume
/// without counting the same (run, step) result twice.
@MainActor
final class MissionExecutor {
    typealias ToolCall = @Sendable (StepTool, MissionToolInput) async throws -> String
    private unowned let store: HUDStore
    private let toolCall: ToolCall
    private let timeoutSeconds: TimeInterval
    private var tasks: [UUID: Task<Void, Never>] = [:]

    init(store: HUDStore, timeoutSeconds: TimeInterval = 30,
         toolCall: ToolCall? = nil) {
        self.store = store
        self.timeoutSeconds = timeoutSeconds
        self.toolCall = toolCall ?? { tool, input in
            try await MissionExecutor.localTool(tool, input)
        }
    }

    nonisolated static func localTool(_ tool: StepTool, _ input: MissionToolInput) async throws -> String {
        guard tool == .readMission else { throw MissionToolError.unavailable }
        return "目标：\(input.goal)\n下一步：\(input.next)\n验收：\(input.acceptance)\n步骤：\(input.stepTitles.joined(separator: "、"))"
    }

    func startIfNeeded(missionID: UUID?) {
        guard let missionID,
              let mission = store.data.missions.first(where: { $0.id == missionID }),
              mission.finishedAt == nil,
              mission.steps.contains(where: { $0.state == .pending }) else { return }
        let runs = store.data.runs.filter { $0.missionID == missionID }
        if let latest = runs.max(by: { $0.startedAt < $1.startedAt }),
           latest.state != .completed { return }
        var run = MissionRun(missionID: missionID)
        run.currentStepID = mission.steps.first(where: { $0.state == .pending })?.id
        guard store.update({ $0.runs.append(run) }) else { return }
        store.flushPendingWrites()
        schedule(run.id)
    }

    func resumeAll() {
        for run in store.data.runs where run.state == .running {
            schedule(run.id)
        }
    }

    func approve(runID: UUID, stepID: UUID) {
        guard let run = store.data.runs.first(where: { $0.id == runID }),
              run.state == .waitingConfirm, run.currentStepID == stepID,
              let mission = store.data.missions.first(where: { $0.id == run.missionID }),
              let step = mission.steps.first(where: { $0.id == stepID }),
              step.state == .waitingConfirm else { return }
        guard store.transitionStep(missionID: mission.id, stepID: stepID,
                                   expectedRevision: mission.revision, to: .running) else { return }
        _ = store.update { data in
            guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
            data.runs[i].state = .running
            data.runs[i].approvals.append(StepApproval(
                stepID: stepID, tool: step.tool,
                inputSummary: String((step.title + "：" + step.detail).prefix(1_200)),
                approvedAt: Date()))
            data.runs[i].updatedAt = Date()
        }
        store.flushPendingWrites()
        schedule(runID)
    }

    func cancel(runID: UUID) {
        tasks[runID]?.cancel()
        tasks.removeValue(forKey: runID)
        stop(runID: runID, state: .cancelled, reason: "已取消执行。")
    }

    private func schedule(_ runID: UUID) {
        guard tasks[runID] == nil else { return }
        tasks[runID] = Task { [weak self] in
            await self?.process(runID: runID)
            self?.tasks.removeValue(forKey: runID)
        }
    }

    private func process(runID: UUID) async {
        while !Task.isCancelled {
            guard let run = store.data.runs.first(where: { $0.id == runID }),
                  run.state == .running,
                  let mission = store.data.missions.first(where: { $0.id == run.missionID }) else { return }
            let step = run.currentStepID.flatMap { id in mission.steps.first { $0.id == id } }
                ?? mission.steps.first { $0.state == .pending }
            guard let step else {
                _ = store.update { data in
                    guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
                    data.runs[i].state = .completed
                    data.runs[i].currentStepID = nil
                    data.runs[i].updatedAt = Date()
                }
                store.flushPendingWrites()
                return
            }
            if run.results.contains(where: { $0.stepID == step.id }) {
                _ = store.update { data in
                    guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
                    data.runs[i].currentStepID = nil
                }
                continue
            }
            if step.state == .pending {
                guard store.transitionStep(missionID: mission.id, stepID: step.id,
                                           expectedRevision: mission.revision, to: .running) else {
                    stop(runID: runID, state: .blocked, reason: "步骤状态冲突：\(step.title)")
                    return
                }
                checkpoint(runID: runID, stepID: step.id)
                if step.needsConfirmation {
                    guard let fresh = store.data.missions.first(where: { $0.id == mission.id }) else { return }
                    _ = store.transitionStep(missionID: mission.id, stepID: step.id,
                                             expectedRevision: fresh.revision, to: .waitingConfirm)
                    _ = store.update { data in
                        guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
                        data.runs[i].state = .waitingConfirm
                        data.runs[i].updatedAt = Date()
                    }
                    store.flushPendingWrites()
                    return
                }
            } else if step.state != .running {
                stop(runID: runID, state: .blocked, reason: "步骤状态冲突：\(step.title)")
                return
            }
            guard let fresh = store.data.missions.first(where: { $0.id == mission.id }),
                  let current = fresh.steps.first(where: { $0.id == step.id }) else { return }
            guard current.tool != .none else {
                stop(runID: runID, state: .blocked,
                     reason: "「\(current.title)」没有可执行工具，需要人工判断或补充工具。")
                return
            }
            let deadline = store.data.runs.first(where: { $0.id == runID })?.stepDeadline
                ?? Date().addingTimeInterval(timeoutSeconds)
            if deadline <= Date() {
                stop(runID: runID, state: .timedOut, reason: "「\(current.title)」执行超时。")
                return
            }
            checkpoint(runID: runID, stepID: step.id, deadline: deadline)
            let input = MissionToolInput(missionID: mission.id, stepID: step.id,
                                         goal: fresh.title, next: fresh.next,
                                         acceptance: fresh.acceptance,
                                         stepTitles: fresh.steps.map(\.title))
            var succeeded = false
            for attempt in 1...2 {
                if Task.isCancelled { return }
                _ = store.update { data in
                    guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
                    data.runs[i].attemptCount = attempt
                    data.runs[i].updatedAt = Date()
                }
                store.flushPendingWrites()
                do {
                    let output = try await timedCall(current.tool, input, deadline: deadline)
                    guard !Task.isCancelled else { return }
                    guard store.commitStepResult(runID: runID, stepID: step.id,
                                                 expectedRevision: fresh.revision, output: output) else {
                        stop(runID: runID, state: .blocked,
                             reason: "「\(current.title)」结果与新编辑冲突，请检查主线。")
                        return
                    }
                    store.flushPendingWrites()
                    succeeded = true
                    break
                } catch MissionToolError.timedOut {
                    stop(runID: runID, state: .timedOut, reason: "「\(current.title)」执行超时。")
                    return
                } catch {
                    if attempt == 2 {
                        stop(runID: runID, state: .blocked,
                             reason: "「\(current.title)」失败，重试一次后仍未成功。")
                        return
                    }
                }
            }
            if !succeeded { return }
        }
    }

    private func timedCall(_ tool: StepTool, _ input: MissionToolInput,
                           deadline: Date) async throws -> String {
        let remaining = max(0, deadline.timeIntervalSinceNow)
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await self.toolCall(tool, input) }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                throw MissionToolError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw MissionToolError.timedOut }
            return first
        }
    }

    private func checkpoint(runID: UUID, stepID: UUID, deadline: Date? = nil) {
        _ = store.update { data in
            guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
            data.runs[i].currentStepID = stepID
            data.runs[i].stepDeadline = deadline
            data.runs[i].updatedAt = Date()
        }
        store.flushPendingWrites()
    }

    private func stop(runID: UUID, state: MissionRun.State, reason: String) {
        _ = store.update { data in
            guard let ri = data.runs.firstIndex(where: { $0.id == runID }) else { return }
            let missionID = data.runs[ri].missionID
            if let mi = data.missions.firstIndex(where: { $0.id == missionID }),
               let stepID = data.runs[ri].currentStepID,
               let si = data.missions[mi].steps.firstIndex(where: { $0.id == stepID }),
               data.missions[mi].steps[si].allows(.blocked) {
                data.missions[mi].steps[si].state = .blocked
                data.missions[mi].steps[si].note = reason
                data.missions[mi].revision += 1
            }
            data.runs[ri].state = state
            data.runs[ri].blockedReason = reason
            data.runs[ri].updatedAt = Date()
        }
        store.flushPendingWrites()
    }
}
