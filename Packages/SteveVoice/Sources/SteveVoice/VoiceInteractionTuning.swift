import Foundation

/// Tuning shared by the wake-word listener and the follow-up listening loop.
/// The app can read these values so timing stays consistent across packages.
public struct VoiceInteractionTuning: Equatable, Sendable {
    /// When true, the speech-recognition fallback starts only after voice
    /// activity is detected. This cuts microphone/recognizer uptime while idle.
    public var voiceActivityGateEnabled: Bool
    /// `0...1`; higher values make the gate more sensitive to quiet speech.
    public var voiceActivitySensitivity: Float
    /// Minimum continuous speech before the gate starts speech recognition.
    public var voiceActivityMinimumSpeechSeconds: Double
    /// Pause after waking before another wake trigger is accepted.
    public var wakeCooldown: TimeInterval
    /// Pause after `resume()` before another wake trigger is accepted.
    public var resumeCooldown: TimeInterval
    /// Quiet time after speech before an utterance is finalized.
    public var utteranceSilenceTimeout: TimeInterval
    /// How long a listening session waits for the first word.
    public var listeningStartTimeout: TimeInterval
    /// How long follow-up mode listens after a reply before returning to idle.
    public var followUpSilenceTimeout: TimeInterval
    /// How long the microphone waits for the first follow-up word.
    public var followUpStartTimeout: TimeInterval
    /// Delay before the wake listener resumes after speech playback ends.
    public var resumeAfterSpeechDelay: TimeInterval
    /// Poll interval while the voice-activity gate drains audio samples.
    public var gatePollInterval: TimeInterval
    /// Base delay between fallback recognizer restarts.
    public var fallbackRestartDelay: TimeInterval

    public init(
        voiceActivityGateEnabled: Bool = true,
        voiceActivitySensitivity: Float = 0.5,
        voiceActivityMinimumSpeechSeconds: Double = 0.15,
        wakeCooldown: TimeInterval = 2.0,
        resumeCooldown: TimeInterval = 0.6,
        utteranceSilenceTimeout: TimeInterval = 1.3,
        listeningStartTimeout: TimeInterval = 8.0,
        followUpSilenceTimeout: TimeInterval = 7.0,
        followUpStartTimeout: TimeInterval = 8.0,
        resumeAfterSpeechDelay: TimeInterval = 0.7,
        gatePollInterval: TimeInterval = 0.1,
        fallbackRestartDelay: TimeInterval = 0.3
    ) {
        self.voiceActivityGateEnabled = voiceActivityGateEnabled
        self.voiceActivitySensitivity = min(max(voiceActivitySensitivity, 0), 1)
        self.voiceActivityMinimumSpeechSeconds = max(0.02, voiceActivityMinimumSpeechSeconds)
        self.wakeCooldown = max(0, wakeCooldown)
        self.resumeCooldown = max(0, resumeCooldown)
        self.utteranceSilenceTimeout = max(0.2, utteranceSilenceTimeout)
        self.listeningStartTimeout = max(0.5, listeningStartTimeout)
        self.followUpSilenceTimeout = max(1, followUpSilenceTimeout)
        self.followUpStartTimeout = max(0.5, followUpStartTimeout)
        self.resumeAfterSpeechDelay = max(0, resumeAfterSpeechDelay)
        self.gatePollInterval = max(0.02, gatePollInterval)
        self.fallbackRestartDelay = max(0, fallbackRestartDelay)
    }

    public static let `default` = VoiceInteractionTuning()
}

/// Pure, testable voice-activity gate used before starting the speech-recognition
/// wake fallback. It tracks a slow background noise floor and requires continuous
/// speech above that floor before opening the recognizer.
public struct VoiceActivityGate: Equatable, Sendable {
    public struct Configuration: Equatable, Sendable {
        /// `0...1`; higher values lower the energy threshold.
        public var sensitivity: Float
        /// Continuous speech required before detecting an utterance.
        public var minimumSpeechSeconds: Double
        /// Energy below the sensitivity-derived threshold is never treated as speech.
        public var minimumRMSFloor: Float
        /// Background noise floor never adapts above this value.
        public var maximumNoiseFloor: Float
        /// Speech must exceed the noise floor by this multiplier.
        public var noiseMultiplier: Float

        public init(
            sensitivity: Float = 0.5,
            minimumSpeechSeconds: Double = 0.15,
            minimumRMSFloor: Float = 0.004,
            maximumNoiseFloor: Float = 0.02,
            noiseMultiplier: Float = 1.8
        ) {
            self.sensitivity = min(max(sensitivity, 0), 1)
            self.minimumSpeechSeconds = max(0.02, minimumSpeechSeconds)
            self.minimumRMSFloor = max(0.0005, minimumRMSFloor)
            self.maximumNoiseFloor = max(0.002, maximumNoiseFloor)
            self.noiseMultiplier = max(1.05, noiseMultiplier)
        }

        /// Sensitivity-mapped speech threshold. At default sensitivity `0.5`,
        /// the base threshold is about `0.012` RMS.
        public var baseRMSThreshold: Float {
            let low: Float = 0.035
            let high: Float = 0.008
            return low + (high - low) * sensitivity
        }
    }

    public let configuration: Configuration
    /// Slow-moving estimate of background energy.
    public private(set) var noiseFloor: Float
    /// Latches true after speech onset until `reset()` is called.
    public private(set) var isSpeechDetected: Bool = false
    private var accumulatedSpeechSeconds: Double = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        self.noiseFloor = configuration.minimumRMSFloor
    }

    /// True when the current threshold is above the background noise floor.
    public var threshold: Float {
        max(configuration.minimumRMSFloor, noiseFloor * configuration.noiseMultiplier)
    }

    /// Clears the latch and accumulated duration while keeping the learned noise floor.
    public mutating func reset() {
        isSpeechDetected = false
        accumulatedSpeechSeconds = 0
    }

    /// Resets everything, including the background noise floor.
    public mutating func resetAll() {
        noiseFloor = configuration.minimumRMSFloor
        reset()
    }

    /// Feeds one chunk of samples. Returns true once sustained speech is detected,
    /// and keeps returning true until `reset()` is called.
    @discardableResult
    public mutating func process(samples: [Float], sampleRate: Double) -> Bool {
        guard sampleRate > 0, !samples.isEmpty else { return isSpeechDetected }
        if isSpeechDetected { return true }
        let duration = Double(samples.count) / sampleRate
        let rms = Self.rms(samples)
        let speechThreshold = max(configuration.baseRMSThreshold, threshold)
        if rms >= speechThreshold {
            accumulatedSpeechSeconds += duration
            if accumulatedSpeechSeconds >= configuration.minimumSpeechSeconds {
                isSpeechDetected = true
            }
        } else {
            accumulatedSpeechSeconds = 0
            // Adapt slowly so a short click or a word onset does not raise the floor.
            let adapted = noiseFloor * 0.96 + rms * 0.04
            noiseFloor = min(max(adapted, configuration.minimumRMSFloor), configuration.maximumNoiseFloor)
        }
        return isSpeechDetected
    }

    /// Root-mean-square energy of a sample chunk.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples {
            sum += sample * sample
        }
        return sqrt(sum / Float(samples.count))
    }
}

public extension VoiceInteractionTuning {
    /// Builds the gate configuration from these tuning values.
    var voiceActivityGateConfiguration: VoiceActivityGate.Configuration {
        VoiceActivityGate.Configuration(
            sensitivity: voiceActivitySensitivity,
            minimumSpeechSeconds: voiceActivityMinimumSpeechSeconds
        )
    }
}
