import XCTest

/// 隐私三件套的 UI 测试：工具页 → 隐私页 → “Ou 了解的我”，
/// 以及首次发消息前弹处理方清单。
/// 跑在全新的 Privacy 模拟器上：没连后端，所以记忆页显示
/// “还没有 Worker 地址或访问令牌”，不依赖真后端。
final class PrivacyTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func openTools() {
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        let tools = app.buttons["工具"]
        // 全新模拟器首次启动很慢（已知白屏几分钟），等久一点；
        // 出现了就立刻继续，不会拖时间。
        XCTAssertTrue(tools.waitForExistence(timeout: 120), "Tools tab did not appear")
        tools.tap()
    }

    /// 把元素滚到真正可点的位置：先往上滑，滑过了就往下滑回来。
    /// 只判断 exists 不够——在屏外的元素 exists 是真、点上去会打空。
    private func scrollIntoView(_ element: XCUIElement, upSwipes: Int = 8, downSwipes: Int = 4) {
        var attempts = 0
        while !element.isHittable && attempts < upSwipes {
            app.swipeUp()
            attempts += 1
        }
        attempts = 0
        while !element.isHittable && attempts < downSwipes {
            app.swipeDown()
            attempts += 1
        }
    }

    private func openPrivacyPage() {
        openTools()
        // 隐私在工具页最下面，滑上去再点。
        let privacy = app.buttons["隐私与数据"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 10), "Privacy entry did not appear")
        scrollIntoView(privacy)
        XCTAssertTrue(privacy.isHittable, "Privacy entry never became hittable")
        privacy.tap()
        // 偶发：点下去了但 sheet 没弹出来（列表刚滑完还在动），再点一次。
        if !app.staticTexts["谁会收到你的信息"].waitForExistence(timeout: 5),
           privacy.isHittable {
            privacy.tap()
        }
        XCTAssertTrue(app.staticTexts["谁会收到你的信息"].waitForExistence(timeout: 30),
                      "Privacy page did not appear")
    }

    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        // 元素消失是一次性条件：NSPredicate expectation 等到它不存在
        // 就立刻返回，不用固定间隔轮询。
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [gone], timeout: timeout) == .completed
    }

    private func scrollToMemoryLink() {
        // NavigationLink 在无障碍树里不一定是 button，按文案查最稳；
        // 它在隐私页最下面，滑上去再点。
        scrollIntoView(app.staticTexts["Ou 了解的我"])
        XCTAssertTrue(app.staticTexts["Ou 了解的我"].waitForExistence(timeout: 10),
                      "Memory link is missing")
    }

    func testPrivacyPageShowsPermissionsAndProcessors() {
        openPrivacyPage()
        XCTAssertTrue(app.staticTexts["健康（只读）"].exists, "Health permission row is missing")
        XCTAssertTrue(app.staticTexts["钱包"].exists, "Wallet permission row is missing")
        XCTAssertTrue(app.staticTexts["DeepSeek（经 Cloudflare Worker / OpenRouter）"].exists,
                      "DeepSeek processor row is missing")
        scrollToMemoryLink()
    }

    func testMemoryPageOpensFromPrivacy() {
        openPrivacyPage()
        scrollToMemoryLink()
        app.staticTexts["Ou 了解的我"].tap()
        // 记忆页打开后显示哪种状态取决于后端：云端列表是空的就显示
        // “AI 还没记下什么”，没连后端就显示未配置。后端挂了（比如
        // Cloudflare 免费账号每天 KV 列清单限额用完、OpenRouter 没钱了）
        // 会显示报错卡片加“重试”——页本身是打开了的，也算通过。
        // 三种状态任一出现即算页已打开：block predicate 在任一
        // 元素出现时立刻完成，不用固定间隔轮询。
        let empty = app.staticTexts["AI 还没记下什么"]
        let notConfigured = app.staticTexts["还没有 Worker 地址或访问令牌"]
        let retry = app.buttons["重试"]
        let shownExpectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(block: { _, _ in
                empty.exists || notConfigured.exists || retry.exists
            }),
            object: app)
        let shown = XCTWaiter.wait(for: [shownExpectation], timeout: 60) == .completed
        XCTAssertTrue(shown, "Memory page showed no state")
    }

    func testFirstMessageShowsConsent() {
        // 只有这个测试要清同意状态：清掉再发，才能看到同意页；
        // 放 setUp 里会把同意状态清掉、害得后面跑的对话测试也被拦住。
        app.launchArguments = ["-privacy-reset-consent"]
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        let dialogue = app.buttons["对话"].exists
            ? app.buttons["对话"] : app.buttons["对话，有未读信号"]
        XCTAssertTrue(dialogue.waitForExistence(timeout: 120), "Dialogue tab did not appear")
        dialogue.tap()
        let input = app.textFields["chat-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Chat input did not appear")
        input.tap()
        input.typeText("你好")
        // 冷启动时键盘可能还没跟上：没打进去就再点一次重打。
        if !((input.value as? String ?? "").contains("你好")) {
            input.tap()
            input.typeText("你好")
        }
        XCTAssertTrue((input.value as? String ?? "").contains("你好"),
                      "Typed text did not land in the input")
        app.buttons["发送"].tap()
        XCTAssertTrue(app.staticTexts["发消息之前，先看一眼"].waitForExistence(timeout: 30),
                      "Consent sheet did not appear before the first message")
        XCTAssertTrue(app.staticTexts["DeepSeek（经 Cloudflare Worker / OpenRouter）"].exists,
                      "Consent sheet must list the processors")
        app.buttons["privacy-consent-agree"].tap()
        XCTAssertTrue(waitForGone(app.staticTexts["发消息之前，先看一眼"]),
                      "Consent sheet did not dismiss after agreeing")
    }
}
