import XCTest

/// Repro for the real-device freeze reported 2026-12-26 20:11 (build 33):
/// 1. send a message, 2. wait for the AI reply to finish, 3. send another
/// message, 4. the app freezes. Focus management was already stripped in
/// build 33, so this is NOT the focus bug — the root cause is elsewhere.
///
/// Each round logs elapsed time and probes liveness separately, so the
/// failure mode is visible in the log:
/// - bubble never appears  -> send() swallowed the tap (isSending stuck)
/// - stop button never goes away -> the stream never settles
/// - input not hittable / queries time out -> the main thread is blocked
final class SecondSendFreezeReproTests: XCTestCase {
    private var t0 = Date()

    private func log(_ msg: String) {
        let el = String(format: "%.1f", Date().timeIntervalSince(t0))
        print("[SecondSend t=\(el)s] \(msg)")
    }

    private func openDialogue(app: XCUIApplication) -> XCUIElement {
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        let configuring = app.staticTexts["正在配置…"]
        if configuring.waitForExistence(timeout: 5) {
            let gone = expectation(for: NSPredicate(format: "exists == false"),
                                   evaluatedWith: configuring)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 60), .completed,
                           "Provisioning strip never went away")
        }
        return input
    }

    func testThreeConsecutiveRealSends() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"]
        app.launch()
        log("launched")
        let input = openDialogue(app: app)
        log("provisioned, starting rounds")
        let tag = String(UUID().uuidString.prefix(6))
        sendAndSettle(app: app, input: input, text: "第一条-\(tag)", round: 1)
        sendAndSettle(app: app, input: input, text: "第二条-\(tag)", round: 2)
        sendAndSettle(app: app, input: input, text: "第三条-\(tag)", round: 3)
        log("ALL THREE ROUNDS DONE")
    }

    /// Same three rounds but on a cold start with a 140-message history
    /// (the real device has months of history) and a first reply that is
    /// long, so the stream renders many deltas and the history save
    /// serializes a long list.
    func testThreeSendsWithLongHistoryAndLongReply() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers",
                               "-seed-chat-history-140"]
        app.launch()
        log("launched (140 seeded)")
        let input = openDialogue(app: app)
        log("provisioned, starting rounds")
        let tag = String(UUID().uuidString.prefix(6))
        sendAndSettle(app: app, input: input,
                      text: "用二十句话介绍一下你自己，每句至少十五个字-\(tag)", round: 1)
        sendAndSettle(app: app, input: input, text: "第二条-\(tag)", round: 2)
        sendAndSettle(app: app, input: input, text: "第三条-\(tag)", round: 3)
        log("ALL THREE ROUNDS DONE (long history)")
    }

    /// Post-fix verification: five consecutive real sends (the task
    /// requires at least 5 rounds of send -> reply -> send).
    func testFiveConsecutiveRealSends() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"]
        app.launch()
        log("launched (5 rounds)")
        let input = openDialogue(app: app)
        log("provisioned, starting rounds")
        let tag = String(UUID().uuidString.prefix(6))
        for round in 1...5 {
            sendAndSettle(app: app, input: input, text: "第\(round)条-\(tag)", round: round)
        }
        log("ALL FIVE ROUNDS DONE")
    }

    /// The user judges "reply finished" by the text stopping, NOT by the
    /// stop button disappearing. Measure the gap between those two moments,
    /// and prove what happens to a second send issued inside the gap.
    func testSendInsideThePostReplyGap() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"]
        app.launch()
        log("launched (gap test)")
        let input = openDialogue(app: app)
        let tag = String(UUID().uuidString.prefix(6))
        let first = "用二十句话介绍一下你自己，每句至少十五个字-\(tag)"
        input.tap()
        input.typeText(first)
        app.buttons["发送"].tap()
        log("round 1: sent long prompt")
        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout: 15), "sent bubble missing")
        // Poll the newest assistant bubble until its text stops growing.
        let stop = app.buttons["停止"]
        var lastText = ""
        var lastChange = Date()
        var looksDoneAt: Date?
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            let cur = assistantBubbleText(in: app) ?? ""
            if cur != lastText { lastText = cur; lastChange = Date() }
            if !cur.isEmpty, Date().timeIntervalSince(lastChange) >= 1.5 {
                looksDoneAt = Date()
                break
            }
            if !stop.exists { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if let done = looksDoneAt {
            log("reply LOOKS DONE (text stopped growing)")
        } else {
            log("reply text never stabilized; stop button gone = \(!stop.exists)")
        }
        // The user taps send right here, in the gap. Record what happens.
        let second = "第二条-\(tag)"
        input.tap()
        input.typeText(second)
        app.buttons["发送"].tap()
        log("second send tapped inside the gap")
        let bubbleAppeared = app.staticTexts[second].waitForExistence(timeout: 10)
        log("second bubble appeared in gap: \(bubbleAppeared)")
        // Now wait for the app's own settle signal.
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        let settledResult = XCTWaiter.wait(for: [settled], timeout: 120)
        log("stop button gone after gap send: \(settledResult == .completed ? "yes" : "NO within 120s")")
        if !bubbleAppeared {
            // The tap was swallowed while isSending was still true: retry
            // after settle and confirm it works then.
            log("gap tap was swallowed; retrying after settle")
            input.tap()
            input.typeText(second)
            app.buttons["发送"].tap()
            XCTAssertTrue(app.staticTexts[second].waitForExistence(timeout: 15),
                          "second bubble did not appear even after settle")
            log("second bubble appeared after retry")
        }
        let settled2 = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled2], timeout: 120), .completed,
                       "second send never settled")
        log("GAP TEST DONE")
    }

    /// Regression for the build-34 second-send freeze: the reply text
    /// can look finished while the stream is still settling (the model
    /// generates the actions JSON after the reply text, so `done`
    /// arrives ~1s after the last delta). A second send tapped in that
    /// gap used to be silently swallowed by `guard !isSending` and the
    /// app looked frozen. Now the tap is deferred (old stream cancelled,
    /// new message sent once it settles) and must never be lost.
    /// The second message is pre-typed while the first reply streams,
    /// so the return key lands inside the gap (text stable, Stop still
    /// up) instead of after it has already closed.
    func testSecondSendInGapIsNotSwallowed() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers"]
        app.launch()
        log("launched (gap-defer test)")
        let input = openDialogue(app: app)
        let tag = String(UUID().uuidString.prefix(6))
        let first = "帮我记一下，明天早上七点提醒我开会，顺便把这件事加到主线里-\(tag)"
        input.tap()
        input.typeText(first)
        app.buttons["发送"].tap()
        log("sent action-eliciting prompt")
        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout: 15), "sent bubble missing")
        // Pre-type the second message while the first reply streams.
        let second = "第二条-\(tag)"
        input.tap()
        input.typeText(second)
        log("second message pre-typed")
        // Poll fast; hit return as soon as the text has not changed
        // for 0.6s — inside the gap, while Stop is still up.
        let stop = app.buttons["停止"]
        var lastText = ""
        var lastChange = Date()
        let deadline = Date().addingTimeInterval(120)
        var tappedInGap = false
        while Date() < deadline {
            let cur = assistantBubbleText(in: app) ?? ""
            if cur != lastText { lastText = cur; lastChange = Date() }
            if !cur.isEmpty, Date().timeIntervalSince(lastChange) >= 0.6 {
                tappedInGap = stop.exists
                break
            }
            if !stop.exists { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        log("text stable; stop still up (in gap): \(tappedInGap)")
        // Do NOT assert tappedInGap: the real-Worker gap is only ~1s
        // and sometimes closes before the tap lands, which would make
        // this test flaky. The deterministic proof of the defer path
        // is testSecondSendInMockGapIsDeferredNotSwallowed (10s mock
        // gap). This test asserts the outcome either way: the second
        // send must never be lost.
        // The Send button is a Stop button while sending; submit with
        // the keyboard return key instead.
        input.typeText("\n")
        log("second send tapped (return key)")
        XCTAssertTrue(app.staticTexts[second].waitForExistence(timeout: 20),
                      "second bubble did not appear: tap in the gap was swallowed")
        log("second bubble appeared (deferred send worked)")
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 120), .completed,
                       "second send never settled")
        log("GAP-DEFER TEST DONE")
    }

    /// Deterministic proof of the gap-defer fix, against the mock gap
    /// server (mock_sse_gap_server.py, port 18082): it streams the reply
    /// as deltas immediately, then holds `done` for 10s. During the hold
    /// the reply text is fully visible but the stream is still open
    /// (Stop button up, isSending true) — the exact real-device gap.
    /// A second send tapped in that window used to be silently swallowed
    /// by `guard !isSending`. Now it is deferred (old stream cancelled,
    /// new message sent once it settles) and the second bubble must appear.
    func testSecondSendInMockGapIsDeferredNotSwallowed() {
        t0 = Date()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-privacy-consent-granted", "-disable-test-timers",
                               "-worker-address-override", "http://localhost:18082",
                               "-worker-token-override", "test-token"]
        app.launch()
        log("launched (mock gap test, port 18082)")
        let input = openDialogue(app: app)
        let tag = String(UUID().uuidString.prefix(6))
        let first = "第一条-\(tag)"
        input.tap()
        input.typeText(first)
        app.buttons["发送"].tap()
        log("sent first to mock")
        XCTAssertTrue(app.staticTexts[first].waitForExistence(timeout: 15), "sent bubble missing")
        // Wait for the assistant bubble to appear and stop growing.
        let stop = app.buttons["停止"]
        var lastText = ""
        var lastChange = Date()
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let cur = assistantBubbleText(in: app) ?? ""
            if cur != lastText { lastText = cur; lastChange = Date() }
            if !cur.isEmpty, Date().timeIntervalSince(lastChange) >= 1.0 { break }
            if !stop.exists { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertFalse(lastText.isEmpty, "mock never streamed a reply")
        log("reply text stable: \(lastText)")
        // We must still be in the gap: done is held 10s by the mock.
        XCTAssertTrue(stop.exists, "not in the gap: stream already settled before the tap")
        log("in the gap (Stop still up), tapping second send")
        let second = "第二条-\(tag)"
        input.tap()
        input.typeText(second)
        input.typeText("\n")
        log("second send tapped (return key, in gap)")
        XCTAssertTrue(app.staticTexts[second].waitForExistence(timeout: 20),
                      "second bubble did not appear: tap in the gap was swallowed")
        log("second bubble appeared (deferred send worked)")
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 120), .completed,
                       "second send never settled")
        log("MOCK-GAP TEST DONE")
    }

    private func assistantBubbleText(in app: XCUIApplication) -> String? {
        // Read the newest assistant bubble by identifier, not .last of the
        // whole staticTexts list: snapshotting 30+ elements while the stream
        // mutates the hierarchy throws "No matches found for Element at
        // index N" and fails the test. snapshot() throws on a stale element
        // instead, so a mid-stream change just yields nil and the poll retries.
        let bubbles = app.staticTexts.matching(identifier: "chat-assistant-message")
        let count = bubbles.count
        guard count > 0 else { return nil }
        let last = bubbles.element(boundBy: count - 1)
        guard last.exists else { return nil }
        return try? last.snapshot().label
    }

    private func sendAndSettle(app: XCUIApplication, input: XCUIElement, text: String, round: Int) {
        log("round \(round): typing \(text)")
        XCTAssertTrue(input.isHittable, "round \(round): input not hittable BEFORE send (app frozen?)")
        input.tap()
        input.typeText(text)
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "round \(round): send button missing")
        XCTAssertTrue(sendButton.isEnabled, "round \(round): send button disabled with text present")
        sendButton.tap()
        log("round \(round): tapped send")
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 15),
                      "round \(round): sent bubble did not appear (send swallowed?)")
        log("round \(round): bubble appeared")
        let stop = app.buttons["停止"]
        let settled = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 120), .completed,
                       "round \(round): send never settled within 120s (stream stuck? isSending stuck?)")
        log("round \(round): settled, stop button gone")
        XCTAssertTrue(input.isHittable, "round \(round): input not hittable AFTER settle (app frozen?)")
        log("round \(round): input hittable, app alive")
    }
}
