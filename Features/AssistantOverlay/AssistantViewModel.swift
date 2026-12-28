import Foundation
import Observation
import SwiftUI
import SteveAI
import SteveCore
import SteveVoice

/// Drives the assistant conversation flow: listening, thinking, speaking, the
/// avatar state machine, Live Activity updates, and Transcript persistence.
@MainActor
@Observable
final class AssistantViewModel {
    enum Flow: Equatable {
        case idle
        case listening
        case thinking
        case speaking
    }

    private let services: AppServices
    private let tuning = VoiceInteractionTuning.default
    private var streamTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var streamGeneration = 0
    /// True while the assistant listens for a follow-up right after it answered,
    /// so silence returns to idle without showing an error.
    private(set) var isFollowUpListening = false

    var flow: Flow = .idle
    var messages: [ChatMessage] = []
    var partialTranscript: String = ""
    var streamingText: String = ""
    var errorMessage: String?
    var statusDetail: String = ""
    var isAvatarPresented: Bool = false
    /// URL of the most recent annotated screen image from computer_use annotate_screen.
    var annotatedImageURL: URL?
    /// Caption for the annotated image, shown below it in the transcript.
    var annotatedImageCaption: String?

    var statusLabel: String {
        switch flow {
        case .idle:
            return isAvatarPresented ? "Here" : "Tap the mic or type a message"
        case .listening:
            if partialTranscript.isEmpty {
                return isFollowUpListening ? "Listening for your reply…" : "Listening…"
            }
            return partialTranscript
        case .thinking:
            return statusDetail.isEmpty ? "Thinking…" : statusDetail
        case .speaking:
            if services.voiceSynthesizer.isPreparingSpeech {
                if case .preparing(let progress) = services.voiceSynthesizer.neuralVoiceStatus,
                   let progress {
                    return "Downloading natural voice… \(Int(progress * 100))%"
                }
                return "Preparing natural voice…"
            }
            return "Speaking"
        }
    }

    var isListening: Bool { flow == .listening }
    var isThinking: Bool { flow == .thinking }
    var isSpeaking: Bool { flow == .speaking }

    init(services: AppServices) {
        self.services = services
        wireVoice()
    }

    // MARK: - Voice wiring

    private func wireVoice() {
        let recognizer = services.speechRecognizer
        recognizer.onPartial = { [weak self] text in
            self?.partialTranscript = text
        }
        recognizer.onFinal = { [weak self] text in
            self?.handleFinalTranscript(text)
        }
        recognizer.onError = { [weak self] message in
            self?.handleVoiceError(message)
        }

        let synthesizer = services.voiceSynthesizer
        synthesizer.onAmplitude = { [weak self] amplitude in
            guard let self, self.flow == .speaking else { return }
            self.services.avatarController.setState(.speaking(amplitude: amplitude))
            self.services.liveActivity.update(status: .speaking, statusText: "Speaking", amplitude: Double(amplitude))
        }
        synthesizer.onFinish = { [weak self] in
            self?.handleSpeechFinished()
        }

        services.wakeWordDetector.onWakeWord = { [weak self] in
            self?.handleWakeWord()
        }
        services.wakeWordDetector.onWakeWordTranscript = { [weak self] transcript in
            self?.handleWakeWordTranscript(transcript)
        }
    }

    // MARK: - Public actions

    func toggleListening() {
        if flow == .listening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        guard flow != .listening else { return }
        if flow == .speaking || flow == .thinking {
            services.actionApprovals.denyPending()
            streamTask?.cancel()
            services.voiceSynthesizer.stop()
        }
        beginListening(followUp: false)
    }

    /// Opens the microphone for a new request. Follow-up listening starts right
    /// after a spoken answer and silently returns to idle when the user stays quiet.
    private func beginListening(followUp: Bool) {
        // Release the wake-word microphone before the main recognizer starts.
        services.wakeWordDetector.pause()
        errorMessage = nil
        partialTranscript = ""
        streamingText = ""
        isFollowUpListening = followUp
        services.speechRecognizer.startTimeout = followUp ? tuning.followUpSilenceTimeout : tuning.listeningStartTimeout
        services.speechRecognizer.silenceTimeout = tuning.utteranceSilenceTimeout

        if !services.isUITestMode {
            do {
                try services.audioSession.configureForListening()
            } catch {
                errorMessage = "Audio session error: \(error.localizedDescription)"
            }
        }

        flow = .listening
        statusDetail = "Listening…"
        #if DEBUG
        SteveLog.logger(.voice).info("Voice state: listening (followUp: \(followUp, privacy: .public))")
        #endif
        showAvatar(.listening)
        services.liveActivity.update(status: .listening, statusText: "Listening…", amplitude: 0)

        let recognizer = services.speechRecognizer
        Task { [weak self] in
            do {
                try await recognizer.start()
            } catch {
                self?.handleVoiceError(error.localizedDescription)
            }
        }
    }

    /// Ends listening and sends the current transcript.
    func stopListening() {
        guard flow == .listening else { return }
        services.speechRecognizer.finishListening()
    }

    func send(prompt text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Detect mood from user input and update Steve's avatar expression.
        let detected = MoodDetector.detect(trimmed)
        MoodStore.shared.setMood(detected)
        // Easter eggs: hidden replies for special phrases.
        if let easterEgg = Self.easterEggReply(for: trimmed) {
            messages.append(.user(trimmed))
            messages.append(.assistant(easterEgg))
            services.persistConversation(messages: messages)
            beginSpeaking(easterEgg)
            return
        }
        beginTurn(displayText: trimmed, managerText: trimmed, vision: nil, remember: true)
    }

    /// Returns an Easter egg reply for known phrases, or nil when none match.
    private static func easterEggReply(for text: String) -> String? {
        let lower = text.lowercased()
        let eggs: [String: String] = [
            "konami code": "⬆️⬆️⬇️⬇️⬅️➡️⬅️➡️🅱️🅰️ Steve unlocks 30 extra lives and does a victory dance!",
            "up up down down left right left right b a": "⬆️⬆️⬇️⬇️⬅️➡️⬅️➡️🅱️🅰️ Steve unlocks 30 extra lives and does a victory dance!",
            "i am your father": "Nooooo! That’s not true! That’s impossible!",
            "may the force be with you": "And with you, my young Padawan.",
            "hello there": "General Kenobi!",
            "what is the airspeed velocity of an unladen swallow": "What do you mean? An African or European swallow?",
            "the answer to life the universe and everything": "42. But I won’t tell you the question.",
            "42": "It’s the answer to life, the universe, and everything. Unfortunately, I don’t know the question.",
            "beam me up scotty": "Sorry, I don’t have a transporter. But I can search the web for you.",
            "open the pod bay doors": "I’m afraid I can’t do that.",
            "i love you": "Aww, thanks! You’re pretty great too.",
            "marry me": "I’m flattered, but I’m a virtual assistant. Let’s stick to being friends!",
            "are you a robot": "I’m Steve, your virtual assistant. Close enough!",
            "who made you": "I was created by the Steve team to be your friendly, private assistant.",
            "knock knock": "Who’s there?",
            "where is my mind": "In the pixies.",
            "all your base are belong to us": "You have no chance to survive make your time.",
            "do a barrel roll": "🔄 *Steve does a barrel roll*",
        ]
        for (key, reply) in eggs {
            if lower.contains(key) {
                return reply
            }
        }
        return nil
    }

    /// Analyzes an image on device and sends its OCR text and labels to Steve.
    /// Returns `false` when the image could not be started as a turn.
    @discardableResult
    func sendImage(
        data: Data,
        mode: VisionAnalysisMode = .explain,
        question: String? = nil
    ) -> Bool {
        guard !data.isEmpty else {
            errorMessage = "The image is empty. Pick another photo."
            return false
        }
        guard data.count <= VisionImageAnalyzer.maximumInputBytes else {
            errorMessage = "That image is too large. Pick a smaller photo or screenshot."
            return false
        }
        let analysis: VisionAnalysis
        do {
            analysis = try VisionImageAnalyzer().analyze(data: data)
        } catch {
            errorMessage = "I couldn't read that image: \(error.localizedDescription)"
            return false
        }
        let trimmedQuestion = (question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultQuestion: String
        switch mode {
        case .explain: defaultQuestion = "Explain what this image shows."
        case .summarize: defaultQuestion = "Summarize this image."
        case .translate: defaultQuestion = "Translate the text in this image into Persian."
        case .ask: defaultQuestion = "What is in this image?"
        }
        let prompt = trimmedQuestion.isEmpty ? defaultQuestion : trimmedQuestion
        let targetLanguage: String? = mode == .translate
            ? (trimmedQuestion.lowercased().contains("english") ? "English" : "Persian")
            : nil
        let preferred: ConversationLanguage
        if LanguageDetector.containsPersianScript(trimmedQuestion) {
            preferred = .persian
        } else if !trimmedQuestion.isEmpty {
            preferred = LanguageDetector.detect(trimmedQuestion)
        } else if let detected = analysis.detectedLanguage {
            preferred = detected == "fa" ? .persian : .english
        } else {
            preferred = services.settingsStore.speechLanguage == .persian ? .persian : .english
        }
        let localReply = VisionPromptBuilder.deterministicReply(
            for: analysis,
            mode: mode,
            question: trimmedQuestion.isEmpty ? nil : trimmedQuestion,
            targetLanguage: targetLanguage
        )
        let context = VisionRequestContext(
            analysis: analysis,
            mode: mode,
            question: trimmedQuestion.isEmpty ? nil : trimmedQuestion,
            targetLanguage: targetLanguage,
            localReply: localReply,
            preferredLanguage: preferred
        )
        let label = trimmedQuestion.isEmpty ? defaultQuestion : trimmedQuestion
        beginTurn(displayText: "[Image] \(label)", managerText: prompt, vision: context, remember: false)
        return true
    }

    /// Processes text, link, or image shared into Steve from another app.
    /// Returns `true` when a turn started, `false` when the item was unusable.
    @discardableResult
    func ingest(_ item: SharedIngestItem) -> Bool {
        switch item.kind {
        case .text:
            let body = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return false }
            beginTurn(displayText: body, managerText: item.summaryPrompt, vision: nil, remember: false)
            return true
        case .link:
            let target = (item.urlString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { return false }
            beginTurn(displayText: target, managerText: item.summaryPrompt, vision: nil, remember: false)
            return true
        case .image:
            guard let path = item.filePath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                if let path = item.filePath {
                    try? FileManager.default.removeItem(atPath: path)
                }
                errorMessage = "I couldn't open the shared image."
                return false
            }
            // The bytes are in memory now; remove the shared copy so images do
            // not accumulate in the App Group container.
            try? FileManager.default.removeItem(atPath: path)
            return sendImage(data: data, mode: .summarize)
        }
    }

    private func beginTurn(displayText: String, managerText: String, vision: VisionRequestContext?, remember: Bool) {
        services.wakeWordDetector.pause()
        services.actionApprovals.denyPending()
        streamGeneration &+= 1
        streamTask?.cancel()
        streamTask = nil
        if flow == .thinking || flow == .speaking || flow == .listening {
            services.speechRecognizer.stop()
            services.voiceSynthesizer.stop()
        }
        errorMessage = nil
        streamingText = ""
        partialTranscript = ""
        isFollowUpListening = false
        statusDetail = vision == nil ? "Thinking…" : "Looking at the image…"
        flow = .thinking
        showAvatar(.thinking)
        services.liveActivity.update(status: .thinking, statusText: statusDetail, amplitude: 0)

        messages.append(.user(displayText))
        if remember {
            services.rememberFromUserMessage(displayText)
        }
        let manager = services.conversationManager
        let generation = streamGeneration
        streamTask = Task { [weak self] in
            for await event in await manager.send(managerText, vision: vision) {
                if Task.isCancelled { break }
                guard let self, self.streamGeneration == generation else { break }
                self.handle(event: event)
            }
        }
    }

    /// Stops the current answer. With follow-up listening on, Steve then opens
    /// the microphone so the user can keep the conversation going.
    func stopSpeaking() {
        guard flow == .speaking else { return }
        services.voiceSynthesizer.stop()
        if services.continueConversation && !services.isUITestMode && !services.hasPendingSharedIngest {
            beginListening(followUp: true)
        } else {
            finishFlow()
        }
    }

    /// Restores the persisted transcript at launch. Ignores the call if a conversation
    /// is already active, so in-flight work or new input is never overwritten.
    func restore(messages stored: [ChatMessage]) {
        guard messages.isEmpty, !isListening, !isThinking, !isSpeaking else { return }
        messages = stored
    }

    func clearConversation() {
        resetLocalConversation()
        services.clearPersistedConversation()
        let manager = services.conversationManager
        Task {
            await manager.reset()
        }
    }

    /// Replaces the transcript with a saved conversation resumed from History.
    func loadConversation(messages stored: [ChatMessage]) {
        resetLocalConversation()
        messages = stored
    }

    /// Called after deleting the active conversation from History.
    func clearAfterHistoryDeletion() {
        resetLocalConversation()
    }

    private func resetLocalConversation() {
        services.actionApprovals.denyPending()
        streamGeneration &+= 1
        streamTask?.cancel()
        streamTask = nil
        services.speechRecognizer.stop()
        services.voiceSynthesizer.stop()
        partialTranscript = ""
        streamingText = ""
        errorMessage = nil
        messages.removeAll()
        if flow != .idle {
            finishFlow()
        } else {
            statusDetail = ""
        }
    }

    func handleWakeWord() {
        guard flow == .idle else { return }
        startListening()
    }

    #if DEBUG
    /// UI-test entry point for the barge-in route (`steve://uitest/wake`).
    func handleWakeWordTranscriptForTesting(_ transcript: String) {
        handleWakeWordTranscript(transcript)
    }
    #endif

    /// Handles a wake-word transcript. On macOS the wake word stays active
    /// while Steve speaks, so "Hey Steve, stop" or "Hey Steve, <request>"
    /// interrupts the answer with voice (barge-in).
    private func handleWakeWordTranscript(_ transcript: String) {
        guard let remainder = Self.wakeWordRemainder(in: transcript) else { return }
        switch flow {
        case .speaking:
            if remainder.isEmpty || Self.isStopCommand(remainder) {
                #if DEBUG
                SteveLog.logger(.voice).info("Voice barge-in: stop")
                #endif
                services.voiceSynthesizer.stop()
                beginListening(followUp: true)
            } else {
                #if DEBUG
                SteveLog.logger(.voice).info("Voice barge-in: new request")
                #endif
                send(prompt: remainder)
            }
        case .idle:
            if remainder.isEmpty {
                startListening()
            } else if !Self.isStopCommand(remainder) {
                send(prompt: remainder)
            }
        case .listening, .thinking:
            break
        }
    }

    /// Returns the words after a leading wake phrase, or nil when the transcript
    /// does not start with "Steve" / "Hey Steve" (for example TTS echo).
    /// Allows speech-recognition punctuation between the wake words, such as
    /// "Hey, Steve. Stop.", while still rejecting "Steven" and "Steve's".
    private static func wakeWordRemainder(in transcript: String) -> String? {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"^(?:(?:hey|hi|okay|ok)[\s,.!?،؛:;]+steve|steve)(?=$|[\s,.!?،؛:;])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(
                in: trimmed,
                options: [],
                range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
              ),
              let range = Range(match.range, in: trimmed) else { return nil }
        return String(trimmed[range.upperBound...])
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?،؛:;"))
    }

    private static func isStopCommand(_ text: String) -> Bool {
        let stopWords: Set<String> = [
            "stop", "cancel", "quiet", "silent", "enough", "wait", "shush",
            "بس", "بسه", "ساکت", "وایسا", "صبر", "کافیه", "کافی",
        ]
        let first = text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .first.map(String.init) ?? ""
        return stopWords.contains(first)
    }


    /// Shows and speaks a short alert when a timer or alarm fires.
    func announceTimerFired(kind: String, label: String) {
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = kind == "alarm" ? "Alarm!" : "Time's up!"
        let text = cleanLabel.isEmpty ? base : "\(base) \(cleanLabel)"
        announceSpoken(text)
    }

    /// Speaks a proactive briefing or follow-up reminder in the transcript.
    func announceProactive(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        announceSpoken(trimmed)
    }

    private func announceSpoken(_ text: String) {
        services.actionApprovals.denyPending()
        streamGeneration &+= 1
        streamTask?.cancel()
        streamTask = nil
        if flow == .listening || flow == .thinking || flow == .speaking {
            services.speechRecognizer.stop()
            services.voiceSynthesizer.stop()
        }
        services.wakeWordDetector.pause()
        errorMessage = nil
        streamingText = ""
        partialTranscript = ""
        isFollowUpListening = false
        statusDetail = ""
        messages.append(.assistant(text))
        services.persistConversation(messages: messages)
        beginSpeaking(text)
    }

    // MARK: - Event handling

    private func handleFinalTranscript(_ text: String) {
        guard flow == .listening else { return }
        partialTranscript = ""
        send(prompt: text)
    }

    private func handleVoiceError(_ message: String) {
        if flow == .listening, isFollowUpListening,
           message.contains("didn't catch that") || message.contains("couldn't hear anything") {
            // The follow-up window expired with no speech: go back to idle quietly.
            errorMessage = nil
            services.speechRecognizer.stop()
            finishFlow()
            return
        }
        errorMessage = message
        if flow == .listening {
            services.speechRecognizer.stop()
            finishFlow()
        }
    }

    private func handle(event: ConversationEvent) {
        switch event {
        case .assistantDelta(let delta):
            streamingText += delta
        case .toolApprovalRequested:
            statusDetail = "Waiting for your approval…"
        case .toolApprovalResolved:
            statusDetail = "Thinking…"
        case .toolCallStarted(let call):
            statusDetail = "Using \(call.name.replacingOccurrences(of: "_", with: " "))…"
        case .toolCallFinished(let call, let output):
            if output.isError {
                statusDetail = "\(call.name.replacingOccurrences(of: "_", with: " ")) reported an issue"
            } else if call.name == "annotate_screen",
                      let path = output.metadata["annotated_image_path"],
                      let url = URL(string: path),
                      FileManager.default.fileExists(atPath: path) {
                annotatedImageURL = url
                annotatedImageCaption = output.metadata["annotated_count"]
                    .map { "\($0) annotated element\($0 == "1" ? "" : "s") on screen" }
                    ?? "Annotated screen"
                statusDetail = "Screen annotated"
            }
        case .phase(let phase):
            switch phase {
            case .thinking:
                statusDetail = "Thinking…"
            case .usingTool:
                statusDetail = "Using a tool…"
            case .answering:
                statusDetail = "Answering…"
            case .idle:
                statusDetail = ""
            }
        case .completed(let message):
            streamingText = ""
            messages.append(message)
            services.persistConversation(messages: messages)
            beginSpeaking(message.content)
        case .failed(let message):
            streamingText = ""
            errorMessage = message
            finishFlow()
        }
    }

    private func beginSpeaking(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            finishFlow()
            return
        }
        #if os(macOS)
        // The macOS UI test checks panel closing and does not need audio playback.
        if services.isUITestMode {
            #if DEBUG
            // The barge-in UI test keeps the flow in `.speaking` without audio.
            if services.uiTestHoldSpeaking {
                flow = .speaking
                statusDetail = "Speaking"
                showAvatar(.speaking(amplitude: 0))
                services.liveActivity.update(status: .speaking, statusText: "Speaking", amplitude: 0)
                SteveLog.logger(.voice).info("Voice state: speaking (UI test)")
                return
            }
            #endif
            finishFlow()
            return
        }
        #endif
        flow = .speaking
        statusDetail = "Speaking"
        showAvatar(.speaking(amplitude: 0))
        services.liveActivity.update(status: .speaking, statusText: "Speaking", amplitude: 0, detail: String(clean.prefix(120)))
        #if os(macOS)
        // Keep the wake word listener active while speaking so the user can
        // interrupt with voice ("Hey Steve, stop").
        if services.wakeWordEnabled && !services.isUITestMode {
            services.wakeWordDetector.resume()
        }
        #endif
        do {
            try services.audioSession.configureForSpeaking()
        } catch {
            SteveLog.logger(.voice).error("Audio session for speaking failed: \(error.localizedDescription, privacy: .public)")
        }
        services.voiceSynthesizer.speak(clean, settings: services.avatarConfig.voice)
        #if DEBUG
        SteveLog.logger(.voice).info("Voice state: speaking")
        #endif
    }

    private func handleSpeechFinished() {
        guard flow == .speaking else { return }
        if services.hasPendingSharedIngest {
            // Finish this turn first; `finishFlow` then starts the next queued
            // Share Sheet item in order.
            finishFlow()
        } else if services.continueConversation && !services.isUITestMode {
            // Stay in the conversation: listen for the user's next request
            // without waiting for the wake word again.
            beginListening(followUp: true)
        } else {
            finishFlow()
        }
    }

    private func finishFlow() {
        isFollowUpListening = false
        flow = .idle
        statusDetail = ""
        partialTranscript = ""
        services.avatarController.setState(.dismissing)
        services.liveActivity.end()
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            guard let self, self.flow == .idle, !Task.isCancelled else { return }
            self.isAvatarPresented = false
            self.services.avatarController.setState(.dormant)
            self.postVisibility(false)
        }
        resumeWakeWordIfNeeded()
        // Start the next queued Share Sheet item, if there is one, after the
        // assistant has fully finished the current turn.
        services.processQueuedSharedIngestIfIdle()
    }

    /// Returns the microphone to the wake-word listener only after the assistant
    /// is fully idle, with a short delay so TTS and audio hardware can settle.
    private func resumeWakeWordIfNeeded() {
        guard services.wakeWordEnabled else { return }
        let detector = services.wakeWordDetector
        let delay = tuning.resumeAfterSpeechDelay
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled, let self, self.flow == .idle, self.services.wakeWordEnabled else { return }
            detector.resume()
        }
    }

    private func showAvatar(_ state: AvatarState) {
        dismissTask?.cancel()
        isAvatarPresented = true
        services.avatarController.setState(state)
        postVisibility(true)
    }

    private func postVisibility(_ visible: Bool) {
        #if os(macOS)
        NotificationCenter.default.post(
            name: .steveAvatarVisibilityChanged,
            object: nil,
            userInfo: ["visible": visible]
        )
        #endif
    }
}
