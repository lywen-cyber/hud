import XCTest

/// Apple 登录入口：AI 与同步页顶上有“账号”卡，没登录时写明
/// 登录是可选的。注意：这里不点 Apple 登录按钮（会弹出系统
/// 账号页），只验入口和文案在。
final class AppleAccountUITests: XCTestCase {

    func testAccountCardShowsInSyncPage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        let tools = app.buttons["工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 30), "工具 tab 不见了")
        tools.tap()
        let sync = app.buttons["AI 与同步"]
        XCTAssertTrue(sync.waitForExistence(timeout: 20), "AI 与同步入口不见了")
        for _ in 0..<10 where !sync.isHittable { app.swipeUp() }
        sync.tap()
        XCTAssertTrue(app.navigationBars["AI 与同步"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["账号"].waitForExistence(timeout: 10), "账号卡不见了")
        XCTAssertTrue(
            app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS '不登录也能正常用'")
            ).firstMatch.waitForExistence(timeout: 10),
            "没写明登录是可选的")
    }
}
