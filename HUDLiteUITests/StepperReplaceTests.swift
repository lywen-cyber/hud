import XCTest

/// Stepper replacement (2026-12-25): no system Stepper or
/// ExpeditionStepper may remain — the day window uses hour wheels,
/// everything else uses the ScrubCapsule (no -/+ buttons).
final class StepperReplaceTests: XCTestCase {
    func testAppearanceShowsHourWheelsAndNoSteppers() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.buttons["工具"].waitForExistence(timeout: 20))
        app.buttons["工具"].tap()
        let appearance = app.buttons["外观"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        appearance.tap()
        XCTAssertTrue(app.navigationBars["外观"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.pickers.count, 2, "Day window should have exactly two hour wheels")
        XCTAssertEqual(app.steppers.count, 0, "No system Stepper may remain on the Appearance page")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "appearance-hour-wheels"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTrainingCheckinShowsScrubCapsulesAndNoSteppers() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-disable-test-timers")
        app.launch()
        XCTAssertTrue(app.buttons["工具"].waitForExistence(timeout: 20))
        app.buttons["工具"].tap()
        let checkin = app.buttons["训练打卡"]
        XCTAssertTrue(checkin.waitForExistence(timeout: 10))
        checkin.tap()
        XCTAssertTrue(app.staticTexts["深蹲"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.steppers.count, 0, "No system Stepper may remain in the check-in editor")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "checkin-scrub-capsules"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
