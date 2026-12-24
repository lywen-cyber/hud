import XCTest
@testable import HUDLite

/// Codex review round 2 (2026-12-24): chat / memory fixes.
/// - P1-9: a mission created from an idea links back via trialID, in
///   the same store update that saves the mission.
/// - P1-14: every check-in write goes through HUDStore.recordCheckin,
///   so the first-record bonus and set gold settle in the same update.
/// - P2-5: ChatHistoryStore.save reports failure instead of swallowing it.
@MainActor
final class HUDChatMemoryTests: XCTestCase {

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: DayWindow.endKey)
    }

    /// Noon local time: unambiguous in any time zone (well past the
    /// 04:00 window boundary, well before midnight).
    private func noon(_ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    private func tempStore() throws -> (HUDStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-chat-memory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (HUDStore(file: dir.appending(path: "state.json")), dir)
    }

    private func cleanup(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - P1-14: one check-in write path

    func testRecordCheckinNoteOnlyEarnsFirstActionGold() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { _ in
            var check = DailyCheck()
            check.note = "状态不错"
            return check
        })
        let key = HUDStore.dayKey(noon(21))
        XCTAssertEqual(store.data.days[key]?.note, "状态不错")
        XCTAssertEqual(store.data.gold, GameRules.firstActionGold)
    }

    func testRecordCheckinSecondWriteEarnsNoFirstActionGold() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { _ in
            var check = DailyCheck()
            check.note = "状态不错"
            return check
        })
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { old in
            var check = old ?? DailyCheck()
            check.health = 4
            return check
        })
        XCTAssertEqual(store.data.gold, GameRules.firstActionGold)
        XCTAssertEqual(store.data.days[HUDStore.dayKey(noon(21))]?.health, 4)
    }

    func testRecordCheckinCountsEarnSetGoldInSameUpdate() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { _ in
            var check = DailyCheck()
            check.exerciseCounts = ["深蹲": 2]
            check.plan = .training
            return check
        })
        XCTAssertEqual(store.data.gold,
                       GameRules.firstActionGold + 2 * GameRules.goldPerSet)
        XCTAssertEqual(store.data.days[HUDStore.dayKey(noon(21))]?.exerciseCounts?["深蹲"], 2)
    }

    func testRecordCheckinUndoToNilKeepsPaidGold() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { _ in
            var check = DailyCheck()
            check.note = "状态不错"
            return check
        })
        XCTAssertEqual(store.data.gold, GameRules.firstActionGold)
        // Undo restores "no record"; rewards already paid stay paid.
        XCTAssertTrue(store.recordCheckin(on: noon(21)) { _ in nil })
        XCTAssertNil(store.data.days[HUDStore.dayKey(noon(21))])
        XCTAssertEqual(store.data.gold, GameRules.firstActionGold)
    }

    func testChatRecordCheckinActionEarnsFirstActionGold() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        let action = ProposedAction(type: "record_checkin", title: nil, next: nil,
                                    acceptance: nil, obstacle: nil, text: nil, owner: nil,
                                    health: 4, energy: 3, focus: 5, training: nil)
        XCTAssertEqual(action.apply(to: store), "今日状态已记")
        XCTAssertEqual(store.data.gold, GameRules.firstActionGold)
        let check = store.data.days[HUDStore.dayKey(Date())]
        XCTAssertEqual(check?.health, 4)
        XCTAssertEqual(check?.energy, 3)
        XCTAssertEqual(check?.focus, 5)
    }

    // MARK: - P1-9: idea -> mission link

    func testSaveMissionLinksIdeaInSameUpdate() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.update { $0.ideas.insert(Idea(text: "试试"), at: 0) })
        let ideaID = store.data.ideas[0].id
        let mission = Mission(title: "主线", next: "下一步")
        XCTAssertTrue(store.save(mission, select: true, linkIdeaID: ideaID))
        XCTAssertEqual(store.data.missions.first?.id, mission.id)
        XCTAssertEqual(store.data.ideas[0].trialID, mission.id)
    }

    func testSaveMissionDoesNotOverwriteExistingLink() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        let firstMissionID = UUID()
        XCTAssertTrue(store.update { data in
            var idea = Idea(text: "试试")
            idea.trialID = firstMissionID
            data.ideas.insert(idea, at: 0)
        })
        let ideaID = store.data.ideas[0].id
        let mission = Mission(title: "另一条主线", next: "下一步")
        XCTAssertTrue(store.save(mission, select: true, linkIdeaID: ideaID))
        XCTAssertEqual(store.data.ideas[0].trialID, firstMissionID)
    }

    func testSaveMissionWithoutLinkLeavesIdeasUntouched() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.update { $0.ideas.insert(Idea(text: "试试"), at: 0) })
        let mission = Mission(title: "主线", next: "下一步")
        XCTAssertTrue(store.save(mission, select: true))
        XCTAssertNil(store.data.ideas[0].trialID)
    }

    func testCreateMissionActionLinksIdea() throws {
        let (store, dir) = try tempStore()
        defer { cleanup(dir) }
        XCTAssertTrue(store.update { $0.ideas.insert(Idea(text: "试试"), at: 0) })
        let ideaID = store.data.ideas[0].id
        let action = ProposedAction(type: "create_mission", title: "主线", next: "下一步",
                                    acceptance: nil, obstacle: nil, text: nil, owner: nil,
                                    health: nil, energy: nil, focus: nil, training: nil)
        XCTAssertEqual(action.apply(to: store, linkIdeaID: ideaID), "已建主线：主线")
        XCTAssertEqual(store.data.missions.first?.title, "主线")
        XCTAssertEqual(store.data.ideas[0].trialID, store.data.missions.first?.id)
    }

    // MARK: - P2-5: history save reports failure

    func testChatHistorySaveRoundTrips() {
        let previous = ChatHistoryStore.load()
        defer {
            if previous.isEmpty {
                try? FileManager.default.removeItem(at: ChatHistoryStore.fileURL)
            } else {
                _ = ChatHistoryStore.save(previous)
            }
        }
        let turns = [ChatMessage(role: .user, content: "你好"),
                     ChatMessage(role: .assistant, content: "在")]
        XCTAssertTrue(ChatHistoryStore.save(turns))
        let loaded = ChatHistoryStore.load()
        // Decoded messages get fresh ids, so compare role + content.
        XCTAssertEqual(loaded.map(\.role), turns.map(\.role))
        XCTAssertEqual(loaded.map(\.content), turns.map(\.content))
    }
}
