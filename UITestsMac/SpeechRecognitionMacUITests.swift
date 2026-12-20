import XCTest
import Foundation
import Speech
import SteveVoice

/// macOS test for on-device speech recognition using a bundled sample audio file.
/// Opt-in only: set `STEVE_RUN_LIVE_SPEECH=1` for the test runner (for example via
/// `STEVE_RUN_LIVE_SPEECH=1 ./scripts/ci.sh`). By default it skips without prompting.
final class SpeechRecognitionMacUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSpeechRecognitionExtractsTextFromSampleAudio() async throws {
        let audioURL = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "hello-steve", withExtension: "wav"),
            "Sample audio file hello-steve.wav is missing from the test bundle"
        )

        // The live Speech integration test is opt-in. Never call
        // requestAuthorization here: that opens a system permission prompt that
        // UI tests cannot reliably control.
        let liveSpeechOptIn = ProcessInfo.processInfo.environment["STEVE_RUN_LIVE_SPEECH"] == "1"
        guard liveSpeechOptIn else {
            throw XCTSkip("Live Speech test is opt-in; run STEVE_RUN_LIVE_SPEECH=1 ./scripts/ci.sh on a Mac with Speech already authorized.")
        }

        // Run only when Speech is already authorized for the test runner.
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .authorized else {
            throw XCTSkip("Live Speech opt-in is enabled, but Speech Recognition is not pre-authorized for this test runner; grant it once and rerun without a system prompt.")
        }

        let recognizer = SpeechRecognizer(locale: Locale(identifier: "en-US"))
        let transcript = try await recognizer.transcribeFile(at: audioURL)
        let normalized = transcript.lowercased()
        XCTAssertTrue(
            normalized.contains("hello steve"),
            "Transcript did not contain the expected words: \(transcript)"
        )
        XCTAssertTrue(
            normalized.contains("speech recognition"),
            "Transcript did not contain the expected words: \(transcript)"
        )
    }
}
