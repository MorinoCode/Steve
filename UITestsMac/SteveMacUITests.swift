import XCTest
import AppKit

/// macOS UI test for the floating Steve panel, the clear-history control, and
/// the simulated microphone state used by UI tests.
final class SteveMacUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFloatingPanelShowsStatusInputAndMic() throws {
        let app = makeApp(arguments: [
            "-steve.onboardingCompleted", "YES",
            "-steve.ignoreSharedRequests", "YES",
            "-steve.uiTestMode", "YES",
            "-ApplePersistenceIgnoreState", "YES",
        ])
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "Main window did not appear")

        // Open the floating panel from the Steve menu (with the shortcut as fallback).
        openFloatingPanel(in: app)

        let status = app.staticTexts["floating.status"]
        let input = app.textFields["floating.input"]
        let mic = app.buttons["floating.mic"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Floating panel did not open")
        XCTAssertTrue(status.exists, "Floating panel status line is missing")
        XCTAssertTrue(mic.exists, "Floating panel mic button is missing")
        XCTAssertEqual(text(of: status), "Tap the mic or type a message")
        XCTAssertEqual(mic.label, "Start listening")

        // Text input accepts typing.
        input.click()
        input.typeText("Hello from panel")
        XCTAssertTrue(
            (input.value as? String ?? "").contains("Hello from panel"),
            "Floating panel text field did not accept typed text"
        )

        // Submitting clears the draft (or closes the panel when the flow ends).
        input.typeKey(.return, modifierFlags: [])
        let submitted = waitUntil(timeout: 5) {
            !input.exists || !text(of: input).contains("Hello from panel")
        }
        XCTAssertTrue(submitted, "Submitting the floating panel input did not clear the draft")

        // Let the deterministic UI-test reply finish and close the panel.
        let panelClosed = waitUntil(timeout: 8) { !input.exists }
        XCTAssertTrue(panelClosed, "Floating panel did not close after the reply")

        // Clear history from the main window; the in-memory test store keeps real history untouched.
        let clearButton = app.buttons["assistant.clearHistory"]
        XCTAssertTrue(clearButton.waitForExistence(timeout: 5), "Clear history button is missing")
        XCTAssertTrue(clearButton.isEnabled, "Clear history button should be enabled with messages")
        XCTAssertTrue(app.staticTexts["Hello from panel"].waitForExistence(timeout: 5), "User message missing before clear")
        clearButton.click()
        let confirmClear = app.buttons["Clear History"]
        XCTAssertTrue(confirmClear.waitForExistence(timeout: 5), "Clear history confirmation did not appear")
        confirmClear.click()
        XCTAssertTrue(app.staticTexts["Hi, I'm Steve."].waitForExistence(timeout: 5), "History was not cleared")
        XCTAssertFalse(app.staticTexts["Hello from panel"].exists, "User message remained after clearing history")
        XCTAssertFalse(clearButton.isEnabled, "Clear history should be disabled when empty")

        openFloatingPanel(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Floating panel did not reopen")

        // Mic uses the simulated recognizer in UI test mode, so it enters the
        // listening state without any system permission prompt or real audio.
        let micButton = app.buttons["floating.mic"]
        XCTAssertTrue(micButton.waitForExistence(timeout: 5), "Floating panel mic button is missing")
        micButton.click()
        let listening = waitUntil(timeout: 5) {
            guard input.exists else { return false }
            return status.exists && text(of: status) == "Listening…" && micButton.exists && micButton.label == "Stop listening"
        }
        XCTAssertTrue(listening, "Floating panel mic button did not enter the listening state")

        app.terminate()
    }

    // MARK: - Desktop companion

    @MainActor
    func testDesktopCompanionCanBeCalledAndClickedToHide() throws {
        let app = makeApp(arguments: [
            "-steve.onboardingCompleted", "YES",
            "-steve.ignoreSharedRequests", "YES",
            "-steve.uiTestMode", "YES",
            "-ApplePersistenceIgnoreState", "YES",
        ])
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "Main window did not appear")

        // Call Steve from the Steve menu shortcut. UI-test mode keeps him still
        // but still shows the desktop panel and its accessibility element.
        app.activate()
        app.typeKey("c", modifierFlags: [.command, .shift])
        let steve = app.descendants(matching: .any).matching(identifier: "desktop.steve").firstMatch
        XCTAssertTrue(steve.waitForExistence(timeout: 10), "Desktop companion did not appear when called")

        // Clicking him hides the desktop panel.
        steve.click()
        XCTAssertTrue(
            waitUntil(timeout: 6) { !steve.exists },
            "Clicking the desktop companion did not hide him"
        )

        // Calling him again brings him back.
        app.activate()
        app.typeKey("c", modifierFlags: [.command, .shift])
        XCTAssertTrue(steve.waitForExistence(timeout: 10), "Desktop companion did not reappear when called again")

        app.terminate()
    }

    // MARK: - Voice barge-in

    @MainActor
    func testVoiceBargeInWhileSpeakingStopsAndHandlesNewRequest() throws {
        let app = makeApp(arguments: [
            "-steve.onboardingCompleted", "YES",
            "-steve.ignoreSharedRequests", "YES",
            "-steve.uiTestMode", "YES",
            "-steve.uiTestHoldSpeaking", "YES",
            "-ApplePersistenceIgnoreState", "YES",
        ])
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), "Main window did not appear")

        openFloatingPanel(in: app)
        let status = app.staticTexts["floating.status"]
        let input = app.textFields["floating.input"]
        let stopSpeaking = app.buttons["floating.stopSpeaking"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Floating panel did not open")
        input.click()
        input.typeText("Hello Steve")
        input.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            waitUntil(timeout: 8) { status.exists && text(of: status) == "Speaking" && stopSpeaking.exists },
            "Assistant did not enter the speaking state"
        )

        // "Hey, Steve. Stop." (with recognition punctuation) interrupts the answer
        // and opens follow-up listening.
        openUITestWake("Hey, Steve. Stop.")
        let listening = waitUntil(timeout: 6) {
            status.exists && text(of: status) == "Listening for your reply…"
                && app.buttons["floating.mic"].exists && app.buttons["floating.mic"].label == "Stop listening"
        }
        XCTAssertTrue(listening, "Barge-in stop did not switch to follow-up listening")
        XCTAssertFalse(app.staticTexts["floating.error"].exists, "Barge-in stop showed an error")

        // Silence in the follow-up window returns quietly to idle without an error.
        // Opening a deep link can add a main window, so match the first main mic.
        let mainMic = app.buttons.matching(identifier: "assistant.mic").firstMatch
        XCTAssertTrue(
            waitUntil(timeout: 10) { mainMic.exists && mainMic.label == "Start listening" },
            "Follow-up listening did not return to idle"
        )
        XCTAssertFalse(app.staticTexts["floating.error"].exists, "Follow-up silence showed an error")

        // "Hey Steve, <request>" interrupts speaking by starting the new request.
        openFloatingPanel(in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 10), "Floating panel did not reopen")
        input.click()
        input.typeText("Hello Steve")
        input.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            waitUntil(timeout: 8) { status.exists && text(of: status) == "Speaking" },
            "Assistant did not enter the speaking state again"
        )
        openUITestWake("Hey Steve, what is the weather")
        XCTAssertTrue(
            app.staticTexts["what is the weather"].firstMatch.waitForExistence(timeout: 8),
            "Barge-in request was not sent as a new user message"
        )
        XCTAssertTrue(
            app.staticTexts["Steve local test answer: the weather looks clear."].firstMatch.waitForExistence(timeout: 8),
            "Barge-in request did not produce an answer"
        )
        XCTAssertTrue(
            waitUntil(timeout: 5) { status.exists && text(of: status) == "Speaking" },
            "Assistant did not speak the barge-in answer"
        )

        app.terminate()
    }

    // MARK: - Helpers

    /// Stops any Steve instance left over from an earlier run, including runs
    /// that failed before their explicit `terminate()` call.
    @MainActor
    private static func terminateRunningSteveApps() {
        let bundleID = "com.steve.assistant"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        for app in running where !app.isTerminated {
            app.terminate()
        }
        guard !running.isEmpty else { return }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline,
              !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated {
            app.forceTerminate()
        }
    }

    /// Builds the app under test, registers a teardown that always closes it,
    /// and clears old instances first so test runs never stack up windows.
    @MainActor
    private func makeApp(arguments: [String]) -> XCUIApplication {
        Self.terminateRunningSteveApps()
        let app = XCUIApplication()
        app.launchArguments = arguments
        addTeardownBlock { @MainActor in
            if app.state != .notRunning {
                app.terminate()
            }
            Self.terminateRunningSteveApps()
        }
        return app
    }

    @MainActor
    private func openUITestWake(_ transcript: String) {
        var components = URLComponents()
        components.scheme = "steve"
        components.host = "uitest"
        components.path = "/wake"
        components.queryItems = [URLQueryItem(name: "text", value: transcript)]
        guard let url = components.url else {
            XCTFail("Could not build UI-test wake URL")
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Opens the floating panel with the Show Floating Steve shortcut, falling back to the menu.
    @MainActor
    private func openFloatingPanel(in app: XCUIApplication) {
        app.activate()
        app.typeKey("s", modifierFlags: [.command, .shift])
        if app.textFields["floating.input"].waitForExistence(timeout: 3) { return }

        let steveMenus = app.menuBars.menuBarItems.matching(NSPredicate(format: "title == %@", "Steve"))
        if steveMenus.count > 1 {
            steveMenus.element(boundBy: 1).click()
            let showItem = app.menuItems["Show Floating Steve"]
            if showItem.waitForExistence(timeout: 3) {
                showItem.click()
            }
        }
    }

    /// SwiftUI static text exposes its string as `value` on macOS, while buttons use `label`.
    @MainActor
    private func text(of element: XCUIElement) -> String {
        if !element.label.isEmpty { return element.label }
        if let value = element.value as? String { return value }
        return ""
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
}
