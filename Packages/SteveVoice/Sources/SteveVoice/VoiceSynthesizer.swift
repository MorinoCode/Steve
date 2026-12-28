import Foundation
import AVFoundation
import Observation
import SteveCore

/// Pipes `AVSpeechSynthesizer.write` buffers into an `AVAudioEngine` player while
/// measuring per-buffer RMS amplitude for avatar lip-sync.
final class SpeechAudioPipeline: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let lock = NSLock()
    private var isAttached = false
    private var isRunning = false
    private var isDraining = false
    private var format: AVAudioFormat?
    private var onAmplitude: (@Sendable (Float) -> Void)?
    private var onFinished: (@Sendable () -> Void)?

    func begin(
        onAmplitude: @escaping @Sendable (Float) -> Void,
        onFinished: @escaping @Sendable () -> Void
    ) {
        lock.lock()
        self.onAmplitude = onAmplitude
        self.onFinished = onFinished
        self.isDraining = false
        lock.unlock()
    }

    func enqueue(_ buffer: AVAudioPCMBuffer) {
        let rms = VoiceSynthesizer.normalizedRMS(from: buffer)
        lock.lock()
        if !isAttached {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            engine.prepare()
            isAttached = true
            format = buffer.format
        }
        if !engine.isRunning {
            do {
                try engine.start()
                isRunning = true
            } catch {
                isRunning = false
                let handler = onFinished
                lock.unlock()
                handler?()
                return
            }
        }
        let amplitudeHandler = onAmplitude
        lock.unlock()

        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in }
        if !player.isPlaying {
            player.play()
        }
        amplitudeHandler?(rms)
    }

    /// Schedules a one-frame silent buffer so the finish handler fires when all audio drained.
    func finishWhenDrained() {
        lock.lock()
        guard let format, !isDraining, isRunning else {
            lock.unlock()
            return
        }
        isDraining = true
        let handler = onFinished
        lock.unlock()

        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) else {
            handler?()
            return
        }
        silence.frameLength = 1
        if let channel = silence.floatChannelData {
            channel[0][0] = 0
        }
        player.scheduleBuffer(silence, completionCallbackType: .dataPlayedBack) { _ in
            handler?()
        }
        if !player.isPlaying {
            player.play()
        }
    }

    func stop() {
        lock.lock()
        onFinished = nil
        onAmplitude = nil
        isDraining = false
        if isAttached {
            player.stop()
            if engine.isRunning {
                engine.stop()
            }
            engine.disconnectNodeOutput(player)
            engine.detach(player)
            engine.reset()
            isAttached = false
            format = nil
        }
        isRunning = false
        lock.unlock()
    }
}

@MainActor
@Observable
public final class VoiceSynthesizer: NSObject, AVSpeechSynthesizerDelegate {
    public private(set) var isSpeaking = false
    public private(set) var amplitude: Float = 0
    public var onAmplitude: ((Float) -> Void)?
    public var onFinish: (() -> Void)?

    /// Progress of the on-device natural voice download and load.
    public private(set) var neuralVoiceStatus: NeuralVoiceStatus = .idle
    /// True while a reply is waiting for the natural voice before audio starts.
    public var isPreparingSpeech: Bool {
        neuralSynthesisTask != nil && !neuralAudioStarted
    }
    /// When true, routes TTS audio to hearing devices (MFi hearing aids / AirPods).
    public var hearingAidRoutingEnabled: Bool = false {
        didSet {
            applyHearingAidRouting()
        }
    }

    private let synthesizer = AVSpeechSynthesizer()
    nonisolated private let pipeline = SpeechAudioPipeline()
    private let neuralEngine = NeuralVoiceEngine()
    private var neuralSynthesisTask: Task<Void, Never>?
    private var neuralAmplitudeTask: Task<Void, Never>?
    private var neuralPrepareTask: Task<Void, Never>?
    private var neuralPreparePollTask: Task<Void, Never>?
    private var neuralPreparingVoiceID: String?
    private var neuralReadyVoiceID: String?
    private var neuralEnvelope: [Float] = []
    private var neuralPendingText: String?
    private var neuralAudioStarted = false
    private var speechGeneration = 0
    private var usingEngine = false
    #if DEBUG
    private var lastLoggedNeuralProgressBucket = -1
    #endif

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Voice selection

    /// True for voices suitable for a warm, human-like assistant. Excludes
    /// Apple's novelty/eloquence voices (Bells, Zarvox, Eddy, etc.).
    public nonisolated static func isHumanLikeVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        PersianVoiceSupport.isHumanLikeVoice(identifier: voice.identifier)
    }

    /// True when the requested language tag is Persian (`fa`, `fa-IR`, `fa_IR`).
    public nonisolated static func isPersianLanguage(_ language: String) -> Bool {
        PersianVoiceSupport.isPersianLanguage(language)
    }

    /// Current Persian voice availability and install guidance for Settings.
    public nonisolated static func persianVoiceStatus() -> PersianVoiceStatus {
        PersianVoiceSupport.status()
    }

    /// Human-like English voices sorted by naturalness: Siri Natural, Premium,
    /// Enhanced, compact, then super-compact; en-US wins ties. Duplicate
    /// names for the same language keep only the higher-quality voice.
    public static func availableEnglishVoices() -> [AVSpeechSynthesisVoice] {
        humanLikeEnglishVoices(preferredLanguage: "en-US")
    }

    /// Friendly picker label for a voice, including its naturalness tier.
    public static func displayName(for voice: AVSpeechSynthesisVoice) -> String {
        let id = voice.identifier
        if let range = id.range(of: ".siri.natural.", options: .caseInsensitive) {
            let name = String(id[range.upperBound...])
            if !name.isEmpty { return "\(name) · Natural" }
        }
        if voice.quality.rawValue >= AVSpeechSynthesisVoiceQuality.premium.rawValue {
            return "\(voice.name) · Premium"
        }
        if voice.quality.rawValue >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue {
            return "\(voice.name) · Enhanced"
        }
        return voice.name
    }

    /// Picks the configured voice or the most natural installed voice for the
    /// language. Explicit voices are only used for their own language; Persian
    /// replies always use a Persian system voice because the neural voice is English-only.
    public static func preferredVoice(for settings: VoiceSettings, language: String = "en-US") -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let languagePrefix = String(language.prefix(2)).lowercased()
        if languagePrefix == "fa" {
            // Persian replies use the strongest installed Persian system voice:
            // Siri Natural > Premium > Enhanced > compact. An explicitly saved
            // Persian voice is honored when it is human-like.
            if let identifier = settings.voiceIdentifier,
               let voice = voices.first(where: { $0.identifier == identifier }),
               isHumanLikeVoice(voice),
               PersianVoiceSupport.isPersianLanguage(voice.language) {
                return voice
            }
            if let best = PersianVoiceSupport.bestVoice(from: voices, language: language) {
                return best
            }
            return AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "fa-IR")
        }
        if let identifier = settings.voiceIdentifier,
           let voice = voices.first(where: { $0.identifier == identifier }),
           isHumanLikeVoice(voice),
           voice.language.lowercased().hasPrefix(languagePrefix) {
            return voice
        }
        if let best = humanLikeVoices(languagePrefix: languagePrefix, preferredLanguage: language).first {
            return best
        }
        return AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private static func humanLikeEnglishVoices(preferredLanguage: String) -> [AVSpeechSynthesisVoice] {
        humanLikeVoices(languagePrefix: "en", preferredLanguage: preferredLanguage)
    }

    private static func humanLikeVoices(languagePrefix: String, preferredLanguage: String) -> [AVSpeechSynthesisVoice] {
        let prefix = languagePrefix.lowercased()
        let sorted = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(prefix) && isHumanLikeVoice($0) }
            .sorted { Self.isPreferred($0, over: $1, preferredLanguage: preferredLanguage) }
        var seen = Set<String>()
        return sorted.filter { voice in
            let key = "\(voice.language)|\(voice.name.lowercased())"
            return seen.insert(key).inserted
        }
    }

    private static func naturalnessRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        let id = voice.identifier.lowercased()
        if id.contains(".siri.natural.") { return 4 }
        if voice.quality.rawValue >= AVSpeechSynthesisVoiceQuality.premium.rawValue { return 3 }
        if voice.quality.rawValue >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue { return 2 }
        if id.contains(".compact.") { return 1 }
        return 0
    }

    private static func isPreferred(
        _ lhs: AVSpeechSynthesisVoice,
        over rhs: AVSpeechSynthesisVoice,
        preferredLanguage: String
    ) -> Bool {
        let lhsRank = naturalnessRank(lhs)
        let rhsRank = naturalnessRank(rhs)
        if lhsRank != rhsRank { return lhsRank > rhsRank }
        let lhsMatches = lhs.language == preferredLanguage
        let rhsMatches = rhs.language == preferredLanguage
        if lhsMatches != rhsMatches { return lhsMatches }
        if lhs.quality.rawValue != rhs.quality.rawValue {
            return lhs.quality.rawValue > rhs.quality.rawValue
        }
        let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
        return lhs.identifier < rhs.identifier
    }

    /// Maps a `0...1` rate setting onto the `AVSpeechUtterance` range with `0.5`
    /// at the system default pace, so the UI slider matches natural human speech.
    public nonisolated static func clampedRate(_ rate: Float) -> Float {
        let clamped = min(max(rate, 0), 1)
        let minimum = AVSpeechUtteranceMinimumSpeechRate
        let defaultRate = AVSpeechUtteranceDefaultSpeechRate
        let maximum = min(AVSpeechUtteranceMaximumSpeechRate, defaultRate * 1.45)
        let value: Float
        if clamped <= 0.5 {
            let progress = clamped / 0.5
            value = minimum + (defaultRate - minimum) * progress
        } else {
            let progress = (clamped - 0.5) / 0.5
            value = defaultRate + (maximum - defaultRate) * progress
        }
        return min(max(value, minimum), maximum)
    }

    /// Normalized RMS amplitude (`0...1`) for a PCM buffer; scales typical speech levels
    /// into a usable lip-sync range.
    public nonisolated static func normalizedRMS(from buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        let channelCount = max(1, Int(buffer.format.channelCount))
        var sum: Float = 0
        for channelIndex in 0..<channelCount {
            let channel = channels[channelIndex]
            for frame in 0..<frameCount {
                let sample = channel[frame]
                sum += sample * sample
            }
        }
        let rms = sqrt(sum / Float(frameCount * channelCount))
        return min(1, rms * 6.0)
    }

    // MARK: - Speaking

    public func speak(_ text: String, settings: VoiceSettings = .default) {
        let clean = SpeechTextCleaner.cleanForSpeech(text)
        guard !clean.isEmpty else {
            onFinish?()
            return
        }
        stop()
        speechGeneration += 1
        let generation = speechGeneration
        isSpeaking = true
        usingEngine = true
        neuralPendingText = nil
        neuralAudioStarted = false

        let isPersian = LanguageDetector.containsPersianScript(clean)

        // Route audio to hearing devices (MFi hearing aids / AirPods) when enabled.
        if hearingAidRoutingEnabled {
            applyHearingAidRouting()
        }

        // Apply mood-based voice adjustments on top of user-configured settings.
        var voiceSettings = settings
        let mood = MoodStore.shared.currentMood
        switch mood {
        case .excited:
            voiceSettings.rate = min(0.85, voiceSettings.rate + 0.15)
            voiceSettings.pitch = min(2.0, voiceSettings.pitch + 0.05)
        case .happy:
            voiceSettings.rate = min(0.85, voiceSettings.rate + 0.10)
            voiceSettings.pitch = min(2.0, voiceSettings.pitch + 0.03)
        case .playful:
            voiceSettings.rate = min(0.85, voiceSettings.rate + 0.08)
            voiceSettings.pitch = min(2.0, voiceSettings.pitch + 0.05)
        case .thoughtful:
            voiceSettings.rate = max(0.3, voiceSettings.rate - 0.05)
            voiceSettings.pitch = max(0.5, voiceSettings.pitch - 0.02)
        case .concerned:
            voiceSettings.rate = max(0.3, voiceSettings.rate - 0.03)
            voiceSettings.pitch = max(0.5, voiceSettings.pitch - 0.03)
        case .tired:
            voiceSettings.rate = max(0.3, voiceSettings.rate - 0.15)
            voiceSettings.pitch = max(0.5, voiceSettings.pitch - 0.05)
        case .neutral:
            break
        }

        if !isPersian, let voiceID = NeuralVoiceCatalog.neuralVoiceID(for: voiceSettings.voiceIdentifier) {
            startNeuralSpeech(clean, voiceID: voiceID, settings: voiceSettings, generation: generation)
        } else {
            speakWithAppleVoice(clean, settings: voiceSettings, language: isPersian ? "fa-IR" : nil)
        }
    }

    /// Downloads (first use) and loads the natural voice in the background so the
    /// first reply does not wait for setup. Progress is visible through `neuralVoiceStatus`.
    public func prepareNeuralVoiceIfNeeded(settings: VoiceSettings = .default) {
        guard let voiceID = NeuralVoiceCatalog.neuralVoiceID(for: settings.voiceIdentifier) else { return }
        prepareNeuralVoiceIfNeeded(voiceID: voiceID)
    }

    #if DEBUG
    /// Test hook: sets the visible download state without touching the network.
    public func setNeuralVoiceStatusForTesting(_ status: NeuralVoiceStatus) {
        neuralVoiceStatus = status
    }
    #endif

    private func prepareNeuralVoiceIfNeeded(voiceID: String) {
        if neuralReadyVoiceID == voiceID {
            neuralVoiceStatus = .ready
            return
        }
        if neuralPreparingVoiceID == voiceID, neuralPrepareTask != nil { return }
        neuralPrepareTask?.cancel()
        neuralPreparePollTask?.cancel()
        neuralPreparingVoiceID = voiceID
        neuralVoiceStatus = .preparing(progress: nil)
        #if DEBUG
        lastLoggedNeuralProgressBucket = -1
        #endif
        let engine = neuralEngine
        let directory = NeuralVoiceEngine.defaultModelDirectory()
        neuralPreparePollTask = Task { [weak self] in
            while !Task.isCancelled {
                let bytes = NeuralVoiceEngine.directorySizeBytes(at: directory)
                let fraction = min(0.99, Double(bytes) / Double(NeuralVoiceEngine.expectedDownloadBytes))
                await MainActor.run { [weak self] in
                    guard let self, self.neuralPreparingVoiceID == voiceID,
                          case .preparing = self.neuralVoiceStatus else { return }
                    if bytes > 1_000_000 {
                        self.neuralVoiceStatus = .preparing(progress: fraction)
                        #if DEBUG
                        let bucket = Int(fraction * 20)
                        if bucket != self.lastLoggedNeuralProgressBucket {
                            self.lastLoggedNeuralProgressBucket = bucket
                            SteveLog.logger(.voice).info("Natural voice download progress: \(Int(fraction * 100), privacy: .public)%")
                        }
                        #endif
                    }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        neuralPrepareTask = Task { [weak self] in
            do {
                try await engine.prepare(voiceID: voiceID)
                await MainActor.run { [weak self] in
                    guard let self, self.neuralPreparingVoiceID == voiceID else { return }
                    self.finishNeuralPreparation(voiceID: voiceID)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.neuralPreparingVoiceID == voiceID else { return }
                    self.neuralPrepareTask = nil
                    self.neuralPreparePollTask?.cancel()
                    self.neuralPreparePollTask = nil
                    self.neuralPreparingVoiceID = nil
                    let message = error.localizedDescription
                    self.neuralVoiceStatus = .failed(message)
                    SteveLog.logger(.voice).error("Natural voice preparation failed: \(message, privacy: .public)")
                }
            }
        }
    }

    private func finishNeuralPreparation(voiceID: String) {
        neuralPrepareTask = nil
        neuralPreparePollTask?.cancel()
        neuralPreparePollTask = nil
        neuralPreparingVoiceID = voiceID
        neuralReadyVoiceID = voiceID
        if neuralVoiceStatus != .ready {
            neuralVoiceStatus = .ready
            #if DEBUG
            SteveLog.logger(.voice).info("Natural voice ready")
            #endif
        }
    }

    private func speakWithAppleVoice(_ clean: String, settings: VoiceSettings, language: String? = nil) {
        let generation = speechGeneration
        neuralSynthesisTask?.cancel()
        neuralSynthesisTask = nil
        neuralAmplitudeTask?.cancel()
        neuralAmplitudeTask = nil
        neuralPendingText = nil
        neuralAudioStarted = false
        isSpeaking = true
        usingEngine = true

        let utterance = AVSpeechUtterance(string: clean)
        if let voice = Self.preferredVoice(for: settings, language: language ?? "en-US") {
            utterance.voice = voice
        }
        utterance.pitchMultiplier = min(max(settings.pitch, 0.5), 2.0)
        utterance.rate = Self.clampedRate(settings.rate)
        utterance.volume = 1.0

        pipeline.begin(
            onAmplitude: { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.applyAmplitude(value, generation: generation)
                }
            },
            onFinished: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.finishSpeaking(generation: generation)
                }
            }
        )

        synthesizer.write(utterance) { [pipeline] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                pipeline.finishWhenDrained()
            } else {
                pipeline.enqueue(pcm)
            }
        }
    }

    /// Synthesizes and plays the reply sentence by sentence, so the first sentence
    /// is heard while later sentences are still being generated.
    private func startNeuralSpeech(_ clean: String, voiceID: String, settings: VoiceSettings, generation: Int) {
        neuralPendingText = clean
        neuralAudioStarted = false
        if neuralReadyVoiceID != voiceID {
            prepareNeuralVoiceIfNeeded(voiceID: voiceID)
        }
        let engine = neuralEngine
        let speed = NeuralVoiceCatalog.speed(for: settings.rate)
        let sentences = SpeechTextCleaner.sentences(from: clean)
        neuralSynthesisTask?.cancel()
        neuralSynthesisTask = Task { [weak self] in
            var queuedAny = false
            do {
                for sentence in sentences {
                    if Task.isCancelled { return }
                    let audio = try await engine.synthesize(text: sentence, voiceID: voiceID, speed: speed)
                    if Task.isCancelled { return }
                    guard let self, generation == self.speechGeneration, self.isSpeaking else { return }
                    guard let buffer = Self.makePCMBuffer(samples: audio.samples, sampleRate: audio.sampleRate) else { continue }
                    if !queuedAny {
                        self.finishNeuralPreparation(voiceID: voiceID)
                        self.beginNeuralPlayback(generation: generation)
                        queuedAny = true
                    }
                    self.neuralPendingText = nil
                    self.neuralAudioStarted = true
                    self.pipeline.enqueue(buffer)
                    self.appendNeuralEnvelope(
                        Self.amplitudeEnvelope(samples: audio.samples, sampleRate: audio.sampleRate),
                        generation: generation
                    )
                }
                guard !Task.isCancelled, let self, generation == self.speechGeneration, self.isSpeaking else { return }
                if queuedAny {
                    self.pipeline.finishWhenDrained()
                } else {
                    self.speakWithAppleVoice(clean, settings: settings)
                }
            } catch {
                guard !Task.isCancelled, let self, generation == self.speechGeneration, self.isSpeaking else { return }
                SteveLog.logger(.voice).error("Natural voice failed, using system voice: \(error.localizedDescription, privacy: .public)")
                self.pipeline.stop()
                self.neuralAmplitudeTask?.cancel()
                self.neuralAmplitudeTask = nil
                self.neuralEnvelope = []
                self.speakWithAppleVoice(clean, settings: settings)
            }
        }
    }

    /// Replaces a reply that is still waiting for the natural voice with the
    /// system voice, so the user can switch during the first download.
    public func switchToAppleVoiceNow(settings: VoiceSettings) {
        guard isSpeaking, neuralSynthesisTask != nil, !neuralAudioStarted,
              let pending = neuralPendingText else { return }
        speechGeneration += 1
        neuralSynthesisTask?.cancel()
        neuralSynthesisTask = nil
        neuralAmplitudeTask?.cancel()
        neuralAmplitudeTask = nil
        neuralPendingText = nil
        pipeline.stop()
        speakWithAppleVoice(pending, settings: settings)
    }

    private func beginNeuralPlayback(generation: Int) {
        neuralEnvelope = []
        pipeline.begin(
            onAmplitude: { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.applyAmplitude(value, generation: generation)
                }
            },
            onFinished: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.finishSpeaking(generation: generation)
                }
            }
        )
        neuralAmplitudeTask?.cancel()
        neuralAmplitudeTask = Task { [weak self] in
            let start = Date()
            var lastIndex = -1
            while !Task.isCancelled {
                guard let self, generation == self.speechGeneration, self.isSpeaking else { break }
                let elapsed = Date().timeIntervalSince(start)
                let index = max(0, Int(elapsed / 0.05))
                if index != lastIndex {
                    lastIndex = index
                    let envelope = self.neuralEnvelope
                    if index < envelope.count {
                        self.applyAmplitude(envelope[index], generation: generation)
                    } else {
                        self.applyAmplitude(0, generation: generation)
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Drives the avatar mouth from generated samples as they are queued.
    private func appendNeuralEnvelope(_ chunk: [Float], generation: Int) {
        guard generation == speechGeneration, isSpeaking else { return }
        neuralEnvelope.append(contentsOf: chunk)
    }

    /// RMS amplitude per 50 ms window for lip-sync.
    public nonisolated static func amplitudeEnvelope(samples: [Float], sampleRate: Int) -> [Float] {
        guard sampleRate > 0, !samples.isEmpty else { return [] }
        let window = max(1, sampleRate / 20)
        var envelope: [Float] = []
        envelope.reserveCapacity((samples.count + window - 1) / window)
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + window)
            var sum: Float = 0
            for sample in samples[index..<end] {
                sum += sample * sample
            }
            let rms = sqrt(sum / Float(end - index))
            envelope.append(min(1, rms * 6.0))
            index = end
        }
        return envelope
    }

    /// Wraps mono float samples in a PCM buffer for the player pipeline.
    static func makePCMBuffer(samples: [Float], sampleRate: Int) -> AVAudioPCMBuffer? {
        guard sampleRate > 0, !samples.isEmpty,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: Double(sampleRate),
                  channels: 1,
                  interleaved: false
              ),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for index in 0..<samples.count {
            channel[index] = samples[index]
        }
        return buffer
    }

    public func stop() {
        speechGeneration += 1
        neuralSynthesisTask?.cancel()
        neuralSynthesisTask = nil
        neuralAmplitudeTask?.cancel()
        neuralAmplitudeTask = nil
        neuralPendingText = nil
        neuralAudioStarted = false
        neuralEnvelope = []
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        pipeline.stop()
        usingEngine = false
        if isSpeaking {
            isSpeaking = false
            amplitude = 0
            onAmplitude?(0)
        }
    }

    private func applyAmplitude(_ value: Float, generation: Int) {
        guard generation == speechGeneration, isSpeaking else { return }
        amplitude = value
        onAmplitude?(value)
    }

    private func finishSpeaking(generation: Int) {
        guard generation == speechGeneration, isSpeaking else { return }
        neuralSynthesisTask = nil
        neuralAmplitudeTask?.cancel()
        neuralAmplitudeTask = nil
        neuralPendingText = nil
        neuralAudioStarted = false
        neuralEnvelope = []
        // Tear down the playback engine so it releases the audio device before the
        // next microphone session starts.
        pipeline.stop()
        usingEngine = false
        isSpeaking = false
        amplitude = 0
        onAmplitude?(0)
        onFinish?()
    }

    // MARK: - AVSpeechSynthesizerDelegate

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.handleDelegateFinish()
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.handleDelegateFinish()
        }
    }

    private func handleDelegateFinish() {
        // Engine-pipeline finishes are driven by buffer callbacks.
        guard !usingEngine, isSpeaking else { return }
        isSpeaking = false
        amplitude = 0
        onAmplitude?(0)
        onFinish?()
    }

    /// Configures the audio session to route through hearing devices when available.
    private func applyHearingAidRouting() {
        guard hearingAidRoutingEnabled else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .spokenAudio,
                options: [.allowBluetooth, .allowAirPlay, .defaultToSpeaker]
            )
            try session.setActive(true)
        } catch {
            SteveLog.logger(.voice).error("Hearing aid routing failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
