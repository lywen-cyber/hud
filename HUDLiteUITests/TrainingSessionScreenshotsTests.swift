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
        let input = app.textFields["chat-input"]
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
        // isHittable misreports when the floating tab bar covers the
        // button centre (same trap as the book test): scroll by frame
        // position until the whole button sits above the tab bar.
        let todayTab = app.buttons["今日"]
        for _ in 0..<10 where start.frame.maxY > todayTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(start.frame.maxY, todayTab.frame.minY,
                                 "Training button was not reachable after ten swipes")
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

        // Exercise picker: a fresh day leaves more than one exercise
        // open, so the session waits for a choice first. When only
        // one exercise is left the session starts it directly and
        // the complete button is already there.
        if !completeSet.exists {
            let pickSquats = app.buttons["pick-exercise-深蹲"]
            XCTAssertTrue(pickSquats.waitForExistence(timeout: 10), "Exercise picker did not appear")
            pickSquats.tap()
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
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10), "Chat tab did not appear")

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
        let input = app.textFields["chat-input"]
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
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        XCTAssertTrue(app.staticTexts["voice-call-card"].waitForExistence(timeout: 10), "Voice call card did not appear")
        XCTAssertTrue(app.buttons["voice-hangup"].waitForExistence(timeout: 10), "Hangup button did not appear")
        // Status lives in the control bar now (the card header no
        // longer repeats it); poll that one for "listening".
        let status = app.descendants(matching: .any)["voice-control-status"]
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
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        let error = app.descendants(matching: .any)["voice-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 30), "No visible error after the voice call failed")
        XCTAssertTrue(app.buttons["voice-retry"].exists, "Retry button is missing after failure")
        XCTAssertFalse(app.descendants(matching: .any)["voice-control-status"].exists, "Status line should be replaced by the error")
    }

    /// Fitness check-in surfaces (before/after reference for the
    /// white-box restyle): the 打卡 editor with its system steppers,
    /// and the Today grid cells.
    func testFitnessCheckinEditorAndGridScreenshots() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isHittable, "Training button was not reachable after ten swipes")
        // Editor (打卡 sheet).
        let checkin = app.buttons["今日训练打卡"]
        XCTAssertTrue(checkin.waitForExistence(timeout: 10), "Check-in button did not appear")
        checkin.tap()
        XCTAssertTrue(app.navigationBars["角色状态"].waitForExistence(timeout: 10), "Check-in editor did not open")
        attachScreenshot(app, named: "fitness-checkin-editor")
        // The editor's dismiss button is 取消 (its toolbar has
        // 取消 / 保存, not 关闭).
        app.buttons["取消"].tap()
        // Grid: scroll until the first exercise name is reachable.
        let firstExercise = app.staticTexts["深蹲"]
        for _ in 0..<10 where !firstExercise.isHittable { app.swipeUp() }
        attachScreenshot(app, named: "fitness-grid")
    }

    /// Picking a starting exercise + undoing the last set in the
    /// guided session.
    func testTrainingPickerStartsChosenExerciseAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        // isHittable misreports when the floating tab bar covers the
        // button centre (same trap as the book test): scroll by frame
        // position until the whole button sits above the tab bar.
        let todayTab = app.buttons["今日"]
        for _ in 0..<10 where start.frame.maxY > todayTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(start.frame.maxY, todayTab.frame.minY,
                                 "Training button was not reachable after ten swipes")
        start.tap()
        XCTAssertTrue(app.navigationBars["训练带练"].waitForExistence(timeout: 30), "Training session did not appear")
        // Already complete: no picker, nothing to undo here.
        if app.staticTexts["今日训练已记上"].waitForExistence(timeout: 3) {
            app.buttons["关闭"].tap()
            return
        }
        let pickPushups = app.buttons["pick-exercise-俯卧撑"]
        XCTAssertTrue(pickPushups.waitForExistence(timeout: 10), "Exercise picker did not appear")
        pickPushups.tap()
        XCTAssertTrue(app.staticTexts["俯卧撑"].firstMatch.waitForExistence(timeout: 10), "Session did not start at 俯卧撑")
        let completeSet = app.buttons["完成这组"]
        XCTAssertTrue(completeSet.waitForExistence(timeout: 10), "Active set controls did not appear")
        completeSet.tap()
        XCTAssertTrue(app.staticTexts["休息"].waitForExistence(timeout: 15), "Rest phase did not appear")
        let undo = app.buttons["undo-last-set"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Undo button is missing after completing a set")
        undo.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第 1 组'")).firstMatch.waitForExistence(timeout: 10),
                      "Session did not return to set 1 after undo")
        app.buttons["关闭"].tap()
    }

    /// Board grid cells toggle: tap an empty cell to add a set, tap
    /// the same filled cell to cancel it; the today total moves by
    /// exactly one each way and returns to where it started.
    func testFitnessGridCellToggles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable { app.swipeUp() }
        let cell = app.buttons["fitness-cell-深蹲-0"]
        for _ in 0..<10 where !cell.isHittable { app.swipeUp() }
        XCTAssertTrue(cell.isHittable, "Fitness grid cell was not reachable after ten swipes")
        // Start from a known-empty state: the simulator keeps
        // yesterday's sets, so 深蹲 may already have some. A filled
        // cell cancels one set per tap; at most four can be there.
        for _ in 0..<4 where cell.label.contains("已完成") {
            cell.tap()
        }
        XCTAssertFalse(cell.label.contains("已完成"), "Could not clear 深蹲 to empty")
        let before = todayTotal(app)
        XCTAssertGreaterThanOrEqual(before, 0, "Today total badge is missing")
        cell.tap()
        let afterFirst = todayTotal(app)
        XCTAssertEqual(afterFirst, before + 1,
                       "Tapping an empty grid cell did not add a set (\(before) -> \(afterFirst))")
        cell.tap()
        XCTAssertEqual(todayTotal(app), before, "Tapping the same cell again did not undo the set")
    }

    /// P1-6: at accessibility text sizes the fitness header must fall
    /// back to its vertical layout and the grid to one column — the
    /// 打卡 button, the progress ring, and the grid cells stay reachable
    /// instead of being squeezed out of the card.
    func testFitnessHeaderFitsAtAccessibilityTextSize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityExtraLarge"]
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let checkin = app.buttons["今日训练打卡"]
        for _ in 0..<10 where !checkin.isHittable { app.swipeUp() }
        XCTAssertTrue(checkin.isHittable, "Check-in button was not reachable at accessibility text size")
        let ring = app.descendants(matching: .any)["fitness-progress-ring"]
        XCTAssertTrue(ring.waitForExistence(timeout: 10), "Progress ring is missing at accessibility text size")
        let cell = app.buttons["fitness-cell-深蹲-0"]
        for _ in 0..<10 where !cell.isHittable { app.swipeUp() }
        XCTAssertTrue(cell.isHittable, "Fitness grid cell was not reachable at accessibility text size")
        attachScreenshot(app, named: "fitness-header-accessibility-size")
    }

    /// P1-5 remainder: the book status picker in the book editor is a
    /// styled menu and still switches the status.
    func testBookStatusPickerSwitchesStatus() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["工具"].tap()
        let addBook = app.buttons["添加书目"]
        XCTAssertTrue(addBook.waitForExistence(timeout: 10), "Add-book button did not appear")
        // isHittable misreports here: the floating tab bar covers the
        // button centre, yet XCTest still calls it hittable, so the tap
        // lands on the tab bar and the editor never opens. Scroll by
        // frame position until the whole button sits above the tab bar.
        let toolsTab = app.buttons["工具"]
        for _ in 0..<10 where addBook.frame.maxY > toolsTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(addBook.frame.maxY, toolsTab.frame.minY,
                                 "Add-book button is still under the floating tab bar after scrolling")
        addBook.tap()
        XCTAssertTrue(app.navigationBars["添加书目"].waitForExistence(timeout: 10), "Book editor did not open")
        // The menu-style picker shows the current status as its label.
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS '待读'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Book status picker did not appear")
        picker.tap()
        let readOption = app.buttons["已读"]
        XCTAssertTrue(readOption.waitForExistence(timeout: 10), "Status options did not open")
        readOption.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '已读'")).firstMatch.waitForExistence(timeout: 10),
                      "Status did not switch to 已读")
        attachScreenshot(app, named: "book-status-picker")
        app.buttons["取消"].tap()
    }

    /// Reads the "今日 X/16" count from the fitness card progress
    /// ring (accessibility label "今日训练 X/16").
    private func todayTotal(_ app: XCUIApplication) -> Int {
        let ring = app.descendants(matching: .any)["fitness-progress-ring"]
        guard ring.waitForExistence(timeout: 10) else { return -1 }
        let parts = ring.label.split(separator: " ")
        guard parts.count == 2 else { return -1 }
        let numbers = parts[1].split(separator: "/")
        return Int(numbers.first ?? "") ?? -1
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}


