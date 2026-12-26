import XCTest

/// Voice call flow in the chat tab: dial, control bar, broadcast
/// switch, hang up. Flow and switch state only — no real speech
/// recognition is asserted: the simulator has no mic input, so a call
/// never grows an AI turn on its own.
///
/// A dial does attempt a real session mint (that is the flow under
/// test); the test accepts any outcome the call reaches — connecting,
/// listening, or failed — and only asserts the bar, the switch and
/// the hang-up. The broadcast switch is normalized to off first so
/// the test does not depend on whatever a previous run left behind,
/// and is restored to the value found at entry before hanging up.
final class VoiceCallControllerUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        // Voice is disabled by default (2026-12-26, user call): the
        // voice call tests are paused, so skip the whole class. CI
        // must not spend time on them. To re-enable: remove this
        // throw and restore a setUp that launches the app and opens
        // the chat tab (the old setUp did that).
        throw XCTSkip("Voice call tests paused: voice is off by default")
    }

    /// Tap the phone button; the control bar replaces the input row.
    private func dial() {
        let dialButton = app.buttons["voice-open-button"]
        XCTAssertTrue(dialButton.waitForExistence(timeout: 10), "Voice dial button is missing")
        dialButton.tap()
        XCTAssertTrue(app.buttons["voice-hangup"].waitForExistence(timeout: 10),
                      "Voice control bar did not appear after dialing")
    }

    private func hangUp() {
        let hangup = app.buttons["voice-hangup"]
        if hangup.exists { hangup.tap() }
        let gone = expectation(for: NSPredicate(format: "exists == false"),
                               evaluatedWith: hangup)
        wait(for: [gone], timeout: 10)
    }

    /// The broadcast switch's accessibility value: "开" or "关".
    private func broadcastValue() -> String? {
        app.buttons["voice-broadcast-toggle"].value as? String
    }

    /// Set the switch to `wanted`, tapping only if it is not already there.
    private func setBroadcast(_ wanted: String) {
        let toggle = app.buttons["voice-broadcast-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Broadcast switch is missing")
        if broadcastValue() != wanted { toggle.tap() }
        XCTAssertEqual(broadcastValue(), wanted)
    }

    /// Either the live status or the failure row shows in the bar.
    private func waitForCallOutcome(timeoutSeconds: Double = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if app.staticTexts["voice-control-status"].exists
                || app.staticTexts["voice-error"].exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return app.staticTexts["voice-control-status"].exists
            || app.staticTexts["voice-error"].exists
    }

    func testDialShowsControlBarAndHangupEndsCall() {
        dial()
        // The call may still be connecting, already listening, or
        // failed (no mic / no session). All three are real outcomes
        // of the same flow; the bar must show one of them.
        XCTAssertTrue(waitForCallOutcome(),
                      "Neither a call status nor an error appeared")
        XCTAssertTrue(app.buttons["voice-broadcast-toggle"].exists)
        XCTAssertTrue(app.otherElements["voice-call-card"].exists)

        hangUp()
        XCTAssertFalse(app.buttons["voice-hangup"].exists, "Control bar stayed after hang-up")
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10),
                      "Chat input did not come back after hang-up")
    }

    func testBroadcastToggleFlipsOffToOn() {
        dial()
        // Normalize first: the switch persists across runs.
        setBroadcast("关")
        XCTAssertEqual(broadcastValue(), "关")

        app.buttons["voice-broadcast-toggle"].tap()
        XCTAssertEqual(broadcastValue(), "开", "Tapping the switch once must turn broadcast on")

        // Restore the off default so later runs start clean.
        setBroadcast("关")
        hangUp()
    }

    func testBroadcastToggleFlipsOnToOff() {
        dial()
        setBroadcast("开")
        XCTAssertEqual(broadcastValue(), "开")

        app.buttons["voice-broadcast-toggle"].tap()
        XCTAssertEqual(broadcastValue(), "关", "Tapping the switch again must turn broadcast off")
        hangUp()
    }

    func testVoiceCardShowsHintWhileCallIsActive() {
        dial()
        XCTAssertTrue(app.staticTexts["直接说话就行，转写会记在这里。"].waitForExistence(timeout: 10),
                      "Voice card hint did not appear")
        hangUp()
    }

    func testNoReadAloudButtonWithoutAnAITurn() {
        // No speech reaches the simulator mic, so the call grows no AI
        // turn and offers no per-turn speaker button. (Tapping one
        // reply to hear just that reply needs a live AI turn; see the
        // lane report — not reachable in UI tests without real speech.)
        dial()
        XCTAssertFalse(app.buttons["voice-read-turn"].exists,
                       "A read-aloud button appeared with no AI turn to read")
        hangUp()
    }
}
