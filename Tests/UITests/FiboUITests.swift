import XCTest

final class FiboUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private static let acceptedPrivacyVersion = "2026-12-30"

    private func launchLocalApp(onboarded: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        var args = [
            "-isOnboarded", onboarded ? "YES" : "NO",
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
            "-selectedAIBackend", "local_mlx",
            "-localModelPath", "",
        ]
        if onboarded {
            args += [
                "-hasAcceptedPrivacyPolicy", "YES",
                "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            ]
        } else {
            args.append("--reset-privacy-consent")
        }
        app.launchArguments = args
        app.launch()
        return app
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    private func openTab(_ tab: String, in app: XCUIApplication) {
        let tabButton = app.tabBars.buttons[tab]
        XCTAssertTrue(tabButton.waitForExistence(timeout: 10))
        tabButton.tap()
    }

    private func attachScreen(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOnboardingCompletesIntoStrictLocalChat() {
        let app = launchLocalApp(onboarded: false)
        XCTAssertTrue(app.staticTexts["Privacy & Terms"].waitForExistence(timeout: 10))
        let nextButton = app.buttons["SetupGuideNextButton"]
        XCTAssertTrue(nextButton.exists)
        XCTAssertFalse(nextButton.isEnabled)
        let acceptToggle = app.switches["AcceptPrivacyPolicyToggle"].firstMatch
        reveal(acceptToggle, in: app)
        acceptToggle.tap()
        XCTAssertTrue(nextButton.isEnabled)
        nextButton.tap()
        XCTAssertTrue(app.staticTexts["Welcome to Fibo"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Choose Your Companion"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Choose Your AI"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Privacy & Sources"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Capture Your Life"].waitForExistence(timeout: 5))
        app.buttons["Next"].tap()
        XCTAssertTrue(app.staticTexts["Ask Anything"].waitForExistence(timeout: 5))
        app.buttons["Get Started"].tap()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["FiboChatHeader"].exists)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
        openTab("Today", in: app)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        let strictLocalSwitch = app.switches["Strict Local mode"]
        XCTAssertTrue(strictLocalSwitch.waitForExistence(timeout: 5))
        XCTAssertEqual(strictLocalSwitch.value as? String, "1")
        attachScreen(app, name: "Onboarding completed with Strict Local")
    }

    func testAppLockHidesLibraryUntilAuthentication() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "YES",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Your private Fibo"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.images["FiboCompanion"].isHittable)
        XCTAssertFalse(app.tabBars.buttons["Library"].isHittable)
        attachScreen(app, name: "Locked library privacy shield")
    }

    func testModelBrowserShowsCatalogAndRequiresInstalledModelForReadiness() {
        let app = launchLocalApp()
        openTab("Today", in: app)
        app.buttons["Set up an on-device model"].tap()
        XCTAssertTrue(app.navigationBars["On-Device Models"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Run generation readiness check"].isEnabled)
        XCTAssertTrue(app.staticTexts["Llama 3.2 1B"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Gemma 3 1B"].exists)
        XCTAssertTrue(app.staticTexts["Qwen 3 1.7B"].exists)
        let advanced = app.switches["Show advanced models"]
        advanced.switches.firstMatch.tap()
        XCTAssertEqual(advanced.value as? String, "1")
        app.buttons["Quality"].tap()
        XCTAssertTrue(app.staticTexts["Mistral 7B"].waitForExistence(timeout: 5))
        attachScreen(app, name: "Advanced model catalog")
        app.buttons["All"].tap()
        XCTAssertTrue(app.staticTexts["Llama 3.2 1B"].waitForExistence(timeout: 5))
    }

    func testTodayOmitsRedundantLibraryShortcut() {
        let app = launchLocalApp()
        openTab("Today", in: app)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Workflows and saved outputs"].exists)
        openTab("Library", in: app)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add"].exists)
    }

    func testMemoryValidationEditAndForgetConfirmation() {
        let app = launchLocalApp()
        openTab("Library", in: app)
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
        openTab("Library", in: app)
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testJournalCreateReadEditAndDelete() {
        let app = launchLocalApp()
        openTab("Library", in: app)
        app.buttons["Journal"].tap()
        XCTAssertTrue(app.navigationBars["Journal"].waitForExistence(timeout: 5))
        app.navigationBars["Journal"].buttons["New entry"].tap()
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
        openTab("Library", in: app)
        app.buttons["Journal"].tap()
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
        openTab("Library", in: app)
        app.buttons["Journal"].tap()
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testChatAttachmentMenuExcludesSettingsAndQuickCapture() {
        let app = launchLocalApp()
        app.buttons["Attach files"].tap()
        XCTAssertTrue(app.buttons["Choose files"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Photo Library"].exists)
        XCTAssertFalse(app.buttons["Online search"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        openTab("Library", in: app)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        app.buttons["Add"].tap()
        XCTAssertFalse(app.buttons["Capture note or voice"].exists)
        XCTAssertTrue(app.buttons["Add memory"].exists)
    }

    func testWorkflowSourceRequirementAndBlankTitleValidation() {
        let app = launchLocalApp()
        openTab("Library", in: app)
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
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
            "-selectedAIBackend", "local_mlx",
            "-localModelPath", "/missing-model-" + UUID().uuidString,
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model files need attention"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["AI not ready"].exists)
        app.buttons["Retry model check"].tap()
        XCTAssertTrue(app.staticTexts["Model files need attention"].exists)
        XCTAssertTrue(app.buttons["Send message"].isEnabled == false)
        attachScreen(app, name: "Specific missing-model message")
    }

    func testWebSearchRequiresExplicitPrivacyChoice() {
        let app = launchLocalApp()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Online search"].waitForExistence(timeout: 5))
        app.buttons["Online search"].tap()
        XCTAssertTrue(app.navigationBars["Online search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Strict Local blocks online search")
        ).firstMatch.exists)
        app.navigationBars["Online search"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
        XCTAssertTrue(app.images["FiboCompanion"].isHittable)
    }

    func testWebSearchKeylessReferenceAndLiveTavilyGate() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "NO",
            "-appLockEnabled", "NO",
            "-localModelPath", "",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Online search"].waitForExistence(timeout: 5))
        app.buttons["Online search"].tap()
        XCTAssertTrue(app.navigationBars["Online search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Strict Local blocks online search")
        ).firstMatch.exists)
        XCTAssertTrue(app.buttons["Save Tavily key"].exists)
        XCTAssertFalse(app.buttons["Save Tavily key"].isEnabled)
        attachScreen(app, name: "Online search settings sheet")
        app.navigationBars["Online search"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
    }

    func testChatHeaderStaysAboveDraftConversation() {
        let app = launchLocalApp()
        let companion = app.images["FiboCompanion"].firstMatch
        let content = app.scrollViews["ChatContent"].firstMatch
        XCTAssertTrue(companion.waitForExistence(timeout: 10))
        XCTAssertTrue(content.exists)
        let composer = app.textFields["Ask me anything..."]
        composer.tap()
        composer.typeText("What can you do?")
        app.buttons["Send message"].tap()
        let draft = app.buttons["ChatFollowUp-Draft a message"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        XCTAssertTrue(app.staticTexts["Sure — who’s it for, and what would you like to say?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Web sources"].exists)
        XCTAssertFalse(app.staticTexts["Suggested next steps"].exists)
        let header = app.staticTexts["FiboChatTitle"]
        XCTAssertTrue(header.exists)
        XCTAssertLessThanOrEqual(header.frame.maxY, content.frame.minY)
    }

    func testChatModelSetupGateAndAboutAttribution() {
        let app = launchLocalApp()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["AI Chat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Today"].exists)
        XCTAssertTrue(app.tabBars.buttons["Library"].exists)
        XCTAssertFalse(app.navigationBars.buttons["clock.arrow.circlepath"].exists)
        XCTAssertFalse(app.navigationBars.buttons["square.and.pencil"].exists)
        XCTAssertTrue(app.buttons["Attach files"].exists)
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["AI not ready"].exists)
        let field = app.textFields["Ask me anything..."]
        field.tap()
        field.typeText("Hi")
        XCTAssertTrue(app.buttons["Send message"].isEnabled)
        let activeField = app.textFields.firstMatch
        if let value = activeField.value as? String, value != "Ask me anything...", !value.isEmpty {
            activeField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        activeField.typeText("Summarize my recent notes about architecture")
        XCTAssertFalse(app.buttons["Send message"].isEnabled)
        attachScreen(app, name: "Chat model setup gate")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
        openTab("Today", in: app)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        let attribution = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Fibo by Senthil Sekar")
        ).firstMatch
        reveal(attribution, in: app)
        attachScreen(app, name: "About attribution")
    }

    func testColorPaletteSelectionPersistsAcrossLaunches() {
        let app = launchLocalApp()
        func openPalette() -> XCUIElement {
            openTab("Today", in: app)
            XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.switches["Strict Local mode"].waitForExistence(timeout: 5))
            let picker = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier == 'SettingsColorPalette' OR label == 'Color palette'")
            ).firstMatch
            reveal(picker, in: app)
            return picker
        }

        let picker = openPalette()
        picker.tap()
        app.buttons["Amber"].tap()
        XCTAssertEqual(picker.value as? String, "Amber")
        app.terminate()
        app.launch()

        let restoredPicker = openPalette()
        XCTAssertEqual(restoredPicker.value as? String, "Amber")
        restoredPicker.tap()
        app.buttons["Indigo"].tap()
        XCTAssertEqual(restoredPicker.value as? String, "Indigo")
    }

    func testGreetingOffersUsefulStartersWithoutAModel() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        field.tap()
        field.typeText("hi")
        let send = app.buttons["Send message"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["Hi! What would you like to work on?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Try asking"].exists)
        let capabilities = app.buttons["ChatFollowUp-What can Fibo do?"]
        XCTAssertTrue(capabilities.isHittable)
        capabilities.tap()
        XCTAssertTrue(app.staticTexts["What can you do?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "I can help you plan your day")).firstMatch.waitForExistence(timeout: 5))
        let reminderExample = app.buttons["ChatFollowUp-See a reminder example"]
        XCTAssertTrue(reminderExample.isHittable)
        reminderExample.tap()
        XCTAssertTrue(app.staticTexts["How do reminders work?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Tell me what to remind you about and when")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ChatFollowUp-Confirm"].exists)
    }

    func testWakeScheduleQuestionGetsDirectAnswerWithoutAModel() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        field.tap()
        field.typeText("What time will I wake up every day?")
        let send = app.buttons["Send message"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let response = app.staticTexts.containing(NSPredicate(
            format: "label BEGINSWITH %@", "I don’t see a recurring wake-up reminder in Fibo.")).firstMatch
        XCTAssertTrue(response.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Suggested next steps"].exists)
    }

    #if targetEnvironment(simulator)
    func testStopGenerationDiscardsFormattedPreviewAndRestoresComposer() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
            "-localModelPath", "",
            "--test-stop-generation",
        ]
        app.launch()
        let stop = app.buttons["Stop generating"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Partial test response"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Live preview"].exists)
        stop.tap()
        XCTAssertTrue(app.buttons["Send message"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Partial test response"].exists)
        XCTAssertTrue(app.textFields["Ask me anything..."].exists)
    }
    #endif

    func testGmailRecoveryDoesNotInventRetryChipWithoutModel() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        let question = "What is my last email?"
        field.tap()
        field.typeText(question)
        app.buttons["Send message"].tap()

        let recoveryPrefixes = ["Strict Local is on", "Connect Gmail", "Gmail needs", "I couldn't check Gmail", "I couldn’t reach Gmail"]
        let recovery = NSCompoundPredicate(orPredicateWithSubpredicates: recoveryPrefixes.map {
            NSPredicate(format: "label BEGINSWITH[c] %@", $0)
        })
        let failure = app.staticTexts.containing(recovery).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Suggested next steps"].exists)
    }

    func testChatComposerStaysAboveKeyboardAndTabsReturnAfterSending() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
        field.tap()
        field.typeText("22 + 37")
        let send = app.buttons["Send message"]
        XCTAssertTrue(send.isHittable)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 2)
        send.tap()
        let reply = app.staticTexts["59"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 5))
    }

    func testTabBarNavigationBetweenChatTodayAndLibrary() {
        let app = launchLocalApp()
        let todayTab = app.tabBars.buttons["Today"]
        XCTAssertTrue(todayTab.waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["AI Chat"].exists)
        XCTAssertTrue(app.tabBars.buttons["Library"].exists)
        XCTAssertTrue(app.buttons["Attach files"].exists)
        XCTAssertTrue(app.buttons["ChatThinkingToggle"].exists)

        todayTab.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(todayTab.isSelected)
        attachScreen(app, name: "Today keeps horizontal tab bar")

        let libraryTab = app.tabBars.buttons["Library"]
        libraryTab.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(libraryTab.exists)

        app.tabBars.buttons["AI Chat"].tap()
        XCTAssertTrue(app.buttons["Attach files"].waitForExistence(timeout: 5))
        XCTAssertTrue(todayTab.exists)
    }

    func testChatAnswersBasicArithmeticWithoutAModelOrSources() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        field.tap()
        field.typeText("what is 1 +2 ?")
        let send = app.buttons["Send message"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["View Sources"].exists)
        XCTAssertFalse(app.staticTexts["Suggested next steps"].exists)
    }

    func testChatRemembersEventNameThroughReminderConfirmation() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        let send = app.buttons["Send message"]

        func submit(_ message: String) {
            field.tap()
            field.typeText(message)
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }

        submit("Can I set a reminder for a specific event?")
        XCTAssertTrue(app.staticTexts["What should I remind you about?"].waitForExistence(timeout: 5))
        submit("Movie time")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(
            format: "label BEGINSWITH %@", "When should I remind you about Movie time?")).firstMatch.waitForExistence(timeout: 5))
        submit("Tomorrow at 7 PM")
        XCTAssertTrue(app.buttons["ChatFollowUp-Confirm"].waitForExistence(timeout: 5))
        app.buttons["ChatFollowUp-Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Cancelled. Nothing changed."].waitForExistence(timeout: 5))
    }

    func testChatHandlesWeekdayReminderPhrasingWithoutAModel() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        let send = app.buttons["Send message"]

        func submit(_ message: String) {
            field.tap()
            field.typeText(message)
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }

        let timeQuestions = app.staticTexts.containing(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "What time on", "gift cash"))
        submit("Remind me - gift cash before Thursday")
        XCTAssertTrue(timeQuestions.element(boundBy: 0).waitForExistence(timeout: 5))
        submit("I want you to remind me  on Wednesday about gift cash")
        XCTAssertTrue(timeQuestions.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Web sources"].exists)

        submit("3 PM")
        XCTAssertTrue(app.buttons["ChatFollowUp-Confirm"].waitForExistence(timeout: 5))
        app.buttons["ChatFollowUp-Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Cancelled. Nothing changed."].waitForExistence(timeout: 5))
    }

    func testChatReminderClarifiesTimeWithoutAModel() {
        let app = launchLocalApp()
        let field = app.textFields["Ask me anything..."]
        let send = app.buttons["Send message"]
        let title = "haircut \(UUID().uuidString.prefix(6))"
        XCTAssertTrue(app.staticTexts["AI not ready"].waitForExistence(timeout: 10))

        field.tap()
        field.typeText("Remind me tomorrow for a \(title)")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let timeQuestion = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@", "What time on", title)
        ).firstMatch
        XCTAssertTrue(timeQuestion.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Suggested next steps"].exists)

        let afternoon = app.buttons["ChatFollowUp-3 PM"]
        XCTAssertTrue(afternoon.waitForExistence(timeout: 5))
        afternoon.tap()
        XCTAssertTrue(app.staticTexts["3 PM"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Nothing has changed yet")).firstMatch.waitForExistence(timeout: 5))

        let cancel = app.buttons["ChatFollowUp-Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ChatFollowUp-Confirm"].exists)
        XCTAssertFalse(afternoon.exists)
        cancel.tap()
        XCTAssertTrue(app.staticTexts["Cancelled. Nothing changed."].waitForExistence(timeout: 5))
        XCTAssertFalse(cancel.exists)
    }

    func testProfileSkillCreateAndDelete() {
        let app = launchLocalApp()
        openTab("Library", in: app)
        app.buttons["Profile"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        app.navigationBars["Profile"].buttons["New profile item"].tap()
        XCTAssertFalse(app.navigationBars.buttons["Save"].isEnabled)
        let title = "Sandbox skill " + UUID().uuidString.prefix(6)
        let field = app.textFields.firstMatch
        field.tap()
        field.typeText(title)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        openTab("Library", in: app)
        app.buttons["Profile"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        app.staticTexts[title].tap()
        app.navigationBars["Skill"].buttons.element(boundBy: 1).tap()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[title].exists)
        app.terminate()
        app.launch()
        openTab("Library", in: app)
        app.buttons["Profile"].tap()
        XCTAssertFalse(app.staticTexts[title].exists)
    }

    func testConnectedSourcesRespectStrictLocal() {
        let app = launchLocalApp()
        openTab("Library", in: app)
        XCTAssertFalse(app.buttons["Google Drive"].exists)
        XCTAssertFalse(app.buttons["Email"].exists)
        app.tabBars.buttons["AI Chat"].tap()
        app.buttons["Settings"].tap()
        let drive = app.buttons["Google Drive"]
        reveal(drive, in: app)
        let driveStatus = drive.value as? String
        XCTAssertTrue(driveStatus == "Disconnected" || driveStatus == "Connected", "Unexpected Drive status: \(String(describing: driveStatus))")
        drive.tap()
        XCTAssertTrue(app.navigationBars["Google Drive"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Strict Local is on. Turn it off in Settings to search Google Drive."].waitForExistence(timeout: 5))
        if driveStatus == "Disconnected" {
            let connect = app.buttons["Connect to Google Drive"]
            reveal(connect, in: app)
            connect.tap()
            XCTAssertTrue(app.alerts["Error"].waitForExistence(timeout: 5))
            XCTAssertTrue(
                app.alerts.staticTexts.containing(
                    NSPredicate(format: "label CONTAINS %@", "Strict Local")
                ).firstMatch.exists)
            app.alerts.buttons["OK"].tap()
        }
        app.navigationBars["Google Drive"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testLibraryMemoryCaptureAndTodayNavigation() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
        ]
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 15))
        openTab("Library", in: app)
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
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    func testGoalTaskCompletionPersistsAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
        ]
        app.launch()
        XCTAssertTrue(app.images["FiboCompanion"].waitForExistence(timeout: 15))
        openTab("Library", in: app)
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
        openTab("Today", in: app)
        for _ in 0..<4 where !progress.exists { app.swipeUp() }
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Complete \(task)"].exists)
    }

    func testPrivacyConfirmationAndBackupSafetyControls() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-isOnboarded", "YES",
            "-hasAcceptedPrivacyPolicy", "YES",
            "-acceptedPrivacyPolicyVersion", Self.acceptedPrivacyVersion,
            "-strictLocalMode", "YES",
            "-appLockEnabled", "NO",
        ]
        app.launch()
        openTab("Today", in: app)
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

    func testDiagnosticsShowsBuildAndCrashStatus() {
        let app = launchLocalApp()
        app.buttons["Settings"].tap()
        let support = app.buttons["Support"]
        reveal(support, in: app)
        support.tap()
        let copyReport = app.buttons["Copy diagnostics report"]
        reveal(copyReport, in: app)
        XCTAssertTrue(app.staticTexts["Build"].exists)
        XCTAssertTrue(app.staticTexts["Confirmed crashes (MetricKit)"].exists)
        XCTAssertTrue(app.staticTexts["Memory headroom"].exists)
    }

    func testAdvancedInferenceSettingsControlsAndReset() {
        let app = launchLocalApp()
        app.buttons["Settings"].tap()
        let advancedLink = app.buttons["Advanced Inference"]
        reveal(advancedLink, in: app)
        advancedLink.tap()
        XCTAssertTrue(app.navigationBars["Advanced Inference"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Token window, 4096 (Default)"].exists || app.staticTexts["Token window"].exists)
        let numericValue: (XCUIElement) -> String = {
            ($0.value as? String ?? "").filter(\.isNumber)
        }
        XCTAssertEqual(numericValue(app.steppers["MaxInputStepper"]), "2048")
        let outputStepper = app.steppers["MaxOutputStepper"]
        XCTAssertEqual(numericValue(outputStepper), "1024")
        XCTAssertEqual(numericValue(app.steppers["TopKStepper"]), "40")
        XCTAssertTrue(app.sliders["Temperature"].exists)
        XCTAssertTrue(app.sliders["Top-P"].exists)

        outputStepper.buttons["MaxOutputStepper-Increment"].tap()
        XCTAssertEqual(numericValue(outputStepper), "1152")
        let reset = app.buttons["Reset to Daily Defaults"]
        reveal(reset, in: app)
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertEqual(numericValue(outputStepper), "1024")
        XCTAssertFalse(reset.isEnabled)
    }

    func testDisplayPreferencesPersistAndReset() {
        let app = launchLocalApp()
        let appearance = app.buttons["SettingsAppearance"]
        let size = app.buttons["SettingsTextSize"]
        func openPreferences(fromToday: Bool = false) {
            if fromToday {
                openTab("Today", in: app)
            }
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
            reveal(appearance, in: app)
            reveal(size, in: app)
        }
        func choose(_ option: String, in row: XCUIElement) {
            row.tap()
            let button = app.buttons[option].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            button.tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", option), object: row)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
        }
        openPreferences()
        let oldAppearance = appearance.value as? String ?? "System"
        let oldSize = size.value as? String ?? "System"
        choose("Light", in: appearance)
        choose("Small", in: size)
        let smallHeight = size.frame.height
        choose("Dark", in: appearance)
        choose("Extra extra large", in: size)
        XCTAssertGreaterThan(size.frame.height, smallHeight)
        attachScreen(app, name: "Dark appearance and larger text")
        app.terminate()
        app.launch()
        openPreferences(fromToday: true)
        XCTAssertEqual(appearance.value as? String, "Dark")
        XCTAssertEqual(size.value as? String, "Extra extra large")
        choose("System", in: size)
        choose("System", in: appearance)
        if oldSize != "System" { choose(oldSize, in: size) }
        if oldAppearance != "System" { choose(oldAppearance, in: appearance) }
    }

    func testAvatarStylePickerUpdatesSettingsAndLandingCompanion() {
        let app = launchLocalApp()
        let landingCompanion = app.images["FiboCompanion"]
        XCTAssertTrue(landingCompanion.waitForExistence(timeout: 5))

        openTab("Today", in: app)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["Strict Local mode"].waitForExistence(timeout: 5))
        let avatarRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'SettingsFiboAvatarRow' OR label CONTAINS 'Fibo Avatar'")
        ).firstMatch
        if !avatarRow.isHittable {
            for _ in 0..<8 where !avatarRow.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(avatarRow.isHittable, "Expected SettingsFiboAvatarRow in Settings:\n\(app.debugDescription)")
        avatarRow.tap()
        XCTAssertTrue(app.navigationBars["Fibo Avatar"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["AvatarStyleRow_loopSpirit"].exists)
        app.buttons["AvatarStyleRow_drift"].tap()

        let emberRow = app.buttons["AvatarStyleRow_ember"]
        reveal(emberRow, in: app)
        emberRow.tap()

        let listening = app.segmentedControls["AvatarMotionPicker"].buttons["Listening"]
        for _ in 0..<4 where !listening.isHittable { app.swipeDown() }
        XCTAssertTrue(listening.isHittable)
        listening.tap()
        XCTAssertTrue(app.staticTexts["Listening to your voice"].waitForExistence(timeout: 5))

        let backButton = app.navigationBars["Fibo Avatar"].buttons.element(boundBy: 0)
        XCTAssertTrue(backButton.waitForExistence(timeout: 5))
        backButton.tap()
        XCTAssertTrue(app.staticTexts["Ember"].waitForExistence(timeout: 5))
        let palette = app.descendants(matching: .any)["SettingsColorPalette"].firstMatch
        XCTAssertEqual(palette.value as? String, "Amber")

        if app.buttons["Done"].exists {
            app.buttons["Done"].tap()
        } else {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        let chatTab = app.tabBars.buttons["AI Chat"]
        chatTab.tap()
        XCTAssertTrue(app.buttons["Attach files"].waitForExistence(timeout: 5))
        XCTAssertTrue(landingCompanion.waitForExistence(timeout: 5))
    }

    func testSideChatDrawerCreatesSwitchesAndReturnsToMainChat() {
        let app = launchLocalApp()
        let sidebarButton = app.buttons["ChatSidebarButton"]
        XCTAssertTrue(sidebarButton.waitForExistence(timeout: 10))
        sidebarButton.tap()

        XCTAssertTrue(app.otherElements["SideChatDrawer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["MainChatDrawerRow"].exists)
        let topic = "Trip \(UUID().uuidString.prefix(5))"

        app.buttons["NewSideChatButton"].tap()
        let topicField = app.textFields["Topic (optional)"]
        XCTAssertTrue(topicField.waitForExistence(timeout: 5))
        topicField.tap()
        topicField.typeText(topic)
        app.buttons["Create"].tap()

        XCTAssertTrue(app.staticTexts[topic].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Back to Main chat"].exists)

        sidebarButton.tap()
        let topicRow = app.buttons["SideChatRow-\(topic)"]
        XCTAssertTrue(topicRow.waitForExistence(timeout: 5))

        app.buttons["MainChatDrawerRow"].tap()
        let returnedToMain = app.staticTexts["Your Personal AI"].waitForExistence(timeout: 5)
            || app.staticTexts["Fibo"].exists
        XCTAssertTrue(returnedToMain)
        XCTAssertFalse(app.buttons["Back to Main chat"].exists)

        // Clean up the created side chat via its menu and verify deletion.
        sidebarButton.tap()
        XCTAssertTrue(topicRow.waitForExistence(timeout: 5))
        app.buttons["Options for \(topic)"].tap()
        app.buttons["Delete"].tap()
        app.buttons["Delete \"\(topic)\""].tap()
        XCTAssertFalse(topicRow.waitForExistence(timeout: 3))
    }

    func testDailyBriefLifeTrackersAndActionHistoryScreens() {
        let app = launchLocalApp()
        openTab("Today", in: app)
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Daily Brief"].waitForExistence(timeout: 5))
        attachScreen(app, name: "Today Daily Brief card")

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))

        let trackers = app.buttons["LibraryLifeTrackersRow"]
        XCTAssertTrue(trackers.waitForExistence(timeout: 5))
        trackers.tap()
        XCTAssertTrue(app.navigationBars["Life Trackers"].waitForExistence(timeout: 5))
        attachScreen(app, name: "Life Trackers screen")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let history = app.buttons["LibraryActionHistoryRow"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        XCTAssertTrue(app.navigationBars["Action History"].waitForExistence(timeout: 5))
        attachScreen(app, name: "Action History screen")
    }

}
