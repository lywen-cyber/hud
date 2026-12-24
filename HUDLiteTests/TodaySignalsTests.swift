import XCTest
@testable import HUDLite

/// Today / signals / feed fixes (Codex review round 2).
final class TodaySignalsTests: XCTestCase {

    // MARK: - P1-8: briefing notification is an invitation, not stale text

    func testBriefingNotificationIsInvitationOnly() {
        let content = NotificationManager.briefingNotificationContent()
        XCTAssertEqual(content.title, "HUD 晨间简报")
        XCTAssertEqual(content.body, NotificationManager.briefingInvitationBody)
        XCTAssertEqual(content.userInfo["kind"] as? String, "briefing")
        XCTAssertFalse(content.body.contains("主线下一步"))
        XCTAssertFalse(content.body.contains("\n"))
    }

    @MainActor
    func testBriefingInvitationCarriesNoBriefLines() {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "hud-brief-invite-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = HUDStore(file: file)
        let day = Date()
        let mission = Mission(title: "审核版本", next: "核对隐私说明",
                              deadline: Calendar.current.date(byAdding: .day, value: 1, to: day))
        XCTAssertTrue(store.save(mission, select: true))
        let lines = NotificationManager.briefingLines(store: store, on: day)
        XCTAssertTrue(lines[0].contains("核对隐私说明"))
        // None of today's brief lines may appear in the pending notification.
        let invitation = NotificationManager.briefingNotificationContent().body
        for line in lines {
            XCTAssertFalse(invitation.contains(line),
                           "pending notification embeds today's brief line: \(line)")
        }
        XCTAssertFalse(invitation.contains("核对隐私说明"))
        store.flushPendingWrites()
    }

    // MARK: - P1-10: remote signals in the shared list, with read/clear state

    private func testSignals() -> [RemoteSignal] {
        [
            RemoteSignal(id: "s1", title: "一", content: "内容一", type: "info",
                         createdAt: "2026-12-24T00:00:00Z", expiresAt: nil),
            RemoteSignal(id: "s2", title: "二", content: "内容二", type: "info",
                         createdAt: "2026-12-24T00:00:00Z", expiresAt: nil),
        ]
    }

    @MainActor
    private func tempStore() -> (HUDStore, URL) {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "hud-signals-\(UUID().uuidString).json")
        return (HUDStore(file: file), file)
    }

    @MainActor
    func testVisibleRemoteSignalsFiltersDismissed() {
        NotificationManager.setRemoteSignalsForTests(testSignals())
        defer { NotificationManager.setRemoteSignalsForTests([]) }
        let (store, file) = tempStore()
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(NotificationManager.visibleRemoteSignals(store: store).map(\.id),
                       ["s1", "s2"])
        XCTAssertTrue(store.update { $0.dismissedSignalIDs.insert("s1") })
        XCTAssertEqual(NotificationManager.visibleRemoteSignals(store: store).map(\.id),
                       ["s2"])
        store.flushPendingWrites()
    }

    @MainActor
    func testRemoteSignalReadAndUnread() {
        NotificationManager.setRemoteSignalsForTests(testSignals())
        defer { NotificationManager.setRemoteSignalsForTests([]) }
        let (store, file) = tempStore()
        defer { try? FileManager.default.removeItem(at: file) }
        let first = testSignals()[0]
        XCTAssertFalse(NotificationManager.isRemoteSignalRead(first, store: store))
        XCTAssertTrue(NotificationManager.hasUnreadRemoteSignals(store: store))
        XCTAssertTrue(store.update { $0.readSignalIDs.insert("s1") })
        XCTAssertTrue(NotificationManager.isRemoteSignalRead(first, store: store))
        // s2 is still unread.
        XCTAssertTrue(NotificationManager.hasUnreadRemoteSignals(store: store))
        XCTAssertTrue(store.update { $0.readSignalIDs.insert("s2") })
        XCTAssertFalse(NotificationManager.hasUnreadRemoteSignals(store: store))
        store.flushPendingWrites()
    }

    @MainActor
    func testRemoteReadMarkerSurvivesStoreUpdate() {
        // update() prunes readIDs down to local alert ids; remote read
        // markers must live in their own set so they are not dropped.
        NotificationManager.setRemoteSignalsForTests(testSignals())
        defer { NotificationManager.setRemoteSignalsForTests([]) }
        let (store, file) = tempStore()
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(store.update { $0.readSignalIDs.insert("s1") })
        XCTAssertTrue(store.update { $0.gold = 5 })
        XCTAssertTrue(store.data.readSignalIDs.contains("s1"))
        store.flushPendingWrites()
    }

    func testSignalReadStateDefaultsEmptyAndRoundTrips() throws {
        let old = #"{"readIDs":[]}"#
        let data = try JSONDecoder().decode(HUDData.self, from: Data(old.utf8))
        XCTAssertTrue(data.readSignalIDs.isEmpty)
        XCTAssertTrue(data.dismissedSignalIDs.isEmpty)
        var changed = data
        changed.readSignalIDs.insert("s1")
        changed.dismissedSignalIDs.insert("s2")
        let encoded = try JSONEncoder().encode(changed)
        let roundTripped = try JSONDecoder().decode(HUDData.self, from: encoded)
        XCTAssertEqual(roundTripped.readSignalIDs, ["s1"])
        XCTAssertEqual(roundTripped.dismissedSignalIDs, ["s2"])
    }

    // MARK: - P1-15: feed body/link

    func testFeedHttpsLinkAcceptsOnlyHttpsWithHost() {
        XCTAssertNotNil(FeedDetailView.httpsLink("https://example.com/x"))
        XCTAssertNil(FeedDetailView.httpsLink("http://example.com/x"))
        XCTAssertNil(FeedDetailView.httpsLink("https://"))
        XCTAssertNil(FeedDetailView.httpsLink("not a url"))
        XCTAssertNil(FeedDetailView.httpsLink(nil))
        XCTAssertNil(FeedDetailView.httpsLink("   "))
        XCTAssertEqual(FeedDetailView.httpsLink("  https://example.com/x  ")?.absoluteString,
                       "https://example.com/x")
    }

    func testFeedItemBodyAndLinkRoundTrip() throws {
        let json = #"{"source":"财经快讯","title":"快讯标题","time":"12:00","unread":true,"body":"正文内容","link":"https://example.com/x"}"#
        let item = try JSONDecoder().decode(FeedItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.body, "正文内容")
        XCTAssertEqual(item.link, "https://example.com/x")
        XCTAssertEqual(item.source, .flash)
        // Old title-only items still decode with nil body/link.
        let old = #"{"title":"旧标题"}"#
        let oldItem = try JSONDecoder().decode(FeedItem.self, from: Data(old.utf8))
        XCTAssertNil(oldItem.body)
        XCTAssertNil(oldItem.link)
    }
}
