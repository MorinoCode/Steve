import Foundation
import AVFoundation
import Testing
import SteveCore
@testable import SteveVoice

@Suite("SteveVoice")
struct SteveVoiceTests {
    @Test("Energy heuristic returns zero for silence and high confidence for loud audio")
    func energyHeuristic() {
        let model = EnergyHeuristicWakeWordModel()
        #expect(!model.isRealModel)
        #expect(model.confidence(in: [], sampleRate: 16000) == 0)
        #expect(model.confidence(in: [Float](repeating: 0, count: 1024), sampleRate: 16000) == 0)

        let loud = (0..<1024).map { Float(sin(Double($0) * 0.1)) * 0.5 }
        let confidence = model.confidence(in: loud, sampleRate: 16000)
        #expect(confidence > 0.6)
        #expect(confidence <= 1)
    }

    @Test("Wake word transcript matching ignores similar words")
    func wakeWordMatching() {
        #expect(WakeWordDetector.transcriptContainsWakeWord("Hey Steve, what's up?", wakeWord: "steve"))
        #expect(WakeWordDetector.transcriptContainsWakeWord("steve", wakeWord: "steve"))
        #expect(WakeWordDetector.transcriptContainsWakeWord("Steve's weather", wakeWord: "steve"))
        #expect(!WakeWordDetector.transcriptContainsWakeWord("Steven is here", wakeWord: "steve"))
        #expect(!WakeWordDetector.transcriptContainsWakeWord("Hello there", wakeWord: "steve"))
    }

    @Test("Normalized RMS maps PCM buffers into 0...1")
    func normalizedRMS() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        let channel = try #require(buffer.floatChannelData?[0])
        for index in 0..<1024 {
            channel[index] = 0.1
        }
        let rms = VoiceSynthesizer.normalizedRMS(from: buffer)
        #expect(rms > 0.5 && rms < 0.7)

        let quiet = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        quiet.frameLength = 1024
        #expect(VoiceSynthesizer.normalizedRMS(from: quiet) == 0)

        let empty = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 0))
        #expect(VoiceSynthesizer.normalizedRMS(from: empty) == 0)
    }

    @Test("Speech rate is clamped to the synthesizer range")
    func rateClamp() {
        let veryFast = VoiceSynthesizer.clampedRate(100)
        let verySlow = VoiceSynthesizer.clampedRate(-5)
        #expect(veryFast >= verySlow)
        #expect(verySlow >= AVSpeechUtteranceMinimumSpeechRate)
        #expect(veryFast <= AVSpeechUtteranceMaximumSpeechRate)
        #expect(abs(VoiceSynthesizer.clampedRate(0.5) - AVSpeechUtteranceDefaultSpeechRate) < 0.001)
        #expect(VoiceSynthesizer.clampedRate(0.52) > AVSpeechUtteranceDefaultSpeechRate)
        #expect(VoiceSynthesizer.clampedRate(0.52) < AVSpeechUtteranceDefaultSpeechRate * 1.1)
    }

    @Test("Neural voice catalog maps identifiers, speed, and envelope")
    func neuralCatalog() {
        let supported = NeuralVoiceCatalog.isSupportedOnThisDevice
        let auto = NeuralVoiceCatalog.neuralVoiceID(for: nil)
        #expect(auto == (supported ? NeuralVoiceCatalog.defaultVoiceID : nil))
        let chosen = NeuralVoiceCatalog.neuralVoiceID(for: "neural:am_fenrir")
        #expect(chosen == (supported ? "am_fenrir" : nil))
        #expect(NeuralVoiceCatalog.neuralVoiceID(for: "com.apple.voice.compact.en-US.Samantha") == nil)
        #expect(NeuralVoiceCatalog.identifier(for: "am_michael") == "neural:am_michael")
        #expect(abs(NeuralVoiceCatalog.speed(for: 0.5) - 1.0) < 0.001)
        #expect(NeuralVoiceCatalog.speed(for: 0) >= 0.6)
        #expect(NeuralVoiceCatalog.speed(for: 1) <= 1.5)
        #expect(NeuralVoiceCatalog.voices.contains { $0.id == NeuralVoiceCatalog.defaultVoiceID })

        let envelope = VoiceSynthesizer.amplitudeEnvelope(samples: [Float](repeating: 0.2, count: 4800), sampleRate: 24000)
        #expect(envelope.count == 4)
        #expect(envelope.allSatisfy { $0 > 0.5 && $0 <= 1 })
        #expect(VoiceSynthesizer.amplitudeEnvelope(samples: [], sampleRate: 24000).isEmpty)
    }

    @MainActor
    @Test("Preferred voice honors explicit identifiers and stays English")
    func voiceSelection() {
        let settings = VoiceSettings(voiceIdentifier: "does.not.exist")
        let voice = VoiceSynthesizer.preferredVoice(for: settings)
        if let voice {
            #expect(voice.language.hasPrefix("en"))
            #expect(VoiceSynthesizer.isHumanLikeVoice(voice))
        }
        let voices = VoiceSynthesizer.availableEnglishVoices()
        #expect(voices.allSatisfy { $0.language.hasPrefix("en") })
        #expect(voices.allSatisfy { VoiceSynthesizer.isHumanLikeVoice($0) })
        #expect(!voices.contains { $0.identifier.lowercased().contains("eloquence") })
        #expect(VoiceSettings.default.pitch >= 0.9 && VoiceSettings.default.pitch < 1.0)
        #expect(VoiceSettings.default.rate >= 0.48 && VoiceSettings.default.rate <= 0.6)
        if let best = VoiceSynthesizer.preferredVoice(for: .default) {
            #expect(VoiceSynthesizer.isHumanLikeVoice(best))
        }
    }

    @MainActor
    @Test("Recognizer and synthesizer start idle and safe to stop")
    func idleState() {
        let recognizer = SpeechRecognizer()
        #expect(!recognizer.isListening)
        #expect(recognizer.transcript.isEmpty)
        recognizer.stop()

        let synthesizer = VoiceSynthesizer()
        #expect(!synthesizer.isSpeaking)
        #expect(synthesizer.amplitude == 0)
        synthesizer.stop()

        let audioSession = AudioSessionController()
        #expect(throws: Never.self) { try audioSession.configureForListening() }
        #expect(throws: Never.self) { try audioSession.configureForSpeaking() }
        audioSession.deactivate()
    }

    @MainActor
    @Test("Detector with stub model exposes state and stops cleanly")
    func detectorState() {
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), useSpeechFallback: false)
        #expect(!detector.isRunning)
        #expect(!detector.isPaused)
        #expect(!detector.usesSpeechFallback)
        detector.pause()
        detector.resume()
        #expect(!detector.isPaused)
        detector.stop()
    }

    @MainActor
    @Test("Synthesizer produces speech amplitude and finishes cleanly")
    func speechLifecycle() async {
        let synthesizer = VoiceSynthesizer()
        var peakAmplitude: Float = 0
        var finished = false
        synthesizer.onAmplitude = { value in
            peakAmplitude = max(peakAmplitude, value)
        }
        synthesizer.onFinish = {
            finished = true
        }

        // Use an explicit Apple system voice so the test never downloads neural models.
        let settings = VoiceSettings(voiceIdentifier: "com.apple.voice.compact.en-US.Samantha", pitch: 0.94, rate: 0.52)
        synthesizer.speak("Hello Steve. This is a speech test.", settings: settings)
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline && !finished {
            try? await Task.sleep(for: .milliseconds(50))
        }

        #expect(finished, "Speech synthesis did not finish in time")
        #expect(peakAmplitude > 0, "Speech synthesis produced no audio amplitude")
        #expect(!synthesizer.isSpeaking)
        #expect(synthesizer.amplitude == 0)
    }

    @MainActor
    @Test("Simulated recognizer listens without Speech permissions or system prompts")
    func simulatedRecognizer() async throws {
        let recognizer = SpeechRecognizer(simulated: true)
        #expect(recognizer.authorizationStatus == .authorized)
        let status = await recognizer.requestAuthorization()
        #expect(status == .authorized)

        var errors: [String] = []
        recognizer.onError = { errors.append($0) }
        try await recognizer.start()
        #expect(recognizer.isListening)
        recognizer.finishListening()
        #expect(!recognizer.isListening)
        #expect(errors == ["I didn't catch that. Please try again."])
    }

    @MainActor
    @Test("Pause during initial wake-word start releases the fallback and resume restarts it")
    func pauseDuringInitialWakeWordStart() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in
            try await detector.start()
        }
        #expect(await waitUntil { fake.startCount == 1 })
        #expect(!fake.isListening)

        detector.pause()
        #expect(detector.isPaused)
        #expect(fake.stopCount >= 1)
        #expect(!fake.isListening)

        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(!fake.isListening)
        #expect(detector.isRunning)
        #expect(detector.isPaused)

        detector.resume()
        #expect(!detector.isPaused)
        #expect(await waitUntil { fake.startCount == 2 })
        fake.releaseStarts()
        #expect(await waitUntil { fake.isListening })

        detector.stop()
        #expect(!fake.isListening)
    }

    @MainActor
    @Test("Pause then resume before initial start finishes keeps only one fallback active")
    func pauseAndResumeDuringInitialWakeWordStart() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in
            try await detector.start()
        }
        #expect(await waitUntil { fake.startCount == 1 })

        detector.pause()
        detector.resume()
        #expect(!detector.isPaused)
        #expect(await waitUntil { fake.startCount == 2 })

        // Release the initial start and the supervisor start: only the latest attempt may listen.
        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(await waitUntil { fake.isListening })
        #expect(detector.isRunning)

        detector.stop()
        #expect(!fake.isListening)
    }

    @MainActor
    @Test("Fallback supervisor restarts after a silence timeout")
    func wakeWordRestartsAfterSilence() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in
            try await detector.start()
        }
        #expect(await waitUntil { fake.startCount == 1 })
        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(await waitUntil { fake.isListening })

        // Silence ends the current recognition run without waking the assistant.
        fake.finishSilence()
        #expect(!fake.isListening)
        #expect(await waitUntil { fake.startCount == 2 })
        fake.releaseStarts()
        #expect(await waitUntil { fake.isListening })
        #expect(detector.isRunning)

        detector.stop()
        #expect(!fake.isListening)
    }

    @MainActor
    @Test("Fallback supervisor restarts after a non-wake final result")
    func wakeWordRestartsAfterFinalResult() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in
            try await detector.start()
        }
        #expect(await waitUntil { fake.startCount == 1 })
        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(await waitUntil { fake.isListening })

        // A final transcript without the wake word must not stop the supervisor.
        fake.finishWithTranscript("just talking")
        #expect(!fake.isListening)
        #expect(await waitUntil { fake.startCount == 2 })
        fake.releaseStarts()
        #expect(await waitUntil { fake.isListening })
        #expect(detector.isRunning)

        detector.stop()
        #expect(!fake.isListening)
    }

    @MainActor
    @Test("Wake transcript callback owns wake and barge-in transitions")
    func wakeTranscriptCallbackOwnsTransitions() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in try await detector.start() }
        #expect(await waitUntil { fake.startCount == 1 })
        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(await waitUntil { fake.isListening })

        var transcripts: [String] = []
        var wakeCount = 0
        detector.onWakeWordTranscript = { transcripts.append($0) }
        detector.onWakeWord = { wakeCount += 1 }

        // The transcript callback handles the request; the detector stays active
        // unless the callback pauses it (for barge-in).
        fake.onPartial?("Hey Steve, stop")
        #expect(transcripts == ["Hey Steve, stop"])
        #expect(wakeCount == 0)
        #expect(!detector.isPaused)

        // TTS echo that only mentions the name must not pause the listener.
        fake.onPartial?("My name is Steve")
        #expect(transcripts.count == 2)
        #expect(wakeCount == 0)
        #expect(!detector.isPaused)

        // Without a transcript callback, the default onWakeWord trigger still runs.
        detector.onWakeWordTranscript = nil
        fake.onPartial?("steve")
        #expect(wakeCount == 1)
        #expect(detector.isPaused)

        detector.stop()
        #expect(!fake.isListening)
    }

    @MainActor
    @Test("Pause keeps the fallback stopped and resume restarts it")
    func pauseAndResumeSteadyState() async {
        let fake = SuspendedFallbackRecognizer()
        let detector = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), fallback: fake)
        let startTask = Task { @MainActor in
            try await detector.start()
        }
        #expect(await waitUntil { fake.startCount == 1 })
        fake.releaseStarts()
        _ = try? await startTask.value
        #expect(await waitUntil { fake.isListening })

        detector.pause()
        #expect(detector.isPaused)
        #expect(!fake.isListening)
        let startsWhilePaused = fake.startCount
        try? await Task.sleep(for: .milliseconds(450))
        #expect(fake.startCount == startsWhilePaused, "Supervisor restarted the fallback while paused")

        detector.resume()
        #expect(!detector.isPaused)
        #expect(await waitUntil { fake.startCount == startsWhilePaused + 1 })
        fake.releaseStarts()
        #expect(await waitUntil { fake.isListening })

        detector.stop()
        #expect(!fake.isListening)
    }
}

@MainActor
private final class SuspendedFallbackRecognizer: WakeWordFallbackRecognizing {
    var isListening = false
    var startCount = 0
    var stopCount = 0
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private var startGeneration = 0
    private var pendingStarts: [CheckedContinuation<Void, Never>] = []

    func start() async throws {
        startCount += 1
        startGeneration &+= 1
        let attempt = startGeneration
        await withCheckedContinuation { continuation in
            pendingStarts.append(continuation)
        }
        guard attempt == startGeneration else { return }
        isListening = true
    }

    func stop() {
        stopCount += 1
        startGeneration &+= 1
        isListening = false
    }

    /// Simulates SpeechRecognizer's silence timeout ending a listening run.
    func finishSilence() {
        isListening = false
    }

    /// Simulates a final recognition transcript arriving without the wake word.
    func finishWithTranscript(_ text: String) {
        isListening = false
        onFinal?(text)
    }

    func releaseStarts() {
        let continuations = pendingStarts
        pendingStarts.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }
}

@MainActor
private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@Suite("Speech cleanup and language routing")
struct SpeechCleanupTests {
    @Test("Cleans markdown, lists, links, code blocks, and emoji for speech")
    func cleanForSpeech() {
        let raw = """
        ## Today
        - **First** item
        - Second item with [link](https://example.com) 🎉
        1. Third https://example.com/raw

        ```swift
        let x = 1
        ```
        """
        let cleaned = SpeechTextCleaner.cleanForSpeech(raw)
        #expect(cleaned == "Today. First item. Second item with link. Third")
    }

    @Test("Splits sentences and respects abbreviations")
    func sentenceSplitting() {
        let sentences = SpeechTextCleaner.sentences(from: "Hello there. Dr. Smith is here! Ready? Yes.")
        #expect(sentences == ["Hello there.", "Dr. Smith is here!", "Ready?", "Yes."])
    }

    @Test("Normalizes Persian script before speech")
    func persianSpeechCleanup() {
        let cleaned = SpeechTextCleaner.cleanForSpeech("سَلام! اين يک آزمونِ كوچك است.")
        #expect(cleaned == "سلام! این یک آزمون کوچک است.")
    }

    @Test("Speech recognizer switches locale without restarting")
    @MainActor
    func localeUpdate() {
        let recognizer = SpeechRecognizer(locale: Locale(identifier: "en-US"), simulated: true)
        #expect(recognizer.locale.identifier == "en-US")
        recognizer.updateLocale(Locale(identifier: "fa-IR"))
        #expect(recognizer.locale.identifier == "fa-IR")
    }
}
