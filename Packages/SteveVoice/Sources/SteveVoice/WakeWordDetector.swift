import Foundation
import AVFoundation
import CoreML
import Observation
import SteveCore

/// A keyword-spotting model for the "Steve" wake word.
public protocol WakeWordModel: Sendable {
    /// Returns a confidence in `0...1` that the audio window contains the wake word.
    func confidence(in samples: [Float], sampleRate: Double) -> Float
    /// `true` when backed by a trained CoreML model, `false` for the development heuristic.
    var isRealModel: Bool { get }
    /// Sample rate the model expects, or `nil` when it accepts any rate.
    var expectedSampleRate: Double? { get }
    /// Number of samples in one model window, or `nil` when the model accepts any length.
    var expectedSampleCount: Int? { get }
    /// Short engine name for Settings and diagnostics.
    var displayName: String { get }
}

public extension WakeWordModel {
    var expectedSampleRate: Double? { nil }
    var expectedSampleCount: Int? { nil }
    var displayName: String { isRealModel ? "Trained wake-word model" : "Energy heuristic" }
}

/// Pure linear resampler used to turn microphone audio into the sample rate a
/// wake-word model expects (CreateML sound classifiers use 16 kHz).
public enum AudioResampler {
    public static func resample(_ samples: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard !samples.isEmpty, sourceRate > 0, targetRate > 0 else { return [] }
        if abs(sourceRate - targetRate) < 0.5 { return samples }
        let ratio = targetRate / sourceRate
        let outputCount = max(1, Int((Double(samples.count) * ratio).rounded()))
        var output = [Float](repeating: 0, count: outputCount)
        let lastIndex = samples.count - 1
        for index in 0..<outputCount {
            let position = Double(index) / ratio
            let lower = min(Int(position), lastIndex)
            let upper = min(lower + 1, lastIndex)
            let fraction = Float(position - Double(lower))
            let a = samples[lower]
            let b = samples[upper]
            output[index] = a + (b - a) * fraction
        }
        return output
    }
}

/// Keeps a rolling window of the newest samples so a fixed-size model always
/// receives a full, correctly aligned window.
public struct WakeWordWindowAccumulator: Sendable {
    public let sampleCount: Int
    public private(set) var samples: [Float] = []

    public init(sampleCount: Int) {
        self.sampleCount = max(1, sampleCount)
    }

    /// True once the window holds enough samples for one model pass.
    public var isReady: Bool { samples.count >= sampleCount }

    /// Appends new samples and keeps only the newest `sampleCount` samples.
    /// Returns the full window when it is ready, otherwise `nil`.
    @discardableResult
    public mutating func append(_ newSamples: [Float]) -> [Float]? {
        guard !newSamples.isEmpty else { return isReady ? samples : nil }
        samples.append(contentsOf: newSamples)
        if samples.count > sampleCount {
            samples.removeFirst(samples.count - sampleCount)
        }
        return isReady ? samples : nil
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }
}

/// Energy heuristic used during development until the CoreML keyword spotter is trained.
/// The detector normally pairs this with the on-device `SpeechRecognizer` fallback,
/// which checks the transcript for the wake word.
public struct EnergyHeuristicWakeWordModel: WakeWordModel {
    public init() {}

    public var isRealModel: Bool { false }

    public func confidence(in samples: [Float], sampleRate: Double) -> Float {
        guard !samples.isEmpty, sampleRate > 0 else { return 0 }
        var energy: Float = 0
        for sample in samples {
            energy += sample * sample
        }
        let rms = sqrt(energy / Float(samples.count))
        return min(1, max(0, (rms - 0.02) / 0.08))
    }
}

/// Loads the trained `SteveWakeWord.mlmodelc` from the SteveVoice resource bundle
/// (or an app bundle override) and runs keyword spotting on 16 kHz audio.
public final class CoreMLWakeWordModel: WakeWordModel, @unchecked Sendable {
    private let model: MLModel
    public let inputName: String
    public let inputShape: [NSNumber]
    public let inputLength: Int
    public let outputName: String?
    public let probabilityOutputName: String?
    public let positiveLabel: String

    public var isRealModel: Bool { true }
    public var expectedSampleRate: Double? { 16000 }
    public var expectedSampleCount: Int? { inputLength }
    public var displayName: String { "Trained wake-word model" }

    /// Loads a compiled model named `SteveWakeWord` (`.mlmodelc`). Checks the
    /// main app bundle first so a custom model can override the bundled package
    /// resource without code changes.
    public init?(modelName: String = "SteveWakeWord", bundle: Bundle? = nil) {
        let bundles: [Bundle]
        if let bundle {
            bundles = [bundle]
        } else {
            bundles = [Bundle.main, Bundle.module]
        }
        var modelURL: URL?
        for candidate in bundles {
            if let url = candidate.url(forResource: modelName, withExtension: "mlmodelc") {
                modelURL = url
                break
            }
        }
        guard let modelURL,
              let loaded = try? MLModel(contentsOf: modelURL) else {
            return nil
        }
        let description = loaded.modelDescription
        guard let input = description.inputDescriptionsByName.first(where: { $0.value.type == .multiArray }),
              let constraint = input.value.multiArrayConstraint else {
            return nil
        }
        self.model = loaded
        self.inputName = input.key
        let shape = constraint.shape.isEmpty ? [NSNumber(value: 16000)] : constraint.shape
        self.inputShape = shape
        var total = 1
        for dimension in shape {
            total *= max(1, dimension.intValue)
        }
        self.inputLength = max(1, total)

        // CreateML sound classifiers output `target` (String) and
        // `targetProbability` (Dictionary). Other CoreML models can output a
        // single multi-array score; both shapes are supported.
        let probabilityOutput = description.outputDescriptionsByName
            .first(where: { $0.value.type == .dictionary })?.key
        self.probabilityOutputName = probabilityOutput
        self.positiveLabel = "wake"
        self.outputName = description.outputDescriptionsByName.keys.sorted().first
    }

    public func confidence(in samples: [Float], sampleRate: Double) -> Float {
        var prepared = samples
        if let expectedRate = expectedSampleRate, sampleRate > 0, abs(sampleRate - expectedRate) > 0.5 {
            prepared = AudioResampler.resample(samples, from: sampleRate, to: expectedRate)
        }
        guard let multiArray = try? MLMultiArray(shape: inputShape, dataType: .float32) else {
            return 0
        }
        let count = multiArray.count
        for index in 0..<count {
            let value: Float = index < prepared.count ? prepared[index] : 0
            multiArray[index] = NSNumber(value: value)
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: multiArray)]),
              let prediction = try? model.prediction(from: provider) else {
            return 0
        }
        if let probabilityOutputName,
           let dictionary = prediction.featureValue(for: probabilityOutputName)?.dictionaryValue {
            var wake: Float?
            var maximum: Float = 0
            for (key, value) in dictionary {
                let name = String(describing: key)
                let probability = value.floatValue
                maximum = max(maximum, probability)
                if name.caseInsensitiveCompare(positiveLabel) == .orderedSame {
                    wake = probability
                }
            }
            if let wake {
                return min(max(wake, 0), 1)
            }
            // If a custom model uses another label name, fall back to the
            // strongest class score instead of reporting zero.
            return min(max(maximum, 0), 1)
        }
        if let outputName,
           let output = prediction.featureValue(for: outputName)?.multiArrayValue,
           output.count > 0 {
            if output.count == 1 {
                return min(max(output[0].floatValue, 0), 1)
            }
            var maximum: Float = 0
            for index in 0..<output.count {
                maximum = max(maximum, output[index].floatValue)
            }
            return min(max(maximum, 0), 1)
        }
        return 0
    }
}

/// Lock-protected rolling sample buffer shared between the audio thread and analysis task.
final class AudioSampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []

    func append(_ newSamples: [Float]) {
        lock.lock()
        samples.append(contentsOf: newSamples)
        // Keep at most ~3 seconds of 48 kHz audio to bound memory.
        if samples.count > 144_000 {
            samples.removeFirst(samples.count - 144_000)
        }
        lock.unlock()
    }

    func drain() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let drained = samples
        samples.removeAll(keepingCapacity: true)
        return drained
    }

    func clear() {
        lock.lock()
        samples.removeAll(keepingCapacity: false)
        lock.unlock()
    }
}

/// Minimal fallback recognizer interface used by the wake-word loop.
@MainActor
protocol WakeWordFallbackRecognizing: AnyObject {
    var isListening: Bool { get }
    var onPartial: ((String) -> Void)? { get set }
    var onFinal: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start() async throws
    /// Requests permission and prepares audio capture before the low-power gate starts.
    func prepareForListening() async throws
    func stop()
}

extension WakeWordFallbackRecognizing {
    /// Fakes and non-system fallbacks need no permission preparation.
    func prepareForListening() async throws {}
}

extension SpeechRecognizer: WakeWordFallbackRecognizing {}

/// Low-power wake word listener built on `AVAudioEngine` plus a pluggable spotter.
///
/// - macOS: runs continuously while enabled (menu bar agent).
/// - iOS: runs only while the app is in the foreground, as required by App Review.
/// - Without a trained CoreML model, it falls back to continuous on-device speech
///   recognition and watches the transcripts for "Steve" or "Hey Steve".
/// - Microphone and Speech Recognition permission are requested by the fallback
///   recognizer the first time the listener starts.
@MainActor
@Observable
public final class WakeWordDetector: NSObject {
    public private(set) var isRunning = false
    public private(set) var isPaused = false
    public private(set) var lastConfidence: Float = 0

    public var wakeWord: String = "steve"
    /// Confidence threshold selected by the multi-voice calibration evaluation
    /// in `App/Resources/MLModels/WAKE_WORD_EVALUATION.md`. Two consecutive
    /// windows must meet or exceed this value to wake.
    public static let recommendedConfidenceThreshold: Float = 0.7
    public var confidenceThreshold: Float = 0.7
    public var onWakeWord: (() -> Void)?
    /// Receives the fallback transcript that matched the wake word, so callers
    /// can support voice barge-in ("Hey Steve, stop") and reply-language handling.
    /// When set, the callback owns the transition (starting listening, sending a
    /// request, or pausing for barge-in); the default `onWakeWord` is not fired.
    public var onWakeWordTranscript: ((String) -> Void)?
    public var onError: ((String) -> Void)?

    public let model: any WakeWordModel
    public let fallbackRecognizer: SpeechRecognizer?
    private let fallback: (any WakeWordFallbackRecognizing)?
    /// Two matching model windows are required so a single click or cough does
    /// not wake Steve. The old energy heuristic still needs one hit.
    public var minimumConsecutiveHits: Int = 2
    /// True when a trained CoreML model is bundled and active.
    public var usesTrainedModel: Bool { model.isRealModel }
    /// Short engine name for Settings and diagnostics.
    public var engineDescription: String {
        if model.isRealModel { return model.displayName }
        return usesSpeechFallback ? "On-device speech recognition" : model.displayName
    }
    private var windowAccumulator: WakeWordWindowAccumulator?
    private var consecutiveHits = 0

    private let audioEngine = AVAudioEngine()
    private let sampleBox = AudioSampleBuffer()
    private var analysisTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?
    private var cooldownUntil: Date = .distantPast
    private var isTapInstalled = false
    private var sampleRate: Double = 48000
    /// Invalidates in-flight fallback starts and stale supervisors on pause/resume/stop.
    private var fallbackEpoch = 0
    private var gateTask: Task<Void, Never>?
    private var voiceActivityGate: VoiceActivityGate
    /// True only when this detector was created with a real speech fallback and
    /// the low-power voice-activity gate was requested.
    private let gateCapable: Bool
    /// Shared timing and sensitivity knobs. The app can read the follow-up
    /// values and adjust wake sensitivity without changing the detector API.
    public var tuning: VoiceInteractionTuning

    public init(
        model: (any WakeWordModel)? = nil,
        useSpeechFallback: Bool = true,
        useVoiceActivityGate: Bool = true,
        tuning: VoiceInteractionTuning = .default
    ) {
        let resolvedModel: any WakeWordModel
        if let model {
            resolvedModel = model
        } else if let coreML = CoreMLWakeWordModel() {
            resolvedModel = coreML
        } else {
            resolvedModel = EnergyHeuristicWakeWordModel()
        }
        let wantsFallback = useSpeechFallback && !resolvedModel.isRealModel
        let recognizer = wantsFallback ? SpeechRecognizer() : nil
        // Keep the fallback listening for a long stretch without restarting;
        // a wake word match arrives through partial results immediately.
        recognizer?.startTimeout = 60
        recognizer?.contextualStrings = ["Steve", "Hey Steve"]
        self.model = resolvedModel
        self.fallbackRecognizer = recognizer
        self.fallback = recognizer
        self.gateCapable = wantsFallback && useVoiceActivityGate
        self.tuning = tuning
        self.voiceActivityGate = VoiceActivityGate(configuration: tuning.voiceActivityGateConfiguration)
        super.init()
        if resolvedModel.isRealModel {
            confidenceThreshold = Self.recommendedConfidenceThreshold
        }
        wireFallback(recognizer)
    }

    init(
        model: any WakeWordModel,
        fallback: any WakeWordFallbackRecognizing,
        tuning: VoiceInteractionTuning = .default
    ) {
        self.model = model
        self.fallbackRecognizer = fallback as? SpeechRecognizer
        self.fallbackRecognizer?.contextualStrings = ["Steve", "Hey Steve"]
        self.fallback = fallback
        self.gateCapable = false
        self.tuning = tuning
        self.voiceActivityGate = VoiceActivityGate(configuration: tuning.voiceActivityGateConfiguration)
        super.init()
        wireFallback(fallback)
    }

    /// True when the detector is currently using the low-power audio gate.
    public var usesVoiceActivityGate: Bool {
        gateCapable && tuning.voiceActivityGateEnabled && usesSpeechFallback
    }

    private func wireFallback(_ recognizer: (any WakeWordFallbackRecognizing)?) {
        guard let recognizer else { return }
        recognizer.onPartial = { [weak self] text in
            self?.handleFallbackTranscript(text)
        }
        recognizer.onFinal = { [weak self] text in
            self?.handleFallbackTranscript(text)
        }
        recognizer.onError = { _ in }
    }

    /// True when detection relies on the speech-recognition fallback instead of a CoreML model.
    public var usesSpeechFallback: Bool {
        fallback != nil && !model.isRealModel
    }

    private var shouldUseVoiceActivityGate: Bool {
        usesVoiceActivityGate
    }

    /// Token-level matcher so "Steven" does not trigger the "Steve" wake word.
    public nonisolated static func transcriptContainsWakeWord(_ transcript: String, wakeWord: String = "steve") -> Bool {
        let tokens = transcript.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return tokens.contains(wakeWord.lowercased())
    }

    public func start() async throws {
        if isRunning {
            resume()
            return
        }
        isPaused = false
        lastConfidence = 0
        fallbackEpoch &+= 1
        let epoch = fallbackEpoch

        if usesSpeechFallback, let fallback {
            isRunning = true
            if shouldUseVoiceActivityGate {
                do {
                    try await fallback.prepareForListening()
                } catch {
                    guard isRunning, !isPaused, epoch == fallbackEpoch else { return }
                    isRunning = false
                    throw error
                }
                guard isRunning, !isPaused, epoch == fallbackEpoch else { return }
                if beginVoiceActivityWaiting(epoch: epoch) {
                    return
                }
                // If the audio gate cannot capture input, use the existing
                // continuous speech-recognition listener instead of going silent.
            }
            do {
                try await fallback.start()
            } catch {
                guard isRunning, !isPaused, epoch == fallbackEpoch else { return }
                isRunning = false
                throw error
            }
            guard isRunning, !isPaused, epoch == fallbackEpoch else { return }
            startFallbackSupervisor(epoch: epoch)
            return
        }

        isRunning = true
        if !usesSpeechFallback {
            let granted = await ensureMicrophonePermission()
            guard isRunning, !isPaused, epoch == fallbackEpoch else { return }
            guard granted else {
                isRunning = false
                throw SpeechRecognizerError.notAuthorized
            }
        }
        do {
            try startCoreMLCapture()
        } catch {
            isRunning = false
            throw error
        }
        startAnalysisLoop()
    }

    /// Requests microphone access before the CoreML detector touches AVAudioEngine.
    private func ensureMicrophonePermission() async -> Bool {
        #if os(iOS)
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
        #elseif os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
        #else
        return false
        #endif
    }

    /// Releases the microphone while the assistant is listening, thinking, or
    /// speaking. Call `resume()` when the assistant returns to idle.
    public func pause() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        lastConfidence = 0
        fallbackEpoch &+= 1
        stopGateWork()
        stopFallbackWork()
        stopCoreMLCapture()
    }

    /// Re-opens the microphone after `pause()` without requiring a new permission
    /// flow or a fresh `start()` call.
    public func resume() {
        guard isRunning, isPaused else { return }
        isPaused = false
        cooldownUntil = Date().addingTimeInterval(tuning.resumeCooldown)
        fallbackEpoch &+= 1
        let epoch = fallbackEpoch
        if usesSpeechFallback {
            if shouldUseVoiceActivityGate {
                stopGateWork()
                stopFallbackWork()
                stopCoreMLCapture()
                if beginVoiceActivityWaiting(epoch: epoch) {
                    return
                }
            }
            startFallbackSupervisor(epoch: epoch)
        } else {
            do {
                try startCoreMLCapture()
                startAnalysisLoop()
            } catch {
                stop()
                onError?(error.localizedDescription)
            }
        }
    }

    public func stop() {
        guard isRunning || isPaused || isTapInstalled || analysisTask != nil || fallbackTask != nil || gateTask != nil else { return }
        isRunning = false
        isPaused = false
        lastConfidence = 0
        cooldownUntil = .distantPast
        fallbackEpoch &+= 1
        stopGateWork()
        stopFallbackWork()
        stopCoreMLCapture()
    }

    // MARK: - Private

    /// Stops the low-power gate task. The shared audio capture is stopped by
    /// `stopCoreMLCapture()` or when the gate hands off to recognition.
    private func stopGateWork() {
        gateTask?.cancel()
        gateTask = nil
    }

    /// Opens the microphone only for the lightweight energy gate. When speech is
    /// sustained, the gate stops capturing and starts the speech fallback.
    /// Returns false when audio capture cannot start, so the caller can use the
    /// existing continuous recognizer path.
    private func beginVoiceActivityWaiting(epoch: Int) -> Bool {
        stopGateWork()
        guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { return true }
        stopCoreMLCapture()
        do {
            try startCoreMLCapture()
        } catch {
            return false
        }
        voiceActivityGate = VoiceActivityGate(configuration: tuning.voiceActivityGateConfiguration)
        gateTask = Task { [weak self] in
            await self?.runVoiceActivityGate(epoch: epoch)
        }
        return true
    }

    private func runVoiceActivityGate(epoch: Int) async {
        let pollNanoseconds = UInt64(max(0.02, tuning.gatePollInterval) * 1_000_000_000)
        while !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch {
            try? await Task.sleep(nanoseconds: pollNanoseconds)
            guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { return }
            let samples = sampleBox.drain()
            guard !samples.isEmpty else { continue }
            if voiceActivityGate.process(samples: samples, sampleRate: sampleRate) {
                stopCoreMLCapture()
                gateTask = nil
                guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { return }
                startFallbackSupervisor(epoch: epoch)
                return
            }
        }
    }

    private func startFallbackSupervisor(epoch: Int) {
        fallbackTask?.cancel()
        fallbackTask = Task { [weak self] in
            await self?.superviseFallback(epoch: epoch)
        }
    }

    /// Keeps the speech-recognition fallback alive across silence timeouts,
    /// final results, and transient errors until the detector is paused or stopped.
    private func superviseFallback(epoch: Int) async {
        guard let fallback else { return }
        var consecutiveFailures = 0
        while !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch {
            if fallback.isListening {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }

            // Give the audio device a short moment to settle before restarting.
            let restartDelay = max(0.05, tuning.fallbackRestartDelay)
            try? await Task.sleep(for: .milliseconds(Int(restartDelay * 1000)))
            guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { break }

            let startedAt = Date()
            do {
                try await fallback.start()
            } catch {
                guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { break }
                consecutiveFailures += 1
                let message = error.localizedDescription
                if Self.isFatalFallbackError(error) || consecutiveFailures >= 3 {
                    failFallback(message, epoch: epoch)
                    break
                }
                try? await Task.sleep(for: .milliseconds(Int(max(0.2, restartDelay * 1.5) * 1000) * consecutiveFailures))
                continue
            }
            guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else {
                if epoch == fallbackEpoch {
                    fallback.stop()
                }
                break
            }

            while !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch, fallback.isListening {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, isRunning, !isPaused, epoch == fallbackEpoch else { break }

            // A run shorter than half a second means the recognizer failed right
            // away; normal silence timeouts and final results run much longer.
            if Date().timeIntervalSince(startedAt) < 0.5 {
                consecutiveFailures += 1
                if consecutiveFailures >= 3 {
                    failFallback("Wake word recognition keeps stopping. Check microphone and speech permissions.", epoch: epoch)
                    break
                }
                try? await Task.sleep(for: .milliseconds(Int(max(0.2, restartDelay * 1.5) * 1000) * consecutiveFailures))
                continue
            }
            consecutiveFailures = 0
            if shouldUseVoiceActivityGate {
                // Recognition ended normally (silence or a non-wake final result).
                // Return to low-power gate listening instead of restarting the
                // speech recognizer continuously.
                if beginVoiceActivityWaiting(epoch: epoch) {
                    return
                }
                // If the gate cannot capture audio, continue the normal restart loop.
            }
        }
    }

    private func failFallback(_ message: String, epoch: Int) {
        guard epoch == fallbackEpoch else { return }
        fallbackEpoch &+= 1
        isRunning = false
        isPaused = false
        lastConfidence = 0
        fallbackTask?.cancel()
        fallbackTask = nil
        fallback?.stop()
        onError?(message)
    }

    private func stopFallbackWork() {
        fallbackTask?.cancel()
        fallbackTask = nil
        // Always call stop: this also invalidates a start() that is still awaiting permission.
        fallback?.stop()
    }

    private static func isFatalFallbackError(_ error: Error) -> Bool {
        guard let error = error as? SpeechRecognizerError else { return false }
        switch error {
        case .unavailable, .notAuthorized, .noAudioInput:
            return true
        default:
            return false
        }
    }

    private func startCoreMLCapture() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try? session.setActive(true)
        #endif
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechRecognizerError.noAudioInput
        }
        sampleRate = format.sampleRate
        sampleBox.clear()
        consecutiveHits = 0
        if let expectedCount = model.expectedSampleCount, expectedCount > 0 {
            windowAccumulator = WakeWordWindowAccumulator(sampleCount: expectedCount)
        } else {
            windowAccumulator = nil
        }

        let box = sampleBox
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            Self.copyFloatSamples(from: buffer, into: box)
        }
        isTapInstalled = true
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
            throw SpeechRecognizerError.audioEngine(error.localizedDescription)
        }
    }

    private func stopCoreMLCapture() {
        analysisTask?.cancel()
        analysisTask = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        sampleBox.clear()
    }

    private static func copyFloatSamples(from buffer: AVAudioPCMBuffer, into box: AudioSampleBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        let channel = channels[0]
        var samples = [Float](repeating: 0, count: frameCount)
        for index in 0..<frameCount {
            samples[index] = channel[index]
        }
        box.append(samples)
    }

    private func startAnalysisLoop() {
        analysisTask?.cancel()
        analysisTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, self.isRunning, !self.isPaused else { break }
                let samples = self.sampleBox.drain()
                guard !samples.isEmpty else { continue }
                guard let window = self.prepareWindow(from: samples) else { continue }
                let confidence = self.model.confidence(in: window, sampleRate: self.model.expectedSampleRate ?? self.sampleRate)
                self.lastConfidence = confidence
                if confidence >= self.confidenceThreshold {
                    self.consecutiveHits += 1
                } else {
                    self.consecutiveHits = 0
                }
                let required = self.model.isRealModel ? max(1, self.minimumConsecutiveHits) : 1
                if self.consecutiveHits >= required, Date() >= self.cooldownUntil {
                    self.consecutiveHits = 0
                    self.windowAccumulator?.reset()
                    self.sampleBox.clear()
                    self.triggerWake()
                }
            }
        }
    }

    /// Resamples new microphone audio into the model's sample rate and fills a
    /// rolling window of the exact length the model expects.
    private func prepareWindow(from samples: [Float]) -> [Float]? {
        let resampled: [Float]
        if let expectedRate = model.expectedSampleRate {
            resampled = AudioResampler.resample(samples, from: sampleRate, to: expectedRate)
        } else {
            resampled = samples
        }
        if var accumulator = windowAccumulator {
            let window = accumulator.append(resampled)
            windowAccumulator = accumulator
            return window
        }
        return resampled
    }

    private func handleFallbackTranscript(_ text: String) {
        guard isRunning, !isPaused, Date() >= cooldownUntil else { return }
        guard Self.transcriptContainsWakeWord(text, wakeWord: wakeWord) else { return }
        if let onWakeWordTranscript {
            // The callback handles both barge-in and idle wake requests. Returning
            // here keeps the listener active when a transcript is only TTS echo
            // (for example, the answer saying "Steve" while speaking).
            onWakeWordTranscript(text)
            return
        }
        triggerWake()
    }

    private func triggerWake() {
        guard isRunning, !isPaused else { return }
        // Release the microphone before handing control to the main recognizer.
        pause()
        cooldownUntil = Date().addingTimeInterval(tuning.wakeCooldown)
        lastConfidence = 1
        onWakeWord?()
    }
}
