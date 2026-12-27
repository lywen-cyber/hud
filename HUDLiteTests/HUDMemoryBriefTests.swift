import XCTest
@testable import HUDLite

/// Relevance-ranked memory selection and the single morning-brief
/// source (Worker text primary, local lines as fallback).
final class HUDMemoryBriefTests: XCTestCase {

    // MARK: - MemoryRelevance tokens

    func testTokensChineseRunAndBigrams() {
        let tokens = MemoryRelevance.tokens(from: "我不喜欢在早上开会")
        // The 9-char run is too long for a whole-run token, but its
        // bigrams are all present.
        XCTAssertTrue(tokens.contains("喜欢"))
        XCTAssertTrue(tokens.contains("早上"))
        XCTAssertTrue(tokens.contains("开会"))
        XCTAssertTrue(tokens.contains("不喜"))
        // A short run is kept whole as well as split into bigrams.
        let short = MemoryRelevance.tokens(from: "不喜欢咖啡")
        XCTAssertTrue(short.contains("不喜欢咖啡"))
        XCTAssertTrue(short.contains("咖啡"))
    }

    func testTokensLatinWordsLowercased() {
        let tokens = MemoryRelevance.tokens(from: "Fix the TestFlight build")
        XCTAssertTrue(tokens.contains("fix"))
        XCTAssertTrue(tokens.contains("testflight"))
        XCTAssertTrue(tokens.contains("build"))
    }

    func testTokensEmptyAndPunctuationOnly() {
        XCTAssertTrue(MemoryRelevance.tokens(from: "").isEmpty)
        XCTAssertTrue(MemoryRelevance.tokens(from: "，。！").isEmpty)
        XCTAssertTrue(MemoryRelevance.tokens(from: "a").isEmpty)
    }

    // MARK: - MemoryRelevance ranking

    func testRankPicksRelevantOverRecent() {
        let contents = [
            "今天吃了拉面",
            "上周去了健身房",
            "不喜欢在早上开会",
            "今天天气不错",
        ]
        let ranked = MemoryRelevance.rank(contents: contents, topic: "早上开会时间怎么定", limit: 2)
        XCTAssertEqual(ranked.first, "不喜欢在早上开会")
        XCTAssertEqual(ranked.count, 2)
    }

    func testRankPrefersLongerMatchOverBigram() {
        let contents = [
            "喜欢咖啡",
            "不喜欢在早上开会",
        ]
        // "不喜欢在早上开会" shares the longer run with the topic.
        let ranked = MemoryRelevance.rank(contents: contents, topic: "不喜欢在早上开会", limit: 2)
        XCTAssertEqual(ranked.first, "不喜欢在早上开会")
    }

    func testRankNoTopicFallsBackToNewest() {
        let contents = ["一", "二", "三"]
        XCTAssertEqual(MemoryRelevance.rank(contents: contents, topic: nil, limit: 2), ["三", "二"])
        XCTAssertEqual(MemoryRelevance.rank(contents: contents, topic: "   ", limit: 2), ["三", "二"])
    }

    func testRankNoMatchFallsBackToNewest() {
        let contents = ["苹果", "香蕉", "橙子"]
        XCTAssertEqual(
            MemoryRelevance.rank(contents: contents, topic: "完全不相关的话题内容", limit: 3),
            ["橙子", "香蕉", "苹果"])
    }

    func testRankEmptyAndZeroLimit() {
        XCTAssertTrue(MemoryRelevance.rank(contents: [], topic: "x", limit: 5).isEmpty)
        XCTAssertTrue(MemoryRelevance.rank(contents: ["a"], topic: "x", limit: 0).isEmpty)
    }

    // MARK: - CloudMemoryStore with topic

    func testConfirmedContentsRanksByTopicAndSkipsUnconfirmed() {
        let entries = [
            MemoryEntry(id: "1", kind: "fact", content: "今天吃了拉面", source: "chat",
                        createdAt: "2026-12-20T00:00:00Z", confirmed: true),
            MemoryEntry(id: "2", kind: "rule", content: "不喜欢在早上开会", source: "chat",
                        createdAt: "2026-12-21T00:00:00Z", confirmed: true),
            MemoryEntry(id: "3", kind: "fact", content: "今天天气不错", source: "chat",
                        createdAt: "2026-12-22T00:00:00Z", confirmed: true),
            MemoryEntry(id: "4", kind: "fact", content: "早上开会也挺好", source: "chat",
                        createdAt: "2026-12-23T00:00:00Z", confirmed: false),
        ]
        CloudMemoryStore.save(entries)
        defer { CloudMemoryStore.save([]) }
        let ranked = CloudMemoryStore.confirmedContents(topic: "早上开会")
        XCTAssertEqual(ranked.first, "不喜欢在早上开会")
        XCTAssertFalse(ranked.contains("早上开会也挺好"))
    }

    func testConfirmedContentsNoTopicIsNewestFirst() {
        let entries = [
            MemoryEntry(id: "1", kind: "fact", content: "旧的", source: "chat",
                        createdAt: "2026-12-20T00:00:00Z", confirmed: true),
            MemoryEntry(id: "2", kind: "fact", content: "新的", source: "chat",
                        createdAt: "2026-12-22T00:00:00Z", confirmed: true),
        ]
        CloudMemoryStore.save(entries)
        defer { CloudMemoryStore.save([]) }
        XCTAssertEqual(CloudMemoryStore.confirmedContents(), ["新的", "旧的"])
    }

    // MARK: - MorningBrief single source

    @MainActor
    private func tempStore() throws -> (HUDStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hud-brief-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (HUDStore(file: dir.appending(path: "state.json")), dir)
    }

    @MainActor
    func testBriefPrefersWorkerWhenCachedToday() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let today = HUDStore.dayKey(Date())
        UserDefaults.standard.set("Worker 简报第一行\nWorker 简报第二行", forKey: "brief.text")
        UserDefaults.standard.set(today, forKey: "brief.dayKey")
        defer {
            UserDefaults.standard.removeObject(forKey: "brief.text")
            UserDefaults.standard.removeObject(forKey: "brief.dayKey")
        }
        let brief = MorningBrief.lines(store: store)
        XCTAssertEqual(brief.source, .worker)
        XCTAssertEqual(brief.lines, ["Worker 简报第一行", "Worker 简报第二行"])
    }

    @MainActor
    func testBriefFallsBackToLocalWhenNoWorkerBrief() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        UserDefaults.standard.removeObject(forKey: "brief.text")
        UserDefaults.standard.removeObject(forKey: "brief.dayKey")
        let brief = MorningBrief.lines(store: store)
        XCTAssertEqual(brief.source, .local)
        // Empty store: nothing to say, so no filler lines at all.
        XCTAssertTrue(brief.lines.isEmpty)
    }

    @MainActor
    func testBriefIgnoresStaleWorkerBrief() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        UserDefaults.standard.set("昨天的 Worker 简报", forKey: "brief.text")
        UserDefaults.standard.set("2000-01-01", forKey: "brief.dayKey")
        defer {
            UserDefaults.standard.removeObject(forKey: "brief.text")
            UserDefaults.standard.removeObject(forKey: "brief.dayKey")
        }
        let brief = MorningBrief.lines(store: store)
        XCTAssertEqual(brief.source, .local)
        XCTAssertFalse(brief.lines.contains("昨天的 Worker 简报"))
    }

    // MARK: - MorningBrief.sanitizedBrief

    func testSanitizedBriefRejectsFencedJSON() {
        XCTAssertNil(MorningBrief.sanitizedBrief("```json\n{\"reply\": \"hi\"}\n```"),
                     "A fenced JSON reply must fall back to the local lines")
        XCTAssertNil(MorningBrief.sanitizedBrief("```\n{\"reply\": \"hi\"}\n```"),
                     "A fenced JSON reply without a language tag must also be rejected")
    }

    func testSanitizedBriefRejectsBareJSON() {
        XCTAssertNil(MorningBrief.sanitizedBrief("{\"reply\": \"hi\"}"),
                     "A bare JSON object is not a brief")
    }

    func testSanitizedBriefStripsFencesFromPlainText() {
        XCTAssertEqual(MorningBrief.sanitizedBrief("```\n第一行\n第二行\n```"), "第一行\n第二行")
        XCTAssertEqual(MorningBrief.sanitizedBrief("```text\n第一行\n第二行\n```"), "第一行\n第二行")
    }

    func testSanitizedBriefKeepsPlainText() {
        XCTAssertEqual(MorningBrief.sanitizedBrief("第一行\n第二行"), "第一行\n第二行")
    }

    func testSanitizedBriefRejectsEmpty() {
        XCTAssertNil(MorningBrief.sanitizedBrief("   "))
        XCTAssertNil(MorningBrief.sanitizedBrief(""))
    }
}
