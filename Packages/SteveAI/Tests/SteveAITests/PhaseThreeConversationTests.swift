import Foundation
import Testing
import SteveCore
import SteveTools
@testable import SteveAI

// MARK: - Test doubles

private actor P3ProviderState {
    var requests: [LLMRequest] = []
    var scripts: [[LLMStreamEvent]]
    let availabilityValue: ProviderAvailability

    init(availability: ProviderAvailability, scripts: [[LLMStreamEvent]]) {
        self.availabilityValue = availability
        self.scripts = scripts
    }

    func record(_ request: LLMRequest) { requests.append(request) }

    func nextScript() -> [LLMStreamEvent] {
        guard !scripts.isEmpty else { return [] }
        return scripts.count == 1 ? scripts[0] : scripts.removeFirst()
    }

    func recordedRequests() -> [LLMRequest] { requests }
}

private struct P3Provider: LLMProvider {
    let id: String
    let displayName: String
    let tier: AITier
    let state: P3ProviderState

    init(
        id: String,
        tier: AITier,
        availability: ProviderAvailability = .available,
        scripts: [[LLMStreamEvent]] = [[]]
    ) {
        self.id = id
        self.displayName = id
        self.tier = tier
        self.state = P3ProviderState(availability: availability, scripts: scripts)
    }

    func availability() async -> ProviderAvailability { state.availabilityValue }

    func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await state.record(request)
                guard state.availabilityValue.isAvailable else {
                    continuation.finish(throwing: LLMProviderError.unavailable("Mock unavailable"))
                    return
                }
                let script = await state.nextScript()
                for event in script {
                    continuation.yield(event)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private actor P3Recorder {
    private var calls: [ToolCall] = []
    func record(_ call: ToolCall) { calls.append(call) }
    func recorded() -> [ToolCall] { calls }
}

private struct P3FakeTool: SteveTool {
    let id: String
    let name: String
    let description: String
    let recorder: P3Recorder
    var parametersSchema: ToolJSONSchema { .object(properties: [:], required: []) }

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        await recorder.record(ToolCall(name: name, arguments: arguments))
        switch name {
        case "memory":
            let action = arguments.optionalString("action") ?? ""
            switch action {
            case "remember":
                let text = arguments.optionalString("text") ?? ""
                let fact: String
                if text.contains("چای") {
                    fact = "The user wants Steve to remember: \(text)."
                } else if text.lowercased().contains("tea") {
                    fact = "The user likes tea."
                } else {
                    fact = "The user wants Steve to remember: \(text)."
                }
                return .success("Saved memory: \(fact)", metadata: [
                    "fact": fact,
                    "inserted": "true",
                    "count": "1",
                ])
            case "recall":
                let query = arguments.optionalString("query") ?? ""
                if query == "zebra" || query.contains("پیتزا") {
                    return .success("I couldn't find anything about '\(query)' in memory.", metadata: [
                        "count": "0",
                        "items": "",
                        "query": query,
                        "facts": "0",
                        "conversations": "0",
                    ])
                }
                if query.isEmpty {
                    return .success("Saved memories:\n• The user likes tea.", metadata: [
                        "count": "1",
                        "items": "The user likes tea.",
                        "facts": "1",
                        "conversations": "0",
                    ])
                }
                return .success("From memory:\n• The user likes tea.", metadata: [
                    "count": "1",
                    "items": "The user likes tea.",
                    "query": query,
                    "facts": "1",
                    "conversations": "0",
                ])
            case "list_conversations":
                return .success("Past conversations:\n• Trip to Rome: We planned a trip to Rome.", metadata: [
                    "count": "1",
                    "items": "Trip to Rome: We planned a trip to Rome.",
                ])
            case "forget":
                return .success("Forgot memory: The user likes tea.", metadata: [
                    "removed": "The user likes tea.",
                    "count": "0",
                ])
            default:
                return .success("Done.")
            }
        case "conversation_prefs":
            let action = arguments.optionalString("action") ?? ""
            switch action {
            case "set_reply_length":
                let length = arguments.optionalString("length") ?? "normal"
                let content: String
                switch length {
                case "short": content = "Okay, I'll keep replies short from now on."
                case "detailed": content = "Okay, I'll explain more and give you more detail from now on."
                default: content = "Okay, I'll answer normally again."
                }
                return .success(content, metadata: ["length": length, "replyLength": length])
            case "set_continuous_listening":
                let enabled = arguments.optionalBool("enabled") ?? false
                return .success(
                    enabled ? "Continuous conversation is on." : "Continuous conversation is off.",
                    metadata: [
                        "enabled": enabled ? "true" : "false",
                        "continueConversation": enabled ? "true" : "false",
                    ]
                )
            case "get_settings":
                return .success("Reply length: normal. Continuous conversation: on.", metadata: [
                    "replyLength": "normal",
                    "continueConversation": "true",
                ])
            default:
                return .success("Done.")
            }
        default:
            return .success("Done.")
        }
    }
}

private func p3Date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return Calendar.current.date(from: components) ?? Date(timeIntervalSince1970: 0)
}

private func p3Collect(_ stream: AsyncStream<ConversationEvent>) async -> [ConversationEvent] {
    var events: [ConversationEvent] = []
    for await event in stream {
        events.append(event)
    }
    return events
}

// MARK: - Tests

@Suite("Phase 3 conversation memory and preferences")
struct PhaseThreeConversationTests {
    @Test("Direct parser handles memory, past conversation, and reply length commands")
    func phaseThreeIntents() {
        let now = p3Date(2026, 12, 17, 10, 0)

        // Remember facts
        #expect(DirectCommandParser.parse("remember that I prefer tea", now: now) == .rememberFact("I prefer tea"))
        #expect(DirectCommandParser.parse("remember I like green tea", now: now) == .rememberFact("I like green tea"))
        #expect(DirectCommandParser.parse("یادت باشه که چای دوست دارم", now: now) == .rememberFact("چای دوست دارم"))
        #expect(DirectCommandParser.parse("yadet bashe ke ghahve doost daram", now: now) == .rememberFact("ghahve doost daram"))

        // Recall memory
        #expect(DirectCommandParser.parse("remember when I said I like tea", now: now) == .recallMemory(query: "I like tea"))
        #expect(DirectCommandParser.parse("do you remember when I said I like tea", now: now) == .recallMemory(query: "I like tea"))
        #expect(DirectCommandParser.parse("what did I say about tea", now: now) == .recallMemory(query: "tea"))
        #expect(DirectCommandParser.parse("what did I tell you about my trip", now: now) == .recallMemory(query: "my trip"))
        #expect(DirectCommandParser.parse("what do you remember about me", now: now) == .recallMemory(query: nil))
        #expect(DirectCommandParser.parse("what do you remember about tea", now: now) == .recallMemory(query: "tea"))
        #expect(DirectCommandParser.parse("what do you remember", now: now) == .recallMemory(query: nil))
        #expect(DirectCommandParser.parse("show memory", now: now) == .recallMemory(query: nil))
        #expect(DirectCommandParser.parse("یادت هست گفتم چای دوست دارم", now: now) == .recallMemory(query: "چای دوست دارم"))
        #expect(DirectCommandParser.parse("یادت هست که گفتم چای دوست دارم", now: now) == .recallMemory(query: "چای دوست دارم"))
        #expect(DirectCommandParser.parse("چی از من یادت هست", now: now) == .recallMemory(query: nil))
        #expect(DirectCommandParser.parse("درباره سفرم چی یادت هست", now: now) == .recallMemory(query: "سفرم"))
        #expect(DirectCommandParser.parse("chi darbareye safaram yadet hast", now: now) == .recallMemory(query: "safaram"))
        #expect(DirectCommandParser.parse("yadet hast goftam chay doost daram", now: now) == .recallMemory(query: "chay doost daram"))
        #expect(DirectCommandParser.parse("chi az man yadet hast", now: now) == .recallMemory(query: nil))

        // Past conversation summaries
        #expect(DirectCommandParser.parse("summarize my past conversations", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("summarize previous conversations", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("what did we talk about last time", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("past conversation summaries", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("خلاصه مکالمه‌های قبلی رو بگو", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("مکالمه‌های قبلی رو خلاصه کن", now: now) == .summarizeConversations)
        #expect(DirectCommandParser.parse("kholase mokaleme haye ghabli", now: now) == .summarizeConversations)

        // Forget facts
        #expect(DirectCommandParser.parse("forget that I like tea", now: now) == .forgetFact("I like tea"))
        #expect(DirectCommandParser.parse("فراموش کن که چای دوست دارم", now: now) == .forgetFact("چای دوست دارم"))
        #expect(DirectCommandParser.parse("faramush kon ke ghahve doost daram", now: now) == .forgetFact("ghahve doost daram"))
        #expect(DirectCommandParser.parse("forget it", now: now) == nil)

        // Reply length
        #expect(DirectCommandParser.parse("keep it short", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("be brief", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("short answers please", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("explain more", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("give me more detail", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("answer in detail", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("more details", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("normal replies", now: now) == .setReplyLength(.normal))
        #expect(DirectCommandParser.parse("کوتاه‌تر جواب بده", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("خلاصه‌تر بگو", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("بیشتر توضیح بده", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("کامل‌تر توضیح بده", now: now) == .setReplyLength(.detailed))
        #expect(DirectCommandParser.parse("جواب‌های معمولی بده", now: now) == .setReplyLength(.normal))
        #expect(DirectCommandParser.parse("kutah tar javab bede", now: now) == .setReplyLength(.short))
        #expect(DirectCommandParser.parse("bishtar tozih bede", now: now) == .setReplyLength(.detailed))

        // Continuous conversation
        #expect(DirectCommandParser.parse("keep listening after replies", now: now) == .setContinuousConversation(enabled: true))
        #expect(DirectCommandParser.parse("continuous conversation on", now: now) == .setContinuousConversation(enabled: true))
        #expect(DirectCommandParser.parse("turn off continuous conversation", now: now) == .setContinuousConversation(enabled: false))
        #expect(DirectCommandParser.parse("continuous listening off", now: now) == .setContinuousConversation(enabled: false))
        #expect(DirectCommandParser.parse("حالت مکالمه پیوسته رو روشن کن", now: now) == .setContinuousConversation(enabled: true))
        #expect(DirectCommandParser.parse("بعد از جواب گوش بده", now: now) == .setContinuousConversation(enabled: true))
        #expect(DirectCommandParser.parse("بعد از جواب گوش نده", now: now) == .setContinuousConversation(enabled: false))
        #expect(DirectCommandParser.parse("bad az javab goosh bede", now: now) == .setContinuousConversation(enabled: true))
        #expect(DirectCommandParser.parse("mokaleme peyvaste ro khamush kon", now: now) == .setContinuousConversation(enabled: false))

        // Not commands
        #expect(DirectCommandParser.parse("How do I remember things?", now: now) == nil)
        #expect(DirectCommandParser.parse("tell me more about cats", now: now) == nil)
    }

    @Test("Memory and preference direct commands bypass the model")
    func directExecution() async throws {
        let now = p3Date(2026, 12, 17, 10, 0)
        let provider = P3Provider(id: "mlx", tier: .mlxLocal)
        let recorder = P3Recorder()
        let registry = ToolRegistry(tools: [
            P3FakeTool(id: "memory", name: "memory", description: "Memory", recorder: recorder),
            P3FakeTool(id: "conversation_prefs", name: "conversation_prefs", description: "Prefs", recorder: recorder),
        ])
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            configuration: ConversationConfiguration(historyLimit: 100),
            now: { now }
        )

        let cases: [(String, String)] = [
            ("remember that I like tea", "Saved memory: The user likes tea."),
            ("what did I say about tea", "From memory:\n• The user likes tea."),
            ("summarize my past conversations", "Past conversations:\n• Trip to Rome: We planned a trip to Rome."),
            ("forget that I like tea", "Forgot memory: The user likes tea."),
            ("keep it short", "Okay, I'll keep replies short from now on."),
            ("explain more", "Okay, I'll explain more and give you more detail from now on."),
            ("normal replies", "Okay, I'll answer normally again."),
            ("turn off continuous conversation", "Continuous conversation is off."),
            ("keep listening", "Continuous conversation is on."),
        ]
        for (command, expected) in cases {
            let events = await p3Collect(await manager.send(command))
            guard case .completed(let reply)? = events.last else {
                Issue.record("Expected completed reply for '\(command)'")
                return
            }
            #expect(reply.content == expected)
        }

        #expect(await provider.state.recordedRequests().isEmpty)
        let calls = await recorder.recorded()
        #expect(calls.contains { $0.name == "memory" && $0.arguments.optionalString("action") == "remember" && $0.arguments.optionalString("text") == "I like tea" })
        #expect(calls.contains { $0.name == "memory" && $0.arguments.optionalString("action") == "recall" && $0.arguments.optionalString("query") == "tea" })
        #expect(calls.contains { $0.name == "memory" && $0.arguments.optionalString("action") == "list_conversations" })
        #expect(calls.contains { $0.name == "memory" && $0.arguments.optionalString("action") == "forget" && $0.arguments.optionalString("query") == "I like tea" })
        #expect(calls.contains { $0.name == "conversation_prefs" && $0.arguments.optionalString("action") == "set_reply_length" && $0.arguments.optionalString("length") == "short" })
        #expect(calls.contains { $0.name == "conversation_prefs" && $0.arguments.optionalString("action") == "set_reply_length" && $0.arguments.optionalString("length") == "detailed" })
        #expect(calls.contains { $0.name == "conversation_prefs" && $0.arguments.optionalString("action") == "set_reply_length" && $0.arguments.optionalString("length") == "normal" })
        #expect(calls.contains { $0.name == "conversation_prefs" && $0.arguments.optionalString("action") == "set_continuous_listening" && $0.arguments.optionalBool("enabled") == false })
        #expect(calls.contains { $0.name == "conversation_prefs" && $0.arguments.optionalString("action") == "set_continuous_listening" && $0.arguments.optionalBool("enabled") == true })
    }

    @Test("Persian and Finglish Phase 3 direct commands answer in Persian")
    func persianDirectCommands() async throws {
        let now = p3Date(2026, 12, 17, 10, 0)
        let provider = P3Provider(id: "mlx", tier: .mlxLocal)
        let recorder = P3Recorder()
        let registry = ToolRegistry(tools: [
            P3FakeTool(id: "memory", name: "memory", description: "Memory", recorder: recorder),
            P3FakeTool(id: "conversation_prefs", name: "conversation_prefs", description: "Prefs", recorder: recorder),
        ])
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            configuration: ConversationConfiguration(historyLimit: 100),
            now: { now }
        )

        let cases: [(String, String)] = [
            ("یادت باشه که چای دوست دارم", "باشه، یادم می‌مونه: «چای دوست دارم»"),
            ("چی از من یادت هست", "چیزهایی که یادمه:\nThe user likes tea."),
            ("یادت هست گفتم چای دوست دارم", "از حافظه:\nThe user likes tea."),
            ("درباره پیتزا چی یادت هست", "چیزی درباره «پیتزا» توی حافظه‌ام پیدا نکردم."),
            ("خلاصه مکالمه‌های قبلی رو بگو", "خلاصه مکالمه‌های قبلی:\nTrip to Rome: We planned a trip to Rome."),
            ("فراموش کن که چای دوست دارم", "باشه، «چای دوست دارم» رو از حافظه‌ام پاک کردم."),
            ("کوتاه‌تر جواب بده", "باشه، از این به بعد کوتاه‌تر جواب می‌دم."),
            ("بیشتر توضیح بده", "باشه، از این به بعد کامل‌تر توضیح می‌دم."),
            ("بعد از جواب گوش نده", "باشه، دیگه بعد از جواب خودم گوش نمی‌دم."),
            ("حالت مکالمه پیوسته رو روشن کن", "باشه، بعد از جواب گوش می‌دم تا وقتی ساکت بمونی."),
        ]
        for (command, expected) in cases {
            let events = await p3Collect(await manager.send(command))
            guard case .completed(let reply)? = events.last else {
                Issue.record("Expected completed Persian reply for '\(command)'")
                return
            }
            #expect(reply.content == expected)
        }
        #expect(await provider.state.recordedRequests().isEmpty)

        let duplicate = PersianFallbackReplies.directReply(
            for: .rememberFact("چای دوست دارم"),
            output: .success(
                "That's already in memory: The user wants Steve to remember: چای دوست دارم.",
                metadata: ["fact": "The user wants Steve to remember: چای دوست دارم.", "inserted": "false"]
            )
        )
        #expect(duplicate == "این رو از قبل یادم بود: «چای دوست دارم»")
        let emptyRecall = PersianFallbackReplies.directReply(
            for: .recallMemory(query: nil),
            output: .success("Empty", metadata: ["count": "0", "items": ""])
        )
        #expect(emptyRecall == "چیزی توی حافظه‌ام ندارم.")
        let noSummaries = PersianFallbackReplies.directReply(
            for: .summarizeConversations,
            output: .success("No past conversation summaries yet.", metadata: ["count": "0", "items": ""])
        )
        #expect(noSummaries == "هنوز خلاصه مکالمه‌ای ندارم.")
        let failed = PersianFallbackReplies.directReply(
            for: .setReplyLength(.short),
            output: .failure("Nope")
        )
        #expect(failed.contains("نتونستم"))
    }

    @Test("Reply length changes prompts and token limits for English and Persian")
    func replyLengthBehavior() async throws {
        let provider = P3Provider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [
                [.token("Short answer."), .completed(text: "Short answer.")],
                [.token("Detailed answer."), .completed(text: "Detailed answer.")],
                [.token("Normal answer."), .completed(text: "Normal answer.")],
                [.token("مریخ سیاره سرخ است."), .completed(text: "مریخ سیاره سرخ است.")],
            ]
        )
        let store = AssistantPreferencesStore(inMemory: true)
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            configuration: ConversationConfiguration(replyLength: .normal),
            preferencesStore: store,
            now: { p3Date(2026, 12, 17, 10, 0) }
        )

        store.saveReplyLength(.short)
        _ = await p3Collect(await manager.send("Tell me about Mars."))
        var requests = await provider.state.recordedRequests()
        let shortRequest = try #require(requests.last)
        #expect(shortRequest.systemPrompt.contains("SHORT"))
        #expect(shortRequest.maxTokens == 140)
        #expect(!shortRequest.systemPrompt.contains("DETAILED"))

        store.saveReplyLength(.detailed)
        _ = await p3Collect(await manager.send("Tell me about Mars again."))
        requests = await provider.state.recordedRequests()
        let detailedRequest = try #require(requests.last)
        #expect(detailedRequest.systemPrompt.contains("DETAILED"))
        #expect(detailedRequest.maxTokens == 480)
        #expect(!detailedRequest.systemPrompt.contains("SHORT"))

        store.saveReplyLength(.normal)
        _ = await p3Collect(await manager.send("One more time."))
        requests = await provider.state.recordedRequests()
        let normalRequest = try #require(requests.last)
        #expect(!normalRequest.systemPrompt.contains("Reply length is set"))
        #expect(normalRequest.maxTokens == nil)

        store.saveReplyLength(.short)
        _ = await p3Collect(await manager.send("درباره مریخ توضیح بده"))
        requests = await provider.state.recordedRequests()
        let persianRequest = try #require(requests.last)
        #expect(persianRequest.systemPrompt.contains("خیلی کوتاه"))
        #expect(persianRequest.maxTokens == 110)
    }

    @Test("Reply length configuration works without a preferences store")
    func replyLengthFromConfiguration() async throws {
        let provider = P3Provider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("Full answer."), .completed(text: "Full answer.")]]
        )
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            configuration: ConversationConfiguration(replyLength: .detailed),
            now: { p3Date(2026, 12, 17, 10, 0) }
        )
        _ = await p3Collect(await manager.send("Tell me about Mars."))
        let request = try #require(await provider.state.recordedRequests().last)
        #expect(request.systemPrompt.contains("DETAILED"))
        #expect(request.maxTokens == 480)
    }

    @Test("Memory extraction ignores recall phrases and normalizes remember facts")
    func memoryExtraction() {
        #expect(MemoryExtractor.extract(from: "remember when I said I like tea") == [])
        #expect(MemoryExtractor.extract(from: "Do you remember when I said I like tea?") == [])
        #expect(MemoryExtractor.extract(from: "یادت هست گفتم چای دوست دارم") == [])
        #expect(MemoryExtractor.extract(from: "چی از من یادت هست") == [])
        #expect(MemoryExtractor.normalizedMemoryText("I like tea") == "The user likes tea.")
        #expect(MemoryExtractor.normalizedMemoryText("remember that I prefer dark mode") == "The user prefers dark mode.")
        #expect(MemoryExtractor.normalizedMemoryText("چای دوست دارم") == "The user wants Steve to remember: چای دوست دارم.")
        #expect(MemoryExtractor.normalizedMemoryText("The user likes tea.") == "The user likes tea.")
        #expect(MemoryExtractor.normalizedMemoryText("   ") == nil)
    }

    @Test("Tool selector picks memory and conversation preference tools")
    func phaseThreeToolSelection() {
        let tools = [
            ToolDescriptor(id: "memory", name: "memory", description: "Memory", parameters: .object()),
            ToolDescriptor(id: "conversation_prefs", name: "conversation_prefs", description: "Prefs", parameters: .object()),
        ]
        #expect(ToolSelector.select(from: tools, for: "Remember that I prefer tea").map(\.name) == ["memory"])
        #expect(ToolSelector.select(from: tools, for: "What did we talk about last time?").map(\.name) == ["memory"])
        #expect(ToolSelector.select(from: tools, for: "Summarize my past conversations").map(\.name) == ["memory"])
        #expect(ToolSelector.select(from: tools, for: "Keep it short").map(\.name) == ["conversation_prefs"])
        #expect(ToolSelector.select(from: tools, for: "Explain more").map(\.name) == ["conversation_prefs"])
        #expect(ToolSelector.select(from: tools, for: "Keep listening after replies").map(\.name) == ["conversation_prefs"])
        #expect(ToolSelector.select(from: tools, for: "کوتاه‌تر جواب بده").map(\.name) == ["conversation_prefs"])
        #expect(ToolSelector.select(from: tools, for: "یادت باشه که چای دوست دارم").map(\.name) == ["memory"])
        #expect(ToolSelector.select(from: tools, for: "خلاصه مکالمه‌های قبلی رو بگو").map(\.name) == ["memory"])
    }
}
