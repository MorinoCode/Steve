import Foundation
import Testing
import SteveCore
import SteveTools
@testable import SteveAI

private actor MissionProviderState {
    var requests: [LLMRequest] = []
    var scripts: [[LLMStreamEvent]]
    init(scripts: [[LLMStreamEvent]]) { self.scripts = scripts }
    func record(_ request: LLMRequest) { requests.append(request) }
    func next() -> [LLMStreamEvent] {
        guard !scripts.isEmpty else { return [] }
        return scripts.count == 1 ? scripts[0] : scripts.removeFirst()
    }
    func recorded() -> [LLMRequest] { requests }
}

private struct MissionProvider: LLMProvider {
    let id = "mission-mock"
    let displayName = "Mission Mock"
    let tier: AITier = .mlxLocal
    let state: MissionProviderState
    init(scripts: [[LLMStreamEvent]] = [[]]) { state = MissionProviderState(scripts: scripts) }
    func availability() async -> ProviderAvailability { .available }
    func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await state.record(request)
                for event in await state.next() { continuation.yield(event) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private actor MissionRecorder {
    var calls: [ToolCall] = []
    func record(_ call: ToolCall) { calls.append(call) }
    func all() -> [ToolCall] { calls }
}

private struct MissionTool: SteveTool {
    let id: String
    let name: String
    let description = "Mission test tool"
    let recorder: MissionRecorder
    var parametersSchema: ToolJSONSchema { .object(properties: [:], required: []) }
    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        await recorder.record(ToolCall(name: name, arguments: arguments))
        return .success("ok: \(name)")
    }
}

private func missionCollect(_ stream: AsyncStream<ConversationEvent>) async -> [ConversationEvent] {
    var events: [ConversationEvent] = []
    for await event in stream { events.append(event) }
    return events
}

@Suite("Mission integration: proactive, coach, games, routines, vision, memory")
struct MissionIntegrationTests {
    @Test("Direct parser recognizes proactive, coach, games, and routine commands")
    func parserIntents() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DirectCommandParser.parse("morning briefing", now: now) == .morningBriefing(period: "morning"))
        #expect(DirectCommandParser.parse("گزارش شب", now: now) == .morningBriefing(period: "evening"))
        #expect(DirectCommandParser.parse("briefing sobh", now: now) == .morningBriefing(period: "morning"))
        #expect(DirectCommandParser.parse("follow up on call the dentist tomorrow", now: now) == .addFollowUp(text: "call the dentist", due: "tomorrow"))
        #expect(DirectCommandParser.parse("list follow-ups", now: now) == .listFollowUps)
        #expect(DirectCommandParser.parse("mark follow-up dentist done", now: now) == .completeFollowUp(query: "dentist"))
        #expect(DirectCommandParser.parse("delete follow-up dentist", now: now) == .deleteFollowUp(query: "dentist"))
        #expect(DirectCommandParser.parse("practice English", now: now) == .startEnglishPractice(level: nil))
        #expect(DirectCommandParser.parse("check my English: I goes to school", now: now) == .checkEnglish(text: "I goes to school"))
        #expect(DirectCommandParser.parse("English tip", now: now) == .englishTip)
        #expect(DirectCommandParser.parse("my English progress", now: now) == .englishProgress)
        #expect(DirectCommandParser.parse("rock paper scissors, I choose paper", now: now) == .rockPaperScissors(choice: "paper"))
        #expect(DirectCommandParser.parse("play word game", now: now) == .startWordGuess)
        #expect(DirectCommandParser.parse("guess letter a", now: now) == .guessWord("a"))
        #expect(DirectCommandParser.parse("play trivia", now: now) == .playTrivia)
        #expect(DirectCommandParser.parse("answer 2", now: now) == .answerTrivia("2"))
        #expect(DirectCommandParser.parse("game score", now: now) == .gameScore)
        #expect(DirectCommandParser.parse("create routine morning: open Mail, then set a timer for 5 minutes", now: now) == .createRoutine(name: "morning", steps: ["open Mail", "set a timer for 5 minutes"]))
        #expect(DirectCommandParser.parse("run routine morning", now: now) == .runRoutine(name: "morning"))
        #expect(DirectCommandParser.parse("list routines", now: now) == .listRoutines)
        #expect(DirectCommandParser.parse("delete routine morning", now: now) == .deleteRoutine(name: "morning"))
        // Prompt strings produced by the Siri and Shortcuts intents must parse directly.
        #expect(DirectCommandParser.parse("give me a briefing", now: now) == .morningBriefing(period: nil))
        #expect(DirectCommandParser.parse("remember that I prefer green tea", now: now) == .rememberFact("I prefer green tea"))
        let reminder = DirectCommandParser.parse("remind me to call mom tomorrow at 9 am", now: now)
        if case .createReminder(let title, let start, _) = reminder {
            #expect(title == "call mom")
            #expect(start != nil)
        } else {
            Issue.record("Siri reminder prompt did not parse as a reminder: \(String(describing: reminder))")
        }
        #expect(DirectCommandParser.parse("remind me to drink water", now: now) == .createReminder(title: "drink water", start: nil, notes: nil))
    }

    @Test("Routine create, list, run, and delete work without the model")
    func routineExecution() async throws {
        let provider = MissionProvider()
        let recorder = MissionRecorder()
        let registry = ToolRegistry(tools: [
            MissionTool(id: "notes_tasks", name: "notes_tasks", recorder: recorder),
            MissionTool(id: "timer", name: "timer", recorder: recorder),
        ])
        let store = RoutineStore(inMemory: true)
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            routineStore: store,
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
        let created = await missionCollect(await manager.send("create routine morning: add task stretch, then set a timer for 5 minutes"))
        guard case .completed(let createdReply)? = created.last else {
            Issue.record("Expected routine creation reply")
            return
        }
        #expect(createdReply.content.contains("morning"))
        #expect(store.loadRoutines().count == 1)

        let listed = await missionCollect(await manager.send("list routines"))
        guard case .completed(let listReply)? = listed.last else {
            Issue.record("Expected routine list reply")
            return
        }
        #expect(listReply.content.contains("morning"))

        let ran = await missionCollect(await manager.send("run routine morning"))
        guard case .completed(let runReply)? = ran.last else {
            Issue.record("Expected routine run reply")
            return
        }
        #expect(runReply.content.contains("2 of 2"))
        let calls = await recorder.all()
        #expect(calls.contains { $0.name == "notes_tasks" && $0.arguments.optionalString("action") == "add_task" })
        #expect(calls.contains { $0.name == "timer" && $0.arguments.optionalString("action") == "set_timer" })

        let deleted = await missionCollect(await manager.send("delete routine morning"))
        guard case .completed(let deleteReply)? = deleted.last else {
            Issue.record("Expected routine delete reply")
            return
        }
        #expect(deleteReply.content.contains("morning"))
        #expect(store.loadRoutines().isEmpty)
        #expect(await provider.state.recorded().isEmpty)
    }

    @Test("Proactive, coach, and game direct commands dispatch to their tools")
    func toolDispatch() async throws {
        let provider = MissionProvider()
        let recorder = MissionRecorder()
        let registry = ToolRegistry(tools: [
            MissionTool(id: "proactive", name: "proactive", recorder: recorder),
            MissionTool(id: "language_coach", name: "language_coach", recorder: recorder),
            MissionTool(id: "games", name: "games", recorder: recorder),
        ])
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: registry)
        _ = await missionCollect(await manager.send("morning briefing"))
        _ = await missionCollect(await manager.send("follow up on dentist tomorrow"))
        _ = await missionCollect(await manager.send("practice English"))
        _ = await missionCollect(await manager.send("check my English: I goes to school"))
        _ = await missionCollect(await manager.send("rock paper scissors, I choose paper"))
        _ = await missionCollect(await manager.send("answer 2"))
        let calls = await recorder.all()
        #expect(calls.contains { $0.name == "proactive" && $0.arguments.optionalString("action") == "briefing" && $0.arguments.optionalString("period") == "morning" })
        #expect(calls.contains { $0.name == "proactive" && $0.arguments.optionalString("action") == "add_followup" && $0.arguments.optionalString("text") == "dentist" })
        #expect(calls.contains { $0.name == "language_coach" && $0.arguments.optionalString("action") == "start" })
        #expect(calls.contains { $0.name == "language_coach" && $0.arguments.optionalString("action") == "check" && $0.arguments.optionalString("text") == "I goes to school" })
        #expect(calls.contains { $0.name == "games" && $0.arguments.optionalString("action") == "rock_paper_scissors" && $0.arguments.optionalString("choice") == "paper" })
        #expect(calls.contains { $0.name == "games" && $0.arguments.optionalString("action") == "trivia" && $0.arguments.optionalString("answer") == "2" })
        #expect(await provider.state.recorded().isEmpty)
    }

    @Test("Vision requests use local OCR text and fall back to the local reply")
    func visionFallback() async throws {
        let provider = MissionProvider(scripts: [[.token("This is a receipt for 12 dollars."), .completed(text: "This is a receipt for 12 dollars.")]])
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: ToolRegistry())
        let analysis = VisionAnalysis(
            recognizedText: "TOTAL 12.00 USD",
            textLines: ["TOTAL 12.00 USD"],
            labels: [VisionLabel(identifier: "receipt", confidence: 0.9)],
            pixelWidth: 800,
            pixelHeight: 600,
            detectedLanguage: "en",
            summary: "Readable text: TOTAL 12.00 USD"
        )
        let context = VisionRequestContext(
            analysis: analysis,
            mode: .explain,
            localReply: "I can read this text: TOTAL 12.00 USD",
            preferredLanguage: .english
        )
        let events = await missionCollect(await manager.send("Explain this image", vision: context))
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected vision reply")
            return
        }
        #expect(reply.content.contains("receipt"))
        let request = try #require(await provider.state.recorded().last)
        #expect(request.messages.last?.content.contains("TOTAL 12.00 USD") == true)
        #expect(request.systemPrompt.contains("on-device text and labels"))
        #expect(request.tools.isEmpty)
    }

    @Test("Relevant past conversation summaries are injected into prompts")
    func relevantMemoryPrompt() async throws {
        let provider = MissionProvider(scripts: [[.token("Your dentist is at 4."), .completed(text: "Your dentist is at 4.")]])
        let memory = MemoryStore(inMemory: true)
        memory.upsertConversationSummary(
            ConversationSummary(
                id: UUID(),
                title: "Dentist visit",
                summary: "We planned a dentist appointment for Monday at 4.",
                highlights: ["dentist Monday 4"],
                messageCount: 4,
                createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            notify: false
        )
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            memoryStore: memory
        )
        _ = await missionCollect(await manager.send("When is my dentist appointment?"))
        let request = try #require(await provider.state.recorded().last)
        #expect(request.systemPrompt.contains("Dentist visit"))
        #expect(request.systemPrompt.contains("Relevant saved memory"))
    }
}
