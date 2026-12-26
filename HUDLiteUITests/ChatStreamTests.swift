import XCTest

/// Live streaming test: drives a real chat against the deployed Worker
/// and proves the reply appears piece by piece instead of all at once.
///
/// Gated: runs only when the marker file /tmp/chat-live-stream-test
/// exists on the Mac running the tests (`touch` it before running
/// locally on the mini; remove it after). It is skipped everywhere
/// else — a real chat auto-provisions a device token and spends a model
/// call, which CI must never do on every push. (A shell environment
/// variable cannot gate it: xcodebuild does not propagate custom env
/// vars to the UI test runner process.)
///
/// What it asserts: after sending, the assistant bubble is observed at
/// two different lengths (it grows while the model is still writing),
/// with the first sighting shorter than the final text. In the old
/// buffered flow the bubble only appeared once, already complete, so a
/// growing bubble mid-send is streaming. A screenshot of the partial
/// bubble is attached as evidence.
final class ChatStreamTests: XCTestCase {

    private let sentText = "用二十句话介绍一下你自己，每句至少十五个字"

    func testLiveReplyStreamsInPieces() throws {
        guard FileManager.default.fileExists(atPath: "/tmp/chat-live-stream-test") else {
            throw XCTSkip("Live streaming test: touch /tmp/chat-live-stream-test on the mini to run it")
        }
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

        // Auto-provisioning mints a device token on launch; wait for
        // the "正在配置…" strip to go away (or skip the wait when the
        // simulator is already configured from an earlier run).
        let configuring = app.staticTexts["正在配置…"]
        if configuring.waitForExistence(timeout: 5) {
            let gone = expectation(for: NSPredicate(format: "exists == false"),
                                   evaluatedWith: configuring)
            wait(for: [gone], timeout: 60)
        }
        XCTAssertFalse(app.buttons["自动配置失败，点这里去设置"].exists,
                       "Worker auto-provisioning failed; check the network and Worker")

        // Baseline: the newest assistant bubble already on screen, if
        // any (chat history survives across runs). Samples equal to it
        // are the old reply, not the stream.
        let baseline = assistantBubbleText(in: app)

        input.tap()
        input.typeText(sentText)
        let sendButton = app.buttons["发送"]
        XCTAssertTrue(sendButton.waitForExistence(timeout: 10), "Send button is missing")
        sendButton.tap()
        XCTAssertTrue(app.staticTexts[sentText].waitForExistence(timeout: 10),
                      "Sent bubble did not appear in the list")

        // Poll the newest assistant bubble: its label aggregates the
        // bubble text, so it starts short and grows as deltas land.
        // (An index-based read of all texts goes stale mid-stream —
        // the paragraph count changes while the reply grows.)
        var samples: [(length: Int, text: String)] = []
        var partialScreenshotAttached = false
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            // Wait up to 0.2s for a new chunk to land: the expectation
            // completes the moment the bubble text changes, instead of
            // sleeping a fixed interval and sampling blind.
            let previousText = samples.last?.text
            let changed = XCTNSPredicateExpectation(
                predicate: NSPredicate(block: { _, _ in
                    guard let text = self.assistantBubbleText(in: app),
                          text != baseline, text.count >= 2 else { return false }
                    return text != previousText
                }),
                object: app)
            _ = XCTWaiter.wait(for: [changed], timeout: 0.2)
            if let text = assistantBubbleText(in: app),
               text != baseline, text.count >= 2,
               samples.last?.text != text {
                samples.append((text.count, text))
                if !partialScreenshotAttached {
                    partialScreenshotAttached = true
                    let shot = XCTAttachment(screenshot: app.screenshot())
                    shot.name = "streaming-partial-reply"
                    shot.lifetime = .keepAlways
                    add(shot)
                }
            }
            if samples.count >= 2, let last = samples.last, last.length >= 60 {
                // Seen growth and a substantial reply; wait up to 1s
                // for the text to change again. A timeout means the
                // text stayed put for a full second, i.e. it settled.
                let lastText = last.text
                let stillChanging = XCTNSPredicateExpectation(
                    predicate: NSPredicate(block: { _, _ in
                        self.assistantBubbleText(in: app) != lastText
                    }),
                    object: app)
                if XCTWaiter.wait(for: [stillChanging], timeout: 1) == .timedOut { break }
            }
        }
        let lengths = samples.map(\.length)
        XCTAssertTrue(samples.count >= 2,
                      "Reply never observed growing (samples: \(lengths)); streaming did not show")
        if samples.count >= 2 {
            XCTAssertLessThan(samples.first!.length, samples.last!.length,
                              "Reply did not grow between sightings: \(lengths)")
            XCTAssertGreaterThanOrEqual(samples.last!.length, 60,
                                        "Final reply too short to be the requested 20 sentences: \(lengths)")
        }
    }

    /// The newest assistant bubble's text (its row label aggregates
    /// the paragraph texts). Resolved by accessibility identifier, so
    /// the lookup stays valid while the reply grows; nil when no
    /// assistant message is on screen yet.
    private func assistantBubbleText(in app: XCUIApplication) -> String? {
        let bubbles = app.descendants(matching: .any)
            .matching(identifier: "chat-assistant-message").allElementsBoundByIndex
        guard let last = bubbles.last, !last.label.isEmpty else { return nil }
        return last.label
    }
}
