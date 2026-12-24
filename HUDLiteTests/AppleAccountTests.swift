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
            displayName: "张三",
            identityToken: "id-token",
            sessionToken: "sess",
            sessionExpiresAt: Date().addingTimeInterval(3600))
        XCTAssertTrue(AppleAccountStore.save(account))
        XCTAssertEqual(AppleAccountStore.load(), account)
        XCTAssertTrue(AppleAccountStore.delete())
        XCTAssertNil(AppleAccountStore.load())
    }

    // MARK: - 账号显示

    func testHasServerSession() {
        var account = AppleAccount(userID: "u")
        XCTAssertFalse(account.hasServerSession)
        account.sessionToken = "sess"
        XCTAssertFalse(account.hasServerSession, "没有过期时间就不算有效")
        account.sessionExpiresAt = Date().addingTimeInterval(3600)
        XCTAssertTrue(account.hasServerSession)
        account.sessionExpiresAt = Date().addingTimeInterval(-10)
        XCTAssertFalse(account.hasServerSession, "过期了就不算有效")
    }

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

    // MARK: - 服务端契约

    func testAuthRequestEncodesOnlyIdentityToken() throws {
        let data = try JSONEncoder().encode(AppleAuthRequest(identityToken: "tok"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(json?.keys.sorted(), ["identityToken"], "只发 identityToken，不多发")
        XCTAssertEqual(json?["identityToken"] as? String, "tok")
    }

    func testAuthResponseDecodesExpiresAt() throws {
        let json = #"{"sessionToken":"sess","expiresAt":"2026-12-26T05:00:00Z"}"#
        let response = try JSONDecoder().decode(AppleAuthResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.sessionToken, "sess")
        XCTAssertNotNil(response.sessionExpiry)
    }

    func testAuthResponseDecodesExpiresIn() throws {
        let json = #"{"sessionToken":"sess","expiresIn":604800}"#
        let response = try JSONDecoder().decode(AppleAuthResponse.self, from: Data(json.utf8))
        let expiry = try XCTUnwrap(response.sessionExpiry)
        XCTAssertGreaterThan(expiry, Date())
        XCTAssertLessThan(expiry.timeIntervalSinceNow, 604801)
    }

    func testErrorMappingByStatus() {
        XCTAssertEqual(AppleAuthError.from(httpStatus: 404), .serverNotReady)
        XCTAssertEqual(AppleAuthError.from(httpStatus: 401), .unauthorized)
        XCTAssertEqual(AppleAuthError.from(httpStatus: 403), .unauthorized)
        XCTAssertEqual(AppleAuthError.from(httpStatus: 500), .invalidResponse)
    }

    func testServerNotReadyMessage() {
        XCTAssertTrue(AppleAuthError.serverNotReady.localizedDescription.contains("还没接好"))
    }
}
