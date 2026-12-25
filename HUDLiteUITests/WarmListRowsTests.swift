import XCTest

/// Warm list rows (step 5): task / inspiration / book rows render as
/// icon + bold name with inline gray meta + up to two gray description
/// lines, separated by a hairline, with no card box. Each test seeds
/// its row through the real UI, asserts the row's texts, and attaches
/// a screenshot for eyeballing (bold name, two description lines
/// unclipped, unbroken hairline, no squeeze or overflow).
final class WarmListRowsTests: XCTestCase {
    /// Short per-run suffix so a re-run never leaves two rows with
    /// the same title behind: duplicate titles make the row query
    /// ambiguous and scrollIntoReach can chase the wrong one.
    private func runSuffix() -> String {
        String(UUID().uuidString.prefix(4))
    }

    func testWarmTaskRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")
        app.buttons["工具"].tap()
        let history = app.buttons["任务日志"]
        XCTAssertTrue(history.waitForExistence(timeout: 10), "Task-log entry is missing from Tools")
        scrollAboveTabBar(history, app: app)
        history.tap()
        XCTAssertTrue(app.navigationBars["任务日志"].waitForExistence(timeout: 10),
                      "Task log did not open")
        let create = app.buttons["新建主线"]
        XCTAssertTrue(create.waitForExistence(timeout: 10), "New-mission row is missing")
        create.tap()
        XCTAssertTrue(app.navigationBars["新任务"].waitForExistence(timeout: 10),
                      "Mission editor did not open")
        let editor = app.textViews["任务内容，一次写完"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Mission editor text view did not appear")
        editor.tap()
        let missionTitle = "暖行验收主线 \(runSuffix())"
        editor.typeText("目标：\(missionTitle)\n下一步：核对双机型截图\n验收：三行都按新样式排\n复盘：首行加粗、描述两行、细线不断")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars["任务日志"].waitForExistence(timeout: 10),
                      "Mission editor did not dismiss after save")
        let title = app.staticTexts[missionTitle].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "New mission row did not appear")
        scrollIntoReach(title, app: app)
        XCTAssertTrue(app.staticTexts["进行中"].exists, "Status meta is missing from the task row")
        XCTAssertTrue(app.staticTexts["下一步：核对双机型截图"].exists,
                      "Next-step description is missing from the task row")
        XCTAssertTrue(app.staticTexts["复盘：首行加粗、描述两行、细线不断"].exists,
                      "Reflection description is missing from the task row")
        attachScreenshot(app, named: "warm-task-row")
    }

    func testWarmInspirationRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")
        app.buttons["灵感"].tap()
        let field = app.textFields["记一个灵感"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Inspiration input did not appear")
        field.tap()
        let ideaTitle = "暖行验收灵感 \(runSuffix())"
        field.typeText("\(ideaTitle)\n第二行灰描述写在这里\n第三行也是灰描述")
        app.buttons["保存灵感"].tap()
        let title = app.staticTexts[ideaTitle].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "New idea row did not appear")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '第二行灰描述写在这里'")).firstMatch.exists,
                      "Idea description is missing from the inspiration row")
        // The input keeps focus (and the keyboard) after saving.
        // Leaving the tab drops focus and the keyboard; one swipe up
        // then lifts the row's action line above the floating tab bar
        // for the screenshot.
        app.buttons["今日"].tap()
        app.buttons["灵感"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Idea row did not survive the tab switch")
        app.swipeUp()
        attachScreenshot(app, named: "warm-inspiration-row")
    }

    func testWarmBookRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 30),
                      "Today page did not appear")
        app.buttons["工具"].tap()
        let addBook = app.buttons["添加书目"]
        XCTAssertTrue(addBook.waitForExistence(timeout: 10), "Add-book button did not appear")
        scrollAboveTabBar(addBook, app: app)
        addBook.tap()
        XCTAssertTrue(app.navigationBars["添加书目"].waitForExistence(timeout: 10),
                      "Book editor did not open")
        let titleField = app.textFields["书名"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Book title field did not appear")
        titleField.tap()
        let bookTitle = "暖行验收书目 \(runSuffix())"
        titleField.typeText(bookTitle)
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS '待读'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "Book status picker did not appear")
        picker.tap()
        let readOption = app.buttons["已读"]
        XCTAssertTrue(readOption.waitForExistence(timeout: 10), "Status options did not open")
        readOption.tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["工具"].firstMatch.waitForExistence(timeout: 10),
                      "Did not return to Tools after saving the book")
        let title = app.staticTexts[bookTitle].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "New book row did not appear")
        scrollIntoReach(title, app: app)
        XCTAssertTrue(app.staticTexts["已读"].exists, "Status meta is missing from the book row")
        attachScreenshot(app, named: "warm-book-row")
    }

    /// Swipe until the element can be tapped. Mirrors the existing
    /// training-session tests; the down pass covers a row that was
    /// swiped past (e.g. a list that grew since the last run).
    private func scrollIntoReach(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable {
            app.swipeUp()
        }
        for _ in 0..<10 where !element.isHittable {
            app.swipeDown()
        }
        XCTAssertTrue(element.isHittable, "Row was not reachable after scrolling")
    }

    /// Scroll until the whole element sits above the floating tab bar:
    /// isHittable misreports here (the tab bar covers the centre, yet
    /// XCTest still calls it hittable, so the tap lands on the tab bar).
    /// Mirrors the existing book-picker test.
    private func scrollAboveTabBar(_ element: XCUIElement, app: XCUIApplication) {
        let toolsTab = app.buttons["工具"]
        for _ in 0..<10 where element.frame.maxY > toolsTab.frame.minY {
            app.swipeUp()
        }
        XCTAssertLessThanOrEqual(element.frame.maxY, toolsTab.frame.minY,
                                 "Element is still under the floating tab bar after scrolling")
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
