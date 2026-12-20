import XCTest

/// End-to-end UI tests that drive the real app: complete onboarding, switch
/// tabs, and tap the main controls on Assistant, Customize, and Settings.
final class SteveUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Onboarding

    @MainActor
    func testOnboardingCompletesAndPersists() throws {
        // Argument-domain override forces onboarding to show on every run.
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "NO"])
        app.launch()

        XCTAssertTrue(app.staticTexts["Welcome to Steve"].waitForExistence(timeout: 20), "Onboarding sheet did not appear")
        XCTAssertTrue(app.staticTexts["Hi, I'm Steve."].exists)

        // Step 1 → Step 2.
        tap(app.buttons["onboarding.continue"], in: app, name: "Continue")
        XCTAssertTrue(app.staticTexts["Permissions, only when you need them"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons["onboarding.allowMicrophone"].exists || app.staticTexts["Allowed"].exists,
            "Microphone permission row should show Allow or Allowed"
        )
        XCTAssertTrue(
            app.buttons["onboarding.allowSpeech"].exists || app.staticTexts["Allowed"].exists,
            "Speech permission row should show Allow or Allowed"
        )

        // Back to welcome, then forward again.
        tap(app.buttons["onboarding.back"], in: app, name: "Back")
        XCTAssertTrue(app.staticTexts["Hi, I'm Steve."].waitForExistence(timeout: 5))
        tap(app.buttons["onboarding.continue"], in: app, name: "Continue")
        XCTAssertTrue(app.staticTexts["Permissions, only when you need them"].waitForExistence(timeout: 5))
        tap(app.buttons["onboarding.continue"], in: app, name: "Continue")

        // Step 3: AI engine.
        XCTAssertTrue(app.staticTexts["On-device first AI"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["onboarding.localModelStatus"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons["onboarding.downloadModel"].exists
                || app.staticTexts["Local MLX models are not supported in the iOS Simulator."].exists
                || app.staticTexts["Ready on this device"].exists,
            "Local model card should offer download, explain simulator support, or show the ready test model"
        )
        tap(app.buttons["onboarding.refreshStatus"], in: app, name: "Refresh Status")
        tap(app.buttons["onboarding.continue"], in: app, name: "Continue")

        // Step 4: ready → finish.
        XCTAssertTrue(app.staticTexts["You're all set"].waitForExistence(timeout: 5))
        tap(app.buttons["onboarding.getStarted"], in: app, name: "Get Started")

        // Onboarding dismisses into the Assistant tab.
        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["assistant.avatarPreview"].exists)
        XCTAssertTrue(tabButton("Customize", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Welcome to Steve"].exists)

        // Relaunch without the onboarding override: onboarding must stay completed.
        app.terminate()
        let relaunched = makeApp()
        relaunched.launch()
        XCTAssertTrue(tabButton("Customize", in: relaunched).waitForExistence(timeout: 20))
        XCTAssertTrue(relaunched.buttons["assistant.mic"].waitForExistence(timeout: 10))
        XCTAssertFalse(relaunched.staticTexts["Welcome to Steve"].exists)
        XCTAssertFalse(relaunched.buttons["onboarding.getStarted"].exists)
    }

    // MARK: - Tabs and main controls

    @MainActor
    func testTabsAndMainButtonsRespond() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"])
        app.launch()

        // Assistant idle stage and mic button.
        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["assistant.avatarPreview"].exists)

        let mic = app.buttons["assistant.mic"]
        mic.tap()
        XCTAssertTrue(
            waitForButton("assistant.mic", label: "Stop listening", in: app, timeout: 5),
            "Simulated microphone did not enter the listening state"
        )
        mic.tap()
        XCTAssertTrue(
            waitForButton("assistant.mic", label: "Start listening", in: app, timeout: 10),
            "Mic button did not return to the idle state after listening"
        )

        // Customize tab: preset, voice buttons, accessory toggle.
        tapTab("Customize", in: app)
        let preset = app.buttons["customize.preset.midnightHalo"]
        XCTAssertTrue(preset.waitForExistence(timeout: 8))
        preset.tap()

        let testVoice = app.buttons["customize.testVoice"]
        XCTAssertTrue(testVoice.exists)
        testVoice.tap()

        // Midnight Halo removes the turtleneck; toggling it changes the switch and restores it.
        let turtleneck = app.switches["customize.accessory.turtleneck"]
        scrollTo(turtleneck, in: app)
        XCTAssertTrue(turtleneck.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(turtleneck), "0", "Midnight Halo preset should remove the turtleneck")
        toggleSwitch(turtleneck, in: app)
        XCTAssertEqual(switchValue(turtleneck), "1")
        toggleSwitch(turtleneck, in: app)
        XCTAssertEqual(switchValue(turtleneck), "0")

        let previewVoice = app.buttons["customize.previewVoice"]
        scrollTo(previewVoice, in: app)
        tap(previewVoice, in: app, name: "Preview Voice")

        // Settings tab: refresh, save cloud settings, plugin toggle, save endpoint.
        tapTab("Settings", in: app)
        let refresh = app.buttons["settings.refreshStatus"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 8))
        refresh.tap()

        let saveCloud = app.buttons["settings.saveCloud"]
        scrollTo(saveCloud, in: app)
        tap(saveCloud, in: app, name: "Save Cloud Settings")
        XCTAssertTrue(app.staticTexts["Cloud settings saved."].waitForExistence(timeout: 5))

        let weatherSwitch = app.switches["settings.plugin.weather"]
        scrollTo(weatherSwitch, in: app)
        XCTAssertTrue(weatherSwitch.waitForExistence(timeout: 5))
        let initialWeather = switchValue(weatherSwitch)
        toggleSwitch(weatherSwitch, in: app)
        XCTAssertNotEqual(switchValue(weatherSwitch), initialWeather)
        toggleSwitch(weatherSwitch, in: app)
        XCTAssertEqual(switchValue(weatherSwitch), initialWeather)

        let saveEndpoint = app.buttons["settings.saveEndpoint"]
        scrollTo(saveEndpoint, in: app)
        tap(saveEndpoint, in: app, name: "Save Endpoint")
        XCTAssertTrue(app.staticTexts["Search endpoint saved."].waitForExistence(timeout: 5))

        // Back to Assistant: type and send a message.
        tapTab("Steve", in: app)
        let input = app.textFields["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("Hello Steve")
        let send = app.buttons["assistant.send"]
        XCTAssertTrue(send.isEnabled, "Send button should be enabled after typing")
        send.tap()
        XCTAssertTrue(app.staticTexts["Hello Steve"].waitForExistence(timeout: 8), "Sent message should appear in the transcript")
        XCTAssertTrue(
            app.staticTexts["Hello from Steve."].waitForExistence(timeout: 8),
            "Local test responder answer missing after saving settings"
        )
    }

    // MARK: - Local test responder and TTS

    @MainActor
    func testSimulatorLocalStubRespondsAndSpeaks() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"])
        app.launch()

        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 20), "Assistant did not become ready")
        let input = app.textFields["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Assistant input is missing")
        input.tap()
        input.typeText("What is the weather?")
        let send = app.buttons["assistant.send"]
        XCTAssertTrue(send.isEnabled, "Send button should be enabled after typing")
        send.tap()

        // The deterministic test responder answers locally and hands the answer to TTS.
        let stopSpeaking = app.buttons["Stop speaking"]
        XCTAssertTrue(stopSpeaking.waitForExistence(timeout: 8), "TTS did not start after the local test response")
        XCTAssertTrue(app.staticTexts["What is the weather?"].waitForExistence(timeout: 5), "User message missing from transcript")
        XCTAssertTrue(
            app.staticTexts["Steve local test answer: the weather looks clear."].waitForExistence(timeout: 5),
            "Local test responder answer missing from transcript"
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["weather.appleAttribution"].waitForExistence(timeout: 5),
            "Apple Weather attribution should be visible in the transcript"
        )

        // The Stop speaking button disappears only when playback finishes and the flow returns to idle.
        XCTAssertTrue(waitUntil(timeout: 15) { !stopSpeaking.exists }, "TTS did not finish in time")
        XCTAssertTrue(app.buttons["assistant.send"].waitForExistence(timeout: 8), "Assistant did not return to idle after TTS")
        XCTAssertFalse(app.staticTexts["I didn't catch that. Please try again."].exists)

        // Clear history removes the transcript after a short confirmation.
        let clearButton = app.buttons["assistant.clearHistory"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 5), "Clear history button is missing")
        XCTAssertTrue(clearButton.isEnabled, "Clear history button should be enabled with messages")
        clearButton.tap()
        let confirmClear = app.alerts.buttons["Clear History"]
        XCTAssertTrue(confirmClear.waitForExistence(timeout: 5), "Clear history confirmation did not appear")
        confirmClear.tap()
        XCTAssertTrue(app.staticTexts["Hi, I'm Steve."].waitForExistence(timeout: 5), "Empty state did not return after clearing history")
        XCTAssertFalse(app.staticTexts["What is the weather?"].exists, "User message remained after clearing history")
        XCTAssertFalse(
            app.staticTexts["Steve local test answer: the weather looks clear."].exists,
            "Assistant answer remained after clearing history"
        )
        XCTAssertFalse(clearButton.isEnabled, "Clear history should be disabled when there is nothing to clear")

        app.terminate()
    }

    // MARK: - Share Sheet

    @MainActor
    func testSharedTextLinkAndImageAreProcessedAfterOpening() throws {
        let fixtures: [(fixture: String, expectedMessage: String)] = [
            ("text", "Shared note from Safari: buy two tickets for Friday"),
            ("link", "https://example.com/steve-shared-link"),
            ("image", "[Image] Summarize this image."),
        ]

        // Stage all items while Steve is closed, like several Share Sheet sends
        // waiting in the shared queue.
        let staging = makeApp(extraArguments: [
            "-steve.onboardingCompleted", "YES",
            "-steve.uiTestShareFixture", fixtures.map { $0.fixture }.joined(separator: ","),
        ])
        staging.launch()
        XCTAssertTrue(
            staging.buttons["assistant.mic"].waitForExistence(timeout: 20),
            "Staging launch did not become ready"
        )
        staging.terminate()

        // Opening Steve consumes every queued item in order, one turn at a time.
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"], ignoreSharedRequests: false)
        app.launch()
        XCTAssertTrue(
            app.buttons["assistant.mic"].waitForExistence(timeout: 20),
            "Steve did not become ready for shared items"
        )
        for fixture in fixtures {
            XCTAssertTrue(
                app.staticTexts[fixture.expectedMessage].waitForExistence(timeout: 20),
                "Queued shared \(fixture.fixture) did not appear in the transcript"
            )
        }
        let answerQuery = app.staticTexts.matching(NSPredicate(format: "label == %@", "Hello from Steve."))
        XCTAssertTrue(
            waitUntil(timeout: 30) { answerQuery.count >= fixtures.count },
            "Each queued share item did not get an answer (found \(answerQuery.count) of \(fixtures.count))"
        )
        for index in 1..<fixtures.count {
            let previous = app.staticTexts[fixtures[index - 1].expectedMessage].frame
            let current = app.staticTexts[fixtures[index].expectedMessage].frame
            XCTAssertLessThan(
                previous.minY,
                current.minY,
                "Queued shares were not processed in FIFO order"
            )
        }
        XCTAssertFalse(app.staticTexts["I couldn't open the shared image."].exists)
        XCTAssertFalse(app.staticTexts["I couldn't read that image:"].exists)

        // All items were consumed once: relaunching does not process them again.
        app.terminate()
        let relaunched = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"], ignoreSharedRequests: false)
        relaunched.launch()
        XCTAssertTrue(
            relaunched.staticTexts["Hi, I'm Steve."].waitForExistence(timeout: 20),
            "Empty state should return after all queued items finish"
        )
        for fixture in fixtures {
            XCTAssertFalse(
                relaunched.staticTexts[fixture.expectedMessage].exists,
                "Consumed share item was processed again: \(fixture.fixture)"
            )
        }
    }

    // MARK: - Helpers

    /// UI tests use simulated speech, the local test responder, an in-memory
    /// store, and no Wake Word, so they never show permission prompts or touch
    /// user history. Shared requests use an isolated defaults suite.
    @MainActor
    private func makeApp(extraArguments: [String] = [], ignoreSharedRequests: Bool = true) -> XCUIApplication {
        var arguments = ["-steve.uiTestMode", "YES"]
        if ignoreSharedRequests {
            arguments += ["-steve.ignoreSharedRequests", "YES"]
        }
        let app = XCUIApplication()
        app.launchArguments = arguments + extraArguments
        // Always close the app after a test, even when an assertion stops the
        // test before its explicit terminate() call.
        addTeardownBlock { @MainActor in
            if app.state != .notRunning {
                app.terminate()
            }
        }
        return app
    }

    @MainActor
    private func tapTab(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = tabButton(title, in: app)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)", file: file, line: line)
        button.tap()
    }

    @MainActor
    private func tabButton(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let tabBarButton = app.tabBars.buttons[title]
        if tabBarButton.exists {
            return tabBarButton
        }
        return app.buttons[title].firstMatch
    }

    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication, name: String, file: StaticString = #filePath, line: UInt = #line) {
        if !(element.exists && element.isHittable) {
            scrollTo(element, in: app)
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing \(name)", file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(name) is not hittable", file: file, line: line)
        element.tap()
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 14) {
        var swipes = 0
        var lastFrame: CGRect?
        while swipes < maxSwipes {
            // The floating tab bar overlays scrolled content; keep scrolling
            // until the control is clear of it and the tap cannot hit the bar.
            let tabBar = app.tabBars.firstMatch
            let coveredByTabBar = element.exists && tabBar.exists && element.frame.intersects(tabBar.frame)
            if element.exists && element.isHittable && !coveredByTabBar {
                break
            }
            if element.exists {
                let frame = element.frame
                if let lastFrame, frame.equalTo(lastFrame) {
                    break
                }
                lastFrame = frame
            }
            let scrollView = app.scrollViews.firstMatch
            let collectionView = app.collectionViews.firstMatch
            if scrollView.exists && scrollView.isHittable {
                scrollView.swipeUp()
            } else if collectionView.exists && collectionView.isHittable {
                collectionView.swipeUp()
            } else {
                app.swipeUp()
            }
            swipes += 1
        }
    }

    /// Dismisses the software keyboard so the form can scroll again. A drag
    /// inside the form dismisses it interactively; the Return key is a fallback.
    @MainActor
    private func dismissKeyboard(in app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        let collection = app.collectionViews.firstMatch
        if collection.exists {
            let start = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
            let end = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        if app.keyboards.firstMatch.exists {
            let returnKey = app.keyboards.buttons["return"].firstMatch
            if returnKey.exists {
                returnKey.tap()
            }
        }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    @MainActor
    private func waitForButton(_ identifier: String, label: String, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "identifier == %@ AND label == %@", identifier, label)
        return app.buttons.matching(predicate).firstMatch.waitForExistence(timeout: timeout)
    }

    @MainActor
    private func switchValue(_ element: XCUIElement) -> String {
        if let string = element.value as? String { return string }
        if let number = element.value as? NSNumber { return number.stringValue }
        return ""
    }

    /// Taps the trailing switch knob (not the row label) and waits for the value to change.
    @MainActor
    private func toggleSwitch(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        scrollTo(element, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing switch", file: file, line: line)
        let before = switchValue(element)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !waitForSwitchChange(element, from: before, timeout: 2) {
            element.tap()
            XCTAssertTrue(waitForSwitchChange(element, from: before, timeout: 2), "Switch did not change value", file: file, line: line)
        }
    }

    @MainActor
    private func waitForSwitchChange(_ element: XCUIElement, from oldValue: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if switchValue(element) != oldValue { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return switchValue(element) != oldValue
    }

    // MARK: - Memory

    @MainActor
    func testMemorySavesFromChatAndCanBeManaged() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"])
        app.launch()

        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 20), "Assistant did not become ready")

        // Send through the real deep-link path so the keyboard never covers the tab bar.
        var components = URLComponents()
        components.scheme = "steve"
        components.host = "ask"
        components.queryItems = [URLQueryItem(name: "q", value: "My name is Sara")]
        guard let askURL = components.url else {
            XCTFail("Could not build ask URL")
            return
        }
        app.open(askURL)
        XCTAssertTrue(app.staticTexts["My name is Sara"].waitForExistence(timeout: 10), "Deep-link message did not appear")
        XCTAssertTrue(app.staticTexts["My name is Steve."].waitForExistence(timeout: 10), "Assistant reply missing")

        // The fact is extracted from the chat message and shown in Settings.
        tapTab("Settings", in: app)
        let autoFact = app.staticTexts["The user's name is Sara."]
        scrollTo(autoFact, in: app)
        XCTAssertTrue(autoFact.waitForExistence(timeout: 5), "Auto-saved memory fact is missing")
        XCTAssertFalse(app.staticTexts["settings.memory.empty"].exists, "Empty memory message should not show with a saved fact")

        // Add a memory manually from Settings.
        let memoryInput = app.textFields["settings.memory.input"]
        scrollTo(memoryInput, in: app)
        XCTAssertTrue(memoryInput.waitForExistence(timeout: 5), "Memory input is missing")
        memoryInput.tap()
        memoryInput.typeText("I prefer window seats")
        let add = app.buttons["settings.memory.add"]
        if add.exists && add.isHittable {
            add.tap()
        } else {
            memoryInput.typeText("\n")
        }
        let manualFact = app.staticTexts["I prefer window seats"]
        XCTAssertTrue(manualFact.waitForExistence(timeout: 5), "Manually added memory is missing")
        XCTAssertTrue(autoFact.exists, "Auto-saved memory disappeared after adding another")
        dismissKeyboard(in: app)

        // Delete the auto-saved fact; the manual one must remain.
        let delete = app.buttons["settings.memory.delete"].firstMatch
        scrollTo(delete, in: app)
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Memory delete button is missing")
        delete.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !autoFact.exists }, "Deleted memory stayed in the list")
        XCTAssertTrue(manualFact.exists, "Wrong memory was deleted")

        // Clear all memories and verify the empty state.
        let clear = app.buttons["settings.memory.clear"]
        scrollTo(clear, in: app)
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Clear memories button is missing")
        clear.tap()
        XCTAssertTrue(app.staticTexts["settings.memory.empty"].waitForExistence(timeout: 5), "Empty memory state did not return")
        XCTAssertFalse(manualFact.exists, "Memory remained after clearing all")

        app.terminate()
    }

    // MARK: - Voice download

    @MainActor
    func testVoiceDownloadProgressAndSystemVoiceFallback() throws {
        let app = makeApp(extraArguments: [
            "-steve.onboardingCompleted", "YES",
            "-steve.uiTestVoiceProgress", "0.42",
        ])
        app.launch()

        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 20), "Assistant did not become ready")
        tapTab("Customize", in: app)

        let progress = app.staticTexts["customize.voiceDownloadProgress"]
        scrollTo(progress, in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 8), "Voice download progress label is missing")
        XCTAssertTrue(progress.label.contains("42%"), "Progress should show 42%, got: \(progress.label)")

        let switchButton = app.buttons["customize.useSystemVoiceMeanwhile"]
        scrollTo(switchButton, in: app)
        XCTAssertTrue(switchButton.waitForExistence(timeout: 5), "Use System Voice Meanwhile button is missing")
        XCTAssertTrue(switchButton.isEnabled, "Use System Voice Meanwhile should be enabled")

        let autoLabel = app.staticTexts["customize.voiceAuto"]
        let hadAutoLabel = autoLabel.exists
        if hadAutoLabel {
            switchButton.tap()
            XCTAssertTrue(waitUntil(timeout: 5) { !autoLabel.exists }, "Switching to the system voice did not update the selected voice")
        }

        app.terminate()
    }

    // MARK: - Action approval

    @MainActor
    func testActionApprovalDeniesCalendarEvent() throws {
        let app = makeApp(extraArguments: ["-steve.onboardingCompleted", "YES"])
        app.launch()

        XCTAssertTrue(app.buttons["assistant.mic"].waitForExistence(timeout: 20), "Assistant did not become ready")
        let input = app.textFields["assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Assistant input is missing")
        input.tap()
        input.typeText("Create a calendar event for the dentist")
        let send = app.buttons["assistant.send"]
        XCTAssertTrue(send.isEnabled, "Send button should be enabled after typing")
        send.tap()

        // The approval prompt shows the exact action built locally from the tool arguments.
        XCTAssertTrue(app.staticTexts["Create calendar event"].waitForExistence(timeout: 8), "Approval prompt did not appear")
        XCTAssertTrue(app.staticTexts["Dentist"].exists, "Approval prompt should show the event title")
        XCTAssertTrue(app.buttons["assistant.approval.allow"].exists, "Approval prompt needs an Allow button")
        XCTAssertFalse(app.staticTexts["Calendar event created."].exists, "Action ran before the user allowed it")

        let deny = app.buttons["assistant.approval.deny"]
        XCTAssertTrue(deny.exists, "Approval prompt needs a Deny button")
        deny.tap()

        XCTAssertTrue(
            app.staticTexts["Okay, I won't create the event."].waitForExistence(timeout: 8),
            "Declined action should return a final answer"
        )
        XCTAssertFalse(app.buttons["assistant.approval.deny"].exists, "Approval prompt stayed after Deny")
        XCTAssertFalse(app.staticTexts["Calendar event created."].exists, "Declined action should not run")
    }

}
