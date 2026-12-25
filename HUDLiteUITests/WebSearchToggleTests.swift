import XCTest

/// Regression tests for the web-search toggle (2026-12-25): the chat
/// searches the web through the Worker plugin by default, and the
/// switch lives in Settings ("AI 连接" page), NOT on the chat page —
/// the user said a switch on every chat is stupid. The switch is
/// persisted on-device (UserDefaults) and defaults to on.
final class WebSearchToggleTests: XCTestCase {

    private func launch(_ app: XCUIApplication) {
        app.launchArguments = ["-privacy-consent-granted"]
        app.launch()
    }

    private func openSettings(_ app: XCUIApplication) -> XCUIElement {
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        // The chat page itself must not carry the toggle.
        XCTAssertFalse(app.switches["web-search-toggle"].exists,
                       "Web search toggle must not appear on the chat page")
        let connect = app.buttons["连接"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "Connection button did not appear")
        connect.tap()
        let toggle = app.switches["web-search-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Web search toggle did not appear in Settings")
        return toggle
    }

    private func switchValue(_ toggle: XCUIElement) -> String {
        toggle.value as? String ?? ""
    }

    private func setToggle(_ toggle: XCUIElement, to value: String, app: XCUIApplication) {
        if switchValue(toggle) != value {
            if !toggle.isHittable { app.swipeUp() }
            toggle.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(switchValue(toggle), value, "Toggle did not flip")
        }
    }

    func testTogglePersistsAcrossRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        launch(app)
        var toggle = openSettings(app)
        if !toggle.isHittable { app.swipeUp() }
        // Normalize to on, then flip off and check it sticks.
        setToggle(toggle, to: "1", app: app)
        setToggle(toggle, to: "0", app: app)
        app.terminate()
        launch(app)
        toggle = openSettings(app)
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(switchValue(toggle), "0", "Toggle did not remember off across relaunch")
        // Restore the default (on) so the next run starts from on.
        setToggle(toggle, to: "1", app: app)
        app.terminate()
        launch(app)
        toggle = openSettings(app)
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(switchValue(toggle), "1", "Toggle did not remember on across relaunch")
    }
}
