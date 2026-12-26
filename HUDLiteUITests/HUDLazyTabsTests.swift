import XCTest

/// Lazy tab mounting (2026-12-26): a tab's view is built the first
/// time it is selected and then stays mounted — unvisited tabs cost
/// nothing, visited tabs keep their state across switches.
final class HUDLazyTabsTests: XCTestCase {
    func testToolsTabMountsLazilyAndStaysMounted() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.buttons["今日"].waitForExistence(timeout: 20), "Today tab did not appear")
        // Tools content is not mounted before the first visit.
        XCTAssertFalse(app.buttons["添加书目"].exists, "Tools tab content must not be mounted before first visit")
        app.buttons["工具"].tap()
        let addBook = app.buttons["添加书目"]
        XCTAssertTrue(addBook.waitForExistence(timeout: 10), "Tools tab content did not appear after first visit")
        // Switch away and back: the mounted tab keeps its state.
        app.buttons["今日"].tap()
        XCTAssertTrue(app.staticTexts["今日"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["工具"].tap()
        XCTAssertTrue(app.buttons["添加书目"].waitForExistence(timeout: 10), "Tools tab content did not survive a tab switch")
    }
}
