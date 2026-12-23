import XCTest

final class TrainingSessionScreenshotsTests: XCTestCase {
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

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
