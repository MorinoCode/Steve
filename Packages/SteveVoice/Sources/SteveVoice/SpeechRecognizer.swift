import Foundation
import AVFoundation
import Observation
import Speech
import SteveCore

public enum SpeechRecognizerError: Error, LocalizedError, Sendable {
    case unavailable
    case notAuthorized
    case noAudioInput
    case audioEngine(String)
    case fileNotFound(String)
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Speech recognition is not available right now."
        case .notAuthorized:
            return "Speech recognition or microphone access is not allowed. Enable it in Settings."
        case .noAudioInput:
            return "No microphone input device is available."
        case .audioEngine(let message):
            return "The microphone could not start: \(message)"
        case .fileNotFound(let name):
            return "The audio file \(name) was not found."
        case .recognitionFailed(let message):
            return "Speech recognition failed: \(message)"
        }
    }
}

/// Wraps the recognition request so the audio tap closure can be `@Sendable`
/// and run on the realtime audio thread without main-actor isolation checks.
private final class SpeechRequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }
}

/// Thread-safe bridge between `SFSpeechRecognizer` file-recognition callbacks
/// and Swift concurrency.
private final class FileRecognitionContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var isFinished = false
    private var task: SFSpeechRecognitionTask?

    func attach(_ continuation: CheckedContinuation<String, Error>) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func setTask(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        self.task = task
        let finished = isFinished
        lock.unlock()
        if finished { task.cancel() }
    }

    func resume(returning value: String) {
        lock.lock()
        guard !isFinished, let continuation else {
            lock.unlock()
            return
        }
        isFinished = true
        self.continuation = nil
        task = nil
        lock.unlock()
        continuation.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        guard !isFinished, let continuation else {
            lock.unlock()
            return
        }
        isFinished = true
        self.continuation = nil
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
        continuation.resume(throwing: error)
    }
}

/// Forwards `SFSpeechRecognizer` completion callbacks from background queues
/// back onto the main actor.
private final class SpeechRecognitionUpdateRelay: @unchecked Sendable {
    private weak var recognizer: SpeechRecognizer?
    init(recognizer: SpeechRecognizer) { self.recognizer = recognizer }
    func send(text: String?, isFinal: Bool, errorDescription: String?) {
        Task { @MainActor [weak recognizer] in
            recognizer?.handleRecognitionUpdate(text: text, isFinal: isFinal, errorDescription: errorDescription)
        }
    }
}

/// On-device English speech-to-text built on `SFSpeechRecognizer` with silence-based
/// endpoint detection.
@MainActor
@Observable
public final class SpeechRecognizer: NSObject, SFSpeechRecognizerDelegate {
    public private(set) var isListening = false
    public private(set) var transcript = ""
    public private(set) var authorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    /// When true, speech runs entirely in memory without Speech or microphone
    /// permissions. Used by UI tests so they never trigger system prompts.
    private let simulated: Bool

    public var onPartial: ((String) -> Void)?
    public var onFinal: ((String) -> Void)?
    public var onError: ((String) -> Void)?
    /// Silence allowed after speech has started before the utterance is finalized.
    public var silenceTimeout: TimeInterval = 1.3
    /// How long to wait for the first recognized words after the mic starts.
    public var startTimeout: TimeInterval = 8.0

    public private(set) var locale: Locale
    /// Extra words that the recognizer should prefer (for example wake words).
    public var contextualStrings: [String] = []
    private var recognizer: SFSpeechRecognizer?
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var hasFinalized = false
    private var hasInstalledTap = false
    private var hasReceivedSpeech = false
    /// Incremented on every start and stop so a pending start never activates
    /// the microphone after stop() was called.
    private var startAttempt = 0

    public init(locale: Locale = Locale(identifier: "en-US"), simulated: Bool = false) {
        self.locale = locale
        self.simulated = simulated
        self.recognizer = simulated ? nil : SFSpeechRecognizer(locale: locale)
        super.init()
        if simulated {
            self.authorizationStatus = .authorized
        } else {
            self.recognizer?.delegate = self
            self.authorizationStatus = SFSpeechRecognizer.authorizationStatus()
        }
    }

    /// Switches the recognition language. Stops any active recognition first;
    /// existing callbacks stay connected to the same instance.
    public func updateLocale(_ newLocale: Locale) {
        guard newLocale.identifier != locale.identifier else { return }
        if isListening || recognitionTask != nil {
            stopInternal()
            transcript = ""
        }
        locale = newLocale
        recognizer?.delegate = nil
        if simulated {
            recognizer = nil
        } else {
            recognizer = SFSpeechRecognizer(locale: newLocale)
            recognizer?.delegate = self
            authorizationStatus = SFSpeechRecognizer.authorizationStatus()
        }
    }

    /// Requests speech recognition authorization. The system callback arrives on a
    /// background queue, so the request runs in a nonisolated helper and only the
    /// awaited result comes back to the main actor.
    public func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        if simulated {
            authorizationStatus = .authorized
            return .authorized
        }
        let status = await Self.requestSpeechAuthorization()
        authorizationStatus = status
        return status
    }

    private nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    /// Requests microphone access before touching AVAudioEngine's input node.
    private func ensureRecordPermission() async -> Bool {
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

    /// Requests Speech Recognition and microphone permission and configures the
    /// audio session without starting recognition. The wake-word listener uses
    /// this before its low-power voice-activity gate starts capturing audio.
    public func prepareForListening() async throws {
        if simulated {
            authorizationStatus = .authorized
            return
        }
        guard let recognizer else { throw SpeechRecognizerError.unavailable }
        guard recognizer.isAvailable else { throw SpeechRecognizerError.unavailable }

        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await requestAuthorization()
        } else {
            authorizationStatus = status
        }
        guard status == .authorized else { throw SpeechRecognizerError.notAuthorized }
        guard await ensureRecordPermission() else { throw SpeechRecognizerError.notAuthorized }

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true)
        } catch {
            throw SpeechRecognizerError.audioEngine(error.localizedDescription)
        }
        #endif
    }

    /// Starts capturing microphone audio and transcribing it.
    public func start() async throws {
        guard !isListening else { return }
        if simulated {
            cancelInternal()
            transcript = ""
            hasFinalized = false
            isListening = true
            resetSilenceTimer()
            return
        }
        guard let recognizer else { throw SpeechRecognizerError.unavailable }
        guard recognizer.isAvailable else { throw SpeechRecognizerError.unavailable }

        startAttempt &+= 1
        let attempt = startAttempt
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await requestAuthorization()
        } else {
            authorizationStatus = status
        }
        guard attempt == startAttempt else { return }
        guard status == .authorized else { throw SpeechRecognizerError.notAuthorized }
        guard await ensureRecordPermission() else { throw SpeechRecognizerError.notAuthorized }
        guard attempt == startAttempt else { return }

        #if os(iOS)
        // Wake-word listening starts this recognizer directly, so configure the
        // shared audio session here as well as in the main assistant flow.
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true)
        } catch {
            throw SpeechRecognizerError.audioEngine(error.localizedDescription)
        }
        #endif

        cancelInternal()
        transcript = ""
        hasFinalized = false
        hasReceivedSpeech = false

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings
        }
        // Prefer fully on-device recognition; fall back gracefully when unavailable.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechRecognizerError.noAudioInput
        }
        let requestBox = SpeechRequestBox(request)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            requestBox.request.append(buffer)
        }
        hasInstalledTap = true
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            removeTapIfNeeded()
            recognitionRequest = nil
            throw SpeechRecognizerError.audioEngine(error.localizedDescription)
        }

        isListening = true
        let relay = SpeechRecognitionUpdateRelay(recognizer: self)
        recognitionTask = recognizer.recognitionTask(with: request) { @Sendable result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorDescription = error?.localizedDescription
            relay.send(text: text, isFinal: isFinal, errorDescription: errorDescription)
        }
        resetSilenceTimer()
    }

    /// Transcribes a recorded audio file without using the microphone.
    public func transcribeFile(at url: URL) async throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SpeechRecognizerError.fileNotFound(url.lastPathComponent)
        }
        guard let recognizer, recognizer.isAvailable else {
            throw SpeechRecognizerError.unavailable
        }

        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await requestAuthorization()
        } else {
            authorizationStatus = status
        }
        guard status == .authorized else {
            throw SpeechRecognizerError.notAuthorized
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true
        if !contextualStrings.isEmpty {
            request.contextualStrings = contextualStrings
        }
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let box = FileRecognitionContinuation()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            box.attach(continuation)
            let task = recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let error {
                    box.resume(throwing: SpeechRecognizerError.recognitionFailed(error.localizedDescription))
                    return
                }
                guard let result, result.isFinal else { return }
                let text = result.bestTranscription.formattedString
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    box.resume(throwing: SpeechRecognizerError.recognitionFailed("No speech was recognized in the audio file."))
                } else {
                    box.resume(returning: text)
                }
            }
            box.setTask(task)
        }
    }

    /// Stops the microphone, cancels a pending start, and discards the current transcript.
    public func stop() {
        startAttempt &+= 1
        guard isListening || recognitionTask != nil else {
            transcript = ""
            return
        }
        cancelInternal()
        transcript = ""
    }

    /// Ends listening and delivers the current transcript as the final result.
    public func finishListening() {
        guard isListening, !hasFinalized else { return }
        hasFinalized = true
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopInternal()
        if text.isEmpty {
            onError?("I didn't catch that. Please try again.")
        } else {
            onFinal?(text)
        }
    }

    // MARK: - Private

    fileprivate func handleRecognitionUpdate(text: String?, isFinal: Bool, errorDescription: String?) {
        guard isListening else { return }
        if let text, !text.isEmpty {
            transcript = text
            hasReceivedSpeech = true
            onPartial?(text)
            if !isFinal {
                resetSilenceTimer()
            }
        }
        if isFinal {
            finishListening()
            return
        }
        if let errorDescription, transcript.isEmpty {
            let wasAuthorized = authorizationStatus == .authorized
            stopInternal()
            if wasAuthorized {
                onError?("I couldn't hear anything. \(errorDescription)")
            } else {
                onError?("Speech recognition or microphone access is not allowed. Enable it in Settings.")
            }
        }
    }

    private func resetSilenceTimer() {
        silenceTask?.cancel()
        let timeout = hasReceivedSpeech ? silenceTimeout : startTimeout
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self?.finishListening()
        }
    }

    private func stopInternal() {
        isListening = false
        hasReceivedSpeech = false
        silenceTask?.cancel()
        silenceTask = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        removeTapIfNeeded()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }

    private func cancelInternal() {
        isListening = false
        hasReceivedSpeech = false
        silenceTask?.cancel()
        silenceTask = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        removeTapIfNeeded()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }

    /// Removes the input tap only when one was installed, so we never initialize
    /// the audio input hardware just to stop a recognizer that never started.
    private func removeTapIfNeeded() {
        guard hasInstalledTap else { return }
        hasInstalledTap = false
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    // MARK: - SFSpeechRecognizerDelegate

    public nonisolated func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        Task { @MainActor [weak self] in
            guard let self, !available, self.isListening else { return }
            self.stopInternal()
            self.onError?("Speech recognition became unavailable.")
        }
    }
}
