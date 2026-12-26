import XCTest

final class TrainingSessionScreenshotsTests: XCTestCase {
    func testMemoryPageFromMessages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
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
        app.launchArguments.append("-disable-test-timers")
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
        app.launchArguments.append("-disable-test-timers")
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
        app.launchArguments.append("-disable-test-timers")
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

    /// With the Worker unreachable the call must fail visibly in the
    /// control bar (not silently), with a retry button.
    func testVoiceCallFailureShowsMessage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hud.worker.address", "https://127.0.0.1:9"]
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        app.buttons["对话"].tap()
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        let error = app.descendants(matching: .any)["voice-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 30), "No visible error after the voice call failed")
        XCTAssertTrue(app.buttons["voice-retry"].exists, "Retry button is missing after failure")
        XCTAssertFalse(app.descendants(matching: .any)["voice-control-status"].exists, "Status line should be replaced by the error")
    }

    /// Voice broadcast defaults to off: the call bar shows the
    /// speaker toggle as off, and tapping it turns broadcast on.
    func testVoiceBroadcastToggleDefaultsOff() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hud.worker.address", "https://127.0.0.1:9"]
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        app.buttons["对话"].tap()
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10))
        app.buttons["voice-open-button"].tap()
        let toggle = app.buttons["voice-broadcast-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "Broadcast toggle is missing in the voice call bar")
        // Normalize: an earlier run may have left broadcast on; the
        // fresh-install default is covered by the unit test.
        if toggle.value as? String == "开" { toggle.tap() }
        XCTAssertEqual(toggle.value as? String, "关", "Voice broadcast must default to off")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "开", "Tapping the toggle must turn broadcast on")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "关", "Tapping again must turn broadcast back off")
    }

    /// Fitness check-in surfaces (before/after reference for the
    /// white-box restyle): the 打卡 editor with its system steppers,
    /// and the Today grid cells.
    func testFitnessCheckinEditorAndGridScreenshots() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isHittable, "Training button was not reachable after ten swipes")
        scrollAboveTabBar(app, element: start)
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
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable { app.swipeUp() }
        let cell = app.buttons["fitness-cell-深蹲-0"]
        revealAboveTabBar(app, element: cell)
        XCTAssertTrue(cell.exists, "Fitness grid cell did not appear")
        XCTAssertTrue(cell.isHittable, "Fitness grid cell was not reachable above the tab bar")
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

    /// Hit target: the visible grid cell is 24pt wide, but the
    /// tappable area is 44pt (HIG minimum) via a clear overlay.
    /// Tapping just outside the first cell's visible frame — where
    /// no neighbour cell can claim the tap — must still toggle it.
    /// (The toggle is positional: tapping cell i adds unless i is
    /// below the current count, so only cell-0 can add-then-cancel.)
    func testFitnessGridCellHitAreaExtendsBeyondVisibleFrame() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        let start = app.buttons["start-training"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), "Training button did not appear")
        for _ in 0..<10 where !start.isHittable { app.swipeUp() }
        let cell = app.buttons["fitness-cell-深蹲-0"]
        revealAboveTabBar(app, element: cell)
        XCTAssertTrue(cell.exists, "Fitness grid cell did not appear")
        // Start from a known-empty state: the simulator keeps
        // yesterday's sets, so 深蹲 may already have some.
        for _ in 0..<4 where cell.label.contains("已完成") {
            cell.tap()
        }
        XCTAssertFalse(cell.label.contains("已完成"), "Could not clear 深蹲 to empty")
        let before = todayTotal(app)
        XCTAssertGreaterThanOrEqual(before, 0, "Today total badge is missing")
        // 5pt left of the first cell's visible frame: outside the
        // 24pt cell, inside the 44pt hit target, with no neighbour.
        // The visible cell is 24pt wide and centred in the button's
        // frame, so this lands inside the overlay either way.
        let frame = cell.frame
        let dx = ((frame.width - 24) / 2 - 5) / frame.width
        let outside = cell.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5))
        outside.tap()
        XCTAssertEqual(todayTotal(app), before + 1,
                       "Tap just outside the visible cell did not toggle it (\(before) -> \(todayTotal(app)))")
        outside.tap()
        XCTAssertEqual(todayTotal(app), before, "Second tap outside the visible cell did not undo the set")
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
        app.launchArguments.append("-disable-test-timers")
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
        app.launchArguments.append("-disable-test-timers")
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

    /// Warm step 4: a fully-checked exercise group shows the tilted
    /// outline stamp ("已完成") instead of the old checkmark capsule.
    func testCompletedStampOnFinishedExerciseGroup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30), "Today page did not appear")
        app.buttons["今日"].tap()
        // Fill all four 深蹲 sets: tap cells 0-3 in order (each tap
        // adds one set; a filled cell would cancel instead). Scroll
        // each cell fully above the tab bar first (see helper). A tap
        // can be dropped while the simulator is busy (2026-12-24:
        // the 4th tap vanished in a full run, 3 sets only), so keep
        // tapping until the cell reports done; a cell that is already
        // filled from an earlier run is left alone.
        for i in 0..<4 {
            let c = app.buttons["fitness-cell-深蹲-\(i)"]
            revealAboveTabBar(app, element: c)
            XCTAssertTrue(c.exists, "深蹲 cell \(i) is missing")
            XCTAssertTrue(c.isHittable, "深蹲 cell \(i) was not reachable above the tab bar")
            for _ in 0..<3 where !c.label.contains("已完成") {
                c.tap()
            }
            XCTAssertTrue(c.label.contains("已完成"), "深蹲 cell \(i) did not fill after 3 taps")
        }
        let stamp = app.staticTexts.matching(NSPredicate(format: "label == '已完成'")).firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 10), "Completed stamp did not appear on the finished exercise group")
        scrollAboveTabBar(app, element: stamp)
        attachScreenshot(app, named: "stamp-fitness")
        // Leave the simulator clean: cancel the four sets again.
        for i in (0..<4).reversed() {
            app.buttons["fitness-cell-深蹲-\(i)"].tap()
        }
    }

    /// Warm step 4: a book tagged 已读 shows the stamp instead of the
    /// grey tag capsule; other tags keep the capsule.
    func testCompletedStampOnReadBook() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        app.buttons["工具"].tap()
        let addBook = app.buttons["添加书目"]
        XCTAssertTrue(addBook.waitForExistence(timeout: 10), "Add-book button did not appear")
        let toolsTab = app.buttons["工具"]
        for _ in 0..<10 where addBook.frame.maxY > toolsTab.frame.minY {
            app.swipeUp()
        }
        addBook.tap()
        XCTAssertTrue(app.navigationBars["添加书目"].waitForExistence(timeout: 10), "Book editor did not open")
        let title = app.textFields["书名"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Book title field did not appear")
        title.tap()
        let bookTitle = "小章验核书" + String(UUID().uuidString.prefix(6))
        title.typeText(bookTitle)
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS '待读'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Book status picker did not appear")
        picker.tap()
        let readOption = app.buttons["已读"]
        XCTAssertTrue(readOption.waitForExistence(timeout: 10), "Status options did not open")
        readOption.tap()
        app.buttons["保存"].tap()
        // Back on Tools: the new book row carries the stamp.
        let row = app.staticTexts[bookTitle]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Saved book did not appear on Tools")
        scrollAboveTabBar(app, element: row)
        let stamp = app.staticTexts.matching(NSPredicate(format: "label == '已读'")).firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 10), "Completed stamp did not appear on the read book")
        scrollAboveTabBar(app, element: stamp)
        attachScreenshot(app, named: "stamp-book")
    }

    /// Warm step 4: a finished mission shows the stamp with its status
    /// (验收通过) instead of the grey status line in 任务日志.
    func testCompletedStampOnFinishedMission() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        app.buttons["工具"].tap()
        let history = app.buttons["任务日志"]
        XCTAssertTrue(history.waitForExistence(timeout: 10), "Task log entry is missing from Tools")
        // Same tab-bar trap as the book test: isHittable is true while
        // the entry only peeks above the bar, and the tap then dies on
        // the bar's background (Max5: tap landed at y=951.6, the log
        // never opened). Scroll by frame until it clears the bar.
        let toolsTab = app.buttons["工具"]
        for _ in 0..<10 where history.frame.maxY > toolsTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(history.frame.maxY, toolsTab.frame.minY, "Task log entry was not reachable after ten swipes")
        history.tap()
        XCTAssertTrue(app.navigationBars["任务日志"].waitForExistence(timeout: 10), "Task log did not open")
        let newMission = app.buttons["新建主线"]
        XCTAssertTrue(newMission.waitForExistence(timeout: 10), "New-mission entry is missing")
        newMission.tap()
        XCTAssertTrue(app.navigationBars["新任务"].waitForExistence(timeout: 10), "Mission editor did not open")
        let editor = app.textViews.matching(NSPredicate(format: "label CONTAINS '任务内容'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Mission text editor did not appear")
        editor.tap()
        editor.typeText("小章验核任务" + String(UUID().uuidString.prefix(6)) + "\n验收：小章看得清")
        // Status picker: a menu button showing the current status, or a
        // segmented control. Tap the option either way.
        let passed = app.buttons["验收通过"]
        if !passed.exists {
            // Status lives behind the collapsed "状态与截止" row —
            // expand it first, then open the status menu.
            if app.buttons["mission-status-details"].exists {
                app.buttons["mission-status-details"].tap()
            } else {
                app.staticTexts["状态与截止"].tap()
            }
            let picker = app.buttons["状态, 进行中"]
            XCTAssertTrue(picker.waitForExistence(timeout: 10), "Mission status picker did not appear")
            picker.tap()
        }
        XCTAssertTrue(passed.waitForExistence(timeout: 10), "验收通过 option did not appear")
        passed.tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars["任务日志"].waitForExistence(timeout: 10), "Did not return to the task log after saving")
        let stamp = app.staticTexts.matching(NSPredicate(format: "label == '验收通过'")).firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 10), "Completed stamp did not appear on the finished mission")
        attachScreenshot(app, named: "stamp-mission")
    }

    /// Reads the "今日 X/16" count from the fitness card header badge
    /// (the start button shows the same number).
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

    /// Scroll until `element` sits fully above the floating tab bar.
    /// "Hittable" alone is not enough: a grid cell peeking out just
    /// above the bar reports hittable, but a tap at its centre lands on
    /// the bar's background (below the tab buttons) and never reaches
    /// the cell — both fitness-cell tests failed exactly this way in
    /// full runs while passing in isolation (2026-12-24).
    /// Bring a lazy grid cell into existence and fully above the tab
    /// bar. LazyVGrid does not materialize off-screen rows, so a bare
    /// waitForExistence can never succeed (Pro full run, 2026-12-24:
    /// the cell never appeared while the app sat on Today with the
    /// grid below the fold) — swipe first until the element exists,
    /// then keep swiping until its frame clears the bar.
    private func revealAboveTabBar(_ app: XCUIApplication, element: XCUIElement, timeout: TimeInterval = 20) {
        let deadline = Date().addingTimeInterval(timeout)
        while !element.exists && Date() < deadline {
            app.swipeUp()
        }
        scrollAboveTabBar(app, element: element)
    }

    private func scrollAboveTabBar(_ app: XCUIApplication, element: XCUIElement) {
        let tabBarTop = app.buttons["今日"].frame.minY
        for _ in 0..<15 where element.frame.maxY > tabBarTop {
            app.swipeUp()
        }
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

