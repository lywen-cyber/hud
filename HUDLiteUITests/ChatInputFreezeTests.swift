import XCTest

/// Regression tests for the real-device freeze reported 2026-12-25 04:24
/// (build 24) and 2026-12-25 00:44 (build 22): after the AI finishes
/// replying in text chat, tapping the input shows a cursor but the
/// keyboard never appears and the rest of the page stops responding.
/// The 00:44 fix (2778dc4) removed `.onLongPressGesture` from the
/// TextField on a code-only guess and never reproduced it; the symptom
/// came back, so the long-press was not the root cause. These tests
/// drive the exact user flow - send, wait for the reply, tap the input
/// again - and fail if the input or the page stops responding.
///
/// NOTE (2026-12-25, credential fix): the built-in Worker token was
/// removed, so a fresh install has no credential and cannot reach the
/// live Worker. Tests that used to send a real message or start a real
/// voice call now drive the same input-usability path with local
/// commands (which land an assistant reply on-device) or with the
/// visible failure the app shows instead (error + retry, or the
/// settings sheet). A live AI reply or live call needs a token entered
/// in Settings first, which a UI test cannot provide.
final class ChatInputFreezeTests: XCTestCase {

    private func openChat(_ app: XCUIApplication, extraLaunchArguments: [String] = []) -> XCUIElement {
        // 先把隐私同意给了：不然首次发送会弹同意页，盖住回复。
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

    // MARK: - The reported freeze: input after the AI reply

    /// A live AI reply needs a Worker token, so drive the same
    /// reply-lands-then-tap-the-input path with the local 查信号 command:
    /// it still lands an assistant reply and, through the async execute
    /// task, the 信号概览 card.
    func testInputStaysUsableAfterAIReply() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let input = openChat(app)
        input.tap()
        input.typeText("查信号\n")
        XCTAssertTrue(app.staticTexts["已准备好：查信号。"].waitForExistence(timeout: 10),
                      "Local reply did not land after 查信号")
        // The rest of the page must still respond: the 信号概览 card
        // appears through the async execute task.
        XCTAssertTrue(app.staticTexts["信号概览"].waitForExistence(timeout: 30),
                      "信号概览 did not appear after 查信号; the page is not responding")
        // The moment that froze on the real device: tap the input again.
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the reply")
        input.tap()
        input.typeText("第二句还能打吗")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("第二句还能打吗"),
                      "Typed text did not land in the input after the reply")
    }

    // MARK: - Typing indicator: three dots, no spinner, no copy

    /// The waiting state shows three bouncing terracotta dots and no
    /// text at all (the old spinner + "AI 正在回复…" is gone). A live
    /// reply needs a Worker token, so the test drives the waiting state
    /// with the simulated reply (ChatView.simulatedReplyLaunchArgument):
    /// send, watch the dots, then the canned reply lands and the dots
    /// go away.
    func testTypingIndicatorShowsDotsWhileWaiting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Long history too: the simulated send must force-scroll the new
        // bubble into view even when the list starts scrolled up.
        let input = openChat(app, extraLaunchArguments: ["-chat-simulated-reply",
                                                        "-seed-chat-history-140"])
        input.tap()
        input.typeText("请回一个很短的确认")
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        sendButton.tap()
        // (b) The sent bubble lands in the list.
        XCTAssertTrue(app.staticTexts["请回一个很短的确认"].waitForExistence(timeout: 10),
                      "Sent bubble did not appear in the list")
        // (a) While waiting: three dots, no spinner, no copy.
        let indicator = app.descendants(matching: .any)["chat-typing-indicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5),
                      "Typing indicator did not appear while waiting for the reply")
        XCTAssertEqual(app.progressIndicators.count, 0,
                       "A spinner must not appear while waiting for the reply")
        XCTAssertFalse(app.staticTexts["AI 正在回复…"].exists,
                       "Old 'AI 正在回复…' copy is still shown")
        XCTAssertFalse(app.staticTexts["回复中…"].exists,
                       "Generic '回复中…' copy must not appear next to the dots")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "正在回复")).count, 0,
                       "Generic '正在回复' copy must not appear next to the dots")
        // (c) The canned reply lands and the dots go away.
        XCTAssertTrue(app.staticTexts["模拟回复：收到。"].waitForExistence(timeout: 10),
                      "Simulated reply did not land")
        XCTAssertFalse(indicator.exists, "Typing indicator did not disappear after the reply")
    }
}
