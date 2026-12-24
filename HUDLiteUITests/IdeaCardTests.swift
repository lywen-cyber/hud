import XCTest

/// Idea cards (wanman-style Ideas Tab, 2026-12-25): each inspiration
/// renders as a tappable card with a bold title and a one-line AI
/// summary (POST /v1/organize, in-memory only). Tapping the card
/// opens the chat with the idea. Tests drive the real UI and the live
/// Worker, like ChatInputFreezeTests does for AI replies.
final class IdeaCardTests: XCTestCase {

    /// Short per-run suffix so a re-run never leaves two cards with
    /// the same title behind: duplicate titles make the card query
    /// ambiguous and scrollIntoReach can chase the wrong one.
    private func runSuffix() -> String {
        String(UUID().uuidString.prefix(4))
    }

    private func openInspiration(_ app: XCUIApplication) {
        // 先把隐私同意给了：点灵感卡片会往对话里发消息，
        // 不然首次发送会弹同意页，消息发不出去。
        app.launchArguments = ["-privacy-consent-granted"]
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")
        app.buttons["灵感"].tap()
        XCTAssertTrue(app.textFields["记一个灵感"].waitForExistence(timeout: 10),
                      "Inspiration input did not appear")
    }

    /// Seeds one idea through the real UI; returns its first line.
    @discardableResult
    private func seedIdea(_ app: XCUIApplication, title: String, body: String? = nil) -> String {
        let field = app.textFields["记一个灵感"]
        field.tap()
        field.typeText(body == nil ? title : "\(title)\n\(body!)")
        app.buttons["保存灵感"].tap()
        let titleElement = app.staticTexts[title].firstMatch
        XCTAssertTrue(titleElement.waitForExistence(timeout: 10),
                      "New idea card did not appear")
        return title
    }

    private func scrollIntoReach(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable {
            app.swipeUp()
        }
        for _ in 0..<10 where !element.isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(element.isHittable, "Element was not reachable after scrolling")
    }

    /// Polls for the AI summary line ("灵感摘要：…") on the card.
    private func waitForSummary(_ app: XCUIApplication, timeout: TimeInterval = 90) -> Bool {
        let query = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '灵感摘要'"))
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if query.firstMatch.exists { return true }
            Thread.sleep(forTimeInterval: 1)
        }
        return false
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Tapping the card opens the chat with the idea

    /// Tapping the card opens the chat with the idea. Without a saved
    /// Worker token the send fails visibly (the built-in default token
    /// was removed): the chat opens and the AI 连接 settings sheet
    /// appears so the user can enter a token, instead of the idea text
    /// silently going out on a baked-in credential. Dismiss Settings
    /// and the chat input must still be usable.
    func testIdeaCardTapOpensChat() {
        continueAfterFailure = false
        let app = XCUIApplication()
        openInspiration(app)
        let title = seedIdea(app, title: "卡片验收灵感 \(runSuffix())",
                             body: "第二行是卡片正文")
        let card = app.buttons["开始对话：\(title)"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Idea card tap target is missing")
        scrollIntoReach(card, app: app)
        card.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10),
                      "Tapping the idea card did not open the chat")
        // Without a token the send fails visibly: the AI 连接 settings
        // sheet opens so the user can enter a token.
        XCTAssertTrue(app.navigationBars["AI 连接"].waitForExistence(timeout: 10),
                      "Settings did not open after the card tap failed without a token")
        app.buttons["完成"].tap()
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after dismissing Settings")
        attachScreenshot(app, named: "idea-card-opens-chat")
    }

    // MARK: - The AI summary lands, the note itself stays visible

    func testIdeaCardShowsAISummary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        openInspiration(app)
        let title = seedIdea(app, title: "摘要验收灵感 \(runSuffix())",
                             body: "第二行是卡片正文，摘要来了也不该被盖掉")
        XCTAssertTrue(waitForSummary(app),
                      "No AI summary landed on the idea card within 90s; the Worker or /v1/organize is not responding")
        // The local body stays visible under the AI summary.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '第二行是卡片正文'")).firstMatch.exists,
                      "The original idea text disappeared once the AI summary arrived")
        let card = app.buttons["开始对话：\(title)"]
        scrollIntoReach(card, app: app)
        attachScreenshot(app, named: "idea-card-with-summary")
    }
}
