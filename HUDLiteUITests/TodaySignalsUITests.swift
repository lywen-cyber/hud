import XCTest

/// Today / signals fixes (Codex review round 2): P1-4 Tools panels,
/// P1-11 state-note editor, P1-15 view-all sheet.
final class TodaySignalsUITests: XCTestCase {

    // MARK: - P1-4: Tools rows are designed panels, not bare buttons

    func testToolsPanels() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        let tools = app.buttons["工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        tools.tap()
        for label in ["生存指南", "今日锦囊", "训练打卡"] {
            let button = app.buttons[label]
            XCTAssertTrue(button.waitForExistence(timeout: 10),
                          "\(label) panel is missing from Tools")
            for _ in 0..<10 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, "\(label) panel is not reachable")
        }
        // 新手任务：未完成时显示“新手任务”，完成后显示“查看新手规划”。
        XCTAssertTrue(app.buttons["新手任务"].exists || app.buttons["查看新手规划"].exists,
                      "Starter panel is missing from Tools")
    }

    // MARK: - P1-11: state note is visible and editable in CheckEditor

    func testCheckEditorNoteField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30))
        let openEditor = {
            // The state editor lives in Tools ("角色" section):
            // "开始自评" on a fresh day, "更新" once a check exists.
            let tools = app.buttons["工具"]
            XCTAssertTrue(tools.waitForExistence(timeout: 20))
            tools.tap()
            let button = app.buttons["开始自评"].exists
                ? app.buttons["开始自评"] : app.buttons["更新"]
            for _ in 0..<10 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.waitForExistence(timeout: 10),
                          "State editor entry is missing from Today")
            button.tap()
            XCTAssertTrue(app.navigationBars["角色状态"].waitForExistence(timeout: 10))
        }
        openEditor()
        let note = app.textViews["状态记录"]
        XCTAssertTrue(note.waitForExistence(timeout: 10),
                      "State note field is missing from CheckEditor")
        note.tap()
        note.typeText("今天状态一般，先做小事")
        app.buttons["保存"].tap()
        // Reopen: the note must still be there (same DailyCheck.note).
        openEditor()
        let reopened = app.textViews["状态记录"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        let value = reopened.value as? String ?? ""
        XCTAssertTrue(value.contains("今天状态一般，先做小事"),
                      "Saved state note did not survive reopen: \(value)")
        app.buttons["取消"].tap()
    }

    // MARK: - P1-15: the inbox no longer shows a dead feed section

    func testInboxHasNoFeedSection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        // Exact labels only: predicate snapshots crash this simulator's
        // runner (duplicate UIAccessibilityLoaderWebShared class).
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20))
        dialogue.tap()
        // Wait for the chat to settle before querying the tray button.
        XCTAssertTrue(app.textFields["chat-input"].waitForExistence(timeout: 10))
        let tray = app.buttons["信号"].exists
            ? app.buttons["信号"] : app.buttons["信号，有未读"]
        XCTAssertTrue(tray.waitForExistence(timeout: 10),
                      "Inbox tray button is missing from chat")
        tray.tap()
        XCTAssertTrue(app.navigationBars["信号"].waitForExistence(timeout: 10))
        // The feed was never fed by any source, so the inbox must not
        // show its card, its empty state, or its view-all entry.
        XCTAssertFalse(app.staticTexts["资讯"].exists,
                       "Dead feed card is still in the inbox")
        XCTAssertFalse(app.staticTexts["暂无资讯"].exists,
                       "Dead feed empty state is still in the inbox")
        XCTAssertFalse(app.buttons["查看全部信号与资讯"].exists,
                       "Dead feed view-all entry is still in the inbox")
    }
}
