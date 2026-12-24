import XCTest

/// Today / signals / feed fixes (Codex review round 2): P1-4 Tools panels,
/// P1-11 state-note editor, P1-15 view-all sheet.
final class TodaySignalsUITests: XCTestCase {

    // MARK: - P1-4: Tools rows are designed panels, not bare buttons

    func testToolsPanels() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let tools = app.buttons["工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        tools.tap()
        for label in ["生存指南", "今日锦囊", "训练打卡"] {
            let button = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10),
                          "\(label) panel is missing from Tools")
            for _ in 0..<10 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, "\(label) panel is not reachable")
        }
        // 新手任务：未完成时显示“新手任务”，完成后显示“查看新手规划”。
        let starter = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '新手任务' OR label CONTAINS '查看新手规划'"))
            .firstMatch
        XCTAssertTrue(starter.waitForExistence(timeout: 10),
                      "Starter panel is missing from Tools")
    }
}
