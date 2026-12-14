import XCTest

final class FiboUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launchLocalApp(onboarded: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", onboarded ? "YES" : "NO", "-strictLocalMode", "YES", "-appLockEnabled",
            "NO", "-localModelPath", "",
        ]
        app.launch()
        return app
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    private func attachScreen(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOnboardingCompletesIntoStrictLocalChat() {
        let app = launchLocalApp(onboarded: false)
        XCTAssertTrue(app.staticTexts["Welcome to Fibo"].waitForExistence(timeout: 10))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Capture Your Life"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Ask Anything"].waitForExistence(timeout: 5))
        app.buttons["Get Started"].tap()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["FiboChatHeader"].exists)
        XCTAssertTrue(app.tabBars.buttons["AI Chat"].isSelected)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Strict Local · AI on this device"].exists)
        attachScreen(app, name: "Onboarding completed with Strict Local")
    }

    func testAppLockHidesLibraryUntilAuthentication() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "YES",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your private Fibo"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.images["FiboCompanion"].isHittable)
        XCTAssertFalse(app.tabBars.buttons["Library"].isHittable)
        attachScreen(app, name: "Locked library privacy shield")
    }

    func testModelBrowserShowsCatalogAndRequiresInstalledModelForReadiness() {
        let app = launchLocalApp()
        app.tabBars.buttons["Today"].tap()
        app.buttons["Set up an on-device model"].tap()
        XCTAssertTrue(app.navigationBars["On-Device Models"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Run generation readiness check"].isEnabled)
        let advanced = app.switches["Show advanced models"]
        advanced.switches.firstMatch.tap()
        XCTAssertEqual(advanced.value as? String, "1")
        app.buttons["Quality"].tap()
        attachScreen(app, name: "Advanced model catalog")
        app.buttons["All"].tap()
        XCTAssertTrue(app.staticTexts["Llama 3.2 1B"].waitForExistence(timeout: 5))
    }

    func testTodayWorkflowShortcutOpensLibrary() {
        let app = launchLocalApp()
        app.tabBars.buttons["Today"].tap()
        let shortcut = app.buttons["Workflows and saved outputs"]
        reveal(shortcut, in: app)
        shortcut.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add"].exists)
    }

    func testMemoryValidationEditAndForgetConfirmation() {
        let app = launchLocalApp()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Add"].tap()
        app.buttons["Add memory"].tap()
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        let title = "Review memory " + UUID().uuidString.prefix(6)
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(title)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("Original preference")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        app.staticTexts[title].tap()
        app.buttons["Edit"].tap()
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText(" updated")
        let editedContent = app.textViews.firstMatch.value as? String ?? ""
        XCTAssertTrue(editedContent.contains("updated"))
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[editedContent].waitForExistence(timeout: 5))
        app.buttons["Forget memory"].tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[title].exists)
        app.terminate()
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testJournalCreateReadEditAndDelete() {
        let app = launchLocalApp()
        app.tabBars.buttons["Journal"].tap()
        app.navigationBars["Journal"].buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["New Entry"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        let title = "Sandbox journal " + UUID().uuidString.prefix(6)
        app.textFields["Entry Title"].tap()
        app.textFields["Entry Title"].typeText(title)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("Offline journal regression fixture")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        app.tabBars.buttons["Journal"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        app.staticTexts[title].tap()
        XCTAssertTrue(app.navigationBars["Entry"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Offline journal regression fixture"].exists)
        app.navigationBars["Entry"].buttons.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Entry"].waitForExistence(timeout: 5))
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText(" updated")
        let editedContent = app.textViews.firstMatch.value as? String ?? ""
        XCTAssertTrue(editedContent.contains("updated"))
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[editedContent].waitForExistence(timeout: 5))
        attachScreen(app, name: "Edited journal entry")
        app.navigationBars["Entry"].buttons.element(boundBy: 1).tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.alerts["Delete Entry"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts[title].exists)
        app.navigationBars["Entry"].buttons.element(boundBy: 1).tap()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Journal"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[title].exists)
        app.terminate()
        app.launch()
        app.tabBars.buttons["Journal"].tap()
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testCaptureReadAndDeleteLocalDocument() {
        let app = launchLocalApp()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Add"].tap()
        app.buttons["Capture note or voice"].tap()
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        let title = "Disposable note " + UUID().uuidString.prefix(6)
        let content = "Protected local source " + UUID().uuidString
        app.textFields["Title"].tap()
        app.textFields["Title"].typeText(title)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText(content)
        app.navigationBars.buttons["Save"].tap()
        let note = app.staticTexts[title]
        reveal(note, in: app)
        note.tap()
        app.buttons["Read original text"].tap()
        XCTAssertTrue(app.staticTexts[content].waitForExistence(timeout: 5))
        app.navigationBars["Source"].buttons.element(boundBy: 0).tap()
        let delete = app.buttons["Delete local copy"]
        reveal(delete, in: app)
        delete.tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testWorkflowSourceRequirementAndBlankTitleValidation() {
        let app = launchLocalApp()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Add"].tap()
        app.buttons["Run a workflow"].tap()
        XCTAssertTrue(app.navigationBars["Review workflow"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Generate saved output"].isEnabled)
        app.buttons["Choose sources (0/8)"].tap()
        XCTAssertTrue(app.navigationBars["Sources (0/8)"].waitForExistence(timeout: 5))
        app.navigationBars["Sources (0/8)"].buttons["Done"].tap()
        let title = app.textFields["Output title"]
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(
            String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Journal review".count))
        title.typeText("   ")
        XCTAssertEqual(title.value as? String, "   ")
        let save = app.buttons["Save as reusable workflow"]
        for _ in 0..<8 where !save.exists { app.swipeUp() }
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled, "Whitespace-only workflow titles must not be saved")
        app.navigationBars.buttons["Done"].tap()
    }

    func testMissingSelectedModelShowsSpecificFailureAndRetry() {
        let app = XCUIApplication()
        app.launchArguments = ["-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO", "-localModelPath", "/missing-model-" + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model files need attention"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["AI not ready"].exists)
        app.buttons["Retry model check"].tap()
        XCTAssertTrue(app.staticTexts["Model files need attention"].exists)
        XCTAssertTrue(app.buttons["arrow.up.circle.fill"].isEnabled == false)
        attachScreen(app, name: "Specific missing-model message")
    }

    func testWebSearchRequiresExplicitPrivacyChoice() {
        let app = launchLocalApp()
        app.buttons["Attach files"].tap()
        XCTAssertTrue(app.buttons["Online search"].waitForExistence(timeout: 5))
        app.buttons["Online search"].tap()
        XCTAssertTrue(app.navigationBars["Online search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Privacy settings"].exists)
        XCTAssertFalse(app.textFields["Search query"].exists)
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.images["FiboCompanion"].isHittable)
    }

    func testWebSearchKeylessReferenceAndLiveTavilyGate() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES", "-strictLocalMode", "NO", "-appLockEnabled", "NO", "-localModelPath", "",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Attach files"].waitForExistence(timeout: 10))
        app.buttons["Attach files"].tap()
        XCTAssertTrue(app.buttons["Online search"].waitForExistence(timeout: 5))
        app.buttons["Online search"].tap()
        XCTAssertTrue(app.navigationBars["Online search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Privacy settings"].exists)
        XCTAssertFalse(app.textFields["Search query"].exists)
        XCTAssertTrue(app.buttons["Save Tavily key"].exists)
        XCTAssertFalse(app.buttons["Save Tavily key"].isEnabled)
        attachScreen(app, name: "Online search settings sheet")
        app.navigationBars.buttons["Done"].tap()
    }

    func testChatHeaderFloatsOverScrollingContent() {
        let app = launchLocalApp()
        let companion = app.images["FiboCompanion"].firstMatch
        let content = app.scrollViews["ChatContent"].firstMatch
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertTrue(companion.isHittable)
        XCTAssertFalse(app.otherElements["FiboChatHeader"].exists)
        XCTAssertFalse(app.staticTexts["FiboChatTitle"].exists)
        XCTAssertTrue(content.exists)
        content.swipeUp()
        XCTAssertFalse(app.otherElements["FiboChatHeader"].exists)
        attachScreen(app, name: "Animated Fibo companion on empty landing screen")
    }

    func testChatModelSetupGateAndAboutAttribution() {
        let app = launchLocalApp()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.tabBars.buttons.element(boundBy: 0).label, "AI Chat")
        XCTAssertEqual(app.tabBars.staticTexts.count, 0, "Tab bar should show icons only")
        XCTAssertFalse(app.navigationBars.buttons["clock.arrow.circlepath"].exists)
        XCTAssertFalse(app.navigationBars.buttons["square.and.pencil"].exists)
        XCTAssertTrue(app.buttons["Attach files"].exists)
        app.tabBars.buttons["AI Chat"].tap()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["FiboChatTitle"].exists)
        XCTAssertTrue(app.staticTexts["AI not ready"].exists)
        let field = app.textFields["Ask me anything..."]
        field.tap()
        field.typeText("Hi")
        XCTAssertFalse(app.buttons["arrow.up.circle.fill"].isEnabled)
        attachScreen(app, name: "Chat model setup gate")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["AI Chat"].isSelected)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        let attribution = app.staticTexts["Fibo by Senthil Sekar"]
        reveal(attribution, in: app)
        attachScreen(app, name: "About attribution")
    }

    func testProfileSkillCreateAndDelete() {
        let app = launchLocalApp()
        app.tabBars.buttons["Profile"].tap()
        app.navigationBars["Profile"].buttons.element(boundBy: 1).tap()
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        let title = "Sandbox skill " + UUID().uuidString.prefix(6)
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText(title)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        app.tabBars.buttons["Profile"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        app.staticTexts[title].tap()
        app.navigationBars["Skill"].buttons.element(boundBy: 1).tap()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[title].exists)
        app.terminate()
        app.launch()
        app.tabBars.buttons["Profile"].tap()
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testConnectedSourcesRespectStrictLocal() {
        let app = launchLocalApp()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Google Drive"].tap()
        XCTAssertTrue(app.navigationBars["Google Drive"].waitForExistence(timeout: 5))
        let connect = app.buttons["Connect to Google Drive"]
        reveal(connect, in: app)
        connect.tap()
        XCTAssertTrue(app.alerts["Error"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.alerts.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", "Strict Local")
            ).firstMatch.exists)
        app.alerts.buttons["OK"].tap()
        app.navigationBars["Google Drive"].buttons.element(boundBy: 0).tap()
        app.buttons["Email"].tap()
        XCTAssertTrue(app.navigationBars["Emails"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Email Account Connected"].exists)
        attachScreen(app, name: "Disconnected email source in Strict Local")
    }

    func testLibraryMemoryCaptureAndTodayNavigation() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO",
        ]
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 15))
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
        XCTAssertTrue(
            app.staticTexts["Strict Local · AI on this device"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    func testGoalTaskCompletionPersistsAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO",
        ]
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 15))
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
        app.tabBars.buttons["Today"].tap()
        for _ in 0..<4 where !progress.exists { app.swipeUp() }
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Complete \(task)"].exists)
    }

    func testPrivacyConfirmationAndBackupSafetyControls() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES", "-strictLocalMode", "YES", "-appLockEnabled", "NO",
        ]
        app.launch()
        app.tabBars.buttons["Today"].tap()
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
