import XCTest
@testable import HUDLite

/// Lane 4 (honesty + privacy, 2026-12-26): the fixes this lane made,
/// covered where they can be covered without devices or the network —
/// calendar busy-only, the honest crew wording, and delete-all-data.
@MainActor
final class HonestyPrivacyTests: XCTestCase {

    override func tearDown() {
        ChatHistoryStore.resetForTests()
        super.tearDown()
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-honesty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. 日历只存忙闲时段，不存标题

    func testUpcomingEventDropsTitle() throws {
        // Old cached events carried a title; the new shape has no
        // title field at all, so decoding the old JSON must succeed
        // and re-encoding must not contain a title.
        let old = #"{"id":"e1","title":"开会","start":1796000000,"end":1796003600,"allDay":false}"#
        let event = try JSONDecoder().decode(
            CalendarSignals.UpcomingEvent.self, from: Data(old.utf8))
        XCTAssertEqual(event.id, "e1")
        let encoded = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        XCTAssertFalse(encoded.contains("title"), "标题不该再存下来：\(encoded)")
        XCTAssertFalse(encoded.contains("开会"), "标题不该再存下来：\(encoded)")
    }

    // MARK: - 3. “派协战”不说“派”

    func testAddCrewCopyNeverSaysDispatched() throws {
        let action = ProposedAction(
            type: "add_crew", title: "帮我审图", next: nil, acceptance: nil,
            obstacle: nil, text: nil, owner: "小王",
            health: nil, energy: nil, focus: nil, training: nil)
        XCTAssertFalse(action.summary.contains("派"), "确认卡不该说“派”：\(action.summary)")
        XCTAssertTrue(action.summary.contains("记协战任务"))

        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HUDStore(file: dir.appending(path: "state.json"))
        var mission = Mission()
        mission.title = "主线"
        XCTAssertTrue(store.save(mission, select: true))
        let result = action.apply(to: store)
        XCTAssertEqual(result, "已记下协战任务：帮我审图")
        XCTAssertFalse(result?.contains("派") ?? true)
        XCTAssertEqual(store.data.crew.count, 1)
    }

    // MARK: - 6. 删除全部数据

    func testDeleteLocalDataRemovesStateFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "state.json")
        let store = HUDStore(file: file)
        var mission = Mission()
        mission.title = "主线"
        XCTAssertTrue(store.save(mission, select: true))
        XCTAssertEqual(store.data.missions.count, 1)
        store.deleteLocalData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path),
                       "state.json 必须真删掉，不是改名备份")
        XCTAssertTrue(store.data.missions.isEmpty)
        XCTAssertTrue(store.data.ideas.isEmpty)
    }

    func testMemoryStoreDeleteRemovesFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "memory.json")
        let memory = MemoryStore(file: file)
        memory.propose("喜欢红茶", kind: .fact)
        XCTAssertEqual(memory.value.entries.count, 1)
        memory.deleteLocalData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path),
                       "memory.json 必须真删掉，不是改名备份")
        XCTAssertTrue(memory.value.entries.isEmpty)
    }

    func testChatHistoryDeleteRemovesFile() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        ChatHistoryStore.directoryOverride = dir
        let message = ChatMessage(role: .user, content: "你好")
        let saved = await ChatHistoryStore.save([message])
        XCTAssertTrue(saved)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: ChatHistoryStore.fileURL.path))
        await ChatHistoryStore.deleteFile()
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: ChatHistoryStore.fileURL.path),
                       "chat.json 必须真删掉，不是改名备份")
        let loaded = await ChatHistoryStore.load()
        XCTAssertEqual(loaded, .empty)
    }
}
