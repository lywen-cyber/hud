import XCTest

/// Repro for the real-device reports 2026-12-26 19:22 (build 31):
/// (1) after sending a message in chat, focus lands on a search box
/// instead of staying in the chat input;
/// (2) the app also freezes after sending.
/// Regression: after a send settles, the chat input must still hold
/// focus (keyboard up, typing lands in it without re-tapping) and the
/// app must stay responsive. Uses the REAL Worker stream (no simulated
/// reply): the freeze/focus escape only shows with real streaming deltas.
/// Focus is located by probe-typing without tapping anything: keystrokes
/// go to whichever field holds focus, so whichever text field's value
/// gains the probe string is the focused one.
final class ChatFocusAfterSendTests: XCTestCase {
    func testFocusStaysInChatInputAfterSend() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"]
        app.launch()
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        // Real Worker reply: wait for auto-provisioning first, or send()
        // hits the "not configured" guard and opens Settings instead of
        // appending the bubble.
        let configuring = app.staticTexts["正在配置…"]
        if configuring.waitForExistence(timeout: 5) {
            let gone = expectation(for: NSPredicate(format: "exists == false"),
                                   evaluatedWith: configuring)
            wait(for: [gone], timeout: 60)
        }
        XCTAssertFalse(app.buttons["自动配置失败，点这里去设置"].exists,
                       "Worker auto-provisioning failed; check the network and Worker")
        input.tap()
        input.typeText("焦点测试")
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        XCTAssertTrue(sendButton.isEnabled, "Send button is disabled with text present")
        sendButton.tap()
        // (1) sent bubble must land (build-30 freeze symptom: never appears).
        XCTAssertTrue(app.staticTexts["焦点测试"].waitForExistence(timeout: 15),
                      "Sent bubble did not appear after tapping 发送 (freeze?)")
        // (2) send must settle (停止 goes away when isSending clears).
        let stop = app.buttons["停止"]
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 90), .completed,
                       "Send never settled within 90s (freeze?)")
        // (3) keyboard must still be up.
        XCTAssertGreaterThan(app.keyboards.count, 0, "Keyboard dismissed after send")
        // (4) probe-type WITHOUT tapping anything: keystrokes land in
        // whichever field holds focus.
        app.typeText("PROBE123")
        sleep(1)
        let inputValue = input.value as? String ?? ""
        // (5) the probe must have landed in the chat input.
        XCTAssertTrue(inputValue.contains("PROBE123"),
                      "Probe text did not land in chat input after send; input value is: \(inputValue)")
        // (6) app must still respond: tap the input and type more.
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the send (freeze?)")
        input.tap()
        input.typeText("还能接着打吗")
        XCTAssertTrue((input.value as? String ?? "").contains("还能接着打吗"),
                      "Typed text did not land in chat input after send")
    }
}
