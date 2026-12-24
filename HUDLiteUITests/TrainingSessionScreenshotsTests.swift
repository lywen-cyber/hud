import XCTest

final class TrainingSessionScreenshotsTests: XCTestCase {
    func testMemoryPageFromMessages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let messages = app.buttons["对话"]
        XCTAssertTrue(messages.waitForExistence(timeout: 20))
        messages.tap()
        let memory = app.buttons["记忆"]
        XCTAssertTrue(memory.waitForExistence(timeout: 10), "Memory entry is missing from chat")
        memory.tap()
        XCTAssertTrue(app.navigationBars["助理记忆"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["暂停学习新记忆"].exists)
    }

    func testLocalChatActionWorksWithoutWorker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["对话"].tap()
        let input = app.textFields["按住说话，点按打字"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("记灵感：用一句话建主线\n")
        XCTAssertTrue(app.staticTexts["已记灵感"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["撤销"].exists)
        app.buttons["撤销"].tap()
        XCTAssertFalse(app.staticTexts["已记灵感"].exists)
    }

    func testTrainingSessionScreenshots() {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")

        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(start.isHittable, "Training button was not reachable after ten swipes")
        start.tap()

        let completeSet = app.buttons["完成这组"]
        let finished = app.staticTexts["今日训练已记上"]
        let title = app.navigationBars["训练带练"]
        XCTAssertTrue(title.waitForExistence(timeout: 30) || completeSet.waitForExistence(timeout: 10),
                      "Training session did not appear")

        if finished.waitForExistence(timeout: 3) {
            attachScreenshot(app, named: "session-active")
            print("Today's training was already complete; rest screenshot is unavailable without changing app data.")
            app.buttons["关闭"].tap()
            return
        }

        XCTAssertTrue(completeSet.waitForExistence(timeout: 20), "Active set controls did not appear")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第 ' AND label CONTAINS '组 / 共'")).firstMatch.exists,
                      "Set count is missing")
        XCTAssertTrue(app.staticTexts["本组还剩"].exists, "Remaining repetitions are missing")
        attachScreenshot(app, named: "session-active")

        completeSet.tap()
        XCTAssertTrue(app.staticTexts["休息"].waitForExistence(timeout: 15), "Rest phase did not appear")
        let skip = app.buttons["跳过休息"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "Skip rest button did not appear")
        attachScreenshot(app, named: "session-rest")

        skip.tap()
        app.buttons["关闭"].tap()
    }

    /// Final tab structure (2026-12-24): 今日 / 对话 / 灵感 / 工具.
    /// Guide lives in Tools and opens as a sheet; chat history is
    /// the one persistent history shared by all entries.
    func testFourTabsAndGuideFromTools() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today tab did not appear")

        app.buttons["对话"].tap()
        XCTAssertTrue(app.textFields["按住说话，点按打字"].waitForExistence(timeout: 10), "Chat tab did not appear")

        app.buttons["灵感"].tap()
        XCTAssertTrue(app.textFields["记一个灵感"].waitForExistence(timeout: 10), "Inspiration tab did not appear")

        app.buttons["工具"].tap()
        XCTAssertTrue(app.staticTexts["工具"].firstMatch.waitForExistence(timeout: 10), "Tools tab did not appear")
        let guide = app.buttons["生存指南"]
        XCTAssertTrue(guide.waitForExistence(timeout: 10), "Guide entry is missing from Tools")
        guide.tap()
        XCTAssertTrue(app.staticTexts["生存地图"].waitForExistence(timeout: 10), "Guide did not open from Tools")
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.staticTexts["工具"].firstMatch.waitForExistence(timeout: 10), "Did not return to Tools after closing guide")

        app.buttons["今日"].tap()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 10), "Could not return to Today")
        // Single morning-brief source: the brief card is always on Today
        // (Worker text when cached, else the local four lines).
        XCTAssertTrue(app.staticTexts["晨间简报"].firstMatch.waitForExistence(timeout: 10), "Morning brief card is missing from Today")
    }

    /// Chat bubbles render Markdown: **bold** must show as bold QQ with
    /// no raw asterisks, and `code` must show without backticks.
    /// Uses local commands (记灵感：) so no Worker is needed; the user
    /// bubble echoes the typed text verbatim through MarkdownText.
    func testChatMarkdownRendersWithoutRawMarkers() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["对话"].tap()
        let input = app.textFields["按住说话，点按打字"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("记灵感：**QQ** 重点\n")
        XCTAssertTrue(app.staticTexts["记灵感：QQ 重点"].waitForExistence(timeout: 10),
                      "Bold user message did not appear")
        XCTAssertFalse(app.staticTexts["**QQ**"].exists,
                       "Raw ** markers are still visible in the chat bubble")
        input.tap()
        input.typeText("记灵感：运行 `print(1)` 看看\n")
        XCTAssertTrue(app.staticTexts["记灵感：运行 print(1) 看看"].waitForExistence(timeout: 10),
                      "Code user message did not appear")
        XCTAssertFalse(app.staticTexts["`print(1)`"].exists,
                       "Raw backticks are still visible in the chat bubble")
        attachScreenshot(app, named: "chat-markdown")
    }

    /// Phone button starts a real call: the card, timer, waveform and
    /// hangup appear, and the call reaches "listening" on the live
    /// Worker + AssemblyAI session.
    func testVoiceCallStartsFromPhoneButton() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["对话"].tap()
        XCTAssertTrue(app.textFields["按住说话，点按打字"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        XCTAssertTrue(app.staticTexts["voice-call-card"].waitForExistence(timeout: 10), "Voice call card did not appear")
        XCTAssertTrue(app.buttons["voice-hangup"].waitForExistence(timeout: 10), "Hangup button did not appear")
        let status = app.descendants(matching: .any)["voice-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "Voice status is missing")
        // Poll the status label directly: expectation plus XCTWaiter
        // trips the unwaited-expectation check, and
        // waitForExpectations hides what the call actually did.
        let deadline = Date().addingTimeInterval(30)
        var reachedListening = false
        while Date() < deadline {
            if status.label == "在听…" { reachedListening = true; break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if !reachedListening {
            XCTFail("Call did not reach listening; status is now: \(status.label)")
        }
        app.buttons["voice-hangup"].tap()
    }

    /// With the Worker unreachable the call must fail visibly in the
    /// control bar (not silently), with a retry button.
    func testVoiceCallFailureShowsMessage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hud.worker.address", "https://127.0.0.1:9"]
        app.launch()
        app.buttons["对话"].tap()
        XCTAssertTrue(app.textFields["按住说话，点按打字"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        let error = app.descendants(matching: .any)["voice-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 30), "No visible error after the voice call failed")
        XCTAssertTrue(app.buttons["voice-retry"].exists, "Retry button is missing after failure")
        XCTAssertFalse(app.descendants(matching: .any)["voice-control-status"].exists, "Status line should be replaced by the error")
    }


    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
