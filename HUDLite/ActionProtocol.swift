import Foundation

/// An action the assistant proposed in chat. The model only proposes;
/// the user confirms on a card in ChatView, and only then does
/// `apply(to:)` write. Nothing here runs automatically.
struct ProposedAction: Decodable, Identifiable, Sendable {
    var type: String
    var title: String?
    var next: String?
    var acceptance: String?
    var obstacle: String?
    var text: String?
    var owner: String?
    var health: Int?
    var energy: Int?
    var focus: Int?
    var training: String?
    var steps: [StepProposal]?
    var stepID: UUID?
    var detail: String?
    var tool: StepTool?
    var needsConfirmation: Bool?
    var stepState: String?
    var note: String?

    var id: String {
        [type, title ?? "", next ?? "", text ?? "", obstacle ?? ""]
            .joined(separator: "|")
    }

    /// One-line human summary for the confirmation card.
    var summary: String {
        switch type {
        case "create_mission":
            return "建主线：\(title ?? "")" + (next.map { "，下一步：\($0)" } ?? "")
        case "add_step": return "加步骤：\(title ?? "")"
        case "update_step": return "更新步骤：\(title ?? stepID?.uuidString ?? "")"
        case "update_next":
            return "下一步改成：\(next ?? "")"
        case "mark_blocked":
            return "标记卡住：\(obstacle ?? "")"
        case "add_idea":
            return "记灵感：\(text ?? "")"
        case "record_checkin":
            var parts: [String] = []
            if let health { parts.append("生命 \(health)") }
            if let energy { parts.append("体力 \(energy)") }
            if let focus { parts.append("精神 \(focus)") }
            if let training, !training.isEmpty { parts.append(training) }
            return "记今日状态：" + parts.joined(separator: "、")
        case "add_crew":
            return "记协战任务：\(title ?? "")" + (owner.map { "（\($0)）" } ?? "")
        case "remember":
            return "记住：\(text ?? "")" 
        default:
            return type
        }
    }

    /// Executes the confirmed action. Returns a short result line, or
    /// nil when the action cannot apply (e.g. no current mission).
    @MainActor
    func apply(to store: HUDStore, linkIdeaID: UUID? = nil) -> String? {
        switch type {
        case "create_mission":
            guard let title, !title.isEmpty else { return nil }
            var mission = Mission()
            mission.title = title
            mission.next = next ?? ""
            mission.acceptance = acceptance ?? ""
            mission.steps = Array((steps ?? []).compactMap { $0.makeStep() }.prefix(10))
            return store.save(mission, select: true, linkIdeaID: linkIdeaID) ? "已建主线：\(title)" : nil
        case "add_step":
            guard let mission = store.current, let title,
                  let step = StepProposal(title: title, detail: detail, tool: tool,
                                          needsConfirmation: needsConfirmation).makeStep() else { return nil }
            return store.addStep(missionID: mission.id, expectedRevision: mission.revision,
                                 step: step) ? "已添加步骤：\(step.title)" : nil
        case "update_step":
            guard let mission = store.current, let stepID else { return nil }
            if let stepState {
                // An active executor run owns its confirmation and result
                // transitions; a chat action cannot bypass that gate.
                guard !store.data.runs.contains(where: {
                    $0.missionID == mission.id && $0.currentStepID == stepID
                        && ($0.state == .running || $0.state == .waitingConfirm)
                }) else { return nil }
                guard let state = MissionStep.State(wireValue: stepState) else { return nil }
                return store.transitionStep(missionID: mission.id, stepID: stepID,
                                            expectedRevision: mission.revision, to: state)
                    ? "步骤状态已更新" : nil
            }
            return store.editStep(missionID: mission.id, stepID: stepID,
                                  expectedRevision: mission.revision, title: title,
                                  detail: detail, tool: tool,
                                  needsConfirmation: needsConfirmation, note: note)
                ? "步骤已更新" : nil
        case "update_next":
            guard var mission = store.current, let next, !next.isEmpty else { return nil }
            mission.next = next
            return store.save(mission, select: false) ? "下一步已更新" : nil
        case "mark_blocked":
            guard var mission = store.current, let obstacle, !obstacle.isEmpty
            else { return nil }
            mission.obstacle = obstacle
            mission.status = .blocked
            return store.save(mission, select: false) ? "已标记卡住" : nil
        case "add_idea":
            guard let text, !text.isEmpty else { return nil }
            let ok = store.update { $0.ideas.append(Idea(text: text)) }
            return ok ? "灵感已记下" : nil
        case "record_checkin":
            // Same write path as every other check-in: the first-record
            // bonus and any set-gold change settle in the same update
            // (see HUDStore.recordCheckin).
            let ok = store.recordCheckin { old in
                var check = old ?? DailyCheck()
                if let health { check.health = min(5, max(1, health)) }
                if let energy { check.energy = min(5, max(1, energy)) }
                if let focus { check.focus = min(5, max(1, focus)) }
                if let training, !training.isEmpty { check.training = training }
                return check
            }
            return ok ? "今日状态已记" : nil
        case "add_crew":
            guard let mission = store.current, let title, !title.isEmpty else { return nil }
            let task = CrewTask(missionID: mission.id, title: title, owner: owner ?? "")
            let ok = store.update { $0.crew.append(task) }
            // Honest wording: this only records the task locally. There
            // is no executor and nothing is dispatched yet, so never
            // say "已派". (See the add_crew review note.)
            return ok ? "已记下协战任务：\(title)" : nil
        default:
            return nil
        }
    }
}

/// What a chat turn returns: the reply text plus any proposed actions.
struct AssistantReply: Sendable {
    var reply: String
    var actions: [ProposedAction]
}
