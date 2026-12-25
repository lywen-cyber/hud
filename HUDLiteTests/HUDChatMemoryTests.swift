import XCTest
@testable import HUDLite

/// Codex review round 2 (2026-12-24): chat / memory fixes.
/// - P1-9: a mission created from an idea links back via trialID, in
///   the same store update that saves the mission.
/// - P1-14: every check-in write goes through HUDStore.recordCheckin,
///   so the first-record bonus and set gold settle in the same update.
/// - P2-5: ChatHistoryStore.save reports failure instead of swallowing it.
/// Codex review round 3 (2026-12-25): credential + history fixes.
/// - P0: no built-in Worker token fallback (Keychain only).
/// - P1-5: corrupt chat history loads as .failed and locks writes;
///   backup-and-reset keeps the original bytes.
/// - P2-5: voice calls split into one message per turn.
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

    func testChatHistorySaveRoundTrips() async {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-chat-history-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); ChatHistoryStore.resetForTests() }
        ChatHistoryStore.directoryOverride = dir
        let turns = [ChatMessage(role: .user, content: "你好"),
                     ChatMessage(role: .assistant, content: "在")]
        let saved = await ChatHistoryStore.save(turns)
        XCTAssertTrue(saved)
        let loaded = await ChatHistoryStore.load()
        guard case .loaded(let messages) = loaded else {
            return XCTFail("expected loaded, got \(loaded)")
        }
        // Decoded messages get fresh ids, so compare role + content.
        XCTAssertEqual(messages.map(\.role), turns.map(\.role))
        XCTAssertEqual(messages.map(\.content), turns.map(\.content))
    }

    // MARK: - Codex review 3: corrupt history is never overwritten

    func testCorruptChatHistoryIsNotOverwritten() async {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-chat-corrupt-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); ChatHistoryStore.resetForTests() }
        ChatHistoryStore.directoryOverride = dir
        let url = ChatHistoryStore.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let corrupt = Data("this is not json{".utf8)
        try? corrupt.write(to: url, options: .atomic)
        let loaded = await ChatHistoryStore.load()
        XCTAssertEqual(loaded, .failed)
        XCTAssertTrue(ChatHistoryStore.writeLocked)
        // A save attempt must refuse and leave the original bytes alone.
        let refused = await ChatHistoryStore.save([ChatMessage(role: .user, content: "新消息")])
        XCTAssertFalse(refused)
        XCTAssertEqual(try? Data(contentsOf: url), Optional(corrupt))
        // Backup-and-reset moves the original aside and unlocks writes.
        guard let backup = await ChatHistoryStore.backupAndReset() else {
            return XCTFail("expected a backup URL")
        }
        XCTAssertFalse(ChatHistoryStore.writeLocked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try? Data(contentsOf: backup), Optional(corrupt))
        let savedAfterReset = await ChatHistoryStore.save([ChatMessage(role: .user, content: "新消息")])
        XCTAssertTrue(savedAfterReset)
        let reloaded = await ChatHistoryStore.load()
        guard case .loaded(let messages) = reloaded else {
            return XCTFail("expected loaded, got \(reloaded)")
        }
        XCTAssertEqual(messages.map(\.content), ["新消息"])
    }

    func testMissingChatHistoryLoadsEmpty() async {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-chat-missing-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); ChatHistoryStore.resetForTests() }
        ChatHistoryStore.directoryOverride = dir
        let loaded = await ChatHistoryStore.load()
        XCTAssertEqual(loaded, .empty)
        XCTAssertFalse(ChatHistoryStore.writeLocked)
    }

    // MARK: - Codex review 3 (P0): no built-in Worker token fallback

    func testNoBuiltInTokenFallback() {
        let previous = ChatWorkerCredential.read()
        defer {
            if previous.isEmpty {
                _ = ChatWorkerCredential.save("")
            } else {
                _ = ChatWorkerCredential.save(previous)
            }
        }
        // Delete whatever is saved: without a saved token the app
        // must report no credential, never a baked-in default.
        XCTAssertTrue(ChatWorkerCredential.save(""))
        XCTAssertEqual(ChatWorkerCredential.read(), "")
        XCTAssertFalse(ChatWorkerConfig.isConfigured)
    }

    // MARK: - Codex review 3 (P2-5): voice calls split into turns

    func testVoiceCallSplitsIntoSeparateTurns() {
        let turns = [ChatMessage(role: .user, content: "帮我记个灵感"),
                     ChatMessage(role: .assistant, content: "记下了"),
                     ChatMessage(role: .user, content: "再补充一句")]
        let split = ChatMessage.fromVoiceCall(turns: turns, seconds: 42)
        XCTAssertEqual(split.count, 3)
        XCTAssertEqual(split.map(\.role), turns.map(\.role))
        XCTAssertEqual(split.map(\.content), turns.map(\.content))
        // One call id shared by all turns, seconds on every turn.
        let callIDs = Set(split.compactMap(\.voiceCallID))
        XCTAssertEqual(callIDs.count, 1)
        XCTAssertTrue(split.allSatisfy { $0.voiceCallSeconds == 42 })
        // The wire copy keeps separate turns with their roles: the
        // model must not read the user's words as its own reply.
        let wired = OpenRouterClient.wireHistory(split)
        XCTAssertEqual(wired.count, 3)
        XCTAssertEqual(wired.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(wired.compactMap(\.voiceCallID).count, 3)
    }

    // MARK: - Voice broadcast defaults to off

    func testVoiceBroadcastDefaultsOff() {
        let key = VoiceBroadcastPreference.key
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        // Fresh install (no stored choice): broadcast is off.
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(VoiceBroadcastPreference.enabled)
        let controller = VoiceCallController()
        XCTAssertFalse(controller.broadcastEnabled)
        // The toggle flips it and remembers the choice.
        controller.toggleBroadcast()
        XCTAssertTrue(controller.broadcastEnabled)
        XCTAssertTrue(VoiceBroadcastPreference.enabled)
        controller.toggleBroadcast()
        XCTAssertFalse(controller.broadcastEnabled)
        XCTAssertFalse(VoiceBroadcastPreference.enabled)
    }

    func testLegacyVoiceMessageDecodesWithoutCallID() throws {
        // Calls recorded before the split keep their merged transcript
        // in a single message; old files must still decode.
        let json = """
        [{"role":"assistant","content":"你：你好\\nAI：在","voiceCallSeconds":30}]
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([ChatMessage].self, from: json)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].voiceCallSeconds, 30)
        XCTAssertNil(decoded[0].voiceCallID)
    }
}
