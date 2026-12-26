import XCTest
@testable import HUDLite

final class AppleAccountTests: XCTestCase {

    override func tearDown() {
        AppleAccountStore.delete()
        super.tearDown()
    }

    // MARK: - Keychain 存取

    func testStoreRoundTrip() {
        let account = AppleAccount(
            userID: "user-123",
            email: "abc@privaterelay.appleid.com",
            displayName: "张三")
        XCTAssertTrue(AppleAccountStore.save(account))
        XCTAssertEqual(AppleAccountStore.load(), account)
        XCTAssertTrue(AppleAccountStore.delete())
        XCTAssertNil(AppleAccountStore.load())
    }

    // MARK: - 账号显示

    func testDisplayLabelFallbacks() {
        XCTAssertEqual(AppleAccount(userID: "u").displayLabel, "已用 Apple 登录")
        XCTAssertEqual(AppleAccount(userID: "u", email: "a@b.c").displayLabel, "a@b.c")
        XCTAssertEqual(
            AppleAccount(userID: "u", email: "a@b.c", displayName: "张三").displayLabel, "张三")
    }

    func testRelayEmailDetection() {
        XCTAssertTrue(AppleAccount(userID: "u", email: "x@privaterelay.appleid.com").isRelayEmail)
        XCTAssertFalse(AppleAccount(userID: "u", email: "x@example.com").isRelayEmail)
        XCTAssertFalse(AppleAccount(userID: "u").isRelayEmail)
    }

    // MARK: - 本机账号：不存任何服务端凭证

    func testAccountHasNoServerCredentialFields() throws {
        // 旧版 state.json 里如果还留着 sessionToken/identityToken
        // 字段，解码时直接忽略，不影响新版账号。
        let json = #"{"userID":"u","email":"a@b.c","sessionToken":"sess","identityToken":"tok"}"#
        let account = try JSONDecoder().decode(AppleAccount.self, from: Data(json.utf8))
        XCTAssertEqual(account.userID, "u")
        XCTAssertEqual(account.email, "a@b.c")
    }
}
