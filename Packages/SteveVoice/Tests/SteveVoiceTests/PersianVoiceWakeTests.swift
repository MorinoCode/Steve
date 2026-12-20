import Foundation
import AVFoundation
import Testing
import SteveCore
@testable import SteveVoice

@Suite("Persian voice support")
struct PersianVoiceTests {
    private func candidate(
        _ name: String,
        _ language: String,
        _ quality: PersianVoiceQuality,
        id: String? = nil,
        humanLike: Bool = true
    ) -> PersianVoiceCandidate {
        PersianVoiceCandidate(
            identifier: id ?? "com.apple.voice.\(language).\(name)",
            name: name,
            language: language,
            quality: quality,
            isHumanLike: humanLike
        )
    }

    @Test("Persian voices rank Siri Natural above Premium, Enhanced, and compact")
    func rankingOrder() {
        let voices = [
            candidate("Compact", "fa-IR", .compact),
            candidate("Enhanced", "fa-IR", .enhanced),
            candidate("Premium", "fa-IR", .premium),
            candidate("Siri", "fa-IR", .siriNatural, id: "com.apple.ttsbundle.siri.natural.fa-IR.voice"),
            candidate("English", "en-US", .premium),
            candidate("Novelty", "fa-IR", .premium, humanLike: false),
            candidate("Dari", "fa-AF", .enhanced),
        ]
        let ranked = PersianVoiceSupport.rankedCandidates(from: voices)
        #expect(ranked.map(\.name) == ["Siri", "Premium", "Enhanced", "Dari", "Compact"])
        #expect(ranked.allSatisfy { PersianVoiceSupport.isPersianLanguage($0.language) })
        #expect(ranked.allSatisfy { $0.isHumanLike })
    }

    @Test("Persian ranking prefers fa-IR over other Persian tags at equal quality and deduplicates names")
    func rankingExactLanguageAndDedupe() {
        let voices = [
            candidate("Dari", "fa-AF", .premium, id: "a"),
            candidate("Dari", "fa-IR", .premium, id: "b"),
            candidate("Dari", "fa-IR", .compact, id: "c"),
            candidate("Other", "fa", .enhanced, id: "d"),
        ]
        let ranked = PersianVoiceSupport.rankedCandidates(from: voices, language: "fa-IR")
        #expect(ranked.map(\.identifier) == ["b", "a", "d"])
        #expect(ranked.first?.language == "fa-IR")
        #expect(ranked.first?.quality == .premium)
    }

    @Test("Quality classification recognizes Siri, raw quality tiers, and novelty voices")
    func qualityClassification() {
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.ttsbundle.siri.natural.fa-IR.x", rawQuality: 1) == .siriNatural)
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.voice.premium.fa-IR.a", rawQuality: 3) == .premium)
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.voice.enhanced.fa-IR.a", rawQuality: 2) == .enhanced)
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.voice.compact.fa-IR.a", rawQuality: 1) == .compact)
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.speech.synthesis.voice.Fred", rawQuality: 3) == .unknown)
        #expect(PersianVoiceSupport.quality(identifier: "com.apple.eloquence.fa-IR.sample", rawQuality: 3) == .unknown)
        #expect(PersianVoiceSupport.isPersianLanguage("fa_IR"))
        #expect(PersianVoiceSupport.isPersianLanguage("fa-AF"))
        #expect(!PersianVoiceSupport.isPersianLanguage("en-US"))
    }

    @Test("Persian status reports install guidance when no voice exists")
    func missingVoiceGuidance() {
        let status = PersianVoiceSupport.status(for: [])
        #expect(status.needsInstall)
        #expect(!status.hasPersianVoice)
        #expect(!status.isNatural)
        #expect(status.summary.contains("No Persian system voice"))
        #expect(status.guidance.contains("Accessibility"))
        #expect(status.installSteps.count == 4)
        #expect(status.installSteps.joined(separator: " ").contains("Premium or Enhanced"))
        #expect(!status.settingsPath.isEmpty)
    }

    @Test("Persian status explains a compact voice and reports a natural voice when present")
    func statusQualitySummaries() {
        let compact = PersianVoiceSupport.status(for: [candidate("Sara", "fa-IR", .compact)])
        #expect(compact.hasPersianVoice)
        #expect(!compact.isNatural)
        #expect(!compact.hasHighQualityVoice)
        #expect(compact.summary.contains("more natural"))

        let enhanced = PersianVoiceSupport.status(for: [candidate("Sara", "fa-IR", .enhanced)])
        #expect(!enhanced.isNatural)
        #expect(enhanced.hasHighQualityVoice)

        let premium = PersianVoiceSupport.status(for: [candidate("Sara", "fa-IR", .premium)])
        #expect(premium.isNatural)
        #expect(premium.hasHighQualityVoice)
        #expect(premium.summary.contains("Persian voice ready"))
        #expect(premium.guidance.contains("Install a more natural Persian voice"))
    }

    @Test("Synthesizer exposes Persian status and picks a Persian voice when one exists")
    @MainActor
    func synthesizerPersianSelection() throws {
        let status = VoiceSynthesizer.persianVoiceStatus()
        let expected = PersianVoiceSupport.status()
        #expect(status.candidates.map(\.identifier) == expected.candidates.map(\.identifier))
        #expect(VoiceSynthesizer.isPersianLanguage("fa-IR"))
        #expect(VoiceSynthesizer.isPersianLanguage("fa_IR"))
        #expect(!VoiceSynthesizer.isPersianLanguage("en-US"))

        let englishOnly = VoiceSettings(voiceIdentifier: "com.apple.voice.compact.en-US.Samantha")
        let chosen = VoiceSynthesizer.preferredVoice(for: englishOnly, language: "fa-IR")
        if status.selected != nil {
            let persian = try #require(chosen)
            #expect(persian.language.lowercased().hasPrefix("fa"))
            #expect(VoiceSynthesizer.isHumanLikeVoice(persian))
        } else if let chosen {
            // A system fallback for fa-IR may still be returned; it must never be
            // an unrelated English voice when it claims to be Persian.
            #expect(chosen.language.lowercased().hasPrefix("fa") || chosen.language.lowercased().hasPrefix("en"))
        }
    }
}

@Suite("Voice activity gate and tuning")
struct VoiceActivityGateTests {
    private func sine(amplitude: Double, seconds: Double = 0.1, sampleRate: Double = 16_000) -> [Float] {
        let count = max(1, Int(seconds * sampleRate))
        return (0..<count).map { index in
            Float(sin(2 * Double.pi * 220 * Double(index) / sampleRate) * amplitude)
        }
    }

    @Test("RMS matches sine amplitude and empty input is zero")
    func rms() {
        #expect(VoiceActivityGate.rms([]) == 0)
        let loud = sine(amplitude: 0.5, seconds: 0.05)
        let rms = VoiceActivityGate.rms(loud)
        #expect(abs(rms - 0.5 / sqrt(2)) < 0.01)
    }

    @Test("Silence and quiet noise never open the gate")
    func silenceDoesNotTrigger() {
        var gate = VoiceActivityGate()
        let silence = [Float](repeating: 0, count: 1600)
        for _ in 0..<5 {
            let triggered = gate.process(samples: silence, sampleRate: 16_000)
            #expect(!triggered)
        }
        let quiet = sine(amplitude: 0.005)
        for _ in 0..<10 {
            let triggered = gate.process(samples: quiet, sampleRate: 16_000)
            #expect(!triggered)
        }
        #expect(!gate.isSpeechDetected)
        #expect(gate.noiseFloor < gate.configuration.maximumNoiseFloor)
    }

    @Test("Sustained speech opens the gate after the minimum speech duration")
    func sustainedSpeechTriggers() {
        var gate = VoiceActivityGate(configuration: .init(minimumSpeechSeconds: 0.15))
        let chunk = sine(amplitude: 0.2, seconds: 0.1)
        let first = gate.process(samples: chunk, sampleRate: 16_000)
        #expect(!first)
        let second = gate.process(samples: chunk, sampleRate: 16_000)
        #expect(second)
        #expect(gate.isSpeechDetected)
        // Latched until reset, so the detector does not race back to waiting.
        let latched = gate.process(samples: chunk, sampleRate: 16_000)
        #expect(latched)
        gate.reset()
        #expect(!gate.isSpeechDetected)
    }

    @Test("A short click does not trigger and resets accumulated speech")
    func shortClickDoesNotTrigger() {
        var gate = VoiceActivityGate(configuration: .init(minimumSpeechSeconds: 0.15))
        let click = sine(amplitude: 0.5, seconds: 0.05)
        let quiet = sine(amplitude: 0.001, seconds: 0.1)
        let click1 = gate.process(samples: click, sampleRate: 16_000)
        #expect(!click1)
        let resets = gate.process(samples: quiet, sampleRate: 16_000)
        #expect(!resets)
        let click2 = gate.process(samples: click, sampleRate: 16_000)
        #expect(!click2)
        let click3 = gate.process(samples: click, sampleRate: 16_000)
        #expect(!click3)
        #expect(!gate.isSpeechDetected)
    }

    @Test("Higher sensitivity detects quieter speech")
    func sensitivityChangesThreshold() {
        let quietSpeech = sine(amplitude: 0.02, seconds: 0.2)
        var low = VoiceActivityGate(configuration: .init(sensitivity: 0, minimumSpeechSeconds: 0.1))
        var high = VoiceActivityGate(configuration: .init(sensitivity: 1, minimumSpeechSeconds: 0.1))
        let lowTriggered = low.process(samples: quietSpeech, sampleRate: 16_000)
        let highTriggered = high.process(samples: quietSpeech, sampleRate: 16_000)
        #expect(!lowTriggered)
        #expect(highTriggered)
        #expect(high.configuration.baseRMSThreshold < low.configuration.baseRMSThreshold)
        #expect(low.threshold >= low.configuration.minimumRMSFloor)
    }

    @Test("Background noise raises the adaptive floor without crossing the cap")
    func noiseFloorAdaptation() {
        var gate = VoiceActivityGate(configuration: .init(
            sensitivity: 0.5,
            minimumSpeechSeconds: 0.15,
            minimumRMSFloor: 0.004,
            maximumNoiseFloor: 0.02
        ))
        let steadyNoise = sine(amplitude: 0.02)
        for _ in 0..<100 {
            let triggered = gate.process(samples: steadyNoise, sampleRate: 16_000)
            #expect(!triggered)
        }
        #expect(gate.noiseFloor <= 0.02)
        #expect(gate.noiseFloor > 0.004)
    }

    @Test("Audio resampler converts 48 kHz to 16 kHz and keeps the signal shape")
    func audioResampler() {
        #expect(AudioResampler.resample([], from: 48000, to: 16000).isEmpty)
        let same = [Float](repeating: 0.25, count: 100)
        #expect(AudioResampler.resample(same, from: 16000, to: 16000) == same)
        let loud = (0..<4800).map { index in Float(sin(Double(index) * 0.05)) * 0.4 }
        let output = AudioResampler.resample(loud, from: 48000, to: 16000)
        #expect(output.count == 1600)
        let inputRMS = VoiceActivityGate.rms(Array(loud.prefix(1600)))
        let outputRMS = VoiceActivityGate.rms(output)
        #expect(abs(inputRMS - outputRMS) < 0.05)
        #expect(output.allSatisfy { $0 >= -0.41 && $0 <= 0.41 })
    }

    @Test("Wake word window keeps only the newest samples and reports readiness")
    func wakeWindowAccumulator() {
        var window = WakeWordWindowAccumulator(sampleCount: 5)
        #expect(!window.isReady)
        #expect(window.append([1, 2]) == nil)
        #expect(!window.isReady)
        #expect(window.append([3]) == nil)
        let ready = window.append([4, 5, 6])
        #expect(window.isReady)
        #expect(ready == [2, 3, 4, 5, 6])
        #expect(window.samples == [2, 3, 4, 5, 6])
        #expect(window.append([]) == [2, 3, 4, 5, 6])
        window.reset()
        #expect(window.samples.isEmpty)
        #expect(!window.isReady)
    }

    @Test("Bundled CoreML wake-word model loads and rejects silence")
    func bundledWakeWordModel() throws {
        let model = try #require(CoreMLWakeWordModel(), "SteveWakeWord.mlmodelc should be bundled in SteveVoice resources")
        #expect(model.isRealModel)
        #expect(model.expectedSampleRate == 16000)
        #expect(model.expectedSampleCount == 15600)
        #expect(model.displayName.contains("Trained"))
        let silence = [Float](repeating: 0, count: 15600)
        let silentConfidence = model.confidence(in: silence, sampleRate: 16000)
        #expect(silentConfidence < 0.2)
        let resampledSilence = model.confidence(in: [Float](repeating: 0, count: 46800), sampleRate: 48000)
        #expect(resampledSilence < 0.2)
    }

    @Test("Detector exposes whether the trained model or speech fallback is active")
    @MainActor
    func detectorEngineDescription() {
        let energy = WakeWordDetector(model: EnergyHeuristicWakeWordModel(), useSpeechFallback: false)
        #expect(!energy.usesTrainedModel)
        #expect(energy.engineDescription == "Energy heuristic")
        if let real = CoreMLWakeWordModel() {
            let trained = WakeWordDetector(model: real, useSpeechFallback: true)
            #expect(trained.usesTrainedModel)
            #expect(!trained.usesSpeechFallback)
            #expect(trained.engineDescription.contains("Trained"))
            #expect(trained.confidenceThreshold == WakeWordDetector.recommendedConfidenceThreshold)
            #expect(trained.confidenceThreshold == 0.7)
            #expect(trained.minimumConsecutiveHits == 2)
            trained.stop()
        }
        energy.stop()
    }

    @Test("Wake word transcript matching still works with the new tuning API")
    @MainActor
    func tuningAndDetectorDefaults() {
        let tuning = VoiceInteractionTuning.default
        #expect(tuning.voiceActivityGateEnabled)
        #expect(tuning.wakeCooldown == 2.0)
        #expect(tuning.followUpSilenceTimeout == 7.0)
        #expect(tuning.followUpStartTimeout == 8.0)
        #expect(tuning.listeningStartTimeout == 8.0)
        #expect(tuning.resumeAfterSpeechDelay == 0.7)
        #expect(tuning.voiceActivityGateConfiguration.minimumSpeechSeconds == tuning.voiceActivityMinimumSpeechSeconds)

        let clamped = VoiceInteractionTuning(
            voiceActivitySensitivity: 4,
            followUpSilenceTimeout: 0,
            gatePollInterval: 0
        )
        #expect(clamped.voiceActivitySensitivity == 1)
        #expect(clamped.followUpSilenceTimeout >= 1)
        #expect(clamped.gatePollInterval >= 0.02)

        let disabledFallback = WakeWordDetector(
            model: EnergyHeuristicWakeWordModel(),
            useSpeechFallback: false,
            tuning: tuning
        )
        #expect(!disabledFallback.usesSpeechFallback)
        #expect(!disabledFallback.usesVoiceActivityGate)

        let stub = GatedFallbackStub()
        let detector = WakeWordDetector(
            model: EnergyHeuristicWakeWordModel(),
            fallback: stub,
            tuning: VoiceInteractionTuning(voiceActivityGateEnabled: true, voiceActivitySensitivity: 0.9)
        )
        // The internal test initializer keeps the deterministic supervisor path.
        #expect(!detector.usesVoiceActivityGate)
        #expect(detector.tuning.voiceActivitySensitivity == 0.9)
        detector.stop()
        #expect(WakeWordDetector.transcriptContainsWakeWord("Hey Steve, stop"))
        #expect(!WakeWordDetector.transcriptContainsWakeWord("Steven"))
    }
}

@MainActor
private final class GatedFallbackStub: WakeWordFallbackRecognizing {
    var isListening = false
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var prepared = false

    func prepareForListening() async throws {
        prepared = true
    }

    func start() async throws {
        isListening = true
    }

    func stop() {
        isListening = false
    }
}
