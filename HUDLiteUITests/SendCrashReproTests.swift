import XCTest

/// Repro for the real-device build-37 crash (2026-12-27 14:05):
/// user types two chars ("漂亮"), taps the SEND BUTTON, the app
/// freezes, then exits. Conditions: long chat history + real Worker.
/// The token is read from the dev-machine token file (never committed);
/// the address override points at the live Worker. If the file is
/// missing the test fails loudly instead of silently testing the
/// unconfigured path.
final class SendCrashReproTests: XCTestCase {
    /// Test token from the dev-machine file (line 5:
    /// HUD_ACCESS_TOKEN_TEST=<43 chars>). The file lives outside the
    /// repo; the test only knows its path, never the value.
    private func testToken() -> String {
        let path = "/Users/wyai/hud-worker-test-token.txt"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return ""
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("HUD_ACCESS_TOKEN_TEST=") {
                return String(line.dropFirst("HUD_ACCESS_TOKEN_TEST=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    private func openChat(_ app: XCUIApplication, extraLaunchArguments: [String] = []) -> XCUIElement {
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"] + extraLaunchArguments
        app.launch()
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        return input
    }

    func testSendPrettyWithLongHistoryRealWorker() {
        continueAfterFailure = false
        let token = testToken()
        XCTAssertFalse(token.isEmpty, "Test token file is missing or has no HUD_ACCESS_TOKEN_TEST line")
        let app = XCUIApplication()
        let input = openChat(app, extraLaunchArguments: [
            "-seed-chat-history-140",
            "-worker-address-override", "https://hud-ai.hualex960.workers.dev",
            "-worker-token-override", token,
        ])
        input.tap()
        input.typeText("漂亮")
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        XCTAssertTrue(sendButton.isEnabled, "Send button must be enabled with text")
        // The reported crash: tap the send button, app freezes then exits.
        sendButton.tap()
        XCTAssertTrue(app.staticTexts["漂亮"].waitForExistence(timeout: 10),
                      "Sent bubble did not appear after tapping send")
        // Wait for the reply (typing indicator clears) or a visible error.
        let waiting = app.descendants(matching: .any)["chat-typing-indicator"]
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: waiting)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 90), .completed,
                       "Live AI reply did not land within 90s")
        XCTAssertFalse(
            app.staticTexts["AI 暂时无法回复，请检查 Worker 是否已部署、网络是否可用。"].exists,
            "Chat failed with the failed error")
        XCTAssertFalse(
            app.staticTexts["Worker 拒绝了访问令牌，请检查地址和令牌是否与部署时一致。"].exists,
            "Chat failed with the unauthorized error")
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the reply")
    }

    /// Bug 2: floating jump-to-latest button + tap-input scrolls to newest.
    /// Long seeded history, scroll up more than a screen, the button
    /// appears; tap it, it scrolls to the newest and disappears.
    /// Then scroll up again, tap the input (keyboard appears), the list
    /// returns to the newest and the button disappears.
    func testJumpToLatestButtonAndKeyboardScroll() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let input = openChat(app, extraLaunchArguments: ["-seed-chat-history-140"])
        let jumpButton = app.buttons["chat-jump-to-latest"]
        // Settle at the newest first: on a busy simulator the seeded
        // history can render with the list scrolled up; tap the button
        // to get to the newest, then it must disappear.
        if jumpButton.exists { jumpButton.tap() }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: jumpButton)], timeout: 10), .completed,
                       "Jump button must not show while at the newest message")
        // Scroll up (swipe down) several screens to older messages.
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10), "Message list did not appear")
        for _ in 0..<6 { list.swipeDown() }
        XCTAssertTrue(jumpButton.waitForExistence(timeout: 5),
                      "Jump button did not appear after scrolling up")
        jumpButton.tap()
        // Back at the newest: the button goes away.
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: jumpButton)], timeout: 10), .completed,
                       "Jump button did not disappear after tapping it")
        // Scroll up again, then tap the input: keyboard appears and the
        // list must return to the newest.
        for _ in 0..<6 { list.swipeDown() }
        XCTAssertTrue(jumpButton.waitForExistence(timeout: 5),
                      "Jump button did not reappear after scrolling up again")
        input.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: jumpButton)], timeout: 10), .completed,
                       "List did not return to the newest after tapping the input")
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the keyboard scroll")
    }
}
