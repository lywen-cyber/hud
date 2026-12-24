import XCTest
@testable import HUDLite

/// Thread/async fixes (Codex review round 3): memory persistence and
/// state flush must not do file I/O on the main thread, and the
/// background flush must still land the data.
///
/// @MainActor because both stores are MainActor-isolated.
@MainActor
final class ThreadAsyncTests: XCTestCase {

    private func tempFile(prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString).json")
    }

    /// Polls the file's decoded content until `check` passes or the
    /// deadline passes.
    private func waitForDecoded<T: Decodable>(
        _ file: URL, as type: T.Type, timeoutSeconds: Double = 5,
        check: (T) -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let data = try? Data(contentsOf: file),
               let decoded = try? JSONDecoder().decode(T.self, from: data),
               check(decoded) { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    // MARK: - MemoryStore: in-memory immediately, on disk shortly after

    func testMemoryUpdateAppliesImmediatelyAndPersistsAsync() async {
        let file = tempFile(prefix: "hud-memory-async")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = MemoryStore(file: file)
        XCTAssertTrue(store.value.entries.isEmpty)

        XCTAssertTrue(store.update { file in
            file.entries.insert(AssistantMemory(kind: .fact, content: "测试记忆",
                                                source: .manual), at: 0)
        })
        // In-memory value is updated synchronously (UI reads it now).
        XCTAssertEqual(store.value.entries.map(\.content), ["测试记忆"])
        // The file lands shortly after, from the background queue.
        let landed = await waitForDecoded(file, as: MemoryFile.self) { decoded in
            decoded.entries.map(\.content) == ["测试记忆"]
        }
        XCTAssertTrue(landed, "async memory write did not land within timeout")
    }

    func testMemoryConfirmedContextReadsInMemorySnapshot() async throws {
        // The default file in the test host's container is isolated
        // from the real app; clean it and the cache before and after.
        let file = URL.applicationSupportDirectory.appending(path: "HUDLite/memory.json")
        defer {
            try? FileManager.default.removeItem(at: file)
            MemoryStore.resetCacheForTests()
        }
        try? FileManager.default.removeItem(at: file)
        MemoryStore.resetCacheForTests()

        let store = MemoryStore()
        store.propose("测试规矩", kind: .rule)
        XCTAssertTrue(store.update { file in
            file.entries[0].confirmed = true
        })
        // In-memory snapshot: the context pack sees the confirmed rule
        // even before the queued write has landed on disk.
        XCTAssertTrue(MemoryStore.confirmedContext().rules.contains("测试规矩"))

        // And it must not re-read the disk: overwrite the file with an
        // empty memory file and the snapshot must still win.
        let empty = try JSONEncoder().encode(MemoryFile())
        try empty.write(to: file, options: .atomic)
        XCTAssertTrue(MemoryStore.confirmedContext().rules.contains("测试规矩"))
    }

    // MARK: - HUDStore: background flush lands without blocking main

    func testBackgroundFlushLandsDataWithoutBlockingMain() async {
        let file = tempFile(prefix: "hud-state-bgflush")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HUDStore(file: file)
        XCTAssertTrue(store.update { $0.reserve = 1234.5 })
        store.flushPendingWritesInBackground()
        // If the flush blocked the main thread, this polling loop
        // (which needs the main actor to run) would never progress.
        let landed = await waitForDecoded(file, as: HUDData.self) { decoded in
            decoded.reserve == 1234.5
        }
        XCTAssertTrue(landed, "background flush did not land within timeout")
    }
}
