import XCTest
@testable import HUDLite

/// Migration coverage for state.json layouts written by older builds.
/// The v1 fixture is the pre-board layout: no schemaVersion, and none of
/// gold/diamonds/willFilled/cognition/feed/market.
final class HUDDataMigrationTests: XCTestCase {

    private let v1JSON = """
    {
      "missions": [{
        "id": "11111111-1111-1111-1111-111111111111",
        "title": "旧主线",
        "next": "下一步",
        "acceptance": "验收",
        "assumption": "",
        "verified": false,
        "recoveryDays": 2,
        "status": "进行中",
        "obstacle": "",
        "reflection": "",
        "gains": []
      }],
      "selectedMissionID": "11111111-1111-1111-1111-111111111111",
      "days": {"2026-12-20": {"health": 4, "energy": 3, "focus": 5,
                               "plan": "训练", "training": "深蹲"}},
      "ideas": [{"id": "22222222-2222-2222-2222-222222222222", "text": "旧灵感"}],
      "crew": [],
      "reserve": 12000,
      "monthlyCost": 3000,
      "readIDs": ["blocked-x"]
    }
    """

    func testV1FileWithoutBoardFieldsDecodesWithDefaults() throws {
        let data = try JSONDecoder().decode(HUDData.self, from: Data(v1JSON.utf8))
        XCTAssertEqual(data.schemaVersion, HUDData.currentSchemaVersion)
        XCTAssertEqual(data.missions.first?.title, "旧主线")
        XCTAssertEqual(data.missions.first?.recoveryDays, 2)
        XCTAssertEqual(data.days["2026-12-20"]?.health, 4)
        XCTAssertEqual(data.ideas.first?.text, "旧灵感")
        XCTAssertEqual(data.reserve, 12000)
        // Restored-board fields fall back to empty defaults.
        XCTAssertEqual(data.gold, 0)
        XCTAssertEqual(data.diamonds, 0)
        XCTAssertEqual(data.willFilled, 0)
        XCTAssertTrue(data.cognition.isEmpty)
        XCTAssertTrue(data.feed.isEmpty)
        XCTAssertNil(data.market)
    }

    func testMigratedDataReencodesAsCurrentSchema() throws {
        let migrated = try JSONDecoder().decode(HUDData.self, from: Data(v1JSON.utf8))
        let encoded = try JSONEncoder().encode(migrated)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, HUDData.currentSchemaVersion)
        XCTAssertNotNil(object["gold"])
        XCTAssertNotNil(object["feed"])
        let roundTripped = try JSONDecoder().decode(HUDData.self, from: encoded)
        XCTAssertEqual(roundTripped.missions.first?.title, "旧主线")
    }

    func testCurrentSchemaRoundTripPreservesBoardFields() throws {
        var data = HUDData()
        data.gold = 42
        data.diamonds = 7
        data.willFilled = 3
        data.cognition = [CognitionBook(title: "书", tag: "已读")]
        data.feed = [FeedItem(source: .x, title: "动态", time: "09:00", unread: false)]
        data.market = MarketSnapshot(price: "100", change: "+1%", up: true, points: [1, 2])
        let decoded = try JSONDecoder().decode(
            HUDData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(decoded.gold, 42)
        XCTAssertEqual(decoded.cognition.first?.tag, "已读")
        XCTAssertEqual(decoded.feed.first?.unread, false)
        XCTAssertEqual(decoded.market?.price, "100")
    }

    func testWrongTypedFieldStillThrows() {
        // Tolerant decoding covers missing keys, not corrupt values:
        // those must reach the export/reset recovery path.
        let corrupt = #"{"gold": "not-a-number"}"#
        XCTAssertThrowsError(
            try JSONDecoder().decode(HUDData.self, from: Data(corrupt.utf8)))
    }

    func testMalformedPendingRequestDropsExplicitlyNotSilently() throws {
        // Present-but-malformed pending request: whole file still
        // loads, request is nil, and the drop is flagged for the UI
        // instead of silently pretending tracking continues.
        let json = #"{"schemaVersion": 2, "backendRequest": {"requestID": "not-a-uuid"}, "gold": 7}"#
        let data = try JSONDecoder().decode(HUDData.self, from: Data(json.utf8))
        XCTAssertNil(data.backendRequest)
        XCTAssertTrue(data.droppedPendingRequest)
        XCTAssertEqual(data.gold, 7)
        // Missing/null requests are normal and must not flag.
        let clean = try JSONDecoder().decode(
            HUDData.self, from: Data(#"{"schemaVersion": 2, "backendRequest": null}"#.utf8))
        XCTAssertNil(clean.backendRequest)
        XCTAssertFalse(clean.droppedPendingRequest)
        // The flag is never encoded back to disk.
        let reencoded = try JSONEncoder().encode(data)
        XCTAssertFalse(String(decoding: reencoded, as: UTF8.self)
            .contains("droppedPendingRequest"))
    }

    func testFutureSchemaVersionThrowsInsteadOfDowngrading() {
        let future = #"{"schemaVersion": 99, "missions": []}"#
        XCTAssertThrowsError(
            try JSONDecoder().decode(HUDData.self, from: Data(future.utf8)))
    }

    func testUnknownEnumRawValuesFallBackToDefaults() throws {
        let json = """
        {"missions": [{"title": "x", "status": "未来状态", "gains": ["任务成果", "未来经验"]}],
         "feed": [{"title": "y", "source": "未来来源"}]}
        """
        let data = try JSONDecoder().decode(HUDData.self, from: Data(json.utf8))
        XCTAssertEqual(data.missions.first?.status, .active)
        XCTAssertEqual(data.missions.first?.gains, [.result])
        XCTAssertEqual(data.feed.first?.source, .briefing)
    }

    @MainActor
    func testStoreLoadsV1FileAndCanSave() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "state.json")
        try Data(v1JSON.utf8).write(to: file)

        let store = HUDStore(file: file)
        XCTAssertFalse(store.loadFailed)
        XCTAssertEqual(store.data.missions.first?.title, "旧主线")
        XCTAssertTrue(store.update { $0.gold = 5 })
        // Writes land on a background queue since batch 3; drain it
        // before reading the file back.
        store.flushPendingWrites()
        let saved = try JSONDecoder().decode(HUDData.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.gold, 5)
        XCTAssertEqual(saved.schemaVersion, HUDData.currentSchemaVersion)
    }

    @MainActor
    func testCorruptFileBlocksWritesUntilResetBacksItUp() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-corrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "state.json")
        try Data(#"{"gold": "not-a-number"}"#.utf8).write(to: file)

        let store = HUDStore(file: file)
        XCTAssertTrue(store.loadFailed)
        XCTAssertFalse(store.update { $0.gold = 1 })

        XCTAssertTrue(store.resetStorage())
        XCTAssertFalse(store.loadFailed)
        XCTAssertTrue(store.update { $0.gold = 1 })
        store.flushPendingWrites()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("state-backup-") },
                      "original file must be kept as a backup, got \(names)")
    }
}


final class LabeledTextTests: XCTestCase {
    func testParseLabeledLines() {
        let fields = LabeledText.parse(
            "目标：上架\n下一步：核对验收\n验收：通过审核",
            labels: ["目标", "下一步", "验收"])
        XCTAssertEqual(fields["目标"], "上架")
        XCTAssertEqual(fields["下一步"], "核对验收")
        XCTAssertEqual(fields["验收"], "通过审核")
    }

    func testParseUnlabeledKeepsWholeText() {
        let fields = LabeledText.parse("先做一版\n观察反馈", labels: ["目标", "下一步"])
        XCTAssertEqual(fields[""], "先做一版\n观察反馈")
        XCTAssertEqual(LabeledText.firstLine("目标：上架\n下一步：核对", labels: ["目标"]), "上架")
    }

    func testComposeSkipsEmptyFields() {
        XCTAssertEqual(
            LabeledText.compose([("目标", "上架"), ("下一步", ""), ("验收", "通过")]),
            "目标：上架\n验收：通过")
    }
}

final class AmountPairTests: XCTestCase {
    func testParseSlashPair() {
        XCTAssertEqual(AmountPair.parse("12000 / 3000")?.reserve, 12000)
        XCTAssertEqual(AmountPair.parse("12000 / 3000")?.cost, 3000)
        XCTAssertEqual(AmountPair.parse("12,000／3,000")?.reserve, 12000)
        XCTAssertEqual(AmountPair.parse("12000,50 / 3000")?.reserve, 12000.5)
        XCTAssertNil(AmountPair.parse("12000"))
        XCTAssertNil(AmountPair.parse("abc / 3000"))
        XCTAssertNil(AmountPair.parse("-1 / 3000"))
    }

    func testRepeatedLabelsAppend() {
        let fields = LabeledText.parse("下一步：先核对\n下一步：再提交",
                                       labels: ["下一步"])
        XCTAssertEqual(fields["下一步"], "先核对\n再提交")
    }
}

final class AssistantReviewTests: XCTestCase {
    @MainActor
    func testBriefingUsesCurrentMissionAndRecordedStatus() {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "hud-brief-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HUDStore(file: file)
        let day = Date()
        let mission = Mission(title: "审核版本", next: "核对隐私说明",
                              deadline: Calendar.current.date(byAdding: .day, value: 1, to: day))
        XCTAssertTrue(store.save(mission, select: true))
        XCTAssertTrue(store.update { $0.days[HUDStore.dayKey(day)] = DailyCheck(note: "今天状态一般") })
        let lines = NotificationManager.briefingLines(store: store, on: day)
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].contains("核对隐私说明"))
        XCTAssertTrue(lines[3].contains("今天状态一般"))
        store.flushPendingWrites()
    }

    func testOldCheckInDecodesWithoutNote() throws {
        let old = #"{"days":{"2026-12-20":{"health":4,"training":"深蹲"}}}"#
        let data = try JSONDecoder().decode(HUDData.self, from: Data(old.utf8))
        XCTAssertEqual(data.days["2026-12-20"]?.training, "深蹲")
        XCTAssertEqual(data.days["2026-12-20"]?.note, "")
    }

    @MainActor
    /// Memory writes are queued on a background queue now: wait until
    /// the file decodes to a value passing `check`, or time out.
    private func waitForPersistedMemory(
        _ file: URL, timeoutSeconds: Double = 5,
        check: (MemoryFile) -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let data = try? Data(contentsOf: file),
               let decoded = try? JSONDecoder().decode(MemoryFile.self, from: data),
               check(decoded) { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    @MainActor
    func testMemoryRequiresConfirmationAndProtectsCorruptFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "hud-memory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "memory.json")
        let memory = MemoryStore(file: file)
        memory.propose("别替我发邮件", kind: .rule)
        XCTAssertEqual(memory.value.entries.count, 1)
        XCTAssertFalse(memory.value.entries[0].confirmed)
        let proposedPersisted = await waitForPersistedMemory(file) { persisted in
            persisted.entries.count == 1 && !persisted.entries[0].confirmed
        }
        XCTAssertTrue(proposedPersisted, "proposed memory did not persist")
        let reopened = MemoryStore(file: file)
        XCTAssertEqual(reopened.value.entries[0].content, "别替我发邮件")
        XCTAssertTrue(reopened.update { $0.entries[0].confirmed = true })
        let confirmedPersisted = await waitForPersistedMemory(file) { persisted in
            persisted.entries.count == 1 && persisted.entries[0].confirmed
        }
        XCTAssertTrue(confirmedPersisted, "confirmed memory did not persist")

        try Data(#"{"entries":"broken"}"#.utf8).write(to: file)
        let corrupt = MemoryStore(file: file)
        XCTAssertFalse(corrupt.update { $0.paused = true })
        XCTAssertEqual(try Data(contentsOf: file), Data(#"{"entries":"broken"}"#.utf8))
    }

    func testInvalidModelActionCannotWrite() throws {
        let raw = #"{"kind":"setNext","text":""}"#
        let action = try JSONDecoder().decode(AssistantAction.self, from: Data(raw.utf8))
        XCTAssertFalse(action.isValid)
        let unknown = #"{"kind":"deleteEverything","text":"x"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AssistantAction.self, from: Data(unknown.utf8)))
    }
}
