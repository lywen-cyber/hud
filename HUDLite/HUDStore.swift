import Foundation
import SwiftUI

struct Mission: Codable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var next = ""
    var acceptance = ""
    var assumption = ""
    var verified = false
    var deadline: Date?
    var recoveryDays = 1
    var status: Status = .active
    var obstacle = ""
    var reflection = ""
    var gains = Set<Gain>()
    var finishedAt: Date?
    /// Task chain: ordered steps the assistant runs through.
    var steps: [MissionStep] = []
    /// Idea this mission came from, for the back-link.
    var sourceIdeaID: UUID?
    /// Incremented on every mission edit. An old editor snapshot cannot
    /// replace a newer executor result.
    var revision = 0

    var doneStepCount: Int { steps.filter { $0.state == .done }.count }
    var currentStep: MissionStep? {
        steps.first { $0.state == .running || $0.state == .waitingConfirm || $0.state == .blocked }
            ?? steps.first { $0.state == .pending }
    }

    enum Status: String, Codable, CaseIterable, Sendable {
        case active = "进行中", blocked = "卡住了", passed = "验收通过", closed = "已收尾"
    }

    enum Gain: String, Codable, CaseIterable, Identifiable, Sendable {
        case result = "任务成果", skill = "角色能力", system = "系统改进"
        var id: String { rawValue }
    }

    func margin(on day: Date, calendar: Calendar = .current) -> Int? {
        guard let deadline else { return nil }
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: day),
                                        to: calendar.startOfDay(for: deadline)).day ?? 0) - recoveryDays
    }
}

struct MissionStep: Codable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var detail = ""
    var state: State = .pending
    var tool: StepTool = .none
    /// Confirmation point: pause and ask before running this step.
    var needsConfirmation = false
    var note = ""

    enum State: String, Codable, CaseIterable, Sendable {
        case pending = "待处理", running = "进行中", waitingConfirm = "等确认"
        case done = "做完", blocked = "卡住"

        init?(wireValue: String) {
            switch wireValue {
            case "pending": self = .pending
            case "running": self = .running
            case "waitingConfirm": self = .waitingConfirm
            case "done": self = .done
            case "blocked": self = .blocked
            default: return nil
            }
        }
    }

    func allows(_ next: State) -> Bool {
        switch (state, next) {
        case (.pending, .running), (.running, .waitingConfirm),
             (.running, .done), (.running, .blocked),
             (.waitingConfirm, .running), (.waitingConfirm, .blocked): return true
        default: return false
        }
    }
}

/// Only registered tools can run. Legacy free-text tool values decode to
/// `.none`, so an unknown label never silently gains authority.
enum StepTool: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case readMission

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "无工具"
        case .readMission: return "读取本主线"
        }
    }
    var input: String {
        switch self {
        case .none: return "无"
        case .readMission: return "主线 ID、步骤 ID"
        }
    }
    var output: String {
        switch self {
        case .none: return "无"
        case .readMission: return "本主线目标、步骤与状态摘要"
        }
    }
    var isReadOnly: Bool { true }
    var hasSideEffects: Bool { false }

    init(legacyValue: String) {
        self = StepTool(rawValue: legacyValue) ?? .none
    }
}

struct StepResult: Codable, Sendable, Identifiable {
    var stepID: UUID
    var output: String
    var finishedAt: Date
    var id: UUID { stepID }
}

struct StepApproval: Codable, Sendable {
    var stepID: UUID
    var tool: StepTool
    var inputSummary: String
    var approvedAt: Date
}

struct MissionRun: Codable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        case running, waitingConfirm, blocked, completed, cancelled, timedOut

        var title: String {
            switch self {
            case .running: return "执行中"
            case .waitingConfirm: return "等你确认"
            case .blocked: return "卡住了"
            case .completed: return "已完成"
            case .cancelled: return "已取消"
            case .timedOut: return "已超时"
            }
        }
    }
    var id = UUID()
    var missionID: UUID
    var state: State = .running
    var currentStepID: UUID?
    /// A run can commit at most one result for each step ID.
    var results: [StepResult] = []
    var startedAt = Date()
    var updatedAt = Date()
    var blockedReason: String?
    var attemptCount = 0
    var stepDeadline: Date?
    var approvals: [StepApproval] = []
}

struct DailyCheck: Codable, Sendable {
    var health = 3
    var energy = 3
    var focus = 3
    var plan: Plan = .unset
    var training = ""
    var note = ""
    var exerciseCounts: [String: Int]?

    enum Plan: String, Codable, CaseIterable, Identifiable, Sendable {
        case unset = "未设定", training = "训练", recovery = "恢复"
        var id: String { rawValue }
    }
}

struct Idea: Codable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var trialID: UUID?
    var status: Status = .new
    var remindAt: Date?
    /// Mission this idea turned into (back-link; trialID is legacy).
    var missionID: UUID?

    enum Status: String, Codable, CaseIterable, Sendable {
        case new = "新灵感", trying = "在试", converted = "已转任务", parked = "搁置"
    }
}

// MARK: - Restored HUD Lite board data (all start empty; the user enters
// their own numbers on-device. Nothing real is baked in.)
struct CognitionBook: Codable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var tag = "待读"
}

struct MarketSnapshot: Codable, Sendable {
    var price = ""
    var change = ""
    var up = true
    var points: [Double] = []
}

struct CrewTask: Codable, Identifiable, Sendable {
    var id = UUID()
    var missionID: UUID
    var title = ""
    var owner = ""
    var state: State = .queued
    var reference = ""
    enum State: String, Codable, CaseIterable, Identifiable, Sendable {
        case queued = "待分配", working = "执行中", blocked = "受阻", review = "待验收", done = "已验收"
        var id: String { rawValue }
    }
}

struct HUDData: Codable, Sendable {
    /// On-disk schema version. Bump only on an incompatible shape
    /// change: missing keys decode as defaults, so additive fields do
    /// not bump it. 1 = pre-board files with no schemaVersion key;
    /// 2 = current. A file newer than this build is refused on load.
    static let currentSchemaVersion = 2
    var schemaVersion = HUDData.currentSchemaVersion
    var missions: [Mission] = []
    var runs: [MissionRun] = []
    var selectedMissionID: UUID?
    var days: [String: DailyCheck] = [:]
    var ideas: [Idea] = []
    var crew: [CrewTask] = []
    var reserve = 0.0
    var monthlyCost = 0.0
    var readIDs = Set<String>()
    /// Remote-signal ids (raw Worker ids) the user has read in-app.
    /// Separate from readIDs: update() prunes readIDs down to local
    /// alert ids, so remote read markers would be dropped there.
    var readSignalIDs: Set<String> = []
    /// Remote-signal ids the user cleared from the signal list.
    var dismissedSignalIDs: Set<String> = []
    var backendRequest: MuseRequest?
    var museRequest: MuseRequest?
    var museAppliedIDs: Set<UUID>?
    // Restored HUD Lite board fields (empty by default; user enters own data).
    var gold = 0
    var diamonds = 0
    var willFilled = 0
    /// Game-rule bookkeeping (see GameRules). Additive fields with
    /// defaults, so files written before them decode fine.
    /// `lastSettledDay` = the last window-day the idle decay was
    /// settled for; `rewardedRoutineDays` / `rewardedMissionIDs` make
    /// the routine / mission bonuses exactly-once even if counts or
    /// status are edited back and forth afterwards.
    var lastSettledDay: String?
    var rewardedRoutineDays: Set<String> = []
    var rewardedMissionIDs: Set<UUID> = []
    var cognition: [CognitionBook] = []
    /// Per-mission chat sessions, keyed by mission id string.
    /// Main chat stays in chat.json; these live with the data.
    var missionChats: [String: [ChatMessage]] = [:]
    var market: MarketSnapshot?
    /// Set during decoding when a present-but-malformed pending
    /// request had to be dropped. Not in CodingKeys, so it is never
    /// encoded; HUDStore surfaces it once at launch and update()
    /// clears it.
    var droppedPendingRequest = false
}


// MARK: - Tolerant decoding for older state.json layouts
//
// Synthesized Codable throws when a non-optional key is missing, even if the
// property has a default value. Older builds wrote state.json without the
// restored-board fields (gold/diamonds/willFilled/cognition/market)
// and without schemaVersion, so every model decodes missing keys as its
// default instead of failing the whole file. A present-but-wrong-typed
// value still throws, which routes to the export/reset recovery UI.
extension Mission {
    enum CodingKeys: String, CodingKey {
        case id, title, next, acceptance, assumption, verified, deadline
        case recoveryDays, status, obstacle, reflection, gains, finishedAt
        case steps, sourceIdeaID, revision
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        next = try c.decodeIfPresent(String.self, forKey: .next) ?? ""
        acceptance = try c.decodeIfPresent(String.self, forKey: .acceptance) ?? ""
        assumption = try c.decodeIfPresent(String.self, forKey: .assumption) ?? ""
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        deadline = try c.decodeIfPresent(Date.self, forKey: .deadline)
        recoveryDays = try c.decodeIfPresent(Int.self, forKey: .recoveryDays) ?? 1
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0 }.flatMap(Status.init(rawValue:)) ?? .active
        obstacle = try c.decodeIfPresent(String.self, forKey: .obstacle) ?? ""
        reflection = try c.decodeIfPresent(String.self, forKey: .reflection) ?? ""
        gains = Set(((try? c.decodeIfPresent([String].self, forKey: .gains)) ?? nil ?? []).compactMap(Gain.init(rawValue:)))
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        steps = (try? c.decodeIfPresent([MissionStep].self, forKey: .steps)) ?? nil ?? []
        sourceIdeaID = try c.decodeIfPresent(UUID.self, forKey: .sourceIdeaID)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    }
}

extension MissionStep {
    enum CodingKeys: String, CodingKey {
        case id, title, detail, state, tool, needsConfirmation, note
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        if let raw = try c.decodeIfPresent(String.self, forKey: .state) {
            // An unknown persisted state must never become pending and
            // accidentally authorize a replay after an app upgrade.
            state = State(rawValue: raw) ?? .blocked
        } else {
            state = .pending
        }
        tool = StepTool(legacyValue: try c.decodeIfPresent(String.self, forKey: .tool) ?? "")
        needsConfirmation = try c.decodeIfPresent(Bool.self, forKey: .needsConfirmation) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

extension DailyCheck {
    enum CodingKeys: String, CodingKey {
        case health, energy, focus, plan, training, note, exerciseCounts
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        health = try c.decodeIfPresent(Int.self, forKey: .health) ?? 3
        energy = try c.decodeIfPresent(Int.self, forKey: .energy) ?? 3
        focus = try c.decodeIfPresent(Int.self, forKey: .focus) ?? 3
        plan = (try? c.decodeIfPresent(String.self, forKey: .plan)).flatMap { $0 }.flatMap(Plan.init(rawValue:)) ?? .unset
        training = try c.decodeIfPresent(String.self, forKey: .training) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        exerciseCounts = try c.decodeIfPresent([String: Int].self, forKey: .exerciseCounts)
    }
}

extension Idea {
    enum CodingKeys: String, CodingKey { case id, text, trialID, status, remindAt, missionID }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        trialID = try c.decodeIfPresent(UUID.self, forKey: .trialID)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0 }
            .flatMap(Status.init(rawValue:)) ?? (trialID == nil ? .new : .converted)
        remindAt = try c.decodeIfPresent(Date.self, forKey: .remindAt)
        missionID = try c.decodeIfPresent(UUID.self, forKey: .missionID) ?? trialID
    }
}

extension CognitionBook {
    enum CodingKeys: String, CodingKey { case id, title, tag }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? "待读"
    }
}

extension MarketSnapshot {
    enum CodingKeys: String, CodingKey { case price, change, up, points }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        price = try c.decodeIfPresent(String.self, forKey: .price) ?? ""
        change = try c.decodeIfPresent(String.self, forKey: .change) ?? ""
        up = try c.decodeIfPresent(Bool.self, forKey: .up) ?? true
        points = try c.decodeIfPresent([Double].self, forKey: .points) ?? []
    }
}

extension CrewTask {
    enum CodingKeys: String, CodingKey {
        case id, missionID, title, owner, state, reference
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        missionID = try c.decodeIfPresent(UUID.self, forKey: .missionID) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? ""
        state = (try? c.decodeIfPresent(String.self, forKey: .state)).flatMap { $0 }.flatMap(State.init(rawValue:)) ?? .queued
        reference = try c.decodeIfPresent(String.self, forKey: .reference) ?? ""
    }
}

extension HUDData {
    enum CodingKeys: String, CodingKey {
        case schemaVersion, missions, runs, selectedMissionID, days, ideas, crew
        case reserve, monthlyCost, readIDs, backendRequest, museRequest
        case museAppliedIDs, gold, diamonds, willFilled, cognition, market
        case lastSettledDay, rewardedRoutineDays, rewardedMissionIDs
        case readSignalIDs, dismissedSignalIDs, missionChats
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Missing schemaVersion means a pre-board (v1) file; the fields
        // below fall back to defaults and the next save writes v2.
        let fileVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard fileVersion <= HUDData.currentSchemaVersion else {
            // Written by a newer build: refuse rather than silently
            // dropping fields this build does not know about.
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: c,
                debugDescription: "state.json schemaVersion \(fileVersion) is newer than supported \(HUDData.currentSchemaVersion)")
        }
        schemaVersion = HUDData.currentSchemaVersion
        missions = try c.decodeIfPresent([Mission].self, forKey: .missions) ?? []
        runs = try c.decodeIfPresent([MissionRun].self, forKey: .runs) ?? []
        selectedMissionID = try c.decodeIfPresent(UUID.self, forKey: .selectedMissionID)
        days = try c.decodeIfPresent([String: DailyCheck].self, forKey: .days) ?? [:]
        ideas = try c.decodeIfPresent([Idea].self, forKey: .ideas) ?? []
        crew = try c.decodeIfPresent([CrewTask].self, forKey: .crew) ?? []
        reserve = try c.decodeIfPresent(Double.self, forKey: .reserve) ?? 0
        monthlyCost = try c.decodeIfPresent(Double.self, forKey: .monthlyCost) ?? 0
        readIDs = try c.decodeIfPresent(Set<String>.self, forKey: .readIDs) ?? []
        readSignalIDs = try c.decodeIfPresent(Set<String>.self, forKey: .readSignalIDs) ?? []
        dismissedSignalIDs = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedSignalIDs) ?? []
        missionChats = (try? c.decodeIfPresent([String: [ChatMessage]].self, forKey: .missionChats)) ?? nil ?? [:]
        // A malformed pending request must not brick the whole file,
        // but dropping it silently would leave the user thinking a
        // job is still being tracked. Distinguish missing/null
        // (normal) from present-but-malformed (flag it for the UI).
        func pendingRequest(_ key: CodingKeys) -> (request: MuseRequest?, dropped: Bool) {
            guard c.contains(key),
                  (try? c.decodeNil(forKey: key)) != true else { return (nil, false) }
            do { return (try c.decode(MuseRequest.self, forKey: key), false) }
            catch { return (nil, true) }
        }
        let backend = pendingRequest(.backendRequest)
        let muse = pendingRequest(.museRequest)
        backendRequest = backend.request
        museRequest = muse.request
        droppedPendingRequest = backend.dropped || muse.dropped
        museAppliedIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .museAppliedIDs)
        gold = try c.decodeIfPresent(Int.self, forKey: .gold) ?? 0
        diamonds = try c.decodeIfPresent(Int.self, forKey: .diamonds) ?? 0
        willFilled = try c.decodeIfPresent(Int.self, forKey: .willFilled) ?? 0
        lastSettledDay = try c.decodeIfPresent(String.self, forKey: .lastSettledDay)
        rewardedRoutineDays = try c.decodeIfPresent(Set<String>.self, forKey: .rewardedRoutineDays) ?? []
        rewardedMissionIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .rewardedMissionIDs) ?? []
        cognition = try c.decodeIfPresent([CognitionBook].self, forKey: .cognition) ?? []
        market = try c.decodeIfPresent(MarketSnapshot.self, forKey: .market)
    }
}

/// Session-only request to open the Messages chat, optionally seeding it
/// with a user message (e.g. an idea's text). It is not part of HUDData
/// and is never persisted: it only routes the user to the one persistent
/// chat history owned by the Messages tab.
struct ChatOpeningRequest: Equatable {
    let id = UUID()
    let text: String?
    /// The idea this chat was opened from, if any. A mission created
    /// from this chat links back to it (see `save(_:select:linkIdeaID:)`).
    let ideaID: UUID?

    /// Explicit init: the synthesized memberwise init drops
    /// default-valued properties, so it would not accept `ideaID`.
    init(text: String?, ideaID: UUID? = nil) {
        self.text = text
        self.ideaID = ideaID
    }
}

// MARK: - Game rules: numbers follow real actions
//
// The character panel (生命/体力/精神), will (意志充能) and wallet
// (金币/钻石) used to be numbers the user typed in by hand — a skin:
// they never moved unless the user moved them. These rules tie them to
// real actions, so the board reflects what actually happened.
//
// The rules, all in one place so they can be read and argued with:
//  - 健身每完成一组：金币 +2。
//  - 当天第一次留下记录（第一组，或第一次保存自评）：金币 +5。
//    这就是“每日打卡”——露个面、记一下，就算完成一天的任务。
//  - 当天 16 组练满（routine 完成）：体力 +1、精神 +1（上限 5），
//    金币 +10，意志 +1（上限 5）。每天只发一次，之后再改组数
//    也不会重复发。
//  - 主线任务完成（状态第一次变成已验收/已收尾）：金币 +50，
//    意志 +1（上限 5）。每个任务只发一次，改回进行中再完成
//    也不会再发。
//  - 一整天什么都没做（前一个窗口日没有任何记录）：意志 -1，
//    最低 0。只动意志，不动金币——钱是用户自己的，不惩罚。
//    连续几天没动也只扣 1：这是诚实反映，不是惩罚。
//
// Honesty guards:
//  - 奖励只加不扣：事后手动改组数、改状态，不会把已发的奖励收回。
//  - 奖励只碰金币，而且只做加法，从不覆盖钱包编辑器里用户自己
//    填的余额；金币同样受钱包 99999 上限约束。
//  - 每个奖励都在同一个 store.update 闭包里、由动作前后的差值
//    算出来，所以恰好发一次，不靠调用方记得调。
enum GameRules {
    static let goldPerSet = 2
    static let firstActionGold = 5
    static let routineGoldBonus = 10
    static let routineWillBonus = 1
    static let missionGold = 50
    static let missionWillBonus = 1
    static let idleWillDecay = 1
    static let maxGold = 99999
    static let maxStat = 5

    /// Total completed sets for a day, capped per exercise (old
    /// "空击" entries and over-cap counts do not count).
    static func completedSets(_ check: DailyCheck?) -> Int {
        guard let counts = check?.exerciseCounts else { return 0 }
        return TrainingSession.exercises.reduce(0) { total, exercise in
            total + min(max(counts[exercise.name] ?? 0, 0), exercise.sets)
        }
    }

    /// Applies the rewards for an exercise-count change on one day.
    /// `oldCheck` is the day's record before the change (nil = the day
    /// had no record at all); `newCheck` is the record after. Callers
    /// must call this AFTER the new check is in `data.days[dayKey]`.
    static func applyExerciseChange(to data: inout HUDData, dayKey: String,
                                    oldCheck: DailyCheck?, newCheck: DailyCheck) {
        let oldTotal = completedSets(oldCheck)
        let newTotal = completedSets(newCheck)
        // First record of the day = showing up: the daily check-in.
        if oldCheck == nil {
            data.gold = min(data.gold + firstActionGold, maxGold)
        }
        // One reward per newly completed set; shrinking the counts
        // (a manual correction) earns nothing and claws nothing back.
        let added = max(0, newTotal - oldTotal)
        if added > 0 {
            data.gold = min(data.gold + added * goldPerSet, maxGold)
        }
        // Routine completed: crossing to the full 16 sets. Exactly once
        // per day even if the counts are edited down and back up.
        if oldTotal < TrainingSession.totalSets && newTotal == TrainingSession.totalSets
            && !data.rewardedRoutineDays.contains(dayKey) {
            data.rewardedRoutineDays.insert(dayKey)
            data.gold = min(data.gold + routineGoldBonus, maxGold)
            data.willFilled = min(data.willFilled + routineWillBonus, maxStat)
            var check = data.days[dayKey] ?? newCheck
            check.energy = min(check.energy + 1, maxStat)
            check.focus = min(check.focus + 1, maxStat)
            data.days[dayKey] = check
        }
    }

    /// Applies the mission-completion reward. Call only on the
    /// nil -> finished transition; `rewardedMissionIDs` keeps it
    /// exactly-once per mission.
    static func applyMissionCompletion(to data: inout HUDData, missionID: UUID) {
        guard !data.rewardedMissionIDs.contains(missionID) else { return }
        data.rewardedMissionIDs.insert(missionID)
        data.gold = min(data.gold + missionGold, maxGold)
        data.willFilled = min(data.willFilled + missionWillBonus, maxStat)
    }

    /// Settles the day boundary: if the previous window-day has no
    /// record at all (no check-in, no set, nothing), will drops by 1
    /// (floor 0). First launch (never settled) only marks the day —
    /// there is no history to judge. Settles at most once per day.
    static func settleIdleDay(_ data: inout HUDData, todayKey: String, yesterdayKey: String) {
        guard let last = data.lastSettledDay else {
            data.lastSettledDay = todayKey
            return
        }
        guard last != todayKey else { return }
        if data.days[yesterdayKey] == nil {
            data.willFilled = max(0, data.willFilled - idleWillDecay)
        }
        data.lastSettledDay = todayKey
    }
}

@MainActor
final class HUDStore: ObservableObject {
    lazy var executor = MissionExecutor(store: self)
    @Published private(set) var data: HUDData
    @Published private(set) var storageError: String?
    /// True when an existing state.json could not be decoded at launch.
    /// Writes stay blocked until the user exports the file and resets,
    /// so a corrupt file is never silently overwritten.
    @Published private(set) var loadFailed = false
    /// Pending request to open the Messages chat (see ChatOpeningRequest).
    /// Session-only; cleared once ChatView has consumed it.
    @Published var chatOpeningRequest: ChatOpeningRequest?

    /// Ask the Messages tab to open the chat, optionally sending `text`
    /// as the first user message once the chat is visible.
    func requestChatOpening(text: String?, ideaID: UUID? = nil) {
        chatOpeningRequest = ChatOpeningRequest(text: text, ideaID: ideaID)
    }

    /// Consume the pending chat-opening request.
    func clearChatOpening() { chatOpeningRequest = nil }
    private let file: URL
    private var canWrite = true
    /// Serial queue for JSON encode + atomic write, off the main thread.
    /// Full snapshots are written in submission order, so a later write
    /// always supersedes (and repairs) an earlier failed one.
    private let writeQueue = DispatchQueue(label: "com.hudlite.store.write", qos: .utility)
    /// Bumped per queued write (main actor only); completions from older
    /// writes must not clear or set the error of a newer one.
    private var writeGeneration = 0

    /// The on-disk state file, for the export/share recovery action.
    var stateFileURL: URL { file }

    init(file: URL = URL.applicationSupportDirectory.appending(path: "HUDLite/state.json")) {
        self.file = file
        do {
            data = try JSONDecoder().decode(HUDData.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            data = HUDData()
        } catch {
            data = HUDData()
            canWrite = false
            loadFailed = true
            storageError = "无法读取本地记录。原文件已保留，可导出后重置。"
        }
        if data.droppedPendingRequest {
            storageError = "待处理请求记录损坏，已停止跟踪该请求；其他记录不受影响。"
        }
        // Drop read markers for alerts that no longer exist (finished
        // missions, yesterday's margin reminder, removed crew tasks).
        data.readIDs.formIntersection(
            Set(Self.makeAlerts(data: data, on: Date()).map(\.id)))
    }

    /// Applies the edit in memory immediately and queues the encode +
    /// atomic write on a serial background queue.
    ///
    /// Semantics change vs. the old synchronous write: `true` now means
    /// "applied and queued", not "already on disk". A disk failure
    /// surfaces asynchronously via `storageError` (the banner in
    /// ContentView) instead of a `false` return, and the next update
    /// rewrites the full snapshot, so a transient failure self-heals.
    /// `false` is still returned when writes are blocked after a failed
    /// load. `flushPendingWrites()` drains the queue when durability
    /// matters (app backgrounding).
    @discardableResult
    func update(_ edit: (inout HUDData) -> Void) -> Bool {
        guard canWrite else { return false }
        var next = data
        next.droppedPendingRequest = false
        edit(&next)
        next.readIDs.formIntersection(
            Set(Self.makeAlerts(data: next, on: Date()).map(\.id)))
        data = next
        storageError = nil
        writeGeneration += 1
        let generation = writeGeneration
        let snapshot = next
        let fileURL = file
        // Strong capture is deliberate and temporary: the store lives
        // until this write lands, then the cycle breaks.
        writeQueue.async {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
            } catch {
                Task { @MainActor in
                    self.noteWriteFailure(generation: generation)
                }
            }
        }
        return true
    }

    private func noteWriteFailure(generation: Int) {
        // A newer write already superseded this snapshot; its result
        // (success clears, failure sets) is the one that counts.
        guard generation == writeGeneration else { return }
        storageError = "保存失败，请检查本机存储后重试。"
    }

    /// Blocks until every queued write has landed. Called when the app
    /// leaves the foreground so the last edit is not lost to a kill.
    func flushPendingWrites() {
        writeQueue.sync {}
    }

    /// Drain the write queue without blocking the main thread: start a
    /// background task so the system lets the flush finish after the app
    /// leaves the foreground, then end it once the queue is empty.
    /// This is what the app calls on scene-phase change; the synchronous
    /// `flushPendingWrites()` stays for tests and other callers that
    /// need a drain guarantee before proceeding.
    func flushPendingWritesInBackground() {
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = UIApplication.shared.beginBackgroundTask(withName: "HUDStore.flush") {
            UIApplication.shared.endBackgroundTask(taskID)
        }
        guard taskID != .invalid else {
            // No background time granted (already suspended): still
            // queue the drain; it lands if the process lives.
            writeQueue.async {}
            return
        }
        writeQueue.async {
            UIApplication.shared.endBackgroundTask(taskID)
        }
    }

    /// Settles yesterday's idle decay once per window-day. Cheap no-op
    /// when already settled; safe to call on every launch and
    /// foregrounding (see GameRules.settleIdleDay).
    func settleDayIfNeeded(now: Date = Date()) {
        let todayKey = Self.dayKey(now)
        guard data.lastSettledDay != todayKey else { return }
        let yesterdayKey = Self.dayKey(
            Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
        update { GameRules.settleIdleDay(&$0, todayKey: todayKey, yesterdayKey: yesterdayKey) }
    }

    /// Recovery from an undecodable state.json: move the original aside
    /// (never delete it), then start from an empty current-schema file.
    @discardableResult
    func resetStorage() -> Bool {
        let stamp = Int(Date().timeIntervalSince1970)
        let fileURL = file
        let backup = fileURL.deletingLastPathComponent()
            .appending(path: "state-backup-\(stamp)-\(UUID().uuidString.prefix(8)).json")
        let fresh = HUDData()
        // On the write queue, after any queued snapshot: an async write
        // must not land after the reset and resurrect the old data.
        // (Reset is only reachable after a failed load, when writes are
        // blocked, but keep the ordering guarantee regardless.)
        writeGeneration += 1
        let done: Bool = writeQueue.sync {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                var movedAside = false
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.moveItem(at: fileURL, to: backup)
                    movedAside = true
                }
                do {
                    try JSONEncoder().encode(fresh).write(to: fileURL, options: .atomic)
                } catch {
                    // Put the original back so export still reaches it.
                    if movedAside { try? FileManager.default.moveItem(at: backup, to: fileURL) }
                    throw error
                }
                return true
            } catch {
                return false
            }
        }
        guard done else {
            storageError = "重置失败，原文件仍保留。请先导出原文件再重试。"
            return false
        }
        data = fresh
        canWrite = true
        loadFailed = false
        storageError = nil
        return true
    }

    /// "Delete all my data" (privacy page): drop the in-memory state
    /// and delete state.json outright — no backup copy is kept, unlike
    /// resetStorage(). The write queue is drained first so a queued
    /// snapshot cannot land after the delete and resurrect the data.
    /// No write is queued: the next update() that runs will write the
    /// fresh (empty) state, which is fine — the old data is gone.
    func deleteLocalData() {
        writeQueue.sync {}
        try? FileManager.default.removeItem(at: file)
        data = HUDData()
        canWrite = true
        loadFailed = false
        storageError = nil
    }

    /// The one write path for day records ("打卡"): applies `edit` to
    /// the day's check and settles the game rewards from the
    /// before/after diff in the same update, so chat, the board and
    /// the editor can never disagree about the first-record bonus or
    /// set gold (see GameRules). `edit` receives the current check
    /// (nil when the day has no record yet) and returns the new check,
    /// or nil to remove the day's record. Removing a record never
    /// claws back rewards already paid.
    @discardableResult
    func recordCheckin(on date: Date = Date(), _ edit: (DailyCheck?) -> DailyCheck?) -> Bool {
        let key = Self.dayKey(date)
        let oldCheck = data.days[key]
        return update { data in
            guard let newCheck = edit(oldCheck) else {
                data.days[key] = nil
                return
            }
            data.days[key] = newCheck
            GameRules.applyExerciseChange(to: &data, dayKey: key,
                                          oldCheck: oldCheck, newCheck: newCheck)
        }
    }

    var current: Mission? { data.missions.first { $0.id == data.selectedMissionID } }

    /// `select` decides whether saving also makes this the current
    /// mission. Callers pass true only for a brand-new mission (or the
    /// already-current one); editing a history mission must not steal
    /// the current slot — "置为主线" in the history list does that.
    func save(_ mission: Mission, select: Bool, linkIdeaID: UUID? = nil) -> Bool {
        if let current = data.missions.first(where: { $0.id == mission.id }),
           current.revision != mission.revision {
            storageError = "主线已更新。请重新打开编辑器后再保存。"
            return false
        }
        let previous = data.missions.first { $0.id == mission.id }
        guard mission.steps.allSatisfy({ step in
            (previous?.steps.first { $0.id == step.id }?.state ?? .pending) == step.state
        }) else {
            storageError = "步骤状态只能由执行流程更新。"
            return false
        }
        var revised = mission
        revised.revision += 1
        let saved = update { data in
            // The reward fires on the nil -> finished transition only
            // (see GameRules); editing an already-finished mission or
            // saving a new unfinished one earns nothing.
            let wasFinished = data.missions.first(where: { $0.id == revised.id })?.finishedAt != nil
            if let index = data.missions.firstIndex(where: { $0.id == mission.id }) {
                data.missions[index] = revised
            } else {
                data.missions.insert(revised, at: 0)
            }
            if !wasFinished, mission.finishedAt != nil {
                GameRules.applyMissionCompletion(to: &data, missionID: mission.id)
            }
            if select { data.selectedMissionID = mission.id }
            // A chat opened from an idea links the new mission back
            // to it, in the same update that saves the mission, so
            // the "已转为任务 · 查看" state is reachable (see P1-9).
            // Only an unlinked idea is claimed; an idea already
            // linked to another mission keeps its first link.
            if let linkIdeaID,
               let ideaIndex = data.ideas.firstIndex(where: { $0.id == linkIdeaID }),
               data.ideas[ideaIndex].trialID == nil {
                data.ideas[ideaIndex].trialID = mission.id
            }
            if mission.status != .blocked {
                data.readIDs.remove("blocked-\(mission.id)")
            }
        }
        if saved, mission.finishedAt != nil {
            let summary = mission.reflection.isEmpty
                ? "已收尾：\(mission.title)"
                : "\(mission.title)：\(mission.reflection)"
            MemoryStore.shared.propose(summary, kind: .lesson, source: .closure)
        }
        return saved
    }

    /// The only state transition path for a step. Callers must read the
    /// current revision again after a conflict; no stale snapshot merge.
    func transitionStep(missionID: UUID, stepID: UUID, expectedRevision: Int,
                        to next: MissionStep.State) -> Bool {
        guard let mission = data.missions.first(where: { $0.id == missionID }),
              mission.revision == expectedRevision,
              let step = mission.steps.first(where: { $0.id == stepID }),
              step.allows(next) else { return false }
        return update { data in
            guard let mi = data.missions.firstIndex(where: { $0.id == missionID }),
                  let si = data.missions[mi].steps.firstIndex(where: { $0.id == stepID }) else { return }
            data.missions[mi].steps[si].state = next
            data.missions[mi].revision += 1
        }
    }

    func addStep(missionID: UUID, expectedRevision: Int, step: MissionStep) -> Bool {
        guard step.state == .pending,
              let mission = data.missions.first(where: { $0.id == missionID }),
              mission.revision == expectedRevision,
              !mission.steps.contains(where: { $0.id == step.id }) else { return false }
        return update { data in
            guard let i = data.missions.firstIndex(where: { $0.id == missionID }) else { return }
            data.missions[i].steps.append(step)
            data.missions[i].revision += 1
        }
    }

    func editStep(missionID: UUID, stepID: UUID, expectedRevision: Int,
                  title: String?, detail: String?, tool: StepTool?,
                  needsConfirmation: Bool?, note: String?) -> Bool {
        guard let mission = data.missions.first(where: { $0.id == missionID }),
              mission.revision == expectedRevision,
              mission.steps.contains(where: { $0.id == stepID }) else { return false }
        return update { data in
            guard let mi = data.missions.firstIndex(where: { $0.id == missionID }),
                  let si = data.missions[mi].steps.firstIndex(where: { $0.id == stepID }) else { return }
            if let title, !title.isEmpty { data.missions[mi].steps[si].title = title }
            if let detail { data.missions[mi].steps[si].detail = detail }
            if let tool { data.missions[mi].steps[si].tool = tool }
            if let needsConfirmation { data.missions[mi].steps[si].needsConfirmation = needsConfirmation }
            if let note { data.missions[mi].steps[si].note = note }
            data.missions[mi].revision += 1
        }
    }

    /// Targeted executor write: no whole-mission snapshot is accepted.
    /// Revision and state are checked before committing a result.
    func commitStepResult(runID: UUID, stepID: UUID, expectedRevision: Int,
                          output: String, at now: Date = Date()) -> Bool {
        guard let run = data.runs.first(where: { $0.id == runID }),
              run.state == .running, run.currentStepID == stepID,
              !run.results.contains(where: { $0.stepID == stepID }),
              let mission = data.missions.first(where: { $0.id == run.missionID }),
              mission.revision == expectedRevision,
              let step = mission.steps.first(where: { $0.id == stepID }),
              step.state == .running, step.allows(.done) else { return false }
        return update { data in
            guard let mi = data.missions.firstIndex(where: { $0.id == run.missionID }),
                  let si = data.missions[mi].steps.firstIndex(where: { $0.id == stepID }),
                  let ri = data.runs.firstIndex(where: { $0.id == runID }) else { return }
            data.missions[mi].steps[si].state = .done
            data.missions[mi].steps[si].note = output
            data.missions[mi].revision += 1
            data.runs[ri].results.append(StepResult(stepID: stepID, output: output, finishedAt: now))
            data.runs[ri].updatedAt = now
            data.runs[ri].currentStepID = nil
            data.runs[ri].stepDeadline = nil
        }
    }

    /// The calendar day a timestamp belongs to under the Today day
    /// window (default 12:00 -> next day 04:00, configurable in
    /// Appearance; `DayWindow.startKey` / `DayWindow.endKey`).
    ///
    /// Window semantics, by start/end:
    /// - Same-day window (end > start, e.g. 09:00-17:00): the window
    ///   [start, end) is that calendar day. At or after end the next
    ///   day's window is the one ahead; before start this day's window
    ///   is still ahead. Both map to the calendar day, so a 10:00
    ///   check-in lands on the same day, not the previous one.
    /// - Overnight window (end <= start, e.g. 12:00 -> 04:00; end ==
    ///   start is a full 24h window): the window [start, next end) is
    ///   that day, so 00:00-03:59 still belongs to the previous day's
    ///   window, and the gap between end and start belongs to the
    ///   window day ahead.
    ///
    /// For the default overnight window this is exactly the old
    /// "subtract the end hour" rule, so every existing keyed record
    /// keeps its key: changing the window never rewrites `data.days`.
    /// Returns the window day at its start hour, so
    /// `dayKey(dayDate(t)) == dayKey(t)` and day arithmetic from the
    /// result stays on window days (the "最近七天" walk,
    /// `fitnessFireDate`).
    /// Hours are injectable for tests; nil reads the configured window.
    static func dayDate(_ date: Date, startHour: Int? = nil, endHour: Int? = nil,
                        calendar: Calendar = .current) -> Date {
        let start = startHour
            ?? (UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
                ?? DayWindow.defaultStart)
        let end = endHour
            ?? (UserDefaults.standard.object(forKey: DayWindow.endKey) as? Int
                ?? DayWindow.defaultEnd)
        let minutes = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        let day = calendar.startOfDay(for: date)
        let shift: Int
        if end > start {
            shift = minutes >= end * 60 ? 1 : 0
        } else {
            shift = minutes < end * 60 ? -1 : 0
        }
        let windowDay = calendar.date(byAdding: .day, value: shift, to: day) ?? day
        return calendar.date(bySettingHour: start, minute: 0, second: 0, of: windowDay)
            ?? windowDay
    }

    /// The single "day key" for check-ins and training records: every
    /// read and write of `data.days` goes through here, so a record
    /// made at 01:00 lands on the previous day, matching the Today
    /// window instead of the calendar day.
    static func dayKey(_ date: Date, startHour: Int? = nil, endHour: Int? = nil,
                       calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day],
                                        from: dayDate(date, startHour: startHour,
                                                      endHour: endHour,
                                                      calendar: calendar))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The moment the window day `date` belongs to ends (default: the
    /// next day at 04:00; a same-day window ends that same day). The
    /// training countdown and any "time left today" text use this, so
    /// the displayed deadline always agrees with the day key records
    /// land under — at 01:00 the deadline is 04:00 today, not midnight.
    static func dayWindowEnd(for date: Date, startHour: Int? = nil, endHour: Int? = nil,
                             calendar: Calendar = .current) -> Date {
        let start = startHour
            ?? (UserDefaults.standard.object(forKey: DayWindow.startKey) as? Int
                ?? DayWindow.defaultStart)
        let end = endHour
            ?? (UserDefaults.standard.object(forKey: DayWindow.endKey) as? Int
                ?? DayWindow.defaultEnd)
        let day = dayDate(date, startHour: start, endHour: end, calendar: calendar)
        // Same-day window ends on its own day; an overnight window
        // ends the next day (end == start is a full 24h window, so
        // its end is the next day's start hour).
        let endDay = end > start
            ? day
            : (calendar.date(byAdding: .day, value: 1, to: day) ?? day)
        return calendar.date(bySettingHour: end, minute: 0, second: 0, of: endDay)
            ?? endDay
    }

    struct Alert: Identifiable {
        var id: String
        var title: String
        var detail: String
        var missionID: UUID
        /// Crew-review alerts open the crew list, not just Today.
        var isCrewReview = false
    }

    func alerts(on day: Date) -> [Alert] {
        Self.makeAlerts(data: data, on: day)
    }

    private static func makeAlerts(data: HUDData, on day: Date) -> [Alert] {
        var items: [Alert] = []
        for mission in data.missions where mission.finishedAt == nil {
            if let margin = mission.margin(on: day), margin <= 1 {
                // The ID embeds the margin, so an unhandled warning
                // re-reminds once a day as the margin shrinks; the
                // wording says so instead of looking like a duplicate.
                items.append(Alert(id: "margin-\(mission.id)-\(mission.deadline?.timeIntervalSince1970 ?? 0)-\(margin)",
                                   title: margin < 0 ? "时间余量已为负" : "时间余量不足",
                                   detail: "\(mission.title) · 余量 \(margin) 天，未处理会每天再提醒一次",
                                   missionID: mission.id))
            }
            if mission.status == .blocked {
                items.append(Alert(id: "blocked-\(mission.id)", title: "主线卡住了",
                                   detail: mission.title, missionID: mission.id))
            }
            for task in data.crew where task.missionID == mission.id && task.state == .review {
                items.append(Alert(id: "review-\(task.id)", title: "协战待验收",
                                   detail: task.title, missionID: mission.id,
                                   isCrewReview: true))
            }
        }
        return items
    }

    func tip(on day: Date) -> String {
        if let check = data.days[Self.dayKey(day)], check.focus <= 2 || check.energy <= 2 {
            return "先回篝火。状态恢复后，再做难以撤回的决定。"
        }
        guard let mission = current, mission.finishedAt == nil else {
            return "选一个今天能推进的主线，写清怎样算完成。"
        }
        if let margin = mission.margin(on: day), margin <= 1 {
            return "补救时间快用完了。需要等待别人回复的事，优先发出去。"
        }
        if !mission.assumption.isEmpty && !mission.verified {
            return "先找独立来源确认共同前提，再分工开团。"
        }
        if mission.status == .blocked {
            return "写下卡点，选一个能够验证它的小动作。"
        }
        return "做完这一步，记一句下次会改变什么。"
    }
}

// MARK: - Single-input labeled text
//
// Narrative forms use ONE text input. The prompts that used to be
// separate fields are shown as attention notes, and if the user writes
// labeled lines ("下一步：…") they are parsed back into structured
// fields on save. Unlabeled text is kept whole under the "" key.
enum LabeledText {
    static func compose(_ fields: [(label: String, value: String)]) -> String {
        fields.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { "\($0.label)：\($0.value)" }
            .joined(separator: "\n")
    }

    static func parse(_ text: String, labels: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var current = ""
        var buffer: [String] = []
        func flush() {
            let value = buffer.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                // Repeated labels append instead of overwriting, so a
                // compose -> parse round trip does not lose earlier text.
                result[current] = result[current].map { $0 + "\n" + value } ?? value
            }
            buffer = []
        }
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let label = labels.first(where: {
                trimmed.hasPrefix($0 + "：") || trimmed.hasPrefix($0 + ":")
            }) {
                flush()
                current = label
                let rest = trimmed.dropFirst(label.count + 1)
                    .trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { buffer.append(rest) }
            } else {
                buffer.append(line)
            }
        }
        flush()
        return result
    }

    /// First non-empty line, with any "标签：" prefix stripped.
    static func firstLine(_ text: String, labels: [String] = []) -> String {
        for line in text.components(separatedBy: .newlines) {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            for label in labels where trimmed.hasPrefix(label + "：") || trimmed.hasPrefix(label + ":") {
                trimmed = String(trimmed.dropFirst(label.count + 1))
                    .trimmingCharacters(in: .whitespaces)
            }
            return trimmed
        }
        return ""
    }
}


/// Parses the finance single input "可用储备 / 每月基本开销".
/// Thousands separators and a decimal comma are tolerated.
enum AmountPair {
    static func parse(_ text: String) -> (reserve: Double, cost: Double)? {
        let halves = text.split(whereSeparator: { "/／".contains($0) })
        guard halves.count == 2,
              let reserve = number(String(halves[0])),
              let cost = number(String(halves[1])),
              reserve >= 0, cost >= 0,
              cost == 0 || (reserve / cost).isFinite else { return nil }
        return (reserve, cost)
    }

    private static func number(_ raw: String) -> Double? {
        var value = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "，", with: ",")
        if value.contains(".") {
            value = value.replacingOccurrences(of: ",", with: "")
        } else if value.contains(",") {
            let parts = value.split(separator: ",")
            // "12,000" is a thousands separator; "12000,50" is decimal.
            if parts.count == 2 && parts[1].count == 3 && parts[0].count <= 3 {
                value = value.replacingOccurrences(of: ",", with: "")
            } else {
                value = value.replacingOccurrences(of: ",", with: ".")
            }
        }
        guard let number = Double(value), number.isFinite else { return nil }
        return number
    }
}
