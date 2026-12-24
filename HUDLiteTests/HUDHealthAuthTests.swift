import HealthKit
import XCTest
@testable import HUDLite

/// Health authorization status text: a partial grant must not read as
/// fully connected, and the denied types must be named so the user can
/// fix them in Settings.
final class HUDHealthAuthTests: XCTestCase {

    func testAllNotDeterminedReadsUnconnected() {
        XCTAssertEqual(
            HealthSignals.describe([
                (name: "睡眠", state: .notDetermined),
                (name: "步数", state: .notDetermined),
                (name: "运动", state: .notDetermined),
            ]),
            "未连接")
    }

    func testAllAuthorizedReadsConnected() {
        XCTAssertEqual(
            HealthSignals.describe([
                (name: "睡眠", state: .sharingAuthorized),
                (name: "步数", state: .sharingAuthorized),
                (name: "运动", state: .sharingAuthorized),
            ]),
            "已连接")
    }

    func testAllDeniedReadsRejected() {
        XCTAssertEqual(
            HealthSignals.describe([
                (name: "睡眠", state: .sharingDenied),
                (name: "步数", state: .sharingDenied),
                (name: "运动", state: .sharingDenied),
            ]),
            "已拒绝，去系统设置里打开")
    }

    func testPartialGrantNamesDeniedTypes() {
        XCTAssertEqual(
            HealthSignals.describe([
                (name: "睡眠", state: .sharingDenied),
                (name: "步数", state: .sharingAuthorized),
                (name: "运动", state: .sharingDenied),
            ]),
            "部分连接：睡眠、运动未授权")
    }

    func testEmptyReadsUnconnected() {
        XCTAssertEqual(HealthSignals.describe([]), "未连接")
    }
}
