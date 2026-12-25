import XCTest
@testable import HUDLite

/// Auto device-token provisioning (build 26).
/// - A device id is a stable UUID kept in the Keychain.
/// - When a token is already stored, ensureProvisioned is a no-op
///   (no network, token untouched).
/// - The live end-to-end (fresh install -> chat 200) is verified
///   manually on a spare simulator, not here: it needs the deployed
///   Worker and would leave a real device token behind.
@MainActor
final class DeviceProvisioningTests: XCTestCase {

    private var previousToken = ""
    private var previousAutoFlag = false

    override func setUp() {
        super.setUp()
        previousToken = ChatWorkerCredential.read()
        previousAutoFlag = ChatWorkerConfig.isAutoProvisioned
        DeviceProvisioning.resetForTests()
    }

    override func tearDown() {
        _ = ChatWorkerCredential.save(previousToken)
        ChatWorkerConfig.setAutoProvisioned(previousAutoFlag)
        DeviceIdentity.resetForTests()
        DeviceProvisioning.resetForTests()
        super.tearDown()
    }

    func testDeviceIdIsStableUUID() {
        let first = DeviceIdentity.id()
        let second = DeviceIdentity.id()
        XCTAssertEqual(first, second)
        XCTAssertTrue(DeviceIdentity.isUUID(first))
        XCTAssertEqual(first.count, 36)
    }

    func testEnsureProvisionedIsNoopWhenTokenExists() async {
        XCTAssertTrue(ChatWorkerCredential.save("test-token-noop-123"))
        // A hand-typed token clears the auto-provisioned flag (same as
        // ChatWorkerConfig.save). The app's launch-time auto-provisioning
        // may have set it, so establish the manual-token state explicitly
        // instead of assuming it starts false.
        ChatWorkerConfig.setAutoProvisioned(false)
        let ok = await DeviceProvisioning.ensureProvisioned()
        XCTAssertTrue(ok)
        XCTAssertEqual(ChatWorkerCredential.read(), "test-token-noop-123")
        XCTAssertFalse(ChatWorkerConfig.isAutoProvisioned)
    }

    func testAutoProvisionedFlagRoundTrips() {
        ChatWorkerConfig.setAutoProvisioned(true)
        XCTAssertTrue(ChatWorkerConfig.isAutoProvisioned)
        ChatWorkerConfig.setAutoProvisioned(false)
        XCTAssertFalse(ChatWorkerConfig.isAutoProvisioned)
    }
}
