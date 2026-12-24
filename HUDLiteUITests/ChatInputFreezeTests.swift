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
final class ChatInputFreezeTests: XCTestCase {

    private func openChat(_ app: XCUIApplication) -> XCUIElement {
        app.launch()
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        return input
    }

    private func chipCount(_ app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "label == \"查信号\"")).count
    }

    /// Wait until the AI reply lands. The caller has already asserted
    /// the "AI 正在回复…" indicator appeared, so its absence now means
    /// the send finished (reply or error). A new 查信号 chip is a second
    /// signal. Do not require having *seen* the indicator inside this
    /// loop: a fast reply can land before the first poll, and the chip
    /// count is unreliable with a long history (LazyVStack only exposes
    /// the visible rows, so the count can stay flat even when a reply
    /// lands).
    private func waitForAIReply(_ app: XCUIApplication, from chips: Int, timeout: TimeInterval = 120) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if chipCount(app) > chips { return true }
            if !app.staticTexts["AI 正在回复…"].exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    // MARK: - The reported freeze: input after the AI reply

    func testInputStaysUsableAfterAIReply() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let input = openChat(app)
        let chipsBefore = chipCount(app)
        input.tap()
        input.typeText("你好，请回一个很短的确认，比如收到\n")
        XCTAssertTrue(waitForAIReply(app, from: chipsBefore),
                      "No AI reply landed within 120s; cannot test the post-reply state")
        // The rest of the page must still respond: a reply chip works.
        // Check it BEFORE typing, while the keyboard is down and the chip
        // is visible; typing first raises the keyboard over it.
        let chipQuery = app.buttons.matching(NSPredicate(format: "label == \"查信号\""))
        XCTAssertTrue(chipQuery.firstMatch.waitForExistence(timeout: 10), "Reply chip is missing after the AI reply")
        let chip = chipQuery.element(boundBy: chipQuery.count - 1)
        XCTAssertTrue(chip.isHittable, "Reply chip is not hittable after the AI reply")
        chip.tap()
        XCTAssertTrue(app.staticTexts["信号概览"].waitForExistence(timeout: 30),
                      "Tapping 查信号 after the AI reply did nothing; the page is not responding")
        // The moment that froze on the real device: tap the input again.
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the AI reply")
        input.tap()
        input.typeText("第二句还能打吗")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("第二句还能打吗"),
                      "Typed text did not land in the input after the AI reply")
    }

    // MARK: - Voice call ends, then the input must work

    /// The 00:44 freeze also involved the voice call: after hanging up,
    /// the text input must focus again. Starts a real call on the live
    /// Worker, hangs up, then types.
    func testInputStaysUsableAfterVoiceCallEnds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let input = openChat(app)
        app.buttons["voice-open-button"].tap()
        // Fresh installs reset the mic permission; accept the system
        // prompt if it appears so the call can proceed.
        let allowMic = app.alerts.buttons["好"]
        if allowMic.waitForExistence(timeout: 5) { allowMic.tap() }
        XCTAssertTrue(app.staticTexts["voice-call-card"].waitForExistence(timeout: 10),
                      "Voice call card did not appear")
        let status = app.descendants(matching: .any)["voice-control-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "Voice status is missing")
        let deadline = Date().addingTimeInterval(30)
        var reachedListening = false
        while Date() < deadline {
            if status.label == "在听…" { reachedListening = true; break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(reachedListening, "Call did not reach listening")
        app.buttons["voice-hangup"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input is gone after hanging up")
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the voice call ended")
        input.tap()
        input.typeText("挂了电话还能打字吗")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("挂了电话还能打字吗"),
                      "Typed text did not land in the input after the voice call")
    }

    // MARK: - Long history + tap while the reply is in flight

    /// The user's real session had a long chat history and he tapped the
    /// input right as the reply landed. Build history with local
    /// commands, send a real message, tap the input while the reply is
    /// still in flight, then tap it again after the reply lands.
    func testInputStaysUsableWithLongHistoryAndMidFlightTap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let input = openChat(app)
        for i in 1...8 {
            input.tap()
            input.typeText("记灵感：回归测试 \(i)\n")
            Thread.sleep(forTimeInterval: 0.5)
        }
        let chipsBefore = chipCount(app)
        input.tap()
        input.typeText("请回一个很短的确认")
        // Diagnose: is the text actually in the field, and is Send enabled?
        let typed = input.value as? String ?? ""
        XCTAssertTrue(typed.contains("请回一个很短的确认"),
                      "Typed text did not land in the input after the long history; field shows: \(typed)")
        // Send with the real Send button, not the return key: after a
        // long history the return-key submit can be swallowed while the
        // list is still settling.
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        XCTAssertTrue(sendButton.isEnabled,
                      "Send button is disabled even though the input has text")
        sendButton.tap()
        // The send must actually start: the waiting indicator appears.
        XCTAssertTrue(app.staticTexts["请回一个很短的确认"].waitForExistence(timeout: 30),
                      "Send did not start: the sent message never appeared in the chat")
        // Tap the input while the reply is still in flight.
        input.tap()
        input.typeText("正在等回复")
        var value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("正在等回复"),
                      "Cannot type while the reply is in flight")
        XCTAssertTrue(waitForAIReply(app, from: chipsBefore, timeout: 120),
                      "No AI reply landed within 120s")
        // Now the moment that froze on the real device.
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the AI reply (long history)")
        input.tap()
        input.typeText("第二句还能打吗")
        value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("第二句还能打吗"),
                      "Typed text did not land in the input after the AI reply (long history)")
    }

}
