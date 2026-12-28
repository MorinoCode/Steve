import Foundation
import SteveCore
import SteveTools

/// Orchestrates multi-turn conversations: streams model output, detects tool calls
/// (native or text-based), executes them through `ToolRegistry`, feeds results back
/// to the model, and emits UI-friendly events.
public actor ConversationManager {
    public typealias ToolApprovalHandler = @Sendable (ToolApprovalRequest) async -> Bool

    private let router: AIRouter
    private let registry: ToolRegistry
    private var configuration: ConversationConfiguration
    private var approvalPolicy: ToolApprovalPolicy
    private let approvalHandler: ToolApprovalHandler?
    private let preferencesStore: AssistantPreferencesStore?
    private let memoryStore: MemoryStore?
    private let routineStore: RoutineStore?
    private let now: @Sendable () -> Date
    private var messages: [ChatMessage] = []
    private var conversationSummary = ""
    private var lastSelectedToolNames: Set<String> = []
    private let logger = SteveLog.logger(.ai)

    public init(
        router: AIRouter,
        registry: ToolRegistry,
        configuration: ConversationConfiguration = .default,
        approvalPolicy: ToolApprovalPolicy = .standard,
        approvalHandler: ToolApprovalHandler? = nil,
        preferencesStore: AssistantPreferencesStore? = nil,
        memoryStore: MemoryStore? = nil,
        routineStore: RoutineStore? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.router = router
        self.registry = registry
        self.configuration = configuration
        self.approvalPolicy = approvalPolicy
        self.approvalHandler = approvalHandler
        self.preferencesStore = preferencesStore
        self.memoryStore = memoryStore
        self.routineStore = routineStore
        self.now = now
    }

    public func updateConfiguration(_ configuration: ConversationConfiguration) {
        self.configuration = configuration
    }

    public func updateApprovalPolicy(_ policy: ToolApprovalPolicy) {
        self.approvalPolicy = policy
    }

    public func currentConfiguration() -> ConversationConfiguration {
        configuration
    }

    public func history() -> [ChatMessage] {
        messages
    }

    public func loadHistory(_ history: [ChatMessage]) {
        messages = history.filter { $0.role != .system }
        conversationSummary = ""
        lastSelectedToolNames = []
    }

    public func reset() {
        messages.removeAll()
        conversationSummary = ""
        lastSelectedToolNames = []
    }

    /// Sends a user message and streams conversation events until a final answer
    /// is produced or the tool-round limit is reached.
    public func send(_ text: String) -> AsyncStream<ConversationEvent> {
        send(text, vision: nil)
    }

    /// Sends a user message with optional on-device image analysis context.
    public func send(_ text: String, vision: VisionRequestContext?) -> AsyncStream<ConversationEvent> {
        AsyncStream { continuation in
            let task = Task {
                await self.run(text: text, vision: vision, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Private

    private func run(
        text: String,
        vision: VisionRequestContext?,
        continuation: AsyncStream<ConversationEvent>.Continuation
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            continuation.yield(.failed("Please say or type a request."))
            continuation.finish()
            return
        }

        messages.append(.user(trimmed))
        if let vision {
            await runVision(trimmed, vision: vision, continuation: continuation)
            return
        }
        let identityQuestion = IdentityGuard.isIdentityQuestion(trimmed)
        let language = LanguageDetector.detect(trimmed)

        // Common Persian/Finglish small talk gets a clear, instant reply.
        if language != .english,
           let quick = PersianFallbackReplies.quickReply(for: trimmed, now: now()) {
            let assistant = ChatMessage.assistant(quick)
            messages.append(assistant)
            trimHistory()
            continuation.yield(.completed(assistant))
            continuation.finish()
            return
        }

        // Persian/Finglish identity questions always get a clean Persian answer.
        if identityQuestion, language != .english {
            let assistant = ChatMessage.assistant(IdentityGuard.enforcedReply("", askedBy: trimmed))
            messages.append(assistant)
            trimHistory()
            continuation.yield(.completed(assistant))
            continuation.finish()
            return
        }

        do {
            let tools = await registry.descriptors()

            // Direct commands run their tool without asking the model, so small
            // models cannot turn them into explanations.
            if let intent = DirectCommandParser.parse(trimmed, now: now()) {
                if Self.isRoutineIntent(intent) {
                    if let reply = await runRoutineIntent(intent, language: language, tools: tools, continuation: continuation) {
                        let assistant = ChatMessage.assistant(reply)
                        messages.append(assistant)
                        await compactHistoryIfNeeded()
                        continuation.yield(.completed(assistant))
                        continuation.finish()
                        return
                    }
                    if Task.isCancelled {
                        continuation.finish()
                        return
                    }
                } else if let call = directToolCall(for: intent, tools: tools) {
                    let reply = await runDirectTool(call: call, intent: intent, language: language, continuation: continuation)
                    guard let reply else {
                        continuation.finish()
                        return
                    }
                    let assistant = ChatMessage.assistant(reply)
                    messages.append(assistant)
                    await compactHistoryIfNeeded()
                    continuation.yield(.completed(assistant))
                    continuation.finish()
                    return
                }
            }

            // Only model turns need compaction; quick replies and direct commands
            // stay instant even when a long stored conversation is restored.
            await compactHistoryIfNeeded()

            let selectedTools = ToolSelector.select(
                from: tools,
                for: trimmed,
                previous: lastSelectedToolNames
            )
            let selectedNames = Set(selectedTools.map(\.name))
            if !selectedNames.isEmpty {
                lastSelectedToolNames = selectedNames
            }
            let systemPrompt = systemPrompt(for: language, query: trimmed)
            var round = 0

            while true {
                if Task.isCancelled {
                    continuation.finish()
                    return
                }
                round += 1
                continuation.yield(.phase(.thinking))

                let request = LLMRequest(
                    messages: requestMessages(for: language),
                    systemPrompt: systemPrompt,
                    tools: selectedTools,
                    temperature: requestTemperature(for: language),
                    maxTokens: maxTokens(for: language),
                    topP: language == .english ? nil : 0.85,
                    repetitionPenalty: language == .english ? nil : 1.15,
                    languageHint: language == .english ? nil : language,
                    modelOverrideID: language == .english ? nil : configuration.persianFallbackModelID
                )

                var filter = StreamingToolCallFilter()
                var nativeToolCalls: [ToolCall] = []
                var roundText = ""
                // Non-English replies are held back, checked, and only then shown
                // so gibberish or a wrong-language answer is never spoken.
                let buffersReply = language != .english

                for try await event in await router.stream(request) {
                    switch event {
                    case .token(let token):
                        let visible = filter.feed(token)
                        if !visible.isEmpty {
                            roundText += visible
                            if !identityQuestion && !buffersReply {
                                continuation.yield(.assistantDelta(visible))
                            }
                        }
                    case .toolCall(let call):
                        nativeToolCalls.append(call)
                    case .usage, .completed:
                        break
                    }
                }

                let flushed = filter.flush()
                if !flushed.visible.isEmpty {
                    roundText += flushed.visible
                    if !identityQuestion && !buffersReply {
                        continuation.yield(.assistantDelta(flushed.visible))
                    }
                }
                let calls = nativeToolCalls + flushed.calls

                if calls.isEmpty {
                    let rawText = roundText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalText: String
                    if language == .english {
                        finalText = identityQuestion
                            ? IdentityGuard.enforcedReply(rawText, askedBy: trimmed)
                            : rawText
                        if identityQuestion, !finalText.isEmpty {
                            continuation.yield(.assistantDelta(finalText))
                        }
                    } else {
                        finalText = await usablePersianReply(
                            rawText: rawText,
                            question: trimmed,
                            language: language,
                            identityQuestion: identityQuestion
                        )
                        if !finalText.isEmpty {
                            continuation.yield(.assistantDelta(finalText))
                        }
                    }
                    let assistant = ChatMessage.assistant(finalText)
                    messages.append(assistant)
                    trimHistory()
                    continuation.yield(.completed(assistant))
                    continuation.finish()
                    return
                }

                if round > configuration.maxToolRounds {
                    logger.error("Tool round limit reached (\(self.configuration.maxToolRounds, privacy: .public))")
                    continuation.yield(.failed("I reached the tool limit without a final answer. Please try rephrasing."))
                    continuation.finish()
                    return
                }

                let assistantMessage = ChatMessage.assistant(
                    roundText.trimmingCharacters(in: .whitespacesAndNewlines),
                    toolCalls: calls
                )
                messages.append(assistantMessage)
                continuation.yield(.phase(.usingTool))

                for call in calls {
                    if Task.isCancelled {
                        continuation.finish()
                        return
                    }
                    if let request = approvalPolicy.approvalRequest(for: call) {
                        continuation.yield(.toolApprovalRequested(request))
                        let approved: Bool
                        if let approvalHandler {
                            approved = await approvalHandler(request)
                        } else {
                            // Fail closed: an action that needs approval never runs without a prompt.
                            approved = false
                        }
                        if Task.isCancelled {
                            continuation.yield(.toolApprovalResolved(requestID: request.id, approved: false))
                            continuation.finish()
                            return
                        }
                        continuation.yield(.toolApprovalResolved(requestID: request.id, approved: approved))
                        guard approved else {
                            let output = ToolOutput.failure("The user did not allow this action. Do not repeat it unless the user asks again.")
                            continuation.yield(.toolCallFinished(call, output))
                            messages.append(.tool(output.content, callID: call.id, name: call.name))
                            continue
                        }
                    }
                    continuation.yield(.toolCallStarted(call))
                    let result = await registry.execute(call)
                    continuation.yield(.toolCallFinished(call, result.output))
                    messages.append(.tool(result.output.content, callID: call.id, name: call.name))
                }

                trimHistory()
                continuation.yield(.phase(.answering))
            }
        } catch {
            if error is CancellationError {
                continuation.finish()
                return
            }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            logger.error("Conversation failed: \(message, privacy: .public)")
            continuation.yield(.failed(message))
            continuation.finish()
        }
    }

    // MARK: - Vision

    private func runVision(
        _ trimmed: String,
        vision: VisionRequestContext,
        continuation: AsyncStream<ConversationEvent>.Continuation
    ) async {
        let language = visionLanguage(for: vision, question: trimmed)
        let prompt = VisionPromptBuilder.prompt(
            for: vision.analysis,
            mode: vision.mode,
            question: vision.question,
            targetLanguage: vision.targetLanguage
        )
        let system = systemPrompt(for: language, query: trimmed)
            + "\n\n"
            + VisionPromptBuilder.systemPrompt(for: vision.mode)
        let prior = Array(messages.dropLast().suffix(4)).filter { $0.role == .user || $0.role == .assistant }
        let request = LLMRequest(
            messages: prior + [.user(prompt)],
            systemPrompt: system,
            tools: [],
            temperature: language == .english ? configuration.temperature : 0,
            maxTokens: maxTokens(for: language),
            topP: language == .english ? nil : 0.85,
            repetitionPenalty: language == .english ? nil : 1.15,
            languageHint: language == .english ? nil : language,
            modelOverrideID: language == .english ? nil : configuration.persianFallbackModelID
        )
        continuation.yield(.phase(.thinking))
        var raw = ""
        do {
            for try await event in await router.stream(request) {
                if Task.isCancelled {
                    continuation.finish()
                    return
                }
                switch event {
                case .token(let token):
                    raw += token
                case .completed(let completed):
                    if raw.isEmpty { raw = completed }
                case .toolCall, .usage:
                    break
                }
            }
        } catch {
            if error is CancellationError {
                continuation.finish()
                return
            }
            logger.error("Vision conversation failed: \(error.localizedDescription, privacy: .public)")
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText: String
        if language == .english {
            finalText = cleaned.isEmpty ? (vision.localReply ?? "I couldn't read that image.") : cleaned
        } else {
            if !cleaned.isEmpty, ReplyLanguageGuard.validatePersian(cleaned).isUsable {
                finalText = ReplyLanguageGuard.validatePersian(cleaned).text
            } else {
                finalText = PersianFallbackReplies.fallbackReply(for: trimmed, now: now())
            }
        }
        let assistant = ChatMessage.assistant(finalText)
        messages.append(assistant)
        trimHistory()
        continuation.yield(.completed(assistant))
        continuation.finish()
    }

    private func visionLanguage(for vision: VisionRequestContext, question: String) -> ConversationLanguage {
        if let preferred = vision.preferredLanguage { return preferred }
        let target = vision.targetLanguage?.lowercased() ?? ""
        if target.contains("persian") || target.contains("farsi") || target == "fa" || target == "fa-ir" {
            return .persian
        }
        if target.contains("english") || target == "en" {
            return .english
        }
        if vision.mode == .translate { return .persian }
        if LanguageDetector.containsPersianScript(question) { return .persian }
        if vision.analysis.detectedLanguage == "fa" { return .persian }
        return .english
    }

    // MARK: - Routines

    private static func isRoutineIntent(_ intent: DirectIntent) -> Bool {
        switch intent {
        case .createRoutine, .runRoutine, .listRoutines, .deleteRoutine:
            return true
        default:
            return false
        }
    }

    /// Runs a routine command. Returns `nil` only when no routine store is
    /// configured (so the model can handle it) or the task was cancelled.
    private func runRoutineIntent(
        _ intent: DirectIntent,
        language: ConversationLanguage,
        tools: [ToolDescriptor],
        continuation: AsyncStream<ConversationEvent>.Continuation
    ) async -> String? {
        guard let routineStore else { return nil }
        let persian = language != .english
        switch intent {
        case .createRoutine(let name, let steps):
            let routineSteps = steps.map { RoutineStep(command: $0) }
            guard let routine = routineStore.create(name: name, steps: routineSteps, now: now()) else {
                return persian ? "نتونستم روتین رو بسازم. اسم و مرحله‌هاش رو دوباره بگو." : "I couldn't save that routine. Give it a name and at least one step."
            }
            if persian {
                return "روتین «\(routine.name)» با \(routine.steps.count) مرحله ذخیره شد."
            }
            return "Routine '\(routine.name)' saved with \(routine.steps.count) steps."

        case .listRoutines:
            let routines = routineStore.loadRoutines()
            if routines.isEmpty {
                return persian ? "هنوز روتینی نساختی." : "You don't have any routines yet."
            }
            let lines = routines.map { routine -> String in
                let steps = routine.steps.map(\.label).joined(separator: " → ")
                return "• \(routine.name): \(steps)"
            }
            let heading = persian ? "روتین‌هات:" : "Your routines:"
            return heading + "\n" + lines.joined(separator: "\n")

        case .deleteRoutine(let name):
            let removed = routineStore.delete(named: name)
                ?? routineStore.loadRoutines().first(where: {
                    $0.name.localizedCaseInsensitiveContains(name) || name.localizedCaseInsensitiveContains($0.name)
                }).flatMap { routineStore.delete(id: $0.id) }
            guard let removed else {
                return persian ? "روتینی به اسم «\(name)» پیدا نکردم." : "I couldn't find a routine named '\(name)'."
            }
            return persian ? "روتین «\(removed.name)» رو پاک کردم." : "Deleted routine '\(removed.name)'."

        case .runRoutine(let name):
            let routine = routineStore.routine(named: name)
                ?? routineStore.loadRoutines().first(where: {
                    $0.name.localizedCaseInsensitiveContains(name) || name.localizedCaseInsensitiveContains($0.name)
                })
            guard let routine else {
                return persian ? "روتینی به اسم «\(name)» پیدا نکردم." : "I couldn't find a routine named '\(name)'."
            }
            var lines: [String] = []
            var ran = 0
            var stopped = false
            for (index, step) in routine.steps.enumerated() {
                if Task.isCancelled { return nil }
                guard let stepIntent = DirectCommandParser.parse(step.command, now: now()),
                      let call = directToolCall(for: stepIntent, tools: tools) else {
                    lines.append("\(index + 1). \(step.label): \(persian ? "مرحله پشتیبانی نمی‌شود" : "skipped (not a direct command)")")
                    continue
                }
                guard let reply = await runDirectTool(call: call, intent: stepIntent, language: language, continuation: continuation) else {
                    return nil
                }
                if reply == Self.declinedReply(for: stepIntent, language: language) {
                    lines.append("\(index + 1). \(step.label): \(persian ? "اجازه داده نشد" : "not allowed")")
                    stopped = true
                    break
                }
                ran += 1
                lines.append("\(index + 1). \(step.label): \(reply)")
            }
            let header: String
            if persian {
                header = stopped
                    ? "روتین «\(routine.name)» متوقف شد: \(ran) از \(routine.steps.count) مرحله انجام شد."
                    : "روتین «\(routine.name)» اجرا شد: \(ran) از \(routine.steps.count) مرحله انجام شد."
            } else {
                header = stopped
                    ? "Routine '\(routine.name)' stopped: \(ran) of \(routine.steps.count) steps ran."
                    : "Routine '\(routine.name)' finished: \(ran) of \(routine.steps.count) steps ran."
            }
            return ([header] + lines).joined(separator: "\n")

        default:
            return nil
        }
    }

    // MARK: - Direct commands

    private func directToolCall(for intent: DirectIntent, tools: [ToolDescriptor]) -> ToolCall? {
        let names = Set(tools.map { $0.name.lowercased() })
        func has(_ name: String) -> Bool { names.contains(name) }

        switch intent {
        case .openApp(let target):
            guard has("open_app"),
                  AppLaunchCatalog.isResolvable(target),
                  AppLaunchCatalog.webURL(from: target) == nil,
                  AppLaunchCatalog.directURL(from: target) == nil else { return nil }
            return ToolCall(name: "open_app", arguments: ["app": .string(target)])

        case .openWebsite(let target):
            guard has("open_app"),
                  AppLaunchCatalog.webURL(from: target) != nil || AppLaunchCatalog.directURL(from: target) != nil else {
                return nil
            }
            return ToolCall(name: "open_app", arguments: ["app": .string(target)])

        case .webSearch(let query):
            guard has("web_search") else { return nil }
            return ToolCall(name: "web_search", arguments: [
                "query": .string(query),
                "max_results": .number(3),
            ])

        case .media(let action):
            guard has("media_control") else { return nil }
            return ToolCall(name: "media_control", arguments: ["action": .string(action.rawValue)])

        case .openSettings(let pane):
            guard has("open_settings") else { return nil }
            return ToolCall(name: "open_settings", arguments: ["pane": .string(pane)])

        case .moveCompanion(let position):
            guard has("move_steve") else { return nil }
            return ToolCall(name: "move_steve", arguments: ["position": .string(position.rawValue)])

        case .companionAction(let action):
            guard has("steve_action") else { return nil }
            return ToolCall(name: "steve_action", arguments: ["action": .string(action.rawValue)])

        case .companionLook(let change):
            guard has("steve_look") else { return nil }
            return ToolCall(name: "steve_look", arguments: ["change": .string(change.rawValue)])

        case .createNote(let text):
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("add_note"), "text": .string(text)])

        case .listNotes:
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("list_notes")])

        case .deleteNote(let query):
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("delete_note"), "text": .string(query)])

        case .addTask(let text):
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("add_task"), "text": .string(text)])

        case .listTasks:
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("list_tasks")])

        case .completeTask(let query):
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("complete_task"), "text": .string(query)])

        case .deleteTask(let query):
            guard has("notes_tasks") else { return nil }
            return ToolCall(name: "notes_tasks", arguments: ["action": .string("delete_task"), "text": .string(query)])

        case .setTimer(let seconds, let label):
            guard has("timer") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("set_timer"),
                "duration_seconds": .number(Double(seconds)),
            ]
            if let label { arguments["label"] = .string(label) }
            return ToolCall(name: "timer", arguments: arguments)

        case .setAlarm(let time, let label):
            guard has("timer") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("set_alarm"),
                "time": .string(Self.formatDate(time)),
            ]
            if let label { arguments["label"] = .string(label) }
            return ToolCall(name: "timer", arguments: arguments)

        case .listTimers:
            guard has("timer") else { return nil }
            return ToolCall(name: "timer", arguments: ["action": .string("list")])

        case .cancelTimers(let kind):
            guard has("timer") else { return nil }
            var arguments: [String: SendableValue] = ["action": .string("cancel")]
            if let kind { arguments["kind"] = .string(kind) }
            return ToolCall(name: "timer", arguments: arguments)

        case .translate(let text, let to):
            guard has("translate") else { return nil }
            return ToolCall(name: "translate", arguments: ["text": .string(text), "to": .string(to)])

        case .convertUnits(let value, let from, let to):
            guard has("unit_conversion") else { return nil }
            return ToolCall(name: "unit_conversion", arguments: [
                "value": .number(value),
                "from": .string(from),
                "to": .string(to),
            ])

        case .summarizeInbox(let channel, let query, let limit):
            guard has("inbox") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string(channel == "messages" ? "summarize_messages" : "summarize_email"),
            ]
            if let query { arguments["query"] = .string(query) }
            if let limit { arguments["limit"] = .number(Double(limit)) }
            return ToolCall(name: "inbox", arguments: arguments)

        case .suggestReply(let channel, let query):
            guard has("inbox") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("suggest_reply"),
                "channel": .string(channel),
            ]
            if let query { arguments["query"] = .string(query) }
            return ToolCall(name: "inbox", arguments: arguments)

        case .rainAlert(let location, let when):
            guard has("live_info") else { return nil }
            var arguments: [String: SendableValue] = ["action": .string("rain")]
            if let location { arguments["location"] = .string(location) }
            if let when { arguments["when"] = .string(when) }
            return ToolCall(name: "live_info", arguments: arguments)

        case .traffic(let origin, let destination):
            guard has("live_info") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("traffic"),
                "destination": .string(destination),
            ]
            if let origin { arguments["origin"] = .string(origin) }
            return ToolCall(name: "live_info", arguments: arguments)

        case .currencyRate(let amount, let from, let to):
            guard has("live_info") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("exchange_rate"),
                "from": .string(from),
                "to": .string(to),
            ]
            if let amount { arguments["amount"] = .number(amount) }
            return ToolCall(name: "live_info", arguments: arguments)

        case .stockPrice(let symbol):
            guard has("live_info") else { return nil }
            return ToolCall(name: "live_info", arguments: [
                "action": .string("stock_price"),
                "symbol": .string(symbol),
            ])

        case .healthStepCount:
            guard has("health_step_counter") else { return nil }
            return ToolCall(name: "health_step_counter", arguments: [
                "action": .string("step_count_today"),
            ])

        case .listHomeDevices(let kind):
            guard has("homekit") else { return nil }
            var arguments: [String: SendableValue] = ["action": .string("list_devices")]
            if let kind { arguments["kind"] = .string(kind) }
            return ToolCall(name: "homekit", arguments: arguments)

        case .listHomeScenes:
            guard has("homekit") else { return nil }
            return ToolCall(name: "homekit", arguments: ["action": .string("list_scenes")])

        case .setHomePower(let device, let kind, let on):
            guard has("homekit") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("set_power"),
                "device": .string(device),
                "on": .bool(on),
            ]
            if let kind { arguments["kind"] = .string(kind) }
            return ToolCall(name: "homekit", arguments: arguments)

        case .setHomeBrightness(let device, let percent):
            guard has("homekit") else { return nil }
            return ToolCall(name: "homekit", arguments: [
                "action": .string("set_brightness"),
                "device": .string(device),
                "percent": .number(Double(percent)),
            ])

        case .setHomeTemperature(let device, let celsius):
            guard has("homekit") else { return nil }
            return ToolCall(name: "homekit", arguments: [
                "action": .string("set_temperature"),
                "device": .string(device),
                "temperature": .number(celsius),
                "unit": .string("celsius"),
            ])

        case .runHomeScene(let name):
            guard has("homekit") else { return nil }
            return ToolCall(name: "homekit", arguments: [
                "action": .string("run_scene"),
                "scene": .string(name),
            ])

        case .rememberFact(let text):
            guard has("memory") else { return nil }
            return ToolCall(name: "memory", arguments: [
                "action": .string("remember"),
                "text": .string(text),
            ])

        case .recallMemory(let query):
            guard has("memory") else { return nil }
            var arguments: [String: SendableValue] = ["action": .string("recall")]
            if let query, !query.isEmpty { arguments["query"] = .string(query) }
            return ToolCall(name: "memory", arguments: arguments)

        case .summarizeConversations:
            guard has("memory") else { return nil }
            return ToolCall(name: "memory", arguments: ["action": .string("list_conversations")])

        case .forgetFact(let query):
            guard has("memory") else { return nil }
            return ToolCall(name: "memory", arguments: [
                "action": .string("forget"),
                "query": .string(query),
            ])

        case .setReplyLength(let length):
            guard has("conversation_prefs") else { return nil }
            return ToolCall(name: "conversation_prefs", arguments: [
                "action": .string("set_reply_length"),
                "length": .string(length.rawValue),
            ])

        case .setContinuousConversation(let enabled):
            guard has("conversation_prefs") else { return nil }
            return ToolCall(name: "conversation_prefs", arguments: [
                "action": .string("set_continuous_listening"),
                "enabled": .bool(enabled),
            ])

        case .morningBriefing(let period):
            guard has("proactive") else { return nil }
            return ToolCall(name: "proactive", arguments: [
                "action": .string("briefing"),
                "period": .string(period ?? "auto"),
            ])

        case .addFollowUp(let text, let due):
            guard has("proactive") else { return nil }
            return ToolCall(name: "proactive", arguments: [
                "action": .string("add_followup"),
                "text": .string(text),
                "due": .string(due ?? "tomorrow 9 am"),
            ])

        case .listFollowUps:
            guard has("proactive") else { return nil }
            return ToolCall(name: "proactive", arguments: ["action": .string("list_followups")])

        case .completeFollowUp(let query):
            guard has("proactive") else { return nil }
            return ToolCall(name: "proactive", arguments: [
                "action": .string("complete_followup"),
                "query": .string(query),
            ])

        case .deleteFollowUp(let query):
            guard has("proactive") else { return nil }
            return ToolCall(name: "proactive", arguments: [
                "action": .string("delete_followup"),
                "query": .string(query),
            ])

        case .startEnglishPractice(let level):
            guard has("language_coach") else { return nil }
            var arguments: [String: SendableValue] = ["action": .string("start")]
            if let level { arguments["level"] = .string(level) }
            return ToolCall(name: "language_coach", arguments: arguments)

        case .checkEnglish(let text):
            guard has("language_coach") else { return nil }
            return ToolCall(name: "language_coach", arguments: [
                "action": .string("check"),
                "text": .string(text),
            ])

        case .englishTip:
            guard has("language_coach") else { return nil }
            return ToolCall(name: "language_coach", arguments: ["action": .string("tip")])

        case .englishProgress:
            guard has("language_coach") else { return nil }
            return ToolCall(name: "language_coach", arguments: ["action": .string("progress")])

        case .rockPaperScissors(let choice):
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: [
                "action": .string("rock_paper_scissors"),
                "choice": .string(choice),
            ])

        case .startWordGuess:
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: ["action": .string("word_guess")])

        case .guessWord(let guess):
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: [
                "action": .string("word_guess"),
                "guess": .string(guess),
            ])

        case .playTrivia:
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: ["action": .string("trivia")])

        case .answerTrivia(let answer):
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: [
                "action": .string("trivia"),
                "answer": .string(answer),
            ])

        case .gameScore:
            guard has("games") else { return nil }
            return ToolCall(name: "games", arguments: ["action": .string("score")])

        case .createRoutine, .runRoutine, .listRoutines, .deleteRoutine:
            // Routines are handled by `runRoutineIntent` before tool dispatch.
            return nil

        case .createEvent(let title, let start, let end, let notes, let location):
            guard has("calendar") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("create_event"),
                "title": .string(title),
                "start": .string(Self.formatDate(start)),
            ]
            if let end { arguments["end"] = .string(Self.formatDate(end)) }
            if let notes { arguments["notes"] = .string(notes) }
            if let location { arguments["location"] = .string(location) }
            return ToolCall(name: "calendar", arguments: arguments)

        case .createReminder(let title, let start, let notes):
            guard has("calendar") else { return nil }
            var arguments: [String: SendableValue] = [
                "action": .string("create_reminder"),
                "title": .string(title),
            ]
            if let start { arguments["start"] = .string(Self.formatDate(start)) }
            if let notes { arguments["notes"] = .string(notes) }
            return ToolCall(name: "calendar", arguments: arguments)
        }
    }

    /// Runs one direct command through the approval policy and tool registry,
    /// records it in history, and returns the reply text to speak.
    private func runDirectTool(
        call: ToolCall,
        intent: DirectIntent,
        language: ConversationLanguage,
        continuation: AsyncStream<ConversationEvent>.Continuation
    ) async -> String? {
        continuation.yield(.phase(.usingTool))
        if let request = approvalPolicy.approvalRequest(for: call) {
            continuation.yield(.toolApprovalRequested(request))
            let approved: Bool
            if let approvalHandler {
                approved = await approvalHandler(request)
            } else {
                approved = false
            }
            if Task.isCancelled {
                continuation.yield(.toolApprovalResolved(requestID: request.id, approved: false))
                return nil
            }
            continuation.yield(.toolApprovalResolved(requestID: request.id, approved: approved))
            if !approved {
                let denied = ToolOutput.failure("The user did not allow this action. Do not repeat it unless the user asks again.")
                continuation.yield(.toolCallFinished(call, denied))
                messages.append(.assistant("", toolCalls: [call]))
                messages.append(.tool(denied.content, callID: call.id, name: call.name))
                trimHistory()
                return Self.declinedReply(for: intent, language: language)
            }
        }
        continuation.yield(.toolCallStarted(call))
        let result = await registry.execute(call)
        continuation.yield(.toolCallFinished(call, result.output))
        messages.append(.assistant("", toolCalls: [call]))
        messages.append(.tool(result.output.content, callID: call.id, name: call.name))
        trimHistory()
        guard !Task.isCancelled else { return nil }
        return Self.directReply(for: intent, output: result.output, language: language)
    }

    private static func declinedReply(for intent: DirectIntent, language: ConversationLanguage) -> String {
        if language != .english {
            return PersianFallbackReplies.declinedDirectReply(for: intent)
        }
        switch intent {
        case .openApp, .openWebsite:
            return "Okay, I didn't open that link."
        case .createEvent, .createReminder:
            return "Okay, I didn't create that."
        default:
            return "Okay, I didn't do that."
        }
    }

    private static func directReply(for intent: DirectIntent, output: ToolOutput, language: ConversationLanguage) -> String {
        if language != .english {
            return PersianFallbackReplies.directReply(for: intent, output: output)
        }
        switch intent {
        case .webSearch:
            if !output.isError,
               let summary = output.metadata["summary"], !summary.isEmpty {
                let title = output.metadata["title"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !title.isEmpty, !summary.lowercased().contains(title.lowercased()) {
                    return "\(title). \(summary)"
                }
                return summary
            }
            return output.content
        default:
            return output.content
        }
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// Returns a validated Persian reply: the model text if usable, otherwise a
    /// single focused retry, otherwise a deterministic Persian fallback.
    private func usablePersianReply(
        rawText: String,
        question: String,
        language: ConversationLanguage,
        identityQuestion: Bool
    ) async -> String {
        let enforced = identityQuestion
            ? IdentityGuard.enforcedReply(rawText, askedBy: question)
            : rawText
        var validation = ReplyLanguageGuard.validatePersian(enforced)
        if !validation.isUsable {
            logger.info("Persian reply was unusable; retrying once with a focused prompt")
            if let retry = await retryPersianReply(question: question, language: language) {
                validation = ReplyLanguageGuard.validatePersian(retry)
            }
        }
        if validation.isUsable {
            let text = identityQuestion
                ? IdentityGuard.enforcedReply(validation.text, askedBy: question)
                : validation.text
            let final = ReplyLanguageGuard.validatePersian(text)
            if final.isUsable { return final.text }
        }
        if identityQuestion {
            return IdentityGuard.enforcedReply("", askedBy: question)
        }
        return PersianFallbackReplies.fallbackReply(for: question, now: now())
    }

    /// One extra attempt with a short Persian-only prompt and no tools.
    private func retryPersianReply(
        question: String,
        language: ConversationLanguage
    ) async -> String? {
        guard !Task.isCancelled else { return nil }
        let startIndex = messages.lastIndex(where: { $0.role == .user }) ?? messages.startIndex
        let recent = Array(messages[startIndex...].suffix(8))
        var retryPrompt = systemPrompt(for: language, query: question)
        retryPrompt += "\n" + effectiveReplyLength().persianRetryInstruction
        let request = LLMRequest(
            messages: recent.isEmpty ? [.user(question)] : recent,
            systemPrompt: retryPrompt,
            tools: [],
            temperature: 0,
            maxTokens: retryMaxTokens(),
            topP: 0.85,
            repetitionPenalty: 1.2,
            languageHint: language,
            modelOverrideID: configuration.persianFallbackModelID
        )
        var text = ""
        do {
            for try await event in await router.stream(request) {
                if Task.isCancelled { return nil }
                switch event {
                case .token(let token):
                    text += token
                case .completed(let completed):
                    if text.isEmpty { text = completed }
                case .toolCall, .usage:
                    break
                }
            }
        } catch {
            return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Persian/Finglish uses greedy decoding: small local models drifted or
    /// invented facts when sampling, while deterministic decoding gave stable,
    /// correct short answers.
    private func requestTemperature(for language: ConversationLanguage) -> Double? {
        if language == .english { return configuration.temperature }
        return 0
    }

    /// English keeps the recent conversation history. Persian/Finglish keeps a
    /// short window of recent turns so follow-ups and pronouns keep their
    /// context, while staying small enough for local multilingual models.
    private func requestMessages(for language: ConversationLanguage) -> [ChatMessage] {
        if language == .english {
            return Array(messages.suffix(configuration.historyLimit))
        }
        let window = Array(messages.suffix(min(configuration.historyLimit, 8)))
        var start = window.startIndex
        while start < window.endIndex, window[start].role == .tool {
            start += 1
        }
        return Array(window[start...])
    }

    // MARK: - Prompt, language, and history compaction

    private func effectiveReplyLength() -> ReplyLength {
        preferencesStore?.loadReplyLength() ?? configuration.replyLength
    }

    /// Token caps for each engine/language and reply length. Normal English
    /// keeps the existing unlimited default.
    private func maxTokens(for language: ConversationLanguage) -> Int? {
        let length = effectiveReplyLength()
        if language == .english {
            switch length {
            case .short: return 140
            case .normal: return nil
            case .detailed: return 480
            }
        }
        switch length {
        case .short: return 110
        case .normal: return 220
        case .detailed: return 420
        }
    }

    private func retryMaxTokens() -> Int {
        switch effectiveReplyLength() {
        case .short: return 90
        case .normal: return 180
        case .detailed: return 360
        }
    }

    private func systemPrompt(for language: ConversationLanguage, query: String = "") -> String {
        let length = effectiveReplyLength()
        let relevant = relevantMemoryContext(for: query)
        if language == .english {
            var prompt = configuration.systemPrompt
            if !length.englishInstruction.isEmpty {
                prompt += "\n\n" + length.englishInstruction
            }
            if !conversationSummary.isEmpty {
                prompt += "\n\nSummary of earlier conversation (already spoken; use it for context):\n\(conversationSummary)"
            }
            if let relevant {
                prompt += "\n\n" + relevant
            }
            return prompt
        }
        var prompt = LanguageDetector.persianSystemPrompt(for: language)
        if !length.persianInstruction.isEmpty {
            prompt += "\n" + length.persianInstruction
        }
        let facts = configuration.userMemories
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !facts.isEmpty {
            prompt += "\n\nاطلاعات ماندگار درباره کاربر (در صورت نیاز به‌طور طبیعی استفاده کن):\n"
            prompt += facts.map { "- \($0)" }.joined(separator: "\n")
        }
        if let relevant {
            prompt += "\n\n" + relevant
        }
        return prompt
    }

    /// Retrieves relevant past conversation summaries for the current request.
    /// Facts are already listed in the prompt, so only summaries are added here.
    private func relevantMemoryContext(for query: String) -> String? {
        guard let memoryStore else { return nil }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let summaries = memoryStore.loadConversationSummaries()
        guard !summaries.isEmpty else { return nil }
        return MemoryRecall.relevantContext(
            query: trimmed,
            facts: [],
            conversations: summaries,
            limit: 3,
            now: now()
        )
    }

    /// Summarizes older messages into a short running summary when the history
    /// grows past the configured limit, keeping recent turns intact.
    private func compactHistoryIfNeeded() async {
        let limit = max(configuration.historyLimit, 2)
        guard messages.count > limit else { return }
        let keep = max(2, limit / 2)
        let cut = messages.count - keep
        guard cut > 0 else { return }
        let dropped = Array(messages.prefix(cut))
        messages.removeFirst(cut)
        while let first = messages.first, first.role == .tool {
            messages.removeFirst()
        }
        // Persian/Finglish requests only send the current turn, so neither an
        // LLM summary nor a deterministic transcript excerpt is added: old
        // turns (and old model mistakes) would bias or leak into the reply.
        let lastUser = messages.last(where: { $0.role == .user })?.content ?? ""
        if LanguageDetector.detect(lastUser) == .english {
            if let summary = await summarize(dropped) {
                conversationSummary = summary
            } else if conversationSummary.isEmpty {
                conversationSummary = Self.deterministicSummary(dropped)
            }
        }
    }

    private func summarize(_ dropped: [ChatMessage]) async -> String? {
        var lines: [String] = []
        if !conversationSummary.isEmpty {
            lines.append("Earlier summary: \(conversationSummary)")
        }
        for message in dropped {
            switch message.role {
            case .user:
                lines.append("User: \(message.content)")
            case .assistant:
                let content = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty { lines.append("Steve: \(content)") }
            case .tool, .system:
                break
            }
        }
        guard !lines.isEmpty else { return nil }
        let transcript = lines.joined(separator: "\n")
        let request = LLMRequest(
            messages: [.user("Conversation so far:\n\(transcript)\n\nWrite a short summary now.")],
            systemPrompt: "You summarize conversations for a voice assistant. Keep names, preferences, decisions, and open tasks. Return only one to three short plain sentences with no markdown, lists, or links.",
            tools: [],
            temperature: 0.2,
            maxTokens: 160
        )
        var text = ""
        do {
            for try await event in await router.stream(request) {
                switch event {
                case .token(let token):
                    text += token
                case .completed(let completed):
                    if text.isEmpty { text = completed }
                case .toolCall, .usage:
                    break
                }
            }
        } catch {
            return nil
        }
        let cleaned = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(600))
    }

    private static func deterministicSummary(_ dropped: [ChatMessage]) -> String {
        let lines = dropped.compactMap { message -> String? in
            let content = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty, message.role == .user || message.role == .assistant else { return nil }
            return String(content.prefix(160))
        }
        guard !lines.isEmpty else { return "" }
        return "Earlier: " + lines.suffix(4).joined(separator: " / ")
    }

    private func trimHistory() {
        let limit = max(configuration.historyLimit, 2)
        if messages.count > limit {
            messages = Array(messages.suffix(limit))
        }
        // Never start the kept history with a dangling tool result.
        while let first = messages.first, first.role == .tool {
            messages.removeFirst()
        }
    }
}
