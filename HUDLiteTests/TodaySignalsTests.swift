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
}
