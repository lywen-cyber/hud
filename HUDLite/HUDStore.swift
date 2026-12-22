import Foundation
import SwiftUI

struct Mission: Codable, Identifiable {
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

    enum Status: String, Codable, CaseIterable {
        case active = "进行中", blocked = "卡住了", passed = "验收通过", closed = "已收尾"
    }

    enum Gain: String, Codable, CaseIterable, Identifiable {
        case result = "任务成果", skill = "角色能力", system = "系统改进"
        var id: String { rawValue }
    }

    func margin(on day: Date, calendar: Calendar = .current) -> Int? {
        guard let deadline else { return nil }
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: day),
                                        to: calendar.startOfDay(for: deadline)).day ?? 0) - recoveryDays
    }
}

struct DailyCheck: Codable {
    var health = 3
    var energy = 3
    var focus = 3
    var plan: Plan = .unset
    var training = ""
    var exerciseCounts: [String: Int]?

    enum Plan: String, Codable, CaseIterable, Identifiable {
        case unset = "未设定", training = "训练", recovery = "恢复"
        var id: String { rawValue }
    }
}

struct Idea: Codable, Identifiable {
    var id = UUID()
    var text: String
    var trialID: UUID?
}

// MARK: - Restored HUD Lite board data (all start empty; the user enters
// their own numbers on-device. Nothing real is baked in.)
struct CognitionBook: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var tag = "待读"
}

struct FeedItem: Codable, Identifiable {
    var id = UUID()
    var source: FeedSource = .briefing
    var title = ""
    var time = ""
    var unread = true

    enum FeedSource: String, Codable {
        case briefing = "加密简报", x = "X 动态", flash = "财经快讯", cme = "CME 候选池"
    }
}

struct MarketSnapshot: Codable {
    var price = ""
    var change = ""
    var up = true
    var points: [Double] = []
}

struct CrewTask: Codable, Identifiable {
    var id = UUID()
    var missionID: UUID
    var title = ""
    var owner = ""
    var state: State = .queued
    var reference = ""
    enum State: String, Codable, CaseIterable, Identifiable {
        case queued = "待分配", working = "执行中", blocked = "受阻", review = "待验收", done = "已验收"
        var id: String { rawValue }
    }
}

struct HUDData: Codable {
    var missions: [Mission] = []
    var selectedMissionID: UUID?
    var days: [String: DailyCheck] = [:]
    var ideas: [Idea] = []
    var crew: [CrewTask] = []
    var reserve = 0.0
    var monthlyCost = 0.0
    var readIDs = Set<String>()
    var backendRequest: MuseRequest?
    var museRequest: MuseRequest?
    var museAppliedIDs: Set<UUID>?
    // Restored HUD Lite board fields (empty by default; user enters own data).
    var gold = 0
    var diamonds = 0
    var willFilled = 0
    var cognition: [CognitionBook] = []
    var feed: [FeedItem] = []
    var market: MarketSnapshot?
}

@MainActor
final class HUDStore: ObservableObject {
    @Published private(set) var data: HUDData
    @Published private(set) var storageError: String?
    private let file: URL
    private var canWrite = true

    init(file: URL = URL.applicationSupportDirectory.appending(path: "HUDLite/state.json")) {
        self.file = file
        do {
            data = try JSONDecoder().decode(HUDData.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            data = HUDData()
        } catch {
            data = HUDData()
            canWrite = false
            storageError = "无法读取本地记录。原文件已保留。"
        }
    }

    @discardableResult
    func update(_ edit: (inout HUDData) -> Void) -> Bool {
        guard canWrite else { return false }
        var next = data
        edit(&next)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            data = next
            storageError = nil
            return true
        } catch {
            storageError = "保存失败，请检查本机存储后重试。"
            return false
        }
    }

    var current: Mission? { data.missions.first { $0.id == data.selectedMissionID } }

    func save(_ mission: Mission) -> Bool {
        update { data in
            if let index = data.missions.firstIndex(where: { $0.id == mission.id }) {
                data.missions[index] = mission
            } else {
                data.missions.insert(mission, at: 0)
            }
            data.selectedMissionID = mission.id
            if mission.status != .blocked {
                data.readIDs.remove("blocked-\(mission.id)")
            }
        }
    }

    static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    struct Alert: Identifiable {
        var id: String
        var title: String
        var detail: String
        var missionID: UUID
    }

    func alerts(on day: Date) -> [Alert] {
        var items: [Alert] = []
        for mission in data.missions where mission.finishedAt == nil {
            if let margin = mission.margin(on: day), margin <= 1 {
                items.append(Alert(id: "margin-\(mission.id)-\(mission.deadline?.timeIntervalSince1970 ?? 0)-\(margin)",
                                   title: margin < 0 ? "时间余量已为负" : "时间余量不足",
                                   detail: mission.title, missionID: mission.id))
            }
            if mission.status == .blocked {
                items.append(Alert(id: "blocked-\(mission.id)", title: "主线卡住了",
                                   detail: mission.title, missionID: mission.id))
            }
            for task in data.crew where task.missionID == mission.id && task.state == .review {
                items.append(Alert(id: "review-\(task.id)", title: "协战待验收",
                                   detail: task.title, missionID: mission.id))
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
