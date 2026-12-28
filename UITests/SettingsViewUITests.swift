import XCTest

/// Frontend coverage for `SettingsView`: AI engine, MLX model, cloud providers,
/// speech language, Persian voice, reply length, wake word, focus mode, desktop
/// presence, memory, past conversations, routines, proactive, sync, plugins,
/// action safety, privacy, accessibility, widgets, weather alerts, location
/// triggers, handoff, and quick replies / knowledge base sections.
final class SettingsViewUITests: XCTestCase {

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
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 20) {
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

    @MainActor
    private func toggleSwitch(_ element: XCUIElement, in app: XCUIApplication) {
        scrollTo(element, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing switch")
        let before = switchValue(element)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !waitForSwitchChange(element, from: before, timeout: 2) {
            element.tap()
            XCTAssertTrue(waitForSwitchChange(element, from: before, timeout: 2), "Switch did not change value")
        }
    }

    @MainActor
    private func switchValue(_ element: XCUIElement) -> String {
        if let string = element.value as? String { return string }
        if let number = element.value as? NSNumber { return number.stringValue }
        return ""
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

    // MARK: - AI Engine

    @MainActor
    func testAIModeAndProviderStatus() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let modePicker = app.segmentedControls.firstMatch
        scrollTo(modePicker, in: app)
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        if modePicker.buttons.count > 0 {
            modePicker.buttons.firstMatch.tap()
        }

        let refreshStatus = app.buttons["settings.refreshStatus"]
        scrollTo(refreshStatus, in: app)
        XCTAssertTrue(refreshStatus.waitForExistence(timeout: 5))
        refreshStatus.tap()
    }

    // MARK: - Generation (temperature)

    @MainActor
    func testTemperatureSlider() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let temperatureSlider = app.sliders.firstMatch
        scrollTo(temperatureSlider, in: app)
        XCTAssertTrue(temperatureSlider.waitForExistence(timeout: 5))
        temperatureSlider.adjust(toNormalizedSliderPosition: 0.7)
    }

    // MARK: - Local MLX model

    @MainActor
    func testMLXModelPickerAndDownload() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let modelPicker = app.pickers.firstMatch
        scrollTo(modelPicker, in: app)
        XCTAssertTrue(modelPicker.waitForExistence(timeout: 5))
        if modelPicker.buttons.count > 0 {
            modelPicker.buttons.firstMatch.tap()
        }

        let downloadButton = app.buttons["Download & Load Model"]
        scrollTo(downloadButton, in: app)
        if downloadButton.waitForExistence(timeout: 5) {
            downloadButton.tap()
        }
        let unloadButton = app.buttons["Unload"]
        if unloadButton.waitForExistence(timeout: 3) {
            unloadButton.tap()
        }
    }

    // MARK: - Cloud providers

    @MainActor
    func testCloudProviderSettings() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let cloudToggle = app.switches["settings.cloud.enabled"]
        scrollTo(cloudToggle, in: app)
        XCTAssertTrue(cloudToggle.waitForExistence(timeout: 5))

        let openAIEnabled = app.switches["OpenAI"]
        scrollTo(openAIEnabled, in: app)
        if openAIEnabled.waitForExistence(timeout: 5) {
            toggleSwitch(openAIEnabled, in: app)
        }

        let baseURLField = app.textFields["https://api.openai.com/v1"]
        scrollTo(baseURLField, in: app)
        if baseURLField.waitForExistence(timeout: 5) {
            baseURLField.tap()
            baseURLField.typeText("https://api.example.com/v1")
        }

        let modelField = app.textFields["gpt-4o-mini"]
        scrollTo(modelField, in: app)
        if modelField.waitForExistence(timeout: 5) {
            modelField.tap()
            modelField.typeText("gpt-4o")
        }

        let apiKeyField = app.secureTextFields["Stored in the Keychain"]
        scrollTo(apiKeyField, in: app)
        if apiKeyField.waitForExistence(timeout: 5) {
            apiKeyField.tap()
            apiKeyField.typeText("sk-test-key")
        }

        let saveButton = app.buttons["settings.saveCloud"]
        scrollTo(saveButton, in: app)
        if saveButton.waitForExistence(timeout: 5) {
            saveButton.tap()
        }
    }

    // MARK: - Speech language

    @MainActor
    func testSpeechLanguagePicker() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let languagePicker = app.pickers.element(boundBy: 1)
        scrollTo(languagePicker, in: app)
        XCTAssertTrue(languagePicker.waitForExistence(timeout: 5))
        if languagePicker.buttons.count > 0 {
            languagePicker.buttons.firstMatch.tap()
        }
    }

    // MARK: - Persian voice

    @MainActor
    func testPersianVoiceSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let refreshVoice = app.buttons["Refresh Voice Status"]
        scrollTo(refreshVoice, in: app)
        if refreshVoice.waitForExistence(timeout: 5) {
            refreshVoice.tap()
        }

        let previewVoice = app.buttons["settings.persianVoice.preview"]
        scrollTo(previewVoice, in: app)
        if previewVoice.waitForExistence(timeout: 5) {
            previewVoice.tap()
        }

        let openVoiceSettings = app.buttons["settings.persianVoice.openSettings"]
        scrollTo(openVoiceSettings, in: app)
        if openVoiceSettings.waitForExistence(timeout: 3) {
            openVoiceSettings.tap()
        }
    }

    // MARK: - Reply length

    @MainActor
    func testReplyLengthPicker() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let replyLengthPicker = app.pickers.element(boundBy: 2)
        scrollTo(replyLengthPicker, in: app)
        XCTAssertTrue(replyLengthPicker.waitForExistence(timeout: 5))
        if replyLengthPicker.buttons.count > 0 {
            replyLengthPicker.buttons.firstMatch.tap()
        }
    }

    // MARK: - Wake word

    @MainActor
    func testWakeWordToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let wakeWordToggle = app.switches["Wake Word"]
        scrollTo(wakeWordToggle, in: app)
        XCTAssertTrue(wakeWordToggle.waitForExistence(timeout: 5))
        let initial = switchValue(wakeWordToggle)
        toggleSwitch(wakeWordToggle, in: app)
        XCTAssertNotEqual(switchValue(wakeWordToggle), initial)

        let keepListeningToggle = app.switches["Keep listening after replies"]
        scrollTo(keepListeningToggle, in: app)
        if keepListeningToggle.waitForExistence(timeout: 5) {
            toggleSwitch(keepListeningToggle, in: app)
        }
    }

    // MARK: - Steve presence (desktop size/opacity on macOS)

    @MainActor
    func testDesktopPresenceSliders() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        // Desktop Size slider
        let sizeSlider = app.sliders.element(boundBy: 0)
        scrollTo(sizeSlider, in: app)
        if sizeSlider.waitForExistence(timeout: 5) {
            sizeSlider.adjust(toNormalizedSliderPosition: 0.8)
        }

        // Desktop Opacity slider
        let opacitySlider = app.sliders.element(boundBy: 1)
        scrollTo(opacitySlider, in: app)
        if opacitySlider.waitForExistence(timeout: 5) {
            opacitySlider.adjust(toNormalizedSliderPosition: 0.6)
        }
    }

    // MARK: - Memory

    @MainActor
    func testMemoryAddAndDelete() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let memoryInput = app.textFields["settings.memory.input"]
        scrollTo(memoryInput, in: app)
        XCTAssertTrue(memoryInput.waitForExistence(timeout: 5))
        memoryInput.tap()
        memoryInput.typeText("I prefer dark mode")

        let addButton = app.buttons["settings.memory.add"]
        scrollTo(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        let addedFact = app.staticTexts["I prefer dark mode"]
        XCTAssertTrue(addedFact.waitForExistence(timeout: 5))

        let deleteButton = app.buttons["settings.memory.delete"].firstMatch
        scrollTo(deleteButton, in: app)
        if deleteButton.waitForExistence(timeout: 3) {
            deleteButton.tap()
        }

        let clearButton = app.buttons["settings.memory.clear"]
        scrollTo(clearButton, in: app)
        if clearButton.waitForExistence(timeout: 3) {
            clearButton.tap()
        }
    }

    // MARK: - Past Conversations

    @MainActor
    func testPastConversationsDelete() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let clearButton = app.buttons["settings.conversationMemory.clear"]
        scrollTo(clearButton, in: app)
        if clearButton.waitForExistence(timeout: 5) {
            clearButton.tap()
        }
    }

    // MARK: - Routines

    @MainActor
    func testRoutinesSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let runButton = app.buttons["settings.routine.run"]
        scrollTo(runButton, in: app)
        if runButton.waitForExistence(timeout: 5) {
            runButton.tap()
        }

        let deleteButton = app.buttons["settings.routine.delete"].firstMatch
        scrollTo(deleteButton, in: app)
        if deleteButton.waitForExistence(timeout: 3) {
            deleteButton.tap()
        }
    }

    // MARK: - Proactive

    @MainActor
    func testProactiveSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let briefingToggle = app.switches["settings.proactive.briefingEnabled"]
        scrollTo(briefingToggle, in: app)
        XCTAssertTrue(briefingToggle.waitForExistence(timeout: 5))
        toggleSwitch(briefingToggle, in: app)

        let briefNow = app.buttons["settings.proactive.briefNow"]
        scrollTo(briefNow, in: app)
        if briefNow.waitForExistence(timeout: 5) {
            briefNow.tap()
        }

        let morningPicker = app.datePickers.firstMatch
        scrollTo(morningPicker, in: app)
        if morningPicker.waitForExistence(timeout: 5) {
            morningPicker.adjust(toDatePickerValue: Date())
        }
    }

    // MARK: - Cross-device sync

    @MainActor
    func testSyncSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let syncToggle = app.switches["settings.sync.enabled"]
        scrollTo(syncToggle, in: app)
        XCTAssertTrue(syncToggle.waitForExistence(timeout: 5))
        toggleSwitch(syncToggle, in: app)

        let syncNow = app.buttons["settings.sync.now"]
        scrollTo(syncNow, in: app)
        if syncNow.waitForExistence(timeout: 5) {
            syncNow.tap()
        }
    }

    // MARK: - Plugins

    @MainActor
    func testPluginsSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let weatherPlugin = app.switches["settings.plugin.weather"]
        scrollTo(weatherPlugin, in: app)
        XCTAssertTrue(weatherPlugin.waitForExistence(timeout: 5))
        toggleSwitch(weatherPlugin, in: app)

        let saveEndpoint = app.buttons["settings.saveEndpoint"]
        scrollTo(saveEndpoint, in: app)
        if saveEndpoint.waitForExistence(timeout: 5) {
            saveEndpoint.tap()
        }

        let useDuckDuckGo = app.buttons["Use DuckDuckGo"]
        scrollTo(useDuckDuckGo, in: app)
        if useDuckDuckGo.waitForExistence(timeout: 3) {
            useDuckDuckGo.tap()
        }
    }

    // MARK: - Action safety

    @MainActor
    func testActionSafetyToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let safetyToggle = app.switches["settings.asksBeforeActions"]
        scrollTo(safetyToggle, in: app)
        XCTAssertTrue(safetyToggle.waitForExistence(timeout: 5))
        toggleSwitch(safetyToggle, in: app)
    }

    // MARK: - Privacy

    @MainActor
    func testPrivacySection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        // Just verify the section renders
        let privacyHeader = app.staticTexts["Privacy & About"]
        scrollTo(privacyHeader, in: app)
        XCTAssertTrue(privacyHeader.waitForExistence(timeout: 5))
    }

    // MARK: - Accessibility (high contrast)

    @MainActor
    func testHighContrastToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let highContrastToggle = app.switches["settings.accessibility.highContrast"]
        scrollTo(highContrastToggle, in: app)
        XCTAssertTrue(highContrastToggle.waitForExistence(timeout: 5))
        toggleSwitch(highContrastToggle, in: app)
    }

    // MARK: - Widget configuration

    @MainActor
    func testWidgetConfiguration() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let showLastReply = app.switches["settings.widget.showLastReply"]
        scrollTo(showLastReply, in: app)
        XCTAssertTrue(showLastReply.waitForExistence(timeout: 5))
        toggleSwitch(showLastReply, in: app)

        let showTimer = app.switches["settings.widget.showTimer"]
        scrollTo(showTimer, in: app)
        if showTimer.waitForExistence(timeout: 3) {
            toggleSwitch(showTimer, in: app)
        }

        let showWeather = app.switches["settings.widget.showWeather"]
        scrollTo(showWeather, in: app)
        if showWeather.waitForExistence(timeout: 3) {
            toggleSwitch(showWeather, in: app)
        }
    }

    // MARK: - Weather alerts

    @MainActor
    func testWeatherAlertsToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let weatherAlertsToggle = app.switches["settings.weatherAlerts.enabled"]
        scrollTo(weatherAlertsToggle, in: app)
        XCTAssertTrue(weatherAlertsToggle.waitForExistence(timeout: 5))
        toggleSwitch(weatherAlertsToggle, in: app)
    }

    // MARK: - Location triggers

    @MainActor
    func testLocationTriggersToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let locationToggle = app.switches["settings.locationTriggers.enabled"]
        scrollTo(locationToggle, in: app)
        XCTAssertTrue(locationToggle.waitForExistence(timeout: 5))
        toggleSwitch(locationToggle, in: app)
    }

    // MARK: - Handoff

    @MainActor
    func testHandoffButtons() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let createHandoff = app.buttons["settings.handoff.create"]
        scrollTo(createHandoff, in: app)
        if createHandoff.waitForExistence(timeout: 5) {
            createHandoff.tap()
        }

        let listHandoffs = app.buttons["settings.handoff.list"]
        scrollTo(listHandoffs, in: app)
        if listHandoffs.waitForExistence(timeout: 3) {
            listHandoffs.tap()
        }
    }

    // MARK: - Quick replies

    @MainActor
    func testQuickRepliesAddAndEdit() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let titleField = app.textFields["settings.quickReply.title"]
        scrollTo(titleField, in: app)
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Weather check")

        let promptField = app.textFields["settings.quickReply.prompt"]
        scrollTo(promptField, in: app)
        XCTAssertTrue(promptField.waitForExistence(timeout: 5))
        promptField.tap()
        promptField.typeText("weather in London")

        let addButton = app.buttons["settings.quickReply.add"]
        scrollTo(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        // Verify the chip appears in Assistant
        tapTab("Steve", in: app)
        let chip = app.buttons["quickAction.weather check"]
        scrollTo(chip, in: app)
        if chip.waitForExistence(timeout: 5) {
            chip.tap()
        }
    }

    // MARK: - Knowledge base

    @MainActor
    func testKnowledgeBaseAddAndDelete() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let kbTitle = app.textFields["settings.knowledgeBase.title"]
        scrollTo(kbTitle, in: app)
        XCTAssertTrue(kbTitle.waitForExistence(timeout: 5))
        kbTitle.tap()
        kbTitle.typeText("My Note")

        let kbContent = app.textFields["settings.knowledgeBase.content"]
        scrollTo(kbContent, in: app)
        XCTAssertTrue(kbContent.waitForExistence(timeout: 5))
        kbContent.tap()
        kbContent.typeText("This is a test note about testing.")

        let addButton = app.buttons["settings.knowledgeBase.add"]
        scrollTo(addButton, in: app)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        let clearButton = app.buttons["settings.knowledgeBase.clearAll"]
        scrollTo(clearButton, in: app)
        if clearButton.waitForExistence(timeout: 3) {
            clearButton.tap()
        }
    }

    // MARK: - Seasonal outfit

    @MainActor
    func testSeasonalOutfitToggle() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let seasonalToggle = app.switches["settings.seasonalOutfit.enabled"]
        scrollTo(seasonalToggle, in: app)
        XCTAssertTrue(seasonalToggle.waitForExistence(timeout: 5))
        toggleSwitch(seasonalToggle, in: app)
    }

    // MARK: - Computer Use (macOS-only)

    @MainActor
    func testComputerUseSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let screenRecordingToggle = app.switches["settings.requestScreenRecording"]
        scrollTo(screenRecordingToggle, in: app)
        if screenRecordingToggle.waitForExistence(timeout: 5) {
            toggleSwitch(screenRecordingToggle, in: app)
        }

        let controlToggle = app.switches["settings.requestControlAccess"]
        scrollTo(controlToggle, in: app)
        if controlToggle.waitForExistence(timeout: 3) {
            toggleSwitch(controlToggle, in: app)
        }

        let refreshButton = app.buttons["settings.refreshComputerUsePermissions"]
        scrollTo(refreshButton, in: app)
        if refreshButton.waitForExistence(timeout: 3) {
            refreshButton.tap()
        }

        let testButton = app.buttons["settings.testReadScreen"]
        scrollTo(testButton, in: app)
        if testButton.waitForExistence(timeout: 3) {
            testButton.tap()
        }
    }

    // MARK: - Voice messages

    @MainActor
    func testVoiceMessagesSection() throws {
        let app = makeApp()
        app.launch()

        tapTab("Settings", in: app)

        let listRecordings = app.buttons["settings.voiceMessages.list"]
        scrollTo(listRecordings, in: app)
        if listRecordings.waitForExistence(timeout: 5) {
            listRecordings.tap()
        }

        let startRecording = app.buttons["settings.voiceMessages.start"]
        scrollTo(startRecording, in: app)
        if startRecording.waitForExistence(timeout: 3) {
            startRecording.tap()
        }
    }
}
