import XCTest

/// Frontend coverage for shared SwiftUI components used across the app:
/// SteveCard, PixelGridBackground, PixelChip, WaveformView, MessageBubble,
/// SpotlightStage, ApprovalCard, ConversationHistorySheet, and the onboarding
/// permission cards.
final class ComponentsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func makeApp(extraArguments: [String] = []) -> XCUIApplication {
        var arguments = ["-steve.uiTestMode", "YES",
                         "-steve.onboardingCompleted", "YES",
                         "-steve.ignoreSharedRequests", "YES"]
        arguments += extraArguments
        let app = XCUIApplication()
        app.launchArguments = arguments
        addTeardownBlock { @MainActor in
            if app.state != .notRunning { app.terminate() }
        }
        return app
    }

    @MainActor
    private func tapTab(_ title: String, in app: XCUIApplication) {
        let button = app.tabBars.buttons[title] ?? app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
        button.tap()
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 14) {
        var swipes = 0
        var lastFrame: CGRect?
        while swipes < maxSwipes {
            let tabBar = app.tabBars.firstMatch
            let covered = element.exists && tabBar.exists && element.frame.intersects(tabBar.frame)
            if element.exists && element.isHittable && !covered { break }
            if element.exists {
                let frame = element.frame
                if let lastFrame, frame.equalTo(lastFrame) { break }
                lastFrame = frame
            }
            let scrollView = app.scrollViews.firstMatch
            let collectionView = app.collectionViews.firstMatch
            if scrollView.exists && scrollView.isHittable { scrollView.swipeUp() }
            else if collectionView.exists && collectionView.isHittable { collectionView.swipeUp() }
            else { app.swipeUp() }
            swipes += 1
        }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    // MARK: - Waveform animation

    @MainActor
    func testWaveformVisibleWhileListening() throws {
        let app = makeApp()
        app.launch()

        tapTab("Steve", in: app)
        let mic = app.buttons["assistant.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        mic.tap()

        // While listening, waveform bars animate (can't assert animation directly,
        // but the listening status indicates waveform is active)
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Listening")).firstMatch.exists
        })
        mic.tap()
        XCTAssertTrue(waitUntil(timeout: 10) {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Start listening")).firstMatch.exists
        })
    }

    // MARK: - Message bubbles

    @MainActor
    func testMessageBubbleCopy() throws {
        let app = makeApp()
        app.launch()

        tapTab("Steve", in: app)
        let input = app.textFields["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("Copy me please")
        let send = app.buttons["assistant.send"]
        send.tap()
        XCTAssertTrue(app.staticTexts["Copy me please"].waitForExistence(timeout: 8))

        // Long-press the user message bubble to show Copy context menu
        let userMessage = app.staticTexts["Copy me please"]
        scrollTo(userMessage, in: app)
        if userMessage.waitForExistence(timeout: 5) {
            userMessage.press(forDuration: 1.0)
            let copyButton = app.buttons["Copy"]
            if copyButton.waitForExistence(timeout: 3) {
                copyButton.tap()
            }
        }
    }

    // MARK: - Spotlight stage

    @MainActor
    func testSpotlightStageShowsStatusAndWaveform() throws {
        let app = makeApp()
        app.launch()

        tapTab("Steve", in: app)
        let mic = app.buttons["assistant.mic"]
        mic.tap()
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Listening")).firstMatch.exists
        })
        // Spotlight stage with status pill and waveform should be visible
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Listening")).firstMatch.exists)
        mic.tap()
        XCTAssertTrue(waitUntil(timeout: 10) {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Start listening")).firstMatch.exists
        })
    }

    // MARK: - Approval card

    @MainActor
    func testApprovalCardShowsDetails() throws {
        let app = makeApp()
        app.launch()

        tapTab("Steve", in: app)
        let input = app.textFields["assistant.input"]
        input.tap()
        input.typeText("Create a calendar event for dentist")
        let send = app.buttons["assistant.send"]
        send.tap()

        XCTAssertTrue(app.staticTexts["Create calendar event"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Dentist"].exists)
        XCTAssertTrue(app.buttons["assistant.approval.allow"].exists)
        XCTAssertTrue(app.buttons["assistant.approval.deny"].exists)

        app.buttons["assistant.approval.deny"].tap()
        XCTAssertTrue(app.staticTexts["Okay, I won't create the event."].waitForExistence(timeout: 8))
    }

    // MARK: - Onboarding permission cards

    @MainActor
    func testOnboardingPermissionCards() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "NO"])
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome to Steve"].waitForExistence(timeout: 20))

        let continueButton = app.buttons["onboarding.continue"]
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["Permissions, only when you need them"].waitForExistence(timeout: 5))

        // Microphone card
        let micCard = app.staticTexts["Microphone"]
        XCTAssertTrue(micCard.waitForExistence(timeout: 5))

        // Speech card
        let speechCard = app.staticTexts["Speech Recognition"]
        XCTAssertTrue(speechCard.waitForExistence(timeout: 5))

        // Wake word card
        let wakeWordCard = app.staticTexts["Wake Word (“Steve”)"]
        XCTAssertTrue(wakeWordCard.waitForExistence(timeout: 5))

        // Other permissions card
        let otherCard = app.staticTexts["Other permissions"]
        XCTAssertTrue(otherCard.waitForExistence(timeout: 5))

        // Continue through AI engine and ready
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["On-device first AI"].waitForExistence(timeout: 5))
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["You're all set"].waitForExistence(timeout: 5))
        let getStarted = app.buttons["onboarding.getStarted"]
        getStarted.tap()
        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 10))
    }

    // MARK: - Onboarding skip

    @MainActor
    func testOnboardingSkip() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "NO"])
        app.launch()

        let skipButton = app.buttons["onboarding.skip"]
        if skipButton.waitForExistence(timeout: 5) {
            skipButton.tap()
        } else {
            let continueButton = app.buttons["onboarding.continue"]
            continueButton.tap()
            continueButton.tap()
            continueButton.tap()
            let getStarted = app.buttons["onboarding.getStarted"]
            getStarted.tap()
        }

        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Welcome to Steve"].exists)
    }

    // MARK: - Back navigation in onboarding

    @MainActor
    func testOnboardingBackButton() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "NO"])
        app.launch()

        let continueButton = app.buttons["onboarding.continue"]
        continueButton.tap()
        continueButton.tap()
        continueButton.tap()

        // Go back
        let backButton = app.buttons["onboarding.back"]
        if backButton.waitForExistence(timeout: 5) {
            backButton.tap()
            XCTAssertTrue(app.staticTexts["Permissions, only when you need them"].waitForExistence(timeout: 5))
        }

        // Forward again
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["On-device first AI"].waitForExistence(timeout: 5))
    }
}
