import XCTest

/// Editor-lightening check: a fresh mission opens with only its content
/// visible. Status ("状态") and deadline ("设截止日") live behind a
/// collapsed "状态与截止" row and appear only after tapping it.
final class MissionEditorLightTests: XCTestCase {
    func testNewMissionHidesStatusAndDeadlineUntilExpanded() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()

        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")

        // Open a new mission from the task log: unlike the Today
        // next-action card (which opens the existing mission when one
        // is unfinished), this always creates a fresh mission, so the
        // test does not depend on leftover state.
        app.buttons["工具"].tap()
        let history = app.buttons["任务日志"]
        XCTAssertTrue(history.waitForExistence(timeout: 10),
                      "Task log entry is missing from Tools")
        let toolsTab = app.buttons["工具"]
        for _ in 0..<10 where history.frame.maxY > toolsTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(history.frame.maxY, toolsTab.frame.minY,
                                 "Task log entry was not reachable after ten swipes")
        history.tap()
        XCTAssertTrue(app.navigationBars["任务日志"].waitForExistence(timeout: 10),
                      "Task log did not open")
        let newMission = app.buttons["新建主线"]
        XCTAssertTrue(newMission.waitForExistence(timeout: 10),
                      "New-mission entry is missing")
        newMission.tap()

        XCTAssertTrue(app.navigationBars["新任务"].waitForExistence(timeout: 10),
                      "New mission editor did not open")

        // Collapsed by default: the status picker and the deadline
        // toggle must not be in the tree, only the folded row.
        XCTAssertTrue(app.staticTexts["状态与截止"].waitForExistence(timeout: 10),
                      "Folded status row is missing")
        XCTAssertTrue(app.staticTexts["进行中 · 可选，不填也能保存"].exists,
                      "Folded row should say the section is optional")
        XCTAssertFalse(app.switches["设截止日"].exists,
                       "设截止日 must be folded away on entry")
        XCTAssertFalse(app.buttons["状态, 进行中"].exists,
                       "状态 picker must be folded away on entry")

        attachScreenshot(app, named: "editor-collapsed")

        // The content editor is right there: write and the save button
        // becomes available without ever touching status or deadline.
        let content = app.textViews["任务内容，一次写完"]
        XCTAssertTrue(content.waitForExistence(timeout: 10), "Task content editor is missing")
        content.tap()
        content.typeText("目标：跑通一次主线编辑")
        XCTAssertTrue(app.buttons["保存"].waitForExistence(timeout: 10),
                      "Save button is missing")

        // Expand: status and deadline appear, unchanged.
        expandStatusDetails(app)
        XCTAssertTrue(app.switches["设截止日"].waitForExistence(timeout: 10),
                      "设截止日 did not appear after expanding")
        XCTAssertTrue(app.buttons["状态, 进行中"].waitForExistence(timeout: 10),
                      "状态 picker did not appear after expanding")
        attachScreenshot(app, named: "editor-expanded")
    }

    private func expandStatusDetails(_ app: XCUIApplication) {
        if app.buttons["mission-status-details"].exists {
            app.buttons["mission-status-details"].tap()
            return
        }
        app.staticTexts["状态与截止"].tap()
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
