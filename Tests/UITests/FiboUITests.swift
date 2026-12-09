import XCTest

final class FiboUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testLibraryMemoryCaptureAndTodayNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        app.buttons["Add"].tap()
        app.buttons["Add memory"].tap()
        let title = "UI preference " + UUID().uuidString.prefix(6)
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(title)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("Prefer morning meetings")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        app.staticTexts[title].tap()
        XCTAssertTrue(app.staticTexts["Confirmed memory"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Add"].tap()
        app.buttons["Capture note or voice"].tap()
        let note = "UI capture " + UUID().uuidString.prefix(6)
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(note)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("Offline capture fixture " + UUID().uuidString)
        app.navigationBars.buttons["Save"].tap()
        let savedNote = app.staticTexts[note]
        for _ in 0..<8 where !savedNote.exists { app.swipeUp() }
        XCTAssertTrue(savedNote.waitForExistence(timeout: 10))
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["Strict Local · AI on this device"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    func testGoalTaskCompletionPersistsAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Library"].tap()
        app.buttons["Add"].tap()
        app.buttons["Add goal"].tap()
        let goal = "Sandbox goal " + UUID().uuidString.prefix(6)
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(goal)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[goal].waitForExistence(timeout: 5))
        app.staticTexts[goal].tap()
        app.buttons["Add next step"].tap()
        let task = "Sandbox task " + UUID().uuidString.prefix(6)
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(task)
        app.switches["Confirmed deadline"].switches.firstMatch.tap()
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[task].waitForExistence(timeout: 5))
        app.tabBars.buttons["Today"].tap()
        let complete = app.buttons["Complete \(task)"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        let progress = app.cells.containing(.staticText, identifier: goal).firstMatch.staticTexts[
            "1 of 1 steps complete"]
        for _ in 0..<4 where !progress.exists { app.swipeUp() }
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        for _ in 0..<4 where !progress.exists { app.swipeUp() }
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Complete \(task)"].exists)
    }

    func testPrivacyConfirmationAndBackupSafetyControls() {
        let app = XCUIApplication()
        app.launchArguments = ["-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        app.buttons["Settings"].tap()
        let local = app.switches["Strict Local mode"]
        XCTAssertTrue(local.waitForExistence(timeout: 5))
        XCTAssertEqual(local.value as? String, "1")
        local.switches.firstMatch.tap()
        XCTAssertTrue(app.alerts["Enable connected services?"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(local.value as? String, "1")
        let backup = app.buttons["Encrypted backup and restore"]
        for _ in 0..<8 where !backup.isHittable { app.swipeUp() }
        XCTAssertTrue(backup.waitForExistence(timeout: 5))
        backup.tap()
        XCTAssertTrue(app.navigationBars["Backup and restore"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Create encrypted backup"].isEnabled)
        let acknowledgement = app.switches["I saved my recovery key"]
        acknowledgement.switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["Create encrypted backup"].isEnabled)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.lifetime = .keepAlways
        add(attachment)
    }

}
