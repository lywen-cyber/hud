import XCTest

/// Auto device-token provisioning (build 26): a fresh install must
/// obtain its own Worker token with no manual entry, and chat must
/// work with it. Run after erasing the simulator so the Keychain is
/// empty. The live Worker is required (device token + real AI reply).
final class DeviceProvisioningUITests: XCTestCase {

    private func launch(_ app: XCUIApplication) {
        // Privacy consent up front so the first send never shows the
        // consent sheet over the reply.
        app.launchArguments = ["-privacy-consent-granted"]
        app.launch()
    }

    private func openChat(_ app: XCUIApplication) -> XCUIElement {
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 20), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        return input
    }

    /// Fresh install: the AI Connection page flips to auto-configured
    /// with no token typed in.
    func testFreshInstallAutoProvisions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        launch(app)
        let tools = app.buttons["工具"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20), "Tools tab did not appear")
        tools.tap()
        // The 工具 tab is a tools list; AI 与同步 (MuseView) opens as
        // a sheet from the top-bar sparkles button.
        let muse = app.buttons["AI 与同步"]
        XCTAssertTrue(muse.waitForExistence(timeout: 20), "AI 与同步 did not appear")
        muse.tap()
        let settingsLink = app.buttons["聊天连接设置"]
        XCTAssertTrue(settingsLink.waitForExistence(timeout: 20), "聊天连接设置 did not appear")
        settingsLink.tap()
        XCTAssertTrue(
            app.staticTexts["已自动配置 Worker 连接"].waitForExistence(timeout: 30),
            "Settings never showed auto-configured; provisioning did not land")
    }

    /// Fresh install: chat works with the auto-provisioned token.
    /// Live token proof: 查信号 hits GET /v1/signals with the device
    /// token. Live chat proof: a real message hits POST /v1/chat. The
    /// reply text is the model's own words, so wait for the waiting
    /// indicator to clear instead of matching the reply.
    func testFreshInstallCanChat() {
        continueAfterFailure = false
        let app = XCUIApplication()
        launch(app)
        let input = openChat(app)
        input.tap()
        input.typeText("查信号\n")
        XCTAssertTrue(app.staticTexts["信号概览"].waitForExistence(timeout: 30),
                      "信号概览 did not appear; the device token may not work")
        input.tap()
        input.typeText("你好\n")
        let waiting = app.staticTexts["AI 正在回复…"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 15),
                      "Waiting indicator did not appear after sending")
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: waiting)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 90), .completed,
                       "Live AI reply did not land within 90s")
        XCTAssertFalse(
            app.staticTexts["AI 暂时无法回复，请检查 Worker 是否已部署、网络是否可用。"].exists,
            "Chat failed with the failed error")
        XCTAssertFalse(
            app.staticTexts["Worker 拒绝了访问令牌，请检查地址和令牌是否与部署时一致。"].exists,
            "Chat failed with the unauthorized error")
        XCTAssertTrue(input.isHittable, "Chat input is not hittable after the reply")
        input.tap()
        input.typeText("还能聊吗")
        let value = input.value as? String ?? ""
        XCTAssertTrue(value.contains("还能聊吗"),
                      "Typed text did not land in the input after the reply")
    }
}
