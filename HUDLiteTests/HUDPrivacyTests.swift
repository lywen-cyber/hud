import XCTest
@testable import HUDLite

/// 隐私三件套的单元测试：同意状态、处理方表、权限三列表、
/// 记忆删除的请求拼法、记忆类型文案。
final class HUDPrivacyTests: XCTestCase {

    override func setUp() {
        super.setUp()
        PrivacyConsent.reset()
    }

    override func tearDown() {
        PrivacyConsent.reset()
        super.tearDown()
    }

    func testConsentRoundTrip() {
        XCTAssertFalse(PrivacyConsent.isGranted, "Fresh state must not be consented")
        PrivacyConsent.grant()
        XCTAssertTrue(PrivacyConsent.isGranted, "Grant must stick")
        PrivacyConsent.reset()
        XCTAssertFalse(PrivacyConsent.isGranted, "Reset must clear consent")
    }

    func testProcessorsTableMatchesPlan() {
        let processors = PrivacyProcessor.all
        XCTAssertEqual(processors.count, 4, "Plan lists four processors")
        for processor in processors {
            XCTAssertFalse(processor.name.isEmpty)
            XCTAssertFalse(processor.purpose.isEmpty)
            XCTAssertFalse(processor.receives.isEmpty)
            XCTAssertFalse(processor.location.isEmpty)
        }
        XCTAssertTrue(processors.contains { $0.name.contains("DeepSeek") })
        XCTAssertTrue(processors.contains { $0.name.contains("AssemblyAI") })
        XCTAssertTrue(processors.contains { $0.name.contains("Cloudflare") })
        XCTAssertTrue(processors.contains { $0.name.contains("Apple") })
        XCTAssertTrue(processors.first { $0.name.contains("DeepSeek") }?.location.contains("中国") == true,
                      "DeepSeek row must say where the model runs")
    }

    func testPermissionsTableMatchesPlan() {
        let permissions = PrivacyPermission.all
        XCTAssertEqual(permissions.count, 8, "Plan lists eight permissions")
        for permission in permissions {
            XCTAssertFalse(permission.title.isEmpty)
            XCTAssertFalse(permission.used.isEmpty, "\(permission.title): 用到什么 is empty")
            XCTAssertFalse(permission.leavesPhone.isEmpty, "\(permission.title): 什么离开手机 is empty")
            XCTAssertFalse(permission.purpose.isEmpty, "\(permission.title): 用来干什么 is empty")
        }
        XCTAssertTrue(permissions.contains { $0.title.contains("健康") })
        XCTAssertTrue(permissions.contains { $0.title.contains("日历") })
        XCTAssertTrue(permissions.contains { $0.title.contains("钱包") })
        XCTAssertTrue(permissions.first { $0.title.contains("钱包") }?.leavesPhone.contains("只存本机") == true,
                      "Wallet must stay on-device")
        XCTAssertTrue(permissions.first { $0.title.contains("定位") }?.leavesPhone.contains("什么都不发") == true,
                      "Location is not used yet")
    }

    func testMemoryDeleteURL() {
        let base = URL(string: "https://worker.example.com")!
        XCTAssertEqual(MemoryDelete.url(base: base, id: "abc-123").absoluteString,
                       "https://worker.example.com/v1/memory/abc-123")
        // An id with a space must stay inside the memory path segment.
        XCTAssertTrue(MemoryDelete.url(base: base, id: "a b").absoluteString
            .contains("v1/memory/a%20b"),
                      "Path components must be percent-encoded")
    }

    func testMemoryKindLabels() {
        XCTAssertEqual(MemoryKindLabel.label(for: "fact"), "事实")
        XCTAssertEqual(MemoryKindLabel.label(for: "lesson"), "教训")
        XCTAssertEqual(MemoryKindLabel.label(for: "rule"), "规矩")
        XCTAssertEqual(MemoryKindLabel.label(for: "something-else"), "事实")
    }

    func testMemoryDateDisplay() {
        // 模拟器的地区/时区不固定，只断言：合法日期被格式化了
        // （不再是原串），非法日期原样返回。
        let formatted = MemoryView.displayDate("2026-12-25T05:00:00.000Z")
        XCTAssertTrue(formatted.contains("2026"), "Formatted date must keep the year: \(formatted)")
        XCTAssertFalse(formatted.contains("T"), "Formatted date must not be the raw ISO string: \(formatted)")
        XCTAssertEqual(MemoryView.displayDate("not-a-date"), "not-a-date")
    }
}
