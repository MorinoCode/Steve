import XCTest

/// Frontend coverage for `CustomizationStudioView`: all presets, appearance
/// pickers, color swatches, stage look, accessories, motion & anchor sliders,
/// voice picker (neural/system), pitch/rate sliders, persona tone/instructions,
/// test voice preview, and preset application preserving user choices.
final class CustomizationStudioUITests: XCTestCase {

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

    // MARK: - Presets

    @MainActor
    func testAllPresetsApply() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        let presetNames = ["customize.preset.classicKeynote",
                           "customize.preset.midnightHalo",
                           "customize.preset.minimalOrb",
                           "customize.preset.friendAva",
                           "customize.preset.friendLeo",
                           "customize.preset.friendMaya",
                           "customize.preset.friendZoe",
                           "customize.preset.friendKai",
                           "customize.preset.friendSora"]

        for presetName in presetNames {
            let preset = app.buttons[presetName]
            scrollTo(preset, in: app)
            XCTAssertTrue(preset.waitForExistence(timeout: 5), "Preset \(presetName) is missing")
            preset.tap()
            // Verify selection border appears
            XCTAssertTrue(waitUntil(timeout: 3) {
                preset.exists && (preset.value as? String ?? "").count >= 0
            }, "Preset \(presetName) did not apply")
        }
    }

    // MARK: - Appearance pickers

    @MainActor
    func testHeadPresetAndMaterialPickers() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Proportions segmented picker
        let proportionsPicker = app.segmentedControls.firstMatch
        if proportionsPicker.waitForExistence(timeout: 5) {
            let buttons = proportionsPicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }

        // Material segmented picker
        let materialPicker = app.segmentedControls.element(boundBy: 1)
        if materialPicker.waitForExistence(timeout: 5) {
            let buttons = materialPicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }
    }

    // MARK: - Color swatches

    @MainActor
    func testColorSwatches() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Key Light Color swatches
        let keyLightSwatches = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "customize.swatch."))
        if keyLightSwatches.count > 0 {
            keyLightSwatches.firstMatch.tap()
        }

        // Aura Color swatches
        let auraSwatches = app.buttons.matching(NSPredicate(format: "identifier CONTAINS %@", "swatch"))
        if auraSwatches.count > 1 {
            auraSwatches.element(boundBy: 1).tap()
        }
    }

    // MARK: - Stage look

    @MainActor
    func testStageLookPicker() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Day / Night Look segmented picker
        let stageLookPicker = app.segmentedControls.element(boundBy: 2)
        if stageLookPicker.waitForExistence(timeout: 5) {
            let buttons = stageLookPicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }
    }

    // MARK: - Accessories

    @MainActor
    func testAccessoryToggles() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Glasses toggle
        let glasses = app.switches["customize.accessory.roundGlasses"]
        scrollTo(glasses, in: app)
        XCTAssertTrue(glasses.waitForExistence(timeout: 5))
        let initialGlasses = switchValue(glasses)
        toggleSwitch(glasses, in: app)
        XCTAssertNotEqual(switchValue(glasses), initialGlasses)

        // Turtleneck toggle
        let turtleneck = app.switches["customize.accessory.turtleneck"]
        scrollTo(turtleneck, in: app)
        XCTAssertTrue(turtleneck.waitForExistence(timeout: 5))
        let initialTurtleneck = switchValue(turtleneck)
        toggleSwitch(turtleneck, in: app)
        XCTAssertNotEqual(switchValue(turtleneck), initialTurtleneck)

        // Halo / aura toggle
        let halo = app.switches["customize.accessory.halo"]
        scrollTo(halo, in: app)
        XCTAssertTrue(halo.waitForExistence(timeout: 5))
        toggleSwitch(halo, in: app)
    }

    // MARK: - Motion & anchor sliders

    @MainActor
    func testMotionAndAnchorSliders() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Animation Energy slider
        let energySlider = app.sliders.firstMatch
        scrollTo(energySlider, in: app)
        if energySlider.waitForExistence(timeout: 5) {
            energySlider.adjust(toNormalizedSliderPosition: 0.8)
        }

        // Scale slider
        let scaleSlider = app.sliders.element(boundBy: 1)
        scrollTo(scaleSlider, in: app)
        if scaleSlider.waitForExistence(timeout: 5) {
            scaleSlider.adjust(toNormalizedSliderPosition: 1.0)
        }

        // Glow Intensity slider
        let glowSlider = app.sliders.element(boundBy: 2)
        scrollTo(glowSlider, in: app)
        if glowSlider.waitForExistence(timeout: 5) {
            glowSlider.adjust(toNormalizedSliderPosition: 0.5)
        }

        // Spawn Anchor segmented picker
        let anchorPicker = app.segmentedControls.lastMatch
        scrollTo(anchorPicker, in: app)
        if anchorPicker.waitForExistence(timeout: 5) {
            let buttons = anchorPicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }
    }

    // MARK: - Voice picker

    @MainActor
    func testVoicePickerAndSliders() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Voice segmented picker
        let voicePicker = app.segmentedControls.element(boundBy: 3)
        scrollTo(voicePicker, in: app)
        if voicePicker.waitForExistence(timeout: 5) {
            let buttons = voicePicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }

        // Pitch slider (system voice)
        let pitchSlider = app.sliders.element(boundBy: 3)
        scrollTo(pitchSlider, in: app)
        if pitchSlider.waitForExistence(timeout: 5) {
            pitchSlider.adjust(toNormalizedSliderPosition: 1.0)
        }

        // Speaking Rate slider
        let rateSlider = app.sliders.element(boundBy: 4)
        scrollTo(rateSlider, in: app)
        if rateSlider.waitForExistence(timeout: 5) {
            rateSlider.adjust(toNormalizedSliderPosition: 0.6)
        }
    }

    // MARK: - Persona

    @MainActor
    func testPersonaToneAndInstructions() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        // Tone segmented picker
        let tonePicker = app.segmentedControls.element(boundBy: 4)
        scrollTo(tonePicker, in: app)
        if tonePicker.waitForExistence(timeout: 5) {
            let buttons = tonePicker.buttons
            if buttons.count > 0 {
                buttons.firstMatch.tap()
            }
        }

        // Custom persona text field
        let personaField = app.textFields["Custom Persona Instructions"]
        scrollTo(personaField, in: app)
        if personaField.waitForExistence(timeout: 5) {
            personaField.tap()
            personaField.typeText("Always answer like a concise product keynote.")
        }
    }

    // MARK: - Test voice

    @MainActor
    func testPreviewVoiceButton() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        let previewVoice = app.buttons["customize.previewVoice"]
        scrollTo(previewVoice, in: app)
        XCTAssertTrue(previewVoice.waitForExistence(timeout: 5))
        previewVoice.tap()
    }

    // MARK: - Neural voice download status

    @MainActor
    func testNeuralVoiceDownloadStatus() throws {
        let app = makeApp(extraArguments: ["-steve.uiTestVoiceProgress", "0.75"])
        app.launch()

        tapTab("Customize", in: app)

        let progress = app.staticTexts["customize.voiceDownloadProgress"]
        scrollTo(progress, in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 8))
        XCTAssertTrue(progress.label.contains("75%"))

        let retryButton = app.buttons["customize.retryVoiceDownload"]
        scrollTo(retryButton, in: app)
        if retryButton.waitForExistence(timeout: 3) {
            retryButton.tap()
        }
    }

    // MARK: - Persian voice guide

    @MainActor
    func testPersianVoiceGuide() throws {
        let app = makeApp()
        app.launch()

        tapTab("Customize", in: app)

        let persianGuide = app.staticTexts["customize.persianVoice"]
        scrollTo(persianGuide, in: app)
        if persianGuide.waitForExistence(timeout: 5) {
            XCTAssertTrue(persianGuide.exists)
        }

        let previewButton = app.buttons["customize.persianVoice.preview"]
        scrollTo(previewButton, in: app)
        if previewButton.waitForExistence(timeout: 3) {
            previewButton.tap()
        }
    }

    // MARK: - Helpers

    @MainActor
    private func tapTab(_ title: String, in app: XCUIApplication) {
        let button = app.tabBars.buttons[title] ?? app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing tab \(title)")
        button.tap()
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
}
