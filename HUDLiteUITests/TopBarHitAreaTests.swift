import XCTest

/// Top-bar buttons: 36pt circle / 34pt capsule visuals, but the hit
/// area must be at least 44x44 (Codex P2-2). The Chat tab toolbar has
/// all three shapes in one place: "连接" circle (leading), "记忆"
/// capsule and "新会话" circle (trailing).
final class TopBarHitAreaTests: XCTestCase {

    func testChatTopBarButtons() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")
        app.buttons["对话"].tap()
        // The chat title was removed (2026-12-27 trim); confirm the
        // page by its input field instead of a navigation-bar title.
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10),
                      "Chat page did not appear")

        let circle = app.buttons["连接"]
        XCTAssertTrue(circle.waitForExistence(timeout: 10), "Connect button is missing")
        XCTAssertGreaterThanOrEqual(circle.frame.width, 44, "Connect hit width below 44")
        XCTAssertGreaterThanOrEqual(circle.frame.height, 44, "Connect hit height below 44")

        let capsule = app.buttons["记忆"]
        XCTAssertTrue(capsule.waitForExistence(timeout: 10), "Memory button is missing")
        XCTAssertGreaterThanOrEqual(capsule.frame.width, 44, "Memory hit width below 44")
        XCTAssertGreaterThanOrEqual(capsule.frame.height, 44, "Memory hit height below 44")

        let newChat = app.buttons["新会话"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 10), "New-chat button is missing")
        XCTAssertGreaterThanOrEqual(newChat.frame.width, 44, "New-chat hit width below 44")
        XCTAssertGreaterThanOrEqual(newChat.frame.height, 44, "New-chat hit height below 44")
    }
}
