import Foundation

/// The assistant's context pack: assembled on-device before every chat
/// or voice turn so the model knows who the user is, what is happening
/// now, and what was decided recently — not just the current mission.
///
/// Four layers, each trimmed to a character budget so the whole pack
/// stays around 2–3k tokens:
/// 1. profile — standing rules/preferences (UserDefaults, editable later)
/// 2. now — date, day window, mission + margin, crew counts, today's
///    check-in, reserve runway, unhandled signals
/// 3. recent — finished missions from the last 7 days (title + gains +
///    reflection), standing in for a decisions store until the memory
///    layer lands
/// 4. ideas — latest saved ideas, so the assistant can resurface them
///
/// Everything here is derived from local state; nothing is fetched.
struct AssistantContext: Encodable, Sendable {
    var profile: String
    var now: String
    var mission: ChatMissionContext?
    var signals: [String]
    var recent: [String]
    var ideas: [String]

    static let profileKey = "assistant.profile"
    static let defaultProfile =
        "回复要短，只给能直接动手的东西：下一步、草稿、判断或选项。"
        + "不要把事情整理成任务表格，不要反问一堆问题。"
        + "不知道的直说，别编造。涉及对外发送或不可撤回的决定，先问他。"

    /// Total character budget across all layers (~2–3k tokens).
    static let budget = 6000

    @MainActor
    static func build(store: HUDStore, on date: Date = Date()) -> AssistantContext {
        let data = store.data
        let profile = (UserDefaults.standard.string(forKey: profileKey) ?? defaultProfile)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Layer 2: now.
        let startHour = UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
            ?? DayWindow.defaultStart
        let endHour = UserDefaults.standard.object(forKey: DayWindow.endKey) as? Int
            ?? DayWindow.defaultEnd
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        var nowLines = [
            "现在：\(formatter.string(from: date))",
            "他的日窗口：\(startHour):00 → 次日 \(endHour):00，窗口外的事别催。",
        ]
        if let mission = store.current, mission.finishedAt == nil {
            if let margin = mission.margin(on: date) {
                nowLines.append("主线时间余量：\(margin) 天（已扣恢复天数）。")
            }
            let crew = data.crew.filter { $0.missionID == mission.id }
            if !crew.isEmpty {
                let review = crew.filter { $0.state == .review }.count
                let blocked = crew.filter { $0.state == .blocked }.count
                let working = crew.filter { $0.state == .working }.count
                nowLines.append("协战：执行中 \(working)、待验收 \(review)、受阻 \(blocked)，共 \(crew.count)。")
            }
        } else {
            nowLines.append("当前没有进行中的主线。")
        }
        if let check = data.days[HUDStore.dayKey(date)] {
            var line = "今日状态：生命 \(check.health)/5、体力 \(check.energy)/5、精神 \(check.focus)/5"
            if check.plan != .unset { line += "，计划：\(check.plan.rawValue)" }
            if !check.training.isEmpty { line += "，训练：\(check.training)" }
            nowLines.append(line + "。状态低时自动降载，别推难以撤回的决定。")
        }
        if data.monthlyCost > 0 {
            let months = data.reserve / data.monthlyCost
            nowLines.append(String(format: "保命垫：约 %.1f 个月。", months))
        }

        let signals = store.alerts(on: date)
            .filter { !data.readIDs.contains($0.id) }
            .map { "\($0.title)：\($0.detail)" }

        // Layer 3: recent decisions/lessons from finished missions.
        let cutoff = date.addingTimeInterval(-7 * 24 * 3600)
        let recent = data.missions
            .filter { ($0.finishedAt ?? .distantPast) >= cutoff }
            .sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
            .prefix(5)
            .map { mission -> String in
                var line = "已收尾：\(mission.title)"
                let gains = mission.gains.map(\.rawValue).sorted()
                if !gains.isEmpty { line += "（收获：\(gains.joined(separator: "、"))）" }
                if !mission.reflection.isEmpty { line += "。复盘：\(mission.reflection)" }
                return line
            }

        let ideas = data.ideas.suffix(5).map(\.text)

        var context = AssistantContext(
            profile: profile,
            now: nowLines.joined(separator: "\n"),
            mission: ChatMissionContext(mission: store.current),
            signals: signals,
            recent: Array(recent),
            ideas: Array(ideas)
        )
        context.trimToBudget()
        return context
    }

    /// Drop lowest-value layers first (ideas, then recent, then signals)
    /// until the pack fits the budget. Profile/now/mission always stay.
    mutating func trimToBudget() {
        func size() -> Int {
            profile.count + now.count
                + signals.joined().count + recent.joined().count + ideas.joined().count
                + (mission.map { $0.title.count + $0.next.count + $0.acceptance.count
                    + $0.assumption.count + $0.obstacle.count } ?? 0)
        }
        while size() > Self.budget, !ideas.isEmpty { ideas.removeFirst() }
        while size() > Self.budget, !recent.isEmpty { recent.removeLast() }
        while size() > Self.budget, signals.count > 3 { signals.removeLast() }
        if size() > Self.budget {
            profile = String(profile.prefix(1000))
            now = String(now.prefix(2000))
        }
    }
}


/// A signal written by masa to the Worker and read by the app.
/// Fields mirror the Worker's Signal shape exactly.
struct RemoteSignal: Decodable, Identifiable, Sendable {
    var id: String
    var title: String
    var content: String
    var type: String
    var createdAt: String
    var expiresAt: String?
}
