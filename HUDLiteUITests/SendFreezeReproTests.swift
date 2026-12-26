import XCTest

/// Repro for the real-device freeze reported 2026-12-26 14:35 (build 30):
/// type a few chars, tap the orange "发送" BUTTON (not the keyboard return
/// key), the button text goes light and the whole app freezes.
/// Fix: send() force-scrolls to the new bubble instead of relying on
/// `isNearBottom`, and `onDelta` runs on the main actor.
final class SendFreezeReproTests: XCTestCase {
    func testTapSendButtonWithShortText() {
        runSendFlow(launchArguments: ["-privacy-consent-granted", "-disable-test-timers"])
    }

    /// Cold start with a long (140-message) history: the list begins
    /// scrolled up, so `isNearBottom` is false and the old follow logic
    /// never fired — the sent bubble sat below the fold and the app
    /// looked frozen.
    func testTapSendButtonWithLongHistoryColdStart() {
        runSendFlow(launchArguments: ["-privacy-consent-granted", "-disable-test-timers",
                                      "-seed-chat-history-140"])
    }

    private func runSendFlow(launchArguments: [String]) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = launchArguments
        app.launch()
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        input.tap()
        input.typeText("让我想想")
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        XCTAssertTrue(sendButton.isEnabled, "Send button is disabled with text present")
        sendButton.tap()
        // (1) sent bubble must land
        XCTAssertTrue(app.staticTexts["让我想想"].waitForExistence(timeout: 15),
                      "Sent bubble did not appear after tapping 发送")
        // (2) send must settle (停止 goes away when isSending clears)
        let stop = app.buttons["停止"]
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 90), .completed,
                       "Send never settled within 90s")
        // (3) input still usable after
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the send")
        input.tap()
        input.typeText("还能打字吗")
        XCTAssertTrue((input.value as? String ?? "").contains("还能打字吗"))
    }
}
