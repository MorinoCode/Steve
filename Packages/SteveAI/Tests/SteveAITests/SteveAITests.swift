import Foundation
import Network
import Testing
import SteveCore
import SteveTools
@testable import SteveAI

// MARK: - Test doubles

private actor MockProviderState {
    var requests: [LLMRequest] = []
    var scripts: [[LLMStreamEvent]]
    let availabilityValue: ProviderAvailability
    let failing: Bool
    let failAfterFirstToken: Bool
    let delayNanoseconds: UInt64

    init(
        availability: ProviderAvailability,
        scripts: [[LLMStreamEvent]],
        failing: Bool,
        failAfterFirstToken: Bool,
        delayNanoseconds: UInt64
    ) {
        self.availabilityValue = availability
        self.scripts = scripts
        self.failing = failing
        self.failAfterFirstToken = failAfterFirstToken
        self.delayNanoseconds = delayNanoseconds
    }

    func record(_ request: LLMRequest) {
        requests.append(request)
    }

    func nextScript() -> [LLMStreamEvent] {
        guard !scripts.isEmpty else { return [] }
        return scripts.count == 1 ? scripts[0] : scripts.removeFirst()
    }

    func recordedRequests() -> [LLMRequest] { requests }
}

private struct MockLLMProvider: LLMProvider {
    let id: String
    let displayName: String
    let tier: AITier
    let state: MockProviderState

    init(
        id: String,
        tier: AITier,
        availability: ProviderAvailability = .available,
        scripts: [[LLMStreamEvent]] = [[]],
        failing: Bool = false,
        failAfterFirstToken: Bool = false,
        delayNanoseconds: UInt64 = 0
    ) {
        self.id = id
        self.displayName = id
        self.tier = tier
        self.state = MockProviderState(
            availability: availability,
            scripts: scripts,
            failing: failing,
            failAfterFirstToken: failAfterFirstToken,
            delayNanoseconds: delayNanoseconds
        )
    }

    func availability() async -> ProviderAvailability {
        state.availabilityValue
    }

    func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await state.record(request)
                if state.failing {
                    continuation.finish(throwing: LLMProviderError.underlying("Mock provider failure"))
                    return
                }
                let script = await state.nextScript()
                var emittedToken = false
                for event in script {
                    if case .token = event { emittedToken = true }
                    continuation.yield(event)
                    let delay = state.delayNanoseconds
                    if delay > 0 { try? await Task.sleep(for: .nanoseconds(delay)) }
                    if state.failAfterFirstToken, emittedToken {
                        continuation.finish(throwing: LLMProviderError.underlying("Mock mid-stream failure"))
                        return
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private actor OpenToolRecorder {
    private var apps: [String] = []

    func record(_ app: String) {
        apps.append(app)
    }

    func recorded() -> [String] {
        apps
    }
}

private struct FakeOpenTool: SteveTool {
    let id = "app_launcher"
    let name = "open_app"
    let description = "Opens an app."
    var parametersSchema: ToolJSONSchema {
        .object(properties: ["app": .string("App")], required: ["app"])
    }
    let recorder: OpenToolRecorder

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let app = try arguments.requiredString("app")
        await recorder.record(app)
        return .success("Opened \(app).")
    }
}

private struct EchoTool: SteveTool {
    let id = "echo"
    let name = "echo"
    let description = "Echoes text."
    var parametersSchema: ToolJSONSchema {
        .object(properties: ["text": .string("Text")], required: ["text"])
    }

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let text = try arguments.requiredString("text")
        return .success("echo: \(text)")
    }
}

private func collect(_ stream: AsyncStream<ConversationEvent>) async -> [ConversationEvent] {
    var events: [ConversationEvent] = []
    for await event in stream {
        events.append(event)
    }
    return events
}

private func collect(_ stream: AsyncThrowingStream<LLMStreamEvent, Error>) async throws -> [LLMStreamEvent] {
    var events: [LLMStreamEvent] = []
    for try await event in stream {
        events.append(event)
    }
    return events
}

private let baseRequest = LLMRequest(messages: [.user("Hello")], systemPrompt: "Be helpful.")

// MARK: - Router

@Suite("AIRouter")
struct AIRouterTests {
    @Test("On-device tiers win over cloud and cloud is never called in On-Device Only mode")
    func onDeviceOnlyOrder() async throws {
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("A"), .completed(text: "A")]])
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, scripts: [[.token("M"), .completed(text: "M")]])
        let cloud = MockLLMProvider(id: "cloud", tier: .cloudOpenAI, scripts: [[.token("C"), .completed(text: "C")]])
        let router = AIRouter(providers: [cloud, mlx, apple], settings: .default)

        let events = try await collect(await router.stream(baseRequest))
        #expect(events.contains(.token("A")))
        #expect(await apple.state.recordedRequests().count == 1)
        #expect(await mlx.state.recordedRequests().isEmpty)
        #expect(await cloud.state.recordedRequests().isEmpty)

        let statuses = await router.statuses()
        #expect(statuses.map(\.tier) == [.appleFoundationModels, .mlxLocal, .cloudOpenAI])
        #expect(statuses.last?.availability.isAvailable == false)
    }

    @Test("Router falls from Apple to MLX when Apple is unavailable")
    func appleUnavailable() async throws {
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, availability: .unavailable(reason: "Not eligible"))
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, scripts: [[.token("M"), .completed(text: "M")]])
        let router = AIRouter(providers: [apple, mlx])

        let events = try await collect(await router.stream(baseRequest))
        #expect(events.contains(.token("M")))
        #expect(await apple.state.recordedRequests().isEmpty)
        #expect(await mlx.state.recordedRequests().count == 1)
    }

    @Test("Cloud is used only when hybrid mode and cloud fallback are both enabled")
    func cloudRequiresOptIn() async throws {
        let unavailable = ProviderAvailability.unavailable(reason: "no local model")
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, availability: unavailable)
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, availability: unavailable)
        let cloud = MockLLMProvider(id: "cloud", tier: .cloudOpenAI, scripts: [[.token("C"), .completed(text: "C")]])

        let onDeviceRouter = AIRouter(providers: [apple, mlx, cloud], settings: .default)
        await #expect(throws: AIRouterError.self) {
            _ = try await collect(await onDeviceRouter.stream(baseRequest))
        }
        #expect(await cloud.state.recordedRequests().isEmpty)

        var settings = AISettings.default
        settings.mode = .hybrid
        settings.openAI.isEnabled = true
        let hybridRouter = AIRouter(providers: [apple, mlx, cloud], settings: settings)
        let events = try await collect(await hybridRouter.stream(baseRequest))
        #expect(events.contains(.token("C")))
        #expect(await cloud.state.recordedRequests().count == 1)
    }

    @Test("Falls back to the next tier when a provider fails before the first token")
    func fallbackOnEarlyFailure() async throws {
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, failing: true)
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, scripts: [[.token("M"), .completed(text: "M")]])
        let router = AIRouter(providers: [apple, mlx])
        let events = try await collect(await router.stream(baseRequest))
        #expect(events.contains(.token("M")))
        #expect(await apple.state.recordedRequests().count == 1)
        #expect(await mlx.state.recordedRequests().count == 1)
    }

    @Test("Does not retry after tokens were already streamed")
    func noRetryAfterToken() async {
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("A")]], failAfterFirstToken: true)
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, scripts: [[.token("M"), .completed(text: "M")]])
        let router = AIRouter(providers: [apple, mlx])
        await #expect(throws: Error.self) {
            _ = try await collect(await router.stream(baseRequest))
        }
        #expect(await mlx.state.recordedRequests().isEmpty)
    }

    @Test("Overflow prompts prefer cloud only when it is enabled")
    func overflowRouting() async throws {
        let bigRequest = LLMRequest(
            messages: [.user(String(repeating: "word ", count: 4000))],
            systemPrompt: "Be helpful."
        )
        var settings = AISettings.default
        settings.mode = .hybrid
        settings.openAI.isEnabled = true

        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("A"), .completed(text: "A")]])
        let cloud = MockLLMProvider(id: "cloud", tier: .cloudOpenAI, scripts: [[.token("C"), .completed(text: "C")]])
        let hybridRouter = AIRouter(providers: [apple, cloud], settings: settings)
        let events = try await collect(await hybridRouter.stream(bigRequest))
        #expect(events.contains(.token("C")))

        let onDeviceApple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("A"), .completed(text: "A")]])
        let onDeviceCloud = MockLLMProvider(id: "cloud", tier: .cloudOpenAI, scripts: [[.token("C"), .completed(text: "C")]])
        let onDeviceRouter = AIRouter(providers: [onDeviceApple, onDeviceCloud], settings: .default)
        let onDeviceEvents = try await collect(await onDeviceRouter.stream(bigRequest))
        #expect(onDeviceEvents.contains(.token("A")))
        #expect(await onDeviceCloud.state.recordedRequests().isEmpty)
    }
}

// MARK: - Tool call parsing

@Suite("ToolCallParser and streaming filter")
struct ToolCallParsingTests {
    @Test("Tool instructions list every tool schema")
    func instructions() {
        let tools = [
            ToolDescriptor(
                id: "weather",
                name: "get_weather",
                description: "Get weather",
                parameters: .object(properties: ["city": .string("City")], required: [])
            ),
            ToolDescriptor(id: "time", name: "get_time", description: "Get time", parameters: .object())
        ]
        let text = ToolCallParser.toolInstructions(for: tools)
        #expect(text.contains("<tool_call>"))
        #expect(text.contains("get_weather"))
        #expect(text.contains("get_time"))
        #expect(text.contains("\"city\""))
        #expect(ToolCallParser.toolInstructions(for: []).isEmpty)
    }

    @Test("Extracts balanced JSON objects and ignores braces inside strings")
    func extractJSON() {
        let text = "prefix {\"a\": {\"b\": \"}\"}, \"c\": 1} suffix"
        #expect(ToolCallParser.extractJSONObject(from: text) == "{\"a\": {\"b\": \"}\"}, \"c\": 1}")
        #expect(ToolCallParser.extractJSONObject(from: "no json here") == nil)
    }

    @Test("Parses all supported tool call JSON shapes")
    func parseCallShapes() throws {
        let simple = try ToolCallParser.parseCall(from: "{\"name\": \"get_weather\", \"arguments\": {\"city\": \"Paris\"}}")
        #expect(simple.name == "get_weather")
        #expect(simple.arguments["city"]?.stringValue == "Paris")

        let alt = try ToolCallParser.parseCall(from: "{\"tool\": \"open_app\", \"parameters\": {\"app\": \"Mail\"}}")
        #expect(alt.name == "open_app")
        #expect(alt.arguments["app"]?.stringValue == "Mail")

        let openAI = try ToolCallParser.parseCall(from: "{\"function\": {\"name\": \"web_search\", \"arguments\": \"{\\\"query\\\": \\\"swift\\\"}\"}}")
        #expect(openAI.name == "web_search")
        #expect(openAI.arguments["query"]?.stringValue == "swift")

        let noArgs = try ToolCallParser.parseCall(from: "{\"name\": \"calendar\"}")
        #expect(noArgs.argumentsJSON == "{}")

        #expect(throws: ToolCallParserError.self) { _ = try ToolCallParser.parseCall(from: "not json") }
        #expect(throws: ToolCallParserError.self) { _ = try ToolCallParser.parseCall(from: "{\"arguments\": {}}") }
    }

    @Test("Extracts tool calls from a complete response")
    func extractFromText() {
        let text = "Checking now <tool_call>{\"name\": \"weather\", \"arguments\": {\"city\": \"Rome\"}}</tool_call> done"
        let result = ToolCallParser.extractToolCalls(from: text)
        #expect(result.calls.count == 1)
        #expect(result.calls.first?.name == "weather")
        #expect(result.visibleText == "Checking now  done")
    }

    @Test("Streaming filter hides tool blocks split across deltas")
    func streamingFilter() {
        var filter = StreamingToolCallFilter()
        let pieces = [
            "Hello ",
            "<tool",
            "_call>{\"name\": \"echo\", ",
            "\"arguments\": {\"text\": \"hi\"}}",
            "</tool_",
            "call> world",
        ]
        var visible = ""
        for piece in pieces {
            visible += filter.feed(piece)
        }
        let flushed = filter.flush()
        visible += flushed.visible
        #expect(visible == "Hello  world")
        #expect(filter.calls.count == 1)
        #expect(filter.calls.first?.name == "echo")
        #expect(filter.calls.first?.arguments["text"]?.stringValue == "hi")
        #expect(flushed.calls.count == 1)
    }

    @Test("Tool instructions include an open_app example when that tool is enabled")
    func instructionsExample() {
        let openTool = ToolDescriptor(
            id: "app_launcher",
            name: "open_app",
            description: "Opens apps",
            parameters: .object(properties: ["app": .string("App")], required: ["app"])
        )
        let text = ToolCallParser.toolInstructions(for: [openTool])
        #expect(text.contains("Example:"))
        #expect(text.contains("\"open_app\""))
    }

    @Test("Direct open commands are recognized in English, Persian, and Finglish")
    func directOpenCommands() {
        #expect(DirectCommandParser.openAppTarget(from: "Open Google Chrome") == "Google Chrome")
        #expect(DirectCommandParser.openAppTarget(from: "Hey Steve, open Chrome") == "Google Chrome")
        #expect(DirectCommandParser.openAppTarget(from: "please launch Safari for me") == "Safari")
        #expect(DirectCommandParser.openAppTarget(from: "open Safari app") == "Safari")
        #expect(DirectCommandParser.openAppTarget(from: "Chrome ro baz kon") == "Google Chrome")
        #expect(DirectCommandParser.openAppTarget(from: "baz kon chrome") == "Google Chrome")
        #expect(DirectCommandParser.openAppTarget(from: "کروم رو باز کن") == "Google Chrome")
        #expect(DirectCommandParser.openAppTarget(from: "لطفا تنظیمات رو باز کن") == "System Settings")
        #expect(DirectCommandParser.openAppTarget(from: "open https://example.com") == "https://example.com")
        #expect(DirectCommandParser.openAppTarget(from: "How do I open Chrome?") == nil)
        #expect(DirectCommandParser.openAppTarget(from: "Why won't Chrome open?") == nil)
        #expect(DirectCommandParser.openAppTarget(from: "tell me how to open Safari") == nil)
        #expect(DirectCommandParser.openAppTarget(from: "چطور کروم رو باز کنم؟") == nil)
        #expect(DirectCommandParser.openAppTarget(from: "سلام") == nil)
        #expect(DirectCommandParser.openAppTarget(from: "open it") == nil)
    }

    @Test("Streaming filter keeps plain angle brackets and handles multiple calls")
    func streamingFilterPlainText() {
        var filter = StreamingToolCallFilter()
        var visible = ""
        visible += filter.feed("a < b and c > d. ")
        visible += filter.feed("<tool_call>{\"name\": \"a\"}</tool_call>")
        visible += filter.feed(" mid <tool_call>{\"name\": \"b\"}</tool_call> end <")
        let flushed = filter.flush()
        visible += flushed.visible
        #expect(visible == "a < b and c > d.  mid  end <")
        #expect(filter.calls.map(\.name) == ["a", "b"])
    }
}

// MARK: - Providers

@Suite("Providers")
struct ProviderTests {
    @Test("TextDeltaTracker converts cumulative snapshots to deltas")
    func deltaTracker() {
        var tracker = TextDeltaTracker()
        #expect(tracker.delta(for: "Hel") == "Hel")
        #expect(tracker.delta(for: "Hello") == "lo")
        #expect(tracker.delta(for: "Hello") == "")
        #expect(tracker.delta(for: "Hello world") == " world")
        #expect(tracker.text == "Hello world")

        var incremental = TextDeltaTracker()
        #expect(incremental.delta(for: "Hi") == "Hi")
        #expect(incremental.delta(for: " there") == " there")
        #expect(incremental.text == "Hi there")
    }

    @Test("SSE parser handles content, usage, and streamed tool calls")
    func sseParser() {
        var parser = OpenAISSEParser()
        var events: [LLMStreamEvent] = []
        let lines = [
            "",
            ": keep-alive",
            "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}",
            "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}",
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"function\":{\"name\":\"get_weather\",\"arguments\":\"{\\\"ci\"}}]}}]}",
            "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"ty\\\":\\\"Paris\\\"}\"}}]}}]}",
            "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5}}",
            "data: [DONE]",
        ]
        for line in lines {
            events += parser.consume(line: line)
        }
        #expect(events.contains(.token("Hel")))
        #expect(events.contains(.token("lo")))
        #expect(events.contains(.usage(inputTokens: 10, outputTokens: 5)))
        #expect(events.contains(.completed(text: "Hello")))
        let toolEvents = events.compactMap { event -> ToolCall? in
            if case .toolCall(let call) = event { return call }
            return nil
        }
        #expect(toolEvents.count == 1)
        #expect(toolEvents.first?.name == "get_weather")
        #expect(toolEvents.first?.id == "call_1")
        #expect(toolEvents.first?.arguments["city"]?.stringValue == "Paris")
        #expect(parser.isFinished)
        #expect(parser.finish().isEmpty)

        // Malformed lines are ignored.
        var tolerant = OpenAISSEParser()
        #expect(tolerant.consume(line: "data: {broken json").isEmpty)
        #expect(tolerant.consume(line: "event: ping").isEmpty)
    }

    @Test("Cloud provider validates configuration and needs a key")
    func cloudAvailability() async throws {
        let keychain = KeychainStore(service: "com.steve.assistant.tests.cloud")
        let account = "cloud.test.\(UUID().uuidString)"
        defer { try? keychain.delete(account) }

        var config = CloudProviderConfig(isEnabled: false, baseURL: "https://api.example.com/v1", model: "test-model", apiKeyAccount: account)
        #expect(await CloudBYOKProvider(config: config, keychain: keychain).availability().isAvailable == false)

        config.isEnabled = true
        #expect(await CloudBYOKProvider(config: config, keychain: keychain).availability().isAvailable == false)

        try keychain.set("sk-test-key", for: account)
        #expect(await CloudBYOKProvider(config: config, keychain: keychain).availability().isAvailable == true)

        config.baseURL = "not a url"
        let invalid = await CloudBYOKProvider(config: config, keychain: keychain).availability()
        #expect(invalid.isAvailable == false)
        #expect(invalid.reason?.contains("base URL") == true)
    }

    @Test("Cloud provider builds an OpenAI-compatible request body")
    func cloudRequestBuilding() throws {
        let config = CloudProviderConfig(isEnabled: true, baseURL: "https://api.example.com/v1", model: "gpt-test", apiKeyAccount: "k")
        let provider = CloudBYOKProvider(config: config)
        let tool = ToolDescriptor(
            id: "weather",
            name: "get_weather",
            description: "Weather",
            parameters: .object(properties: ["city": .string("City")], required: [])
        )
        let request = LLMRequest(
            messages: [.user("Weather?"), .assistant("", toolCalls: [ToolCall(id: "call_1", name: "get_weather", arguments: ["city": .string("Rome")])]), .tool("Sunny", callID: "call_1", name: "get_weather")],
            systemPrompt: "System",
            tools: [tool],
            temperature: 0.4,
            maxTokens: 128
        )
        let built = try provider.buildRequest(for: request, apiKey: "sk-123")
        #expect(built.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(built.value(forHTTPHeaderField: "Authorization") == "Bearer sk-123")
        #expect(built.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        let body = try #require(built.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "gpt-test")
        #expect(json["stream"] as? Bool == true)
        #expect(json["max_tokens"] as? Int == 128)
        #expect((json["messages"] as? [[String: Any]])?.count == 4)
        #expect((json["tools"] as? [[String: Any]])?.count == 1)
        let function = ((json["tools"] as? [[String: Any]])?.first?["function"] as? [String: Any])
        #expect(function?["name"] as? String == "get_weather")
    }

    @Test("Apple provider reports a concrete availability state")
    func appleAvailability() async {
        let availability = await AppleFoundationProvider().availability()
        #expect(availability.isAvailable || (availability.reason?.isEmpty == false))
    }

    @Test("MLX chat transcript keeps the system prompt and tool turns")
    func mlxTranscript() {
        let transcript = MLXLocalProvider.chatTranscript(
            system: "You are Steve.",
            messages: [
                .user("Open Chrome"),
                .assistant("", toolCalls: [ToolCall(id: "c1", name: "open_app", arguments: ["app": .string("Google Chrome")])]),
                .tool("Opened Google Chrome.", callID: "c1", name: "open_app"),
                .assistant("Done."),
            ]
        )
        #expect(transcript.first?.role == "system")
        #expect(transcript.first?.content == "You are Steve.")
        #expect(transcript.map(\.role) == ["system", "user", "assistant", "tool", "assistant"])
        #expect(transcript[2].content.contains("<tool_call>"))
        #expect(transcript[2].content.contains("\"open_app\""))
        #expect(transcript[3].content.contains("Opened Google Chrome."))
    }

    @Test("MLX catalog exposes curated models and checks downloads safely")
    func mlxCatalog() {
        #expect(!MLXModelCatalog.curated.isEmpty)
        #expect(MLXModelCatalog.curated.contains { $0.id == MLXModelCatalog.recommendedModelID })
        #expect(MLXModelCatalog.curated.allSatisfy { !$0.displayName.isEmpty && $0.approximateSizeGB > 0 })
        // A random nonexistent repo is never reported as downloaded.
        #expect(MLXModelCatalog.isModelDownloaded("com.steve.test/does-not-exist-\(UUID().uuidString)") == false)
    }
}

// MARK: - Conversation manager

@Suite("ConversationManager")
struct ConversationManagerTests {
    @Test("Executes text-based tool calls and streams the final answer")
    func textToolCallFlow() async throws {
        let toolCallText = "<tool_call>{\"name\": \"echo\", \"arguments\": {\"text\": \"hi\"}}</tool_call>"
        let provider = MockLLMProvider(
            id: "apple",
            tier: .appleFoundationModels,
            scripts: [
                [.token("<tool_call>{\"name\": \"echo\", "), .token("\"arguments\": {\"text\": \"hi\"}}</tool_call>"), .completed(text: toolCallText)],
                [.token("You said "), .token("hi."), .completed(text: "You said hi.")],
            ]
        )
        let router = AIRouter(providers: [provider])
        let registry = ToolRegistry(tools: [EchoTool()])
        let manager = ConversationManager(router: router, registry: registry)

        let events = await collect(await manager.send("echo hi"))
        let deltas = events.compactMap { event -> String? in
            if case .assistantDelta(let text) = event { return text }
            return nil
        }
        #expect(deltas.joined() == "You said hi.")
        #expect(events.contains { if case .toolCallStarted = $0 { return true } else { return false } })
        #expect(events.contains { if case .toolCallFinished(_, let output) = $0 { return output.content == "echo: hi" } else { return false } })
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event last, got \(String(describing: events.last))")
            return
        }
        #expect(message.role == .assistant)
        #expect(message.content == "You said hi.")

        let history = await manager.history()
        #expect(history.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(history[1].toolCalls.first?.name == "echo")
        #expect(history[2].toolCallID == history[1].toolCalls.first?.id)

        let requests = await provider.state.recordedRequests()
        #expect(requests.count == 2)
        #expect(requests[1].messages.contains { $0.role == .tool && $0.content == "echo: hi" })
        #expect(requests[0].systemPrompt == ConversationConfiguration.defaultSystemPrompt)
    }

    @Test("Direct open commands run the app launcher without calling the model")
    func directOpenCommand() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("To open an app..."), .completed(text: "To open an app...")]]
        )
        let recorder = OpenToolRecorder()
        let registry = ToolRegistry(tools: [FakeOpenTool(recorder: recorder)])
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: registry)

        let events = await collect(await manager.send("Open Google Chrome"))
        #expect(await recorder.recorded() == ["Google Chrome"])
        #expect(await provider.state.recordedRequests().isEmpty)
        let startedOpen = events.contains { event in
            if case .toolCallStarted(let call) = event { return call.name == "open_app" }
            return false
        }
        #expect(startedOpen)
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event, got \(String(describing: events.last))")
            return
        }
        #expect(message.content == "Opened Google Chrome.")

        // Questions about opening apps still go to the model.
        let question = await collect(await manager.send("How do I open Chrome?"))
        #expect(await provider.state.recordedRequests().count == 1)
        #expect(await recorder.recorded() == ["Google Chrome"])
        guard case .completed(let answer)? = question.last else {
            Issue.record("Expected completed event, got \(String(describing: question.last))")
            return
        }
        #expect(answer.content == "To open an app...")
    }

    @Test("Native provider tool calls are executed with their call IDs")
    func nativeToolCallFlow() async throws {
        let nativeCall = ToolCall(id: "call_native", name: "echo", arguments: ["text": .string("native")])
        let provider = MockLLMProvider(
            id: "cloud",
            tier: .cloudOpenAI,
            scripts: [
                [.toolCall(nativeCall), .completed(text: "")],
                [.token("Done."), .completed(text: "Done.")],
            ]
        )
        var settings = AISettings.default
        settings.mode = .hybrid
        settings.openAI.isEnabled = true
        let router = AIRouter(providers: [provider], settings: settings)
        let registry = ToolRegistry(tools: [EchoTool()])
        let manager = ConversationManager(router: router, registry: registry)

        let events = await collect(await manager.send("native"))
        let finished = events.contains { event in
            if case .toolCallFinished(let call, let output) = event {
                return call.id == "call_native" && output.content == "echo: native"
            }
            return false
        }
        #expect(finished)
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event")
            return
        }
        #expect(message.content == "Done.")
        let toolMessage = await manager.history().first { $0.role == .tool }
        #expect(toolMessage?.toolCallID == "call_native")
    }

    @Test("Stops after the configured tool-round limit")
    func toolRoundLimit() async throws {
        let provider = MockLLMProvider(
            id: "apple",
            tier: .appleFoundationModels,
            scripts: [[.token("<tool_call>{\"name\": \"echo\", \"arguments\": {\"text\": \"loop\"}}</tool_call>")]]
        )
        let router = AIRouter(providers: [provider])
        let registry = ToolRegistry(tools: [EchoTool()])
        let manager = ConversationManager(
            router: router,
            registry: registry,
            configuration: ConversationConfiguration(maxToolRounds: 2)
        )

        let events = await collect(await manager.send("loop"))
        let failed = events.contains { event in
            if case .failed = event { return true }
            return false
        }
        #expect(failed)
        #expect(await provider.state.recordedRequests().count == 3)
    }

    @Test("Reports a friendly error when no provider is available")
    func noProvider() async {
        let unavailable = ProviderAvailability.unavailable(reason: "Not available")
        let provider = MockLLMProvider(id: "apple", tier: .appleFoundationModels, availability: unavailable)
        let router = AIRouter(providers: [provider])
        let manager = ConversationManager(router: router, registry: ToolRegistry())

        let events = await collect(await manager.send("Hello"))
        guard case .failed(let message)? = events.last else {
            Issue.record("Expected failure event")
            return
        }
        #expect(message.contains("No AI engine is available"))
        #expect(message.contains("Not available"))
    }

    @Test("Identity questions never reveal another model name")
    func identityQuestionReplacesModelName() async throws {
        let reply = "I am Qwen, a language model made by Alibaba."
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("I am Qwen, "), .token("a language model made by Alibaba."), .completed(text: reply)]]
        )
        let router = AIRouter(providers: [provider])
        let manager = ConversationManager(router: router, registry: ToolRegistry())

        let events = await collect(await manager.send("What is your name?"))
        let deltas = events.compactMap { event -> String? in
            if case .assistantDelta(let text) = event { return text }
            return nil
        }
        #expect(deltas.joined() == "My name is Steve.")
        #expect(!deltas.joined().lowercased().contains("qwen"))
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event, got \(String(describing: events.last))")
            return
        }
        #expect(message.content == "My name is Steve.")
        let requests = await provider.state.recordedRequests()
        #expect(requests.first?.systemPrompt.contains("Always identify yourself as Steve") == true)
    }

    @Test("Identity guard keeps Steve answers and detects Persian name questions")
    func identityGuardCases() {
        #expect(IdentityGuard.isIdentityQuestion("What's your name?"))
        #expect(IdentityGuard.isIdentityQuestion("Who are you?"))
        #expect(IdentityGuard.isIdentityQuestion("اسمت چیه؟"))
        #expect(IdentityGuard.isIdentityQuestion("esmet chi hast"))
        #expect(!IdentityGuard.isIdentityQuestion("What is the weather today?"))
        #expect(IdentityGuard.enforcedReply("I'm Steve.", askedBy: "What's your name?") == "I'm Steve.")
        #expect(IdentityGuard.enforcedReply("I am Qwen.", askedBy: "What's your name?") == "My name is Steve.")
        #expect(IdentityGuard.enforcedReply("I am a helpful assistant.", askedBy: "What's your name?") == "My name is Steve.")
        #expect(IdentityGuard.enforcedReply("اسم من استیو است.", askedBy: "اسمت چیه؟") == "اسم من استیو است.")
    }

    @Test("Empty prompts are rejected and reset clears history")
    func emptyPromptAndReset() async {
        let provider = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("Hi"), .completed(text: "Hi")]])
        let router = AIRouter(providers: [provider])
        let manager = ConversationManager(router: router, registry: ToolRegistry())

        let empty = await collect(await manager.send("   "))
        guard case .failed? = empty.last else {
            Issue.record("Expected failure for empty prompt")
            return
        }
        #expect(await manager.history().isEmpty)

        _ = await collect(await manager.send("Hello"))
        #expect(await manager.history().count == 2)
        await manager.reset()
        #expect(await manager.history().isEmpty)
    }
}

// MARK: - Action approval

private actor ApprovalRecorder {
    let approved: Bool
    private var requests: [ToolApprovalRequest] = []

    init(approved: Bool) {
        self.approved = approved
    }

    func handle(_ request: ToolApprovalRequest) async -> Bool {
        requests.append(request)
        return approved
    }

    func recorded() -> [ToolApprovalRequest] {
        requests
    }
}

private actor ApprovalToolState {
    private var executions = 0

    func recordExecution() {
        executions += 1
    }

    func count() -> Int {
        executions
    }
}

private struct DraftTool: SteveTool {
    let id = "messaging"
    let name = "compose_message"
    let description = "Draft"
    var parametersSchema: ToolJSONSchema { .object(properties: [:], required: []) }
    let state: ApprovalToolState

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        await state.recordExecution()
        return .success("Draft opened.")
    }
}

@Suite("Tool approval")
struct ToolApprovalTests {
    private static let draftCall = ToolCall(
        id: "call_draft",
        name: "compose_message",
        arguments: [
            "channel": .string("email"),
            "to": .string("friend@example.com"),
            "subject": .string("Plan"),
            "body": .string("See you at six."),
        ]
    )

    @Test("Policy asks for writes, drafts, and raw links but not reads or app names")
    func policyClassification() {
        let policy = ToolApprovalPolicy.standard
        let eventCall = ToolCall(
            name: "calendar",
            arguments: [
                "action": .string("create_event"),
                "title": .string("Dentist"),
                "start": .string("2026-12-18 10:00"),
            ]
        )
        let eventRequest = policy.approvalRequest(for: eventCall)
        #expect(eventRequest?.title == "Create calendar event")
        #expect(eventRequest?.confirmLabel == "Create Event")
        #expect(eventRequest?.details.contains { $0.label == "Title" && $0.value == "Dentist" } == true)
        #expect(eventRequest?.details.contains { $0.label == "Starts" && $0.value == "2026-12-18 10:00" } == true)

        let reminderCall = ToolCall(
            name: "calendar",
            arguments: [
                "action": .string("create_reminder"),
                "title": .string("Call mom"),
                "start": .string("2026-12-19 09:00"),
            ]
        )
        #expect(policy.approvalRequest(for: reminderCall)?.title == "Create reminder")

        let listCall = ToolCall(name: "calendar", arguments: ["action": .string("list_events")])
        #expect(policy.approvalRequest(for: listCall) == nil)

        let draftRequest = policy.approvalRequest(for: Self.draftCall)
        #expect(draftRequest?.title == "Open email draft")
        #expect(draftRequest?.details.contains { $0.label == "To" && $0.value == "friend@example.com" } == true)
        #expect(draftRequest?.details.contains { $0.label == "Subject" && $0.value == "Plan" } == true)
        #expect(draftRequest?.details.contains { $0.label == "Message" && $0.value == "See you at six." } == true)

        let linkCall = ToolCall(name: "open_app", arguments: ["app": .string("https://example.com/page")])
        #expect(policy.approvalRequest(for: linkCall)?.title == "Open link")
        let domainCall = ToolCall(name: "open_app", arguments: ["app": .string("tickets.example.com")])
        #expect(policy.approvalRequest(for: domainCall)?.title == "Open link")
        let facetimeCall = ToolCall(name: "open_app", arguments: ["app": .string("facetime://friend@example.com")])
        #expect(policy.approvalRequest(for: facetimeCall)?.title == "Open link")
        let appCall = ToolCall(name: "open_app", arguments: ["app": .string("Mail")])
        #expect(policy.approvalRequest(for: appCall) == nil)
        let bundleCall = ToolCall(name: "open_app", arguments: ["app": .string("com.apple.Safari")])
        #expect(policy.approvalRequest(for: bundleCall) == nil)

        let readScreen = ToolCall(name: "computer_use", arguments: ["action": .string("read_screen")])
        #expect(policy.approvalRequest(for: readScreen) == nil)
        let clickCall = ToolCall(name: "computer_use", arguments: ["action": .string("click"), "x": .number(120), "y": .number(240)])
        let clickRequest = policy.approvalRequest(for: clickCall)
        #expect(clickRequest?.title == "Click on screen")
        #expect(clickRequest?.confirmLabel == "Allow Click")
        #expect(clickRequest?.details.contains { $0.label == "Position" && $0.value == "x=120, y=240" } == true)
        let typeCall = ToolCall(name: "computer_use", arguments: ["action": .string("type"), "text": .string("hello")])
        #expect(policy.approvalRequest(for: typeCall)?.title == "Type text on your Mac")
        let keyCall = ToolCall(name: "computer_use", arguments: ["action": .string("key"), "key": .string("cmd+l")])
        #expect(policy.approvalRequest(for: keyCall)?.title == "Press a key on your Mac")
        let scrollCall = ToolCall(name: "computer_use", arguments: ["action": .string("scroll"), "amount": .number(-300)])
        #expect(policy.approvalRequest(for: scrollCall)?.title == "Scroll on your Mac")

        #expect(ToolApprovalPolicy.disabled.approvalRequest(for: Self.draftCall) == nil)
    }

    @Test("Denied action does not run and the model is told the user declined")
    func deniedAction() async throws {
        let call = Self.draftCall
        let provider = MockLLMProvider(
            id: "apple",
            tier: .appleFoundationModels,
            scripts: [
                [.toolCall(call), .completed(text: "")],
                [.token("Okay, I won't open it."), .completed(text: "Okay, I won't open it.")],
            ]
        )
        let state = ApprovalToolState()
        let registry = ToolRegistry(tools: [DraftTool(state: state)])
        let recorder = ApprovalRecorder(approved: false)
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            approvalPolicy: .standard,
            approvalHandler: { request in await recorder.handle(request) }
        )

        let events = await collect(await manager.send("Email my friend"))
        #expect(await state.count() == 0)
        #expect(await recorder.recorded().count == 1)

        var requested: ToolApprovalRequest?
        var resolved: Bool?
        var toolFailed = false
        for event in events {
            switch event {
            case .toolApprovalRequested(let request):
                requested = request
            case .toolApprovalResolved(let id, let approved):
                #expect(id == "call_draft")
                resolved = approved
            case .toolCallFinished(_, let output):
                if output.isError, output.content.contains("did not allow") {
                    toolFailed = true
                }
            default:
                break
            }
        }
        #expect(requested?.title == "Open email draft")
        #expect(resolved == false)
        #expect(toolFailed)
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event last, got \(String(describing: events.last))")
            return
        }
        #expect(message.content == "Okay, I won't open it.")
        let toolMessage = await manager.history().first { $0.role == .tool }
        #expect(toolMessage?.content.contains("did not allow") == true)
    }

    @Test("Allowed action runs and returns its result")
    func allowedAction() async throws {
        let call = Self.draftCall
        let provider = MockLLMProvider(
            id: "apple",
            tier: .appleFoundationModels,
            scripts: [
                [.toolCall(call), .completed(text: "")],
                [.token("Opened the draft."), .completed(text: "Opened the draft.")],
            ]
        )
        let state = ApprovalToolState()
        let registry = ToolRegistry(tools: [DraftTool(state: state)])
        let recorder = ApprovalRecorder(approved: true)
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            approvalPolicy: .standard,
            approvalHandler: { request in await recorder.handle(request) }
        )

        let events = await collect(await manager.send("Email my friend"))
        #expect(await state.count() == 1)
        var resolved: Bool?
        var toolOutput: ToolOutput?
        for event in events {
            switch event {
            case .toolApprovalResolved(_, let approved):
                resolved = approved
            case .toolCallFinished(_, let output):
                toolOutput = output
            default:
                break
            }
        }
        #expect(resolved == true)
        #expect(toolOutput?.isError == false)
        #expect(toolOutput?.content == "Draft opened.")
        guard case .completed(let message)? = events.last else {
            Issue.record("Expected completed event last, got \(String(describing: events.last))")
            return
        }
        #expect(message.content == "Opened the draft.")
        let requests = await provider.state.recordedRequests()
        #expect(requests[1].messages.contains { $0.role == .tool && $0.content == "Draft opened." })
    }

    @Test("Action without an approval handler is denied")
    func noHandlerDenies() async throws {
        let provider = MockLLMProvider(
            id: "apple",
            tier: .appleFoundationModels,
            scripts: [
                [.toolCall(Self.draftCall), .completed(text: "")],
                [.token("Okay."), .completed(text: "Okay.")],
            ]
        )
        let state = ApprovalToolState()
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(tools: [DraftTool(state: state)])
        )
        let events = await collect(await manager.send("Email my friend"))
        #expect(await state.count() == 0)
        #expect(events.contains { event in
            if case .toolApprovalResolved(let id, let approved) = event {
                return id == "call_draft" && approved == false
            }
            return false
        })
    }
}

// MARK: - Cloud endpoint hardening

@Suite("Cloud endpoint rules")
struct CloudEndpointTests {
    @Test("Safe URLs normalize and unsafe URLs are rejected")
    func endpointRules() throws {
        #expect(try CloudEndpoint.normalizeBaseURL(" https://api.example.com/v1/ ") == "https://api.example.com/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("https://api.example.com/v1/chat/completions/") == "https://api.example.com/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("http://localhost:8080/v1") == "http://localhost:8080/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("http://127.0.0.1:11434/v1") == "http://127.0.0.1:11434/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("http://[::1]:8080/v1") == "http://[::1]:8080/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("http://192.168.1.20:8080/v1") == "http://192.168.1.20:8080/v1")
        #expect(try CloudEndpoint.normalizeBaseURL("http://studio.local:8080/v1") == "http://studio.local:8080/v1")
        #expect(throws: CloudEndpointError.insecureRemoteHost) {
            _ = try CloudEndpoint.normalizeBaseURL("http://api.example.com/v1")
        }
        #expect(throws: CloudEndpointError.credentialsNotAllowed) {
            _ = try CloudEndpoint.normalizeBaseURL("https://user:pass@api.example.com/v1")
        }
        #expect(throws: CloudEndpointError.queryOrFragmentNotAllowed) {
            _ = try CloudEndpoint.normalizeBaseURL("https://api.example.com/v1?key=1")
        }
        #expect(throws: CloudEndpointError.queryOrFragmentNotAllowed) {
            _ = try CloudEndpoint.normalizeBaseURL("https://api.example.com/v1#part")
        }
        #expect(throws: CloudEndpointError.repeatedChatCompletionsPath) {
            _ = try CloudEndpoint.normalizeBaseURL("https://api.example.com/v1/chat/completions/chat/completions")
        }
        #expect(throws: CloudEndpointError.self) {
            _ = try CloudEndpoint.normalizeBaseURL("not a url")
        }
        #expect(throws: CloudEndpointError.self) {
            _ = try CloudEndpoint.normalizeBaseURL("https://api.example.com/v 1")
        }
        #expect(try CloudEndpoint.chatCompletionsURL(baseURL: "https://api.example.com/v1/").absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(CloudEndpoint.isLocalOrPrivateHost("10.0.0.5"))
        #expect(CloudEndpoint.isLocalOrPrivateHost("172.20.10.1"))
        #expect(!CloudEndpoint.isLocalOrPrivateHost("172.32.0.1"))
        #expect(!CloudEndpoint.isLocalOrPrivateHost("8.8.8.8"))
        #expect(CloudEndpoint.isLocalOrPrivateHost("printer.local"))
        #expect(!CloudEndpoint.isLocalOrPrivateHost("local"))
    }

    @Test("Cloud provider rejects remote http and does not duplicate the chat path")
    func providerEndpointRules() async throws {
        let keychain = KeychainStore(service: "com.steve.assistant.tests.cloud")
        let account = "cloud.endpoint.\(UUID().uuidString)"
        defer { try? keychain.delete(account) }
        try keychain.set("sk-test", for: account)

        var config = CloudProviderConfig(
            isEnabled: true,
            baseURL: "http://api.example.com/v1",
            model: "test-model",
            apiKeyAccount: account
        )
        let insecure = await CloudBYOKProvider(config: config, keychain: keychain).availability()
        #expect(insecure.isAvailable == false)
        #expect(insecure.reason?.contains("base URL") == true)

        config.baseURL = "https://api.example.com/v1/chat/completions/"
        let provider = CloudBYOKProvider(config: config, keychain: keychain)
        #expect(await provider.availability().isAvailable)
        let request = LLMRequest(messages: [.user("Hi")], systemPrompt: "System")
        let built = try provider.buildRequest(for: request, apiKey: "sk-test")
        #expect(built.url?.absoluteString == "https://api.example.com/v1/chat/completions")
    }
}

// MARK: - Cloud loopback integration

private final class TestContinuationBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(throwing: error)
    }
}

/// Minimal HTTP responder on a random local port for real URLSession checks.
private final class LoopbackHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.steve.tests.loopback")
    private let response: Data

    init(response: String) throws {
        self.response = Data(response.utf8)
        self.listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> UInt16 {
        let data = response
        let queue = queue
        return try await withCheckedThrowingContinuation { continuation in
            let box = TestContinuationBox(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    box.resume(returning: self?.listener.port?.rawValue ?? 0)
                case .failed(let error):
                    box.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                    connection.send(content: data, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }
}

@Suite("Cloud loopback streaming")
struct CloudLoopbackTests {
    private func httpResponse(_ body: String, status: String = "200 OK", extraHeaders: String = "") -> String {
        let data = Data(body.utf8)
        return "HTTP/1.1 \(status)\r\nContent-Type: text/event-stream\r\nContent-Length: \(data.count)\r\n\(extraHeaders)Connection: close\r\n\r\n\(body)"
    }

    @Test("Cloud provider streams SSE over a real loopback connection and rejects redirects")
    func loopbackStreamingAndRedirect() async throws {
        let sse = [
            "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}",
            "",
            "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}",
            "",
            "data: [DONE]",
            "",
        ].joined(separator: "\n")
        let server = try LoopbackHTTPServer(response: httpResponse(sse))
        let port = try await server.start()
        defer { server.stop() }

        let keychain = KeychainStore(service: "com.steve.assistant.tests.cloud")
        let account = "cloud.loopback.\(UUID().uuidString)"
        defer { try? keychain.delete(account) }
        try keychain.set("sk-test", for: account)

        var config = CloudProviderConfig(
            isEnabled: true,
            baseURL: "http://127.0.0.1:\(port)/v1",
            model: "test-model",
            apiKeyAccount: account
        )
        let request = LLMRequest(messages: [.user("Hi")], systemPrompt: "System")
        let provider = CloudBYOKProvider(config: config, keychain: keychain)
        let events = try await collect(provider.streamResponse(for: request))
        let text = events.compactMap { event -> String? in
            if case .token(let token) = event { return token }
            return nil
        }.joined()
        #expect(text == "Hello")
        #expect(events.contains(.completed(text: "Hello")))

        let redirect = try LoopbackHTTPServer(
            response: httpResponse("", status: "302 Found", extraHeaders: "Location: http://127.0.0.1:\(port)/steal\r\n")
        )
        let redirectPort = try await redirect.start()
        defer { redirect.stop() }
        config.baseURL = "http://127.0.0.1:\(redirectPort)/v1"
        let redirectProvider = CloudBYOKProvider(config: config, keychain: keychain)
        var rejectedStatus: Int?
        do {
            _ = try await collect(redirectProvider.streamResponse(for: request))
            Issue.record("Expected the redirect response to be rejected")
        } catch let error as LLMProviderError {
            if case .httpStatus(let code, _) = error {
                rejectedStatus = code
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }
        #expect(rejectedStatus == 302)
    }
}

// MARK: - Direct commands, tool selection, language, memory

private actor DirectCallRecorder {
    private var calls: [ToolCall] = []
    func record(_ call: ToolCall) { calls.append(call) }
    func recorded() -> [ToolCall] { calls }
}

private struct FakeDirectTool: SteveTool {
    let id: String
    let name: String
    let description: String
    let recorder: DirectCallRecorder
    var parametersSchema: ToolJSONSchema { .object(properties: [:], required: []) }

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        await recorder.record(ToolCall(name: name, arguments: arguments))
        switch name {
        case "web_search":
            return .success("Search results", metadata: ["title": "Swift", "summary": "The Swift language."])
        case "open_settings":
            return .success("Opened Wi-Fi settings.")
        case "media_control":
            return .success("Toggled music playback.")
        case "move_steve":
            let position = arguments.optionalString("position") ?? "bottom_right"
            return .success("Moved Steve to the \(position).", metadata: ["position": position])
        case "steve_action":
            let action = arguments.optionalString("action") ?? "jump"
            return .success("Action \(action).", metadata: ["action": action])
        case "steve_look":
            let change = arguments.optionalString("change") ?? "glasses_off"
            return .success("Look \(change).", metadata: ["change": change])
        case "timer":
            let action = arguments.optionalString("action") ?? "list"
            if action == "set_timer" {
                return .success("Timer set.", metadata: ["kind": "timer", "seconds": String(Int(arguments.optionalDouble("duration_seconds") ?? 0))])
            }
            if action == "set_alarm" {
                return .success("Alarm set.", metadata: ["kind": "alarm"])
            }
            if action == "cancel" {
                return .success("Canceled 1 timer.", metadata: ["count": "1", "kind": arguments.optionalString("kind") ?? ""])
            }
            return .success("No active timers or alarms.", metadata: ["count": "0", "items": ""])
        case "notes_tasks":
            let action = arguments.optionalString("action") ?? ""
            let text = arguments.optionalString("text") ?? ""
            switch action {
            case "add_note": return .success("Saved note '\(text)'.")
            case "delete_note": return .success("Deleted note '\(text)'.")
            case "list_notes": return .success("Your notes:", metadata: ["count": "1", "items": "• Buy milk"])
            case "add_task": return .success("Added task '\(text)'.")
            case "delete_task": return .success("Deleted task '\(text)'.")
            case "list_tasks": return .success("Your tasks:", metadata: ["count": "1", "open": "1", "items": "• Pay rent"])
            case "complete_task": return .success("Marked task '\(text)' as done.")
            default: return .success("Done.")
            }
        case "translate":
            let text = arguments.optionalString("text") ?? ""
            let to = arguments.optionalString("to") ?? "persian"
            let translation = text.lowercased() == "hello" && to == "persian" ? "سلام" : "translated"
            return .success("\"\(text)\" in \(to) is \"\(translation)\".", metadata: ["translation": translation, "target": to])
        case "unit_conversion":
            let value = arguments.optionalDouble("value") ?? 0
            let from = arguments.optionalString("from") ?? "km"
            let to = arguments.optionalString("to") ?? "mi"
            let result: String
            let fromName: String
            let toName: String
            if from == "km" && to == "mi" {
                result = "6.214"
                fromName = "kilometers"
                toName = "miles"
            } else {
                result = String(value)
                fromName = from
                toName = to
            }
            let valueText = value == value.rounded() ? String(Int(value)) : String(value)
            return .success("\(valueText) \(fromName) is \(result) \(toName).", metadata: ["result": result, "fromName": fromName, "toName": toName, "value": valueText])
        case "inbox":
            let action = arguments.optionalString("action") ?? ""
            let channel = arguments.optionalString("channel") ?? (action == "summarize_messages" ? "messages" : "email")
            if action == "summarize_messages" {
                return .success("Recent messages (1):\n• Alex: Are you free tonight?", metadata: ["channel": "messages", "count": "1", "items": "Alex: Are you free tonight?"])
            }
            if action == "suggest_reply" {
                return .success(
                    "Latest email from Alice — \"Lunch\": Can we meet at noon?\nSuggested reply: Thanks for reaching out. That time works for me.",
                    metadata: ["channel": channel, "sender": "Alice", "reply": "Thanks for reaching out. That time works for me.", "items": "Alice: Can we meet at noon?"]
                )
            }
            if action == "summarize_email" {
                let query = arguments.optionalString("query") ?? ""
                if query == "nobody" {
                    return .success("I didn't find any recent emails matching 'nobody'.", metadata: ["channel": "email", "count": "0", "items": ""])
                }
                return .success("Recent emails (1):\n• Alice — Lunch: Can we meet at noon?", metadata: ["channel": "email", "count": "1", "items": "Alice — Lunch: Can we meet at noon?"])
            }
            return .success("Done.")
        case "live_info":
            let action = arguments.optionalString("action") ?? ""
            switch action {
            case "rain":
                let location = arguments.optionalString("location") ?? "your location"
                let when = arguments.optionalString("when") ?? "next_24_hours"
                return .success(
                    "Rain alert for \(location): up to 83% chance in the next 24 hours, about 6.5 mm expected. Highest chance around 19:00 local time.",
                    metadata: ["location": location, "window": when, "chance": "83", "mm": "6.5", "hasAlert": "true", "peakHour": "19:00"]
                )
            case "traffic":
                let origin = arguments.optionalString("origin") ?? "your location"
                let destination = arguments.optionalString("destination") ?? ""
                return .success(
                    "Driving from \(origin) to \(destination) takes about 42 minutes (35 km) with current traffic.",
                    metadata: ["origin": origin, "destination": destination, "minutes": "42", "distanceKm": "35", "level": "moderate"]
                )
            case "exchange_rate":
                let from = arguments.optionalString("from") ?? "USD"
                let to = arguments.optionalString("to") ?? "EUR"
                let amount = arguments.optionalDouble("amount") ?? 1
                let rate = to == "IRR" ? 1906104.247 : 0.93337
                let converted = amount * rate
                let convertedText = to == "IRR" ? String(Int(converted.rounded())) : String(format: "%.2f", converted)
                return .success(
                    "Currency conversion from \(from) to \(to): \(convertedText).",
                    metadata: [
                        "from": from,
                        "to": to,
                        "amountRaw": String(amount),
                        "rateRaw": String(rate),
                        "convertedRaw": String(converted),
                        "rate": String(rate),
                        "converted": convertedText,
                    ]
                )
            case "stock_price":
                let symbol = arguments.optionalString("symbol") ?? "AAPL"
                let resolved = StockSymbolCatalog.resolve(symbol) ?? symbol
                return .success(
                    "Apple Inc. (\(resolved)) is 337.58 USD, up 2.69% from the previous close.",
                    metadata: ["symbol": resolved, "name": "Apple Inc.", "price": "337.58", "currency": "USD", "changePercent": "2.69", "summary": "Apple Inc. (\(resolved)) is 337.58 USD."]
                )
            default:
                return .success("Done.")
            }
        case "homekit":
            let action = arguments.optionalString("action") ?? ""
            switch action {
            case "list_devices":
                let kind = arguments.optionalString("kind") ?? ""
                if kind == "light" {
                    return .success("Lights:\n• Living Room Light (Living Room) — on, 80%", metadata: ["count": "1", "items": "Living Room Light (Living Room) — on, 80%"])
                }
                return .success(
                    "Home devices:\n• Living Room Light (Living Room) — on, 80%\n• Hall Thermostat (Hall) — now 19.5°C, target 21°C",
                    metadata: ["count": "2", "items": "Living Room Light (Living Room) — on, 80%\nHall Thermostat (Hall) — now 19.5°C, target 21°C"]
                )
            case "list_scenes":
                return .success("Home scenes:\n• Movie Night\n• Good Morning", metadata: ["count": "2", "items": "Movie Night\nGood Morning"])
            case "set_power":
                let device = arguments.optionalString("device") ?? "device"
                let on = arguments.optionalBool("on") ?? false
                let verb = on ? "Turned on" : "Turned off"
                if device == "all" {
                    return .success("\(verb) 2 lights.", metadata: ["count": "2", "on": on ? "true" : "false", "items": "Living Room Light (Living Room) — \(on ? "on" : "off")\nBedroom Lamp (Bedroom) — \(on ? "on" : "off")"])
                }
                return .success("\(verb) \(device) (Living Room).", metadata: ["count": "1", "on": on ? "true" : "false", "device": device, "room": "Living Room"])
            case "set_brightness":
                let device = arguments.optionalString("device") ?? "device"
                let percent = arguments.optionalInt("percent") ?? Int(arguments.optionalDouble("percent") ?? 0)
                return .success("Set \(device) (Living Room) to \(percent)% brightness.", metadata: ["count": "1", "percent": String(percent), "device": device, "room": "Living Room"])
            case "set_temperature":
                let device = arguments.optionalString("device") ?? "thermostat"
                let celsius = arguments.optionalDouble("temperature") ?? 0
                let number = celsius == celsius.rounded() ? String(Int(celsius)) : String(format: "%.1f", celsius)
                return .success("Set \(device) (Hall) to \(number)°C.", metadata: ["count": "1", "celsius": String(celsius), "temperature": number, "device": device, "room": "Hall"])
            case "run_scene":
                let scene = arguments.optionalString("scene") ?? ""
                return .success("Ran scene '\(scene)'.", metadata: ["scene": scene, "count": "1", "items": scene])
            default:
                return .success("Done.")
            }
        case "calendar":
            let title = arguments.optionalString("title") ?? ""
            if arguments.optionalString("action") == "create_reminder" {
                return .success("Created reminder '\(title)'.")
            }
            return .success("Created '\(title)'.")
        default:
            return .success("Done.")
        }
    }
}

private func testDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return Calendar.current.date(from: components) ?? Date(timeIntervalSince1970: 0)
}

@Suite("Direct commands and conversation features")
struct AdvancedConversationTests {
    @Test("Direct parser handles websites, search, settings, media, reminders, and events")
    func directIntents() throws {
        let now = testDate(2026, 12, 17, 10, 0)

        guard case .openWebsite(let website)? = DirectCommandParser.parse("open google.com", now: now) else {
            Issue.record("Expected openWebsite")
            return
        }
        #expect(website == "google.com")
        guard case .openWebsite(let visited)? = DirectCommandParser.parse("go to example.com", now: now) else {
            Issue.record("Expected openWebsite for visit")
            return
        }
        #expect(visited == "example.com")
        guard case .openWebsite(let site)? = DirectCommandParser.parse("open website example.com", now: now) else {
            Issue.record("Expected openWebsite for site")
            return
        }
        #expect(site == "example.com")
        #expect(DirectCommandParser.parse("open Google Chrome", now: now) == .openApp("Google Chrome"))

        guard case .webSearch(let query)? = DirectCommandParser.parse("search the web for swift concurrency", now: now) else {
            Issue.record("Expected webSearch")
            return
        }
        #expect(query == "swift concurrency")
        guard case .webSearch(let finglishQuery)? = DirectCommandParser.parse("Swift ro search kon", now: now) else {
            Issue.record("Expected webSearch for Finglish")
            return
        }
        #expect(finglishQuery == "Swift")
        #expect(DirectCommandParser.parse("How do I search for cats?", now: now) == nil)

        #expect(DirectCommandParser.parse("open wifi settings", now: now) == .openSettings(pane: "wifi"))
        #expect(DirectCommandParser.parse("open bluetooth settings", now: now) == .openSettings(pane: "bluetooth"))
        #expect(DirectCommandParser.parse("wifi settings ro baz kon", now: now) == .openSettings(pane: "wifi"))
        #expect(DirectCommandParser.parse("open settings", now: now) == nil || DirectCommandParser.parse("open settings", now: now) == .openApp("System Settings"))

        #expect(DirectCommandParser.parse("pause the music", now: now) == .media(.pause))
        #expect(DirectCommandParser.parse("next song", now: now) == .media(.next))
        #expect(DirectCommandParser.parse("musighi ro play kon", now: now) == .media(.play))
        #expect(DirectCommandParser.parse("play chess with me", now: now) == nil)

        #expect(DirectCommandParser.parse("move to the corner", now: now) == .moveCompanion(.bottomRight))
        #expect(DirectCommandParser.parse("You should move to the corner", now: now) == .moveCompanion(.bottomRight))
        #expect(DirectCommandParser.parse("Steve, go to the top left corner please", now: now) == .moveCompanion(.topLeft))
        #expect(DirectCommandParser.parse("move to the top-right", now: now) == .moveCompanion(.topRight))
        #expect(DirectCommandParser.parse("go to the bottom left corner", now: now) == .moveCompanion(.bottomLeft))
        #expect(DirectCommandParser.parse("move to the center of the screen", now: now) == .moveCompanion(.center))
        #expect(DirectCommandParser.parse("برو گوشه بالا چپ", now: now) == .moveCompanion(.topLeft))
        #expect(DirectCommandParser.parse("boro gooshe payin rast", now: now) == .moveCompanion(.bottomRight))
        #expect(DirectCommandParser.parse("How do I move to the corner?", now: now) == nil)
        #expect(DirectCommandParser.parse("go to the corner store", now: now) == nil)

        #expect(DirectCommandParser.parse("jump", now: now) == .companionAction(.jump))
        #expect(DirectCommandParser.parse("turn around", now: now) == .companionAction(.spin))
        #expect(DirectCommandParser.parse("dance for me", now: now) == .companionAction(.dance))
        #expect(DirectCommandParser.parse("sit down", now: now) == .companionAction(.sit))
        #expect(DirectCommandParser.parse("stand up", now: now) == .companionAction(.stand))
        #expect(DirectCommandParser.parse("hide", now: now) == .companionAction(.hide))
        #expect(DirectCommandParser.parse("come here", now: now) == .companionAction(.comeHere))
        #expect(DirectCommandParser.parse("go to the window", now: now) == .companionAction(.goToWindow))
        #expect(DirectCommandParser.parse("get bigger", now: now) == .companionAction(.bigger))
        #expect(DirectCommandParser.parse("smaller", now: now) == .companionAction(.smaller))
        #expect(DirectCommandParser.parse("بپر", now: now) == .companionAction(.jump))
        #expect(DirectCommandParser.parse("بچرخ", now: now) == .companionAction(.spin))
        #expect(DirectCommandParser.parse("برقص", now: now) == .companionAction(.dance))
        #expect(DirectCommandParser.parse("بشین", now: now) == .companionAction(.sit))
        #expect(DirectCommandParser.parse("بزرگ‌تر شو", now: now) == .companionAction(.bigger))
        #expect(DirectCommandParser.parse("برو پیش پنجره", now: now) == .companionAction(.goToWindow))

        #expect(DirectCommandParser.parse("take off your glasses", now: now) == .companionLook(.glassesOff))
        #expect(DirectCommandParser.parse("put on your glasses", now: now) == .companionLook(.glassesOn))
        #expect(DirectCommandParser.parse("change your outfit", now: now) == .companionLook(.toggleOutfit))
        #expect(DirectCommandParser.parse("make your shirt blue", now: now) == .companionLook(.blueShirt))
        #expect(DirectCommandParser.parse("make your shirt black", now: now) == .companionLook(.blackShirt))
        #expect(DirectCommandParser.parse("عینکت رو دربیار", now: now) == .companionLook(.glassesOff))
        #expect(DirectCommandParser.parse("کتت رو عوض کن", now: now) == .companionLook(.toggleOutfit))
        #expect(DirectCommandParser.parse("رنگ لباست رو آبی کن", now: now) == .companionLook(.blueShirt))
        #expect(DirectCommandParser.parse("لباست رو مشکی کن", now: now) == .companionLook(.blackShirt))
        #expect(DirectCommandParser.parse("eynaket ro dar biyar", now: now) == .companionLook(.glassesOff))
        #expect(DirectCommandParser.parse("lebaset ro abi kon", now: now) == .companionLook(.blueShirt))
        #expect(DirectCommandParser.parse("How do I take off my glasses?", now: now) == nil)

        guard case .createReminder(let title, let due, _)? = DirectCommandParser.parse("remind me to call mom tomorrow at 5 pm", now: now) else {
            Issue.record("Expected createReminder")
            return
        }
        #expect(title == "call mom")
        let dueDate = try #require(due)
        let dueComponents = Calendar.current.dateComponents([.hour, .minute, .day], from: dueDate)
        #expect(dueComponents.hour == 17)
        #expect(dueComponents.minute == 0)
        #expect(Calendar.current.isDate(dueDate, inSameDayAs: testDate(2026, 12, 18, 12, 0)))

        guard case .createReminder(let noDueTitle, let noDue, _)? = DirectCommandParser.parse("remind me to buy milk", now: now) else {
            Issue.record("Expected reminder without due date")
            return
        }
        #expect(noDueTitle == "buy milk")
        #expect(noDue == nil)
        #expect(DirectCommandParser.parse("remember that I like tea", now: now) == .rememberFact("I like tea"))

        guard case .createEvent(let eventTitle, let start, _, _, _)? = DirectCommandParser.parse("create an event called Standup tomorrow at 9:30 am", now: now) else {
            Issue.record("Expected createEvent")
            return
        }
        #expect(eventTitle == "Standup")
        let startComponents = Calendar.current.dateComponents([.hour, .minute], from: start)
        #expect(startComponents.hour == 9)
        #expect(startComponents.minute == 30)
        #expect(Calendar.current.isDate(start, inSameDayAs: testDate(2026, 12, 18, 12, 0)))

        guard case .createEvent(let meetingTitle, let meetingStart, _, _, _)? = DirectCommandParser.parse("schedule a meeting with Sara tomorrow at 3 pm", now: now) else {
            Issue.record("Expected scheduled event")
            return
        }
        #expect(meetingTitle == "meeting with Sara")
        #expect(Calendar.current.component(.hour, from: meetingStart) == 15)
        #expect(DirectCommandParser.parse("How do I create a calendar event?", now: now) == nil)

        // Timers and alarms
        #expect(DirectCommandParser.parse("set a timer for 5 minutes", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("5 minute timer", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("set a timer for 1 hour 30 minutes", now: now) == .setTimer(seconds: 5400, label: nil))
        #expect(DirectCommandParser.parse("remind me in 3 minutes", now: now) == .setTimer(seconds: 180, label: nil))
        #expect(DirectCommandParser.parse("wake me up in 45 seconds", now: now) == .setTimer(seconds: 45, label: nil))
        #expect(DirectCommandParser.parse("تایمر ۵ دقیقه", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("تایمر بذار برای ۵ دقیقه", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("یه تایمر ۲ ساعته بذار", now: now) == .setTimer(seconds: 7200, label: nil))
        #expect(DirectCommandParser.parse("timer bezar baraye 5 daghiqe", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("۵ دقیقه دیگه یادم بنداز", now: now) == .setTimer(seconds: 300, label: nil))
        #expect(DirectCommandParser.parse("Set a timer for 5 minutes called Tea", now: now) == .setTimer(seconds: 300, label: "tea"))
        #expect(DirectCommandParser.parse("Set a timer for 10 minutes called Pizza 2", now: now) == .setTimer(seconds: 600, label: "pizza 2"))
        #expect(DirectCommandParser.parse("set a timer for 15 minutes be esm focus", now: now) == .setTimer(seconds: 900, label: "focus"))
        #expect(DirectCommandParser.parse("set an alarm for 7:30 am", now: now) == .setAlarm(time: testDate(2026, 12, 18, 7, 30), label: nil))
        #expect(DirectCommandParser.parse("wake me up at 7 am", now: now) == .setAlarm(time: testDate(2026, 12, 18, 7, 0), label: nil))
        #expect(DirectCommandParser.parse("set an alarm for 7 pm", now: now) == .setAlarm(time: testDate(2026, 12, 17, 19, 0), label: nil))
        #expect(DirectCommandParser.parse("آلارم ساعت ۷ صبح", now: now) == .setAlarm(time: testDate(2026, 12, 18, 7, 0), label: nil))
        #expect(DirectCommandParser.parse("ساعت ۷ صبح آلارم بذار", now: now) == .setAlarm(time: testDate(2026, 12, 18, 7, 0), label: nil))
        #expect(DirectCommandParser.parse("alarm bezar saat 7", now: now) == .setAlarm(time: testDate(2026, 12, 18, 7, 0), label: nil))
        #expect(DirectCommandParser.parse("list timers", now: now) == .listTimers)
        #expect(DirectCommandParser.parse("what timers do I have", now: now) == .listTimers)
        #expect(DirectCommandParser.parse("تایمر‌هام رو نشون بده", now: now) == .listTimers)
        #expect(DirectCommandParser.parse("cancel the timer", now: now) == .cancelTimers(kind: "timer"))
        #expect(DirectCommandParser.parse("cancel my alarm", now: now) == .cancelTimers(kind: "alarm"))
        #expect(DirectCommandParser.parse("تایمر رو لغو کن", now: now) == .cancelTimers(kind: "timer"))
        #expect(DirectCommandParser.parse("آلارم رو لغو کن", now: now) == .cancelTimers(kind: "alarm"))
        #expect(DirectCommandParser.parse("timer ro cancel kon", now: now) == .cancelTimers(kind: "timer"))
        #expect(DirectCommandParser.parse("how do I set a timer?", now: now) == nil)
        guard case .createReminder(let timedTitle, let timedDue, _)? = DirectCommandParser.parse("remind me in 10 minutes to call mom", now: now) else {
            Issue.record("Expected timed reminder")
            return
        }
        #expect(timedTitle == "call mom")
        #expect(timedDue == now.addingTimeInterval(600))

        // Notes and task list
        #expect(DirectCommandParser.parse("note that I like tea", now: now) == .createNote("I like tea"))
        #expect(DirectCommandParser.parse("take a note: buy milk", now: now) == .createNote("buy milk"))
        #expect(DirectCommandParser.parse("write down call the bank", now: now) == .createNote("call the bank"))
        #expect(DirectCommandParser.parse("یادداشت کن خرید نان", now: now) == .createNote("خرید نان"))
        #expect(DirectCommandParser.parse("yaddasht kon buy milk", now: now) == .createNote("buy milk"))
        #expect(DirectCommandParser.parse("show my notes", now: now) == .listNotes)
        #expect(DirectCommandParser.parse("what are my notes", now: now) == .listNotes)
        #expect(DirectCommandParser.parse("یادداشت‌هام رو نشون بده", now: now) == .listNotes)
        #expect(DirectCommandParser.parse("delete note buy milk", now: now) == .deleteNote("buy milk"))
        #expect(DirectCommandParser.parse("یادداشت خرید نان رو پاک کن", now: now) == .deleteNote("خرید نان"))
        #expect(DirectCommandParser.parse("add task pay rent", now: now) == .addTask("pay rent"))
        #expect(DirectCommandParser.parse("add buy milk to my task list", now: now) == .addTask("buy milk"))
        #expect(DirectCommandParser.parse("put call mom on my to-do list", now: now) == .addTask("call mom"))
        #expect(DirectCommandParser.parse("تسک پرداخت اجاره رو اضافه کن", now: now) == .addTask("پرداخت اجاره"))
        #expect(DirectCommandParser.parse("به لیست کارهام اضافه کن خرید نان", now: now) == .addTask("خرید نان"))
        #expect(DirectCommandParser.parse("task ezafe kon pay rent", now: now) == .addTask("pay rent"))
        #expect(DirectCommandParser.parse("show my tasks", now: now) == .listTasks)
        #expect(DirectCommandParser.parse("what's on my to-do list", now: now) == .listTasks)
        #expect(DirectCommandParser.parse("لیست کارهام رو نشون بده", now: now) == .listTasks)
        #expect(DirectCommandParser.parse("mark pay rent as done", now: now) == .completeTask("pay rent"))
        #expect(DirectCommandParser.parse("complete task pay rent", now: now) == .completeTask("pay rent"))
        #expect(DirectCommandParser.parse("تسک پرداخت اجاره رو انجام دادم", now: now) == .completeTask("پرداخت اجاره"))
        #expect(DirectCommandParser.parse("task pay rent ro tamam kardam", now: now) == .completeTask("pay rent"))
        #expect(DirectCommandParser.parse("delete task pay rent", now: now) == .deleteTask("pay rent"))
        #expect(DirectCommandParser.parse("تسک پرداخت اجاره رو پاک کن", now: now) == .deleteTask("پرداخت اجاره"))
        #expect(DirectCommandParser.parse("remember that I like tea", now: now) == .rememberFact("I like tea"))

        // Translation
        #expect(DirectCommandParser.parse("translate hello to persian", now: now) == .translate(text: "hello", to: "persian"))
        #expect(DirectCommandParser.parse("how do you say thank you in farsi?", now: now) == .translate(text: "thank you", to: "persian"))
        #expect(DirectCommandParser.parse("translate سلام to english", now: now) == .translate(text: "سلام", to: "english"))
        #expect(DirectCommandParser.parse("ترجمه کن سلام به انگلیسی", now: now) == .translate(text: "سلام", to: "english"))
        #expect(DirectCommandParser.parse("خداحافظ رو به انگلیسی ترجمه کن", now: now) == .translate(text: "خداحافظ", to: "english"))
        #expect(DirectCommandParser.parse("سلام به انگلیسی چی میشه", now: now) == .translate(text: "سلام", to: "english"))
        #expect(DirectCommandParser.parse("hello ro be farsi tarjome kon", now: now) == .translate(text: "hello", to: "persian"))
        #expect(DirectCommandParser.parse("be english chi mishe hello", now: now) == .translate(text: "hello", to: "english"))
        #expect(DirectCommandParser.parse("what is the weather in Tehran?", now: now) == nil)

        // Unit conversion
        #expect(DirectCommandParser.parse("convert 10 km to miles", now: now) == .convertUnits(value: 10, from: "km", to: "mi"))
        #expect(DirectCommandParser.parse("10 km in miles", now: now) == .convertUnits(value: 10, from: "km", to: "mi"))
        #expect(DirectCommandParser.parse("how many miles are in 10 km?", now: now) == .convertUnits(value: 10, from: "km", to: "mi"))
        #expect(DirectCommandParser.parse("how many pounds is 2 kg", now: now) == .convertUnits(value: 2, from: "kg", to: "lb"))
        #expect(DirectCommandParser.parse("100 c to f", now: now) == .convertUnits(value: 100, from: "c", to: "f"))
        #expect(DirectCommandParser.parse("۱۰ کیلومتر رو به مایل تبدیل کن", now: now) == .convertUnits(value: 10, from: "km", to: "mi"))
        #expect(DirectCommandParser.parse("۱۰ کیلومتر چند مایله", now: now) == .convertUnits(value: 10, from: "km", to: "mi"))
        #expect(DirectCommandParser.parse("۱۰ کیلو چند پونده", now: now) == .convertUnits(value: 10, from: "kg", to: "lb"))
        #expect(DirectCommandParser.parse("10 kg ro be pound tabdil kon", now: now) == .convertUnits(value: 10, from: "kg", to: "lb"))
        #expect(DirectCommandParser.parse("10 kg chand pounde", now: now) == .convertUnits(value: 10, from: "kg", to: "lb"))
        #expect(DirectCommandParser.parse("تبدیل کن ۵ کیلومتر به متر", now: now) == .convertUnits(value: 5, from: "km", to: "m"))
        #expect(DirectCommandParser.parse("how many cats do I have?", now: now) == nil)
    }

    @Test("Direct parser handles inbox summaries and live info commands")
    func inboxAndLiveIntents() {
        let now = testDate(2026, 12, 17, 10, 0)
        #expect(DirectCommandParser.parse("summarize my email", now: now) == .summarizeInbox(channel: "email", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("check my messages", now: now) == .summarizeInbox(channel: "messages", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("summarize my emails from Alice", now: now) == .summarizeInbox(channel: "email", query: "Alice", limit: nil))
        #expect(DirectCommandParser.parse("what's in my inbox", now: now) == .summarizeInbox(channel: "email", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("suggest a reply to my last email", now: now) == .suggestReply(channel: "email", query: nil))
        #expect(DirectCommandParser.parse("suggest a reply to my last message from Alex", now: now) == .suggestReply(channel: "messages", query: "Alex"))
        #expect(DirectCommandParser.parse("خلاصه ایمیل‌هام رو بگو", now: now) == .summarizeInbox(channel: "email", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("پیام‌هام رو خلاصه کن", now: now) == .summarizeInbox(channel: "messages", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("پیشنهاد جواب ایمیل آخر", now: now) == .suggestReply(channel: "email", query: nil))
        #expect(DirectCommandParser.parse("email ham ro kholase kon", now: now) == .summarizeInbox(channel: "email", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("payam ham ro kholase kon", now: now) == .summarizeInbox(channel: "messages", query: nil, limit: nil))
        #expect(DirectCommandParser.parse("how do I summarize my email?", now: now) == nil)

        #expect(DirectCommandParser.parse("will it rain in Tehran tomorrow", now: now) == .rainAlert(location: "Tehran", when: "tomorrow"))
        #expect(DirectCommandParser.parse("will it rain today", now: now) == .rainAlert(location: nil, when: "today"))
        #expect(DirectCommandParser.parse("rain alert in Tehran", now: now) == .rainAlert(location: "Tehran", when: nil))
        #expect(DirectCommandParser.parse("should I take an umbrella in Tehran tomorrow", now: now) == .rainAlert(location: "Tehran", when: "tomorrow"))
        #expect(DirectCommandParser.parse("هشدار باران تهران", now: now) == .rainAlert(location: "تهران", when: nil))
        #expect(DirectCommandParser.parse("فردا باران می‌آید", now: now) == .rainAlert(location: nil, when: "tomorrow"))
        #expect(DirectCommandParser.parse("farda baran miad", now: now) == .rainAlert(location: nil, when: "tomorrow"))

        #expect(DirectCommandParser.parse("traffic from Tehran to Karaj", now: now) == .traffic(origin: "Tehran", destination: "Karaj"))
        #expect(DirectCommandParser.parse("how's traffic to work", now: now) == .traffic(origin: nil, destination: "work"))
        #expect(DirectCommandParser.parse("drive from home to office", now: now) == .traffic(origin: "home", destination: "office"))
        #expect(DirectCommandParser.parse("ترافیک از تهران تا کرج", now: now) == .traffic(origin: "تهران", destination: "کرج"))
        #expect(DirectCommandParser.parse("trafik az tehran ta karaj", now: now) == .traffic(origin: "tehran", destination: "karaj"))

        #expect(DirectCommandParser.parse("how much is 100 dollars in euros", now: now) == .currencyRate(amount: 100, from: "USD", to: "EUR"))
        #expect(DirectCommandParser.parse("100 usd to eur", now: now) == .currencyRate(amount: 100, from: "USD", to: "EUR"))
        #expect(DirectCommandParser.parse("dollar rate", now: now) == .currencyRate(amount: nil, from: "USD", to: "IRR"))
        #expect(DirectCommandParser.parse("price of dollar", now: now) == .currencyRate(amount: nil, from: "USD", to: "IRR"))
        #expect(DirectCommandParser.parse("قیمت دلار", now: now) == .currencyRate(amount: nil, from: "USD", to: "IRR"))
        #expect(DirectCommandParser.parse("۱۰۰ دلار چند یورو است", now: now) == .currencyRate(amount: 100, from: "USD", to: "EUR"))
        #expect(DirectCommandParser.parse("gheymat dollar", now: now) == .currencyRate(amount: nil, from: "USD", to: "IRR"))
        #expect(DirectCommandParser.parse("100 dollar chand euro", now: now) == .currencyRate(amount: 100, from: "USD", to: "EUR"))

        #expect(DirectCommandParser.parse("stock price of Apple", now: now) == .stockPrice(symbol: "Apple"))
        #expect(DirectCommandParser.parse("how's AAPL stock doing", now: now) == .stockPrice(symbol: "AAPL"))
        #expect(DirectCommandParser.parse("Apple stock price", now: now) == .stockPrice(symbol: "Apple"))
        #expect(DirectCommandParser.parse("قیمت سهام اپل", now: now) == .stockPrice(symbol: "اپل"))
        #expect(DirectCommandParser.parse("سهام تسلا چنده", now: now) == .stockPrice(symbol: "تسلا"))
        #expect(DirectCommandParser.parse("gheymat saham apple", now: now) == .stockPrice(symbol: "apple"))
        #expect(DirectCommandParser.parse("price of oil", now: now) == nil)
        #expect(DirectCommandParser.parse("traffic", now: now) == nil)
    }

    @Test("Direct parser handles HomeKit commands")
    func homeIntents() {
        let now = testDate(2026, 12, 17, 10, 0)

        #expect(DirectCommandParser.parse("turn on the living room light", now: now) == .setHomePower(device: "living room", kind: "light", on: true))
        #expect(DirectCommandParser.parse("turn off all the lights", now: now) == .setHomePower(device: "all", kind: "light", on: false))
        #expect(DirectCommandParser.parse("switch on the bedroom lamp", now: now) == .setHomePower(device: "bedroom", kind: "light", on: true))
        #expect(DirectCommandParser.parse("turn the kitchen light off", now: now) == .setHomePower(device: "kitchen", kind: "light", on: false))
        #expect(DirectCommandParser.parse("lights off", now: now) == .setHomePower(device: "all", kind: "light", on: false))
        #expect(DirectCommandParser.parse("چراغ پذیرایی رو روشن کن", now: now) == .setHomePower(device: "پذیرایی", kind: "light", on: true))
        #expect(DirectCommandParser.parse("همه چراغ‌ها رو خاموش کن", now: now) == .setHomePower(device: "all", kind: "light", on: false))
        #expect(DirectCommandParser.parse("چراغ‌ها رو خاموش کن", now: now) == .setHomePower(device: "all", kind: "light", on: false))
        #expect(DirectCommandParser.parse("cheragh otagh ro roshan kon", now: now) == .setHomePower(device: "otagh", kind: "light", on: true))

        #expect(DirectCommandParser.parse("list my lights", now: now) == .listHomeDevices(kind: "light"))
        #expect(DirectCommandParser.parse("show my home", now: now) == .listHomeDevices(kind: nil))
        #expect(DirectCommandParser.parse("چراغ‌ها رو نشون بده", now: now) == .listHomeDevices(kind: "light"))
        #expect(DirectCommandParser.parse("list scenes", now: now) == .listHomeScenes)
        #expect(DirectCommandParser.parse("show my scenes", now: now) == .listHomeScenes)
        #expect(DirectCommandParser.parse("صحنه‌های خانه رو نشون بده", now: now) == .listHomeScenes)
        #expect(DirectCommandParser.parse("scene ha ro neshon bede", now: now) == .listHomeScenes)

        #expect(DirectCommandParser.parse("set the living room light to 50%", now: now) == .setHomeBrightness(device: "living room", percent: 50))
        #expect(DirectCommandParser.parse("dim the bedroom lights to 20", now: now) == .setHomeBrightness(device: "bedroom", percent: 20))
        #expect(DirectCommandParser.parse("set brightness of the living room light to 30%", now: now) == .setHomeBrightness(device: "living room", percent: 30))
        #expect(DirectCommandParser.parse("چراغ پذیرایی رو ۵۰ درصد کن", now: now) == .setHomeBrightness(device: "پذیرایی", percent: 50))
        #expect(DirectCommandParser.parse("نور اتاق رو ۳۰ درصد کن", now: now) == .setHomeBrightness(device: "اتاق", percent: 30))
        #expect(DirectCommandParser.parse("cheragh otagh ro 40 darsad kon", now: now) == .setHomeBrightness(device: "otagh", percent: 40))

        #expect(DirectCommandParser.parse("set the thermostat to 22", now: now) == .setHomeTemperature(device: "all", celsius: 22))
        #expect(DirectCommandParser.parse("set the living room thermostat to 72 f", now: now) == .setHomeTemperature(device: "living room", celsius: 22.2))
        #expect(DirectCommandParser.parse("ترموستات رو ۲۲ کن", now: now) == .setHomeTemperature(device: "all", celsius: 22))
        #expect(DirectCommandParser.parse("دمای اتاق رو ۲۳ درجه کن", now: now) == .setHomeTemperature(device: "اتاق", celsius: 23))
        #expect(DirectCommandParser.parse("termostat otagh ro 22 kon", now: now) == .setHomeTemperature(device: "otagh", celsius: 22))

        #expect(DirectCommandParser.parse("run the movie night scene", now: now) == .runHomeScene(name: "movie night"))
        #expect(DirectCommandParser.parse("activate good night", now: now) == .runHomeScene(name: "good night"))
        #expect(DirectCommandParser.parse("صحنه فیلم رو اجرا کن", now: now) == .runHomeScene(name: "فیلم"))
        #expect(DirectCommandParser.parse("scene film ro ejra kon", now: now) == .runHomeScene(name: "film"))

        #expect(DirectCommandParser.parse("how do I turn on the light", now: now) == nil)
        #expect(DirectCommandParser.parse("the light is nice", now: now) == nil)
    }

    @Test("HomeKit direct commands run through the homekit tool")
    func homeDirectExecution() async throws {
        let now = testDate(2026, 12, 17, 10, 0)
        let provider = MockLLMProvider(id: "mlx", tier: .mlxLocal)
        let recorder = DirectCallRecorder()
        let registry = ToolRegistry(tools: [
            FakeDirectTool(id: "homekit", name: "homekit", description: "Home", recorder: recorder),
        ])
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            now: { now }
        )
        let cases: [(String, String)] = [
            ("turn on the living room light", "Turned on living room (Living Room)."),
            ("turn off all the lights", "Turned off 2 lights."),
            ("set the living room light to 50%", "Set living room (Living Room) to 50% brightness."),
            ("set the living room thermostat to 22", "Set living room (Hall) to 22°C."),
            ("run the movie night scene", "Ran scene 'movie night'."),
            ("list my lights", "Lights:\n• Living Room Light (Living Room) — on, 80%"),
            ("list scenes", "Home scenes:\n• Movie Night\n• Good Morning"),
        ]
        for (command, expected) in cases {
            let events = await collect(await manager.send(command))
            guard case .completed(let reply)? = events.last else {
                Issue.record("Expected completed reply for \(command)")
                return
            }
            #expect(reply.content == expected)
        }
        let calls = await recorder.recorded()
        #expect(calls.count == cases.count)
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "set_power" && $0.arguments.optionalString("device") == "living room" && $0.arguments.optionalString("kind") == "light" && $0.arguments.optionalBool("on") == true })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "set_power" && $0.arguments.optionalString("device") == "all" && $0.arguments.optionalBool("on") == false })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "set_brightness" && $0.arguments.optionalString("device") == "living room" && $0.arguments.optionalInt("percent") == 50 })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "set_temperature" && $0.arguments.optionalString("device") == "living room" && $0.arguments.optionalDouble("temperature") == 22 && $0.arguments.optionalString("unit") == "celsius" })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "run_scene" && $0.arguments.optionalString("scene") == "movie night" })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "list_devices" && $0.arguments.optionalString("kind") == "light" })
        #expect(calls.contains { $0.name == "homekit" && $0.arguments.optionalString("action") == "list_scenes" })
        let requests = await provider.state.recordedRequests()
        #expect(requests.allSatisfy { $0.systemPrompt.contains("You summarize conversations") })
    }

    @Test("Direct search, settings, media, and calendar commands bypass the model")
    func directToolExecution() async throws {
        let now = testDate(2026, 12, 17, 10, 0)
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("Model answer"), .completed(text: "Model answer")]]
        )
        let recorder = DirectCallRecorder()
        let registry = ToolRegistry(tools: [
            FakeDirectTool(id: "web_search", name: "web_search", description: "Search", recorder: recorder),
            FakeDirectTool(id: "system_settings", name: "open_settings", description: "Settings", recorder: recorder),
            FakeDirectTool(id: "media_control", name: "media_control", description: "Media", recorder: recorder),
            FakeDirectTool(id: "move_steve", name: "move_steve", description: "Move Steve", recorder: recorder),
            FakeDirectTool(id: "steve_action", name: "steve_action", description: "Steve Action", recorder: recorder),
            FakeDirectTool(id: "steve_look", name: "steve_look", description: "Steve Look", recorder: recorder),
            FakeDirectTool(id: "timer", name: "timer", description: "Timer", recorder: recorder),
            FakeDirectTool(id: "notes_tasks", name: "notes_tasks", description: "Notes", recorder: recorder),
            FakeDirectTool(id: "translate", name: "translate", description: "Translate", recorder: recorder),
            FakeDirectTool(id: "unit_conversion", name: "unit_conversion", description: "Units", recorder: recorder),
            FakeDirectTool(id: "live_info", name: "live_info", description: "Live Info", recorder: recorder),
            FakeDirectTool(id: "inbox", name: "inbox", description: "Inbox", recorder: recorder),
            FakeDirectTool(id: "calendar", name: "calendar", description: "Calendar", recorder: recorder),
        ])
        let approval = ApprovalRecorder(approved: true)
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: registry,
            approvalPolicy: .standard,
            approvalHandler: { request in await approval.handle(request) },
            now: { now }
        )

        let searchEvents = await collect(await manager.send("search the web for swift"))
        guard case .completed(let searchReply)? = searchEvents.last else {
            Issue.record("Expected completed search reply")
            return
        }
        #expect(searchReply.content == "The Swift language.")

        let settingsEvents = await collect(await manager.send("open wifi settings"))
        guard case .completed(let settingsReply)? = settingsEvents.last else {
            Issue.record("Expected completed settings reply")
            return
        }
        #expect(settingsReply.content == "Opened Wi-Fi settings.")

        let mediaEvents = await collect(await manager.send("pause the music"))
        guard case .completed(let mediaReply)? = mediaEvents.last else {
            Issue.record("Expected completed media reply")
            return
        }
        #expect(mediaReply.content == "Toggled music playback.")

        let moveEvents = await collect(await manager.send("You should move to the corner"))
        #expect(!moveEvents.contains { event in
            if case .toolApprovalRequested = event { return true }
            return false
        })
        guard case .completed(let moveReply)? = moveEvents.last else {
            Issue.record("Expected completed move reply")
            return
        }
        #expect(moveReply.content == "Moved Steve to the bottom_right.")
        let moveCornerEvents = await collect(await manager.send("go to the top left corner"))
        guard case .completed(let moveCornerReply)? = moveCornerEvents.last else {
            Issue.record("Expected completed corner reply")
            return
        }
        #expect(moveCornerReply.content == "Moved Steve to the top_left.")

        let actionEvents = await collect(await manager.send("turn around"))
        guard case .completed(let actionReply)? = actionEvents.last else {
            Issue.record("Expected completed action reply")
            return
        }
        #expect(actionReply.content == "Action spin.")
        let lookEvents = await collect(await manager.send("take off your glasses"))
        guard case .completed(let lookReply)? = lookEvents.last else {
            Issue.record("Expected completed look reply")
            return
        }
        #expect(lookReply.content == "Look glasses_off.")

        let timerEvents = await collect(await manager.send("set a timer for 5 minutes"))
        guard case .completed(let timerReply)? = timerEvents.last else {
            Issue.record("Expected completed timer reply")
            return
        }
        #expect(timerReply.content == "Timer set.")
        let alarmEvents = await collect(await manager.send("set an alarm for 7:30 am"))
        guard case .completed(let alarmReply)? = alarmEvents.last else {
            Issue.record("Expected completed alarm reply")
            return
        }
        #expect(alarmReply.content == "Alarm set.")
        let cancelEvents = await collect(await manager.send("cancel the timer"))
        guard case .completed(let cancelReply)? = cancelEvents.last else {
            Issue.record("Expected completed cancel reply")
            return
        }
        #expect(cancelReply.content == "Canceled 1 timer.")

        let noteEvents = await collect(await manager.send("note that buy milk"))
        guard case .completed(let noteReply)? = noteEvents.last else {
            Issue.record("Expected completed note reply")
            return
        }
        #expect(noteReply.content == "Saved note 'buy milk'.")
        let taskEvents = await collect(await manager.send("show my tasks"))
        guard case .completed(let taskReply)? = taskEvents.last else {
            Issue.record("Expected completed task list reply")
            return
        }
        #expect(taskReply.content == "Your tasks:")
        let taskDoneEvents = await collect(await manager.send("mark pay rent as done"))
        guard case .completed(let taskDoneReply)? = taskDoneEvents.last else {
            Issue.record("Expected completed task reply")
            return
        }
        #expect(taskDoneReply.content == "Marked task 'pay rent' as done.")

        let translateEvents = await collect(await manager.send("translate hello to persian"))
        guard case .completed(let translateReply)? = translateEvents.last else {
            Issue.record("Expected completed translation reply")
            return
        }
        #expect(translateReply.content == "\"hello\" in persian is \"سلام\".")
        let convertEvents = await collect(await manager.send("convert 10 km to miles"))
        guard case .completed(let convertReply)? = convertEvents.last else {
            Issue.record("Expected completed conversion reply")
            return
        }
        #expect(convertReply.content == "10 kilometers is 6.214 miles.")

        let inboxEvents = await collect(await manager.send("summarize my email"))
        guard case .completed(let inboxReply)? = inboxEvents.last else {
            Issue.record("Expected completed inbox reply")
            return
        }
        #expect(inboxReply.content.contains("Recent emails (1):"))
        #expect(inboxReply.content.contains("Alice"))
        let messageEvents = await collect(await manager.send("check my messages"))
        guard case .completed(let messageReply)? = messageEvents.last else {
            Issue.record("Expected completed messages reply")
            return
        }
        #expect(messageReply.content.contains("Recent messages (1):"))
        let suggestEvents = await collect(await manager.send("suggest a reply to my last email"))
        guard case .completed(let suggestReply)? = suggestEvents.last else {
            Issue.record("Expected completed suggest reply")
            return
        }
        #expect(suggestReply.content.contains("Suggested reply: Thanks for reaching out. That time works for me."))
        let rainEvents = await collect(await manager.send("will it rain in Tehran tomorrow"))
        guard case .completed(let rainReply)? = rainEvents.last else {
            Issue.record("Expected completed rain reply")
            return
        }
        #expect(rainReply.content.contains("Rain alert for Tehran"))
        let trafficEvents = await collect(await manager.send("traffic from Tehran to Karaj"))
        guard case .completed(let trafficReply)? = trafficEvents.last else {
            Issue.record("Expected completed traffic reply")
            return
        }
        #expect(trafficReply.content.contains("Driving from Tehran to Karaj"))
        let currencyEvents = await collect(await manager.send("how much is 100 dollars in euros"))
        guard case .completed(let currencyReply)? = currencyEvents.last else {
            Issue.record("Expected completed currency reply")
            return
        }
        #expect(currencyReply.content.contains("USD"))
        #expect(currencyReply.content.contains("EUR"))
        let stockEvents = await collect(await manager.send("stock price of Apple"))
        guard case .completed(let stockReply)? = stockEvents.last else {
            Issue.record("Expected completed stock reply")
            return
        }
        #expect(stockReply.content.contains("AAPL"))

        let reminderEvents = await collect(await manager.send("remind me to call mom tomorrow at 5 pm"))
        #expect(reminderEvents.contains { event in
            if case .toolApprovalRequested(let request) = event { return request.title == "Create reminder" }
            return false
        })
        guard case .completed(let reminderReply)? = reminderEvents.last else {
            Issue.record("Expected completed reminder reply")
            return
        }
        #expect(reminderReply.content == "Created reminder 'call mom'.")

        // Direct commands never ask the model for an answer. A long direct
        // conversation can only trigger the background history summary.
        let modelRequests = await provider.state.recordedRequests()
        #expect(modelRequests.allSatisfy { $0.systemPrompt.contains("You summarize conversations") })
        let calls = await recorder.recorded()
        #expect(calls.contains { $0.name == "web_search" && $0.arguments.optionalString("query") == "swift" })
        #expect(calls.contains { $0.name == "open_settings" && $0.arguments.optionalString("pane") == "wifi" })
        #expect(calls.contains { $0.name == "media_control" && $0.arguments.optionalString("action") == "pause" })
        #expect(calls.contains { $0.name == "move_steve" && $0.arguments.optionalString("position") == "bottom_right" })
        #expect(calls.contains { $0.name == "move_steve" && $0.arguments.optionalString("position") == "top_left" })
        #expect(calls.contains { $0.name == "steve_action" && $0.arguments.optionalString("action") == "spin" })
        #expect(calls.contains { $0.name == "steve_look" && $0.arguments.optionalString("change") == "glasses_off" })
        #expect(calls.contains { $0.name == "timer" && $0.arguments.optionalString("action") == "set_timer" && Int($0.arguments.optionalDouble("duration_seconds") ?? 0) == 300 })
        #expect(calls.contains { $0.name == "timer" && $0.arguments.optionalString("action") == "set_alarm" && $0.arguments.optionalString("time") == "2026-12-18 07:30" })
        #expect(calls.contains { $0.name == "timer" && $0.arguments.optionalString("action") == "cancel" && $0.arguments.optionalString("kind") == "timer" })
        #expect(calls.contains { $0.name == "notes_tasks" && $0.arguments.optionalString("action") == "add_note" && $0.arguments.optionalString("text") == "buy milk" })
        #expect(calls.contains { $0.name == "notes_tasks" && $0.arguments.optionalString("action") == "list_tasks" })
        #expect(calls.contains { $0.name == "notes_tasks" && $0.arguments.optionalString("action") == "complete_task" && $0.arguments.optionalString("text") == "pay rent" })
        #expect(calls.contains { $0.name == "translate" && $0.arguments.optionalString("text") == "hello" && $0.arguments.optionalString("to") == "persian" })
        #expect(calls.contains { $0.name == "unit_conversion" && $0.arguments.optionalDouble("value") == 10 && $0.arguments.optionalString("from") == "km" && $0.arguments.optionalString("to") == "mi" })
        #expect(calls.contains { $0.name == "inbox" && $0.arguments.optionalString("action") == "summarize_email" })
        #expect(calls.contains { $0.name == "inbox" && $0.arguments.optionalString("action") == "summarize_messages" })
        #expect(calls.contains { $0.name == "inbox" && $0.arguments.optionalString("action") == "suggest_reply" && $0.arguments.optionalString("channel") == "email" })
        #expect(calls.contains { $0.name == "live_info" && $0.arguments.optionalString("action") == "rain" && $0.arguments.optionalString("location") == "Tehran" && $0.arguments.optionalString("when") == "tomorrow" })
        #expect(calls.contains { $0.name == "live_info" && $0.arguments.optionalString("action") == "traffic" && $0.arguments.optionalString("origin") == "Tehran" && $0.arguments.optionalString("destination") == "Karaj" })
        #expect(calls.contains { $0.name == "live_info" && $0.arguments.optionalString("action") == "exchange_rate" && $0.arguments.optionalString("from") == "USD" && $0.arguments.optionalString("to") == "EUR" && $0.arguments.optionalDouble("amount") == 100 })
        #expect(calls.contains { $0.name == "live_info" && $0.arguments.optionalString("action") == "stock_price" && $0.arguments.optionalString("symbol") == "Apple" })
        let reminderCall = try #require(calls.first { $0.name == "calendar" })
        #expect(reminderCall.arguments.optionalString("action") == "create_reminder")
        #expect(reminderCall.arguments.optionalString("title") == "call mom")
        #expect(reminderCall.arguments.optionalString("start") == "2026-12-18 17:00")
    }

    @Test("Declined direct reminder does not run")
    func declinedDirectReminder() async {
        let now = testDate(2026, 12, 17, 10, 0)
        let recorder = DirectCallRecorder()
        let registry = ToolRegistry(tools: [
            FakeDirectTool(id: "calendar", name: "calendar", description: "Calendar", recorder: recorder),
        ])
        let approval = ApprovalRecorder(approved: false)
        let manager = ConversationManager(
            router: AIRouter(providers: [MockLLMProvider(id: "mlx", tier: .mlxLocal)]),
            registry: registry,
            approvalPolicy: .standard,
            approvalHandler: { request in await approval.handle(request) },
            now: { now }
        )
        let events = await collect(await manager.send("remind me to call mom tomorrow at 5 pm"))
        #expect(await recorder.recorded().isEmpty)
        #expect(await approval.recorded().count == 1)
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected completed reply")
            return
        }
        #expect(reply.content == "Okay, I didn't create that.")
    }

    @Test("Tool selector sends only relevant tools and reuses tools for short follow-ups")
    func toolSelection() {
        let tools = [
            ToolDescriptor(id: "weather", name: "get_weather", description: "Weather", parameters: .object()),
            ToolDescriptor(id: "web_search", name: "web_search", description: "Search", parameters: .object()),
            ToolDescriptor(id: "app_launcher", name: "open_app", description: "Open", parameters: .object()),
        ]
        #expect(ToolSelector.select(from: tools, for: "How are you?").isEmpty)
        #expect(ToolSelector.select(from: tools, for: "Weather in Tehran?").map(\.name) == ["get_weather"])
        let questionTools = ToolSelector.select(from: tools, for: "What's the weather in Tehran?").map(\.name)
        #expect(questionTools.contains("get_weather"))
        #expect(!questionTools.contains("open_app"))
        #expect(ToolSelector.select(from: tools, for: "Search for the latest Swift news").map(\.name) == ["web_search"])
        #expect(ToolSelector.select(from: tools, for: "Open Safari").map(\.name) == ["open_app"])
        #expect(ToolSelector.select(from: tools, for: "and tomorrow?", previous: ["get_weather"]).map(\.name) == ["get_weather"])
        #expect(ToolSelector.select(from: tools, for: "Tell me a joke about cats").isEmpty)
        #expect(ToolSelector.select(from: tools, for: "هوا تهران چطوره").map(\.name).contains("get_weather"))
        #expect(ToolSelector.select(from: tools, for: "اخبار امروز چیه").map(\.name).contains("web_search"))

        let phaseTwoTools = [
            ToolDescriptor(id: "timer", name: "timer", description: "Timer", parameters: .object()),
            ToolDescriptor(id: "notes_tasks", name: "notes_tasks", description: "Notes", parameters: .object()),
            ToolDescriptor(id: "translate", name: "translate", description: "Translate", parameters: .object()),
            ToolDescriptor(id: "unit_conversion", name: "unit_conversion", description: "Units", parameters: .object()),
            ToolDescriptor(id: "live_info", name: "live_info", description: "Live Info", parameters: .object()),
            ToolDescriptor(id: "inbox", name: "inbox", description: "Inbox", parameters: .object()),
            ToolDescriptor(id: "homekit", name: "homekit", description: "HomeKit", parameters: .object()),
        ]
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Set a timer for 5 minutes").map(\.name) == ["timer"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Show my tasks").map(\.name) == ["notes_tasks"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Translate hello to Persian").map(\.name) == ["translate"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Convert 10 km to miles").map(\.name) == ["unit_conversion"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Will it rain in Tehran tomorrow?").map(\.name) == ["live_info"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Traffic from Tehran to Karaj").map(\.name) == ["live_info"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Summarize my email").map(\.name) == ["inbox"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "خلاصه پیام‌هام رو بگو").map(\.name) == ["inbox"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Turn on the living room light").map(\.name) == ["homekit"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Set the thermostat to 22").map(\.name) == ["homekit"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "Run the movie night scene").map(\.name) == ["homekit"])
        #expect(ToolSelector.select(from: phaseTwoTools, for: "چراغ‌ها رو خاموش کن").map(\.name) == ["homekit"])
    }

    @Test("Language detection and reply instructions handle Persian and Finglish")
    func languageDetection() {
        #expect(LanguageDetector.detect("سلام، حال شما چطوره؟") == .persian)
        #expect(LanguageDetector.detect("Calculator ro baz kon") == .finglish)
        #expect(LanguageDetector.detect("Salam, chetori?") == .finglish)
        #expect(LanguageDetector.detect("Salam") == .finglish)
        #expect(LanguageDetector.detect("paytakht faranse kojast?") == .finglish)
        #expect(LanguageDetector.detect("How are you?") == .english)
        #expect(LanguageDetector.detect("Tell me a short fact about cats.") == .english)
        #expect(LanguageDetector.persianSystemPrompt(for: .persian).contains("فقط به زبان فارسی"))
        #expect(LanguageDetector.persianSystemPrompt(for: .finglish).contains("فقط به زبان فارسی"))
        #expect(!LanguageDetector.persianSystemPrompt(for: .persian).contains("Qwen"))
        #expect(LanguageDetector.persianSystemPrompt(for: .persian).count < 200)
    }

    @Test("Memory extractor stores names and preferences only")
    func memoryExtraction() {
        #expect(MemoryExtractor.extract(from: "My name is Sara") == ["The user's name is Sara."])
        #expect(MemoryExtractor.extract(from: "remember that I prefer dark mode") == ["The user prefers dark mode."])
        #expect(MemoryExtractor.extract(from: "I like green tea") == ["The user likes green tea."])
        #expect(MemoryExtractor.extract(from: "I'm allergic to peanuts") == ["The user is allergic to peanuts."])
        #expect(MemoryExtractor.extract(from: "What is my name?") == [])
        #expect(MemoryExtractor.extract(from: "remind me to call mom") == [])
        #expect(MemoryExtractor.extract(from: "How are you?") == [])
    }

    @Test("Long conversations are summarized for the next request")
    func conversationSummary() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [
                [.token("First answer."), .completed(text: "First answer.")],
                [.token("Second answer."), .completed(text: "Second answer.")],
                [.token("User likes tea and plans a trip."), .completed(text: "User likes tea and plans a trip.")],
                [.token("Sure."), .completed(text: "Sure.")],
            ]
        )
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            configuration: ConversationConfiguration(historyLimit: 4)
        )
        _ = await collect(await manager.send("one"))
        _ = await collect(await manager.send("two"))
        _ = await collect(await manager.send("three"))
        let requests = await provider.state.recordedRequests()
        #expect(requests.count == 4)
        let summaryRequest = try #require(requests.first { $0.systemPrompt.contains("You summarize conversations") })
        #expect(summaryRequest.tools.isEmpty)
        let answerRequest = try #require(requests.last)
        #expect(answerRequest.systemPrompt.contains("User likes tea and plans a trip."))
        #expect(answerRequest.messages.count <= 4)
    }

    @Test("Model catalog recommends the multilingual 4B model on 16 GB and keeps 1.5B as fallback")
    func modelRecommendation() {
        let eightGB: UInt64 = 8 * 1024 * 1024 * 1024
        let sixteenGB: UInt64 = 16 * 1024 * 1024 * 1024
        #expect(MLXModelCatalog.recommendedModelID(forRAMBytes: eightGB) == MLXModelCatalog.recommendedModelID)
        #expect(MLXModelCatalog.recommendedModelID(forRAMBytes: sixteenGB) == MLXModelCatalog.higherQualityModelID)
        #expect(MLXModelCatalog.higherQualityModelID == "mlx-community/Qwen3-4B-Instruct-2507-4bit")
        #expect(MLXModelCatalog.curated.contains { $0.id == MLXModelCatalog.higherQualityModelID })
        #expect(MLXModelCatalog.curated.contains { $0.id == "mlx-community/Qwen2.5-3B-Instruct-4bit" })
    }
}

@Suite("Persian replies and fallbacks")
struct PersianReplyTests {
    @Test("Persian and Finglish small talk gets a clear reply without the model")
    func persianSmallTalk() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("garbage"), .completed(text: "garbage")]]
        )
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: ToolRegistry())

        let persian = await collect(await manager.send("سلام، حالت چطوره؟"))
        guard case .completed(let persianReply)? = persian.last else {
            Issue.record("Expected a Persian completed reply")
            return
        }
        #expect(persianReply.content == "سلام! خوبم، ممنون. تو چطوری؟")

        let finglish = await collect(await manager.send("Salam, chetori?"))
        guard case .completed(let finglishReply)? = finglish.last else {
            Issue.record("Expected a Finglish completed reply")
            return
        }
        #expect(finglishReply.content == "سلام! خوبم، ممنون. تو چطوری؟")

        let math = await collect(await manager.send("۲+۲ چند میشه؟"))
        guard case .completed(let mathReply)? = math.last else {
            Issue.record("Expected a math completed reply")
            return
        }
        #expect(mathReply.content == "۲ به‌علاوهٔ ۲ می‌شه ۴.")
        let mathFinglish = await collect(await manager.send("5 * 3 chand mishe?"))
        guard case .completed(let mathFinglishReply)? = mathFinglish.last else {
            Issue.record("Expected a Finglish math reply")
            return
        }
        #expect(mathFinglishReply.content == "۵ ضربدر ۳ می‌شه ۱۵.")
        #expect(await provider.state.recordedRequests().isEmpty)
    }

    @Test("Persian model requests keep recent turns for multi-turn context")
    func persianCurrentTurn() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [
                [.token("جواب اول"), .completed(text: "جواب اول")],
                [.token("پاریس پایتخت فرانسه است."), .completed(text: "پاریس پایتخت فرانسه است.")],
            ]
        )
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: ToolRegistry())
        _ = await collect(await manager.send("یه سوال بپرسم؟"))
        _ = await collect(await manager.send("پایتخت فرانسه کجاست؟"))
        let requests = await provider.state.recordedRequests()
        let second = try #require(requests.last)
        #expect(second.messages.count == 3)
        #expect(second.messages.first?.content == "یه سوال بپرسم؟")
        #expect(second.messages.last?.content == "پایتخت فرانسه کجاست؟")
    }

    @Test("Persian requests use the configured multilingual fallback model")
    func persianFallbackModelOverride() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [
                [.token("پاریس پایتخت فرانسه است."), .completed(text: "پاریس پایتخت فرانسه است.")],
                [.token("Paris is the capital of France."), .completed(text: "Paris is the capital of France.")],
            ]
        )
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            configuration: ConversationConfiguration(persianFallbackModelID: "mlx-community/Qwen3-4B-Instruct-2507-4bit")
        )
        _ = await collect(await manager.send("پایتخت فرانسه کجاست؟"))
        _ = await collect(await manager.send("What is the capital of France?"))
        let requests = await provider.state.recordedRequests()
        #expect(requests.count == 2)
        #expect(requests[0].modelOverrideID == "mlx-community/Qwen3-4B-Instruct-2507-4bit")
        #expect(requests[1].modelOverrideID == nil)
    }

    @Test("Persian fallback model is used only on capable devices when downloaded")
    func persianFallbackSelection() {
        let sixteenGB: UInt64 = 16 * 1024 * 1024 * 1024
        let eightGB: UInt64 = 8 * 1024 * 1024 * 1024
        let small = MLXModelCatalog.recommendedModelID
        #expect(MLXModelCatalog.persianFallbackModelID(selectedModelID: small, ramBytes: sixteenGB, isDownloaded: true, isSupported: true) == MLXModelCatalog.higherQualityModelID)
        #expect(MLXModelCatalog.persianFallbackModelID(selectedModelID: small, ramBytes: eightGB, isDownloaded: true, isSupported: true) == nil)
        #expect(MLXModelCatalog.persianFallbackModelID(selectedModelID: small, ramBytes: sixteenGB, isDownloaded: false, isSupported: true) == nil)
        #expect(MLXModelCatalog.persianFallbackModelID(selectedModelID: MLXModelCatalog.higherQualityModelID, ramBytes: sixteenGB, isDownloaded: true, isSupported: true) == nil)
        #expect(MLXModelCatalog.persianFallbackModelID(selectedModelID: small, ramBytes: sixteenGB, isDownloaded: true, isSupported: false) == nil)
    }

    @Test("Unusable Persian model output is retried once with a focused Persian prompt")
    func persianRetry() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [
                [.token("Paris is the capital of France."), .completed(text: "Paris is the capital of France.")],
                [.token("پاریس پایتخت فرانسه است."), .completed(text: "پاریس پایتخت فرانسه است.")],
            ]
        )
        let manager = ConversationManager(
            router: AIRouter(providers: [provider]),
            registry: ToolRegistry(),
            configuration: ConversationConfiguration(temperature: 0.7)
        )
        let events = await collect(await manager.send("پایتخت فرانسه کجاست؟"))
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected a Persian completed reply")
            return
        }
        #expect(reply.content == "پاریس پایتخت فرانسه است.")
        #expect(events.contains { event in
            if case .assistantDelta(let text) = event { return text == "پاریس پایتخت فرانسه است." }
            return false
        })

        let requests = await provider.state.recordedRequests()
        #expect(requests.count == 2)
        let first = try #require(requests.first)
        #expect(first.languageHint == .persian)
        #expect(first.temperature == 0)
        #expect(first.topP == 0.85)
        #expect(first.repetitionPenalty == 1.15)
        #expect(first.maxTokens == 220)
        #expect(first.systemPrompt.contains("فقط به زبان فارسی"))
        #expect(!first.systemPrompt.contains("cool, sharp, quick-witted"))
        #expect(!first.systemPrompt.contains("کاربر: سلام"))
        let retry = try #require(requests.last)
        #expect(retry.tools.isEmpty)
        #expect(retry.temperature == 0)
        #expect(retry.systemPrompt.contains("پاسخ قبلی‌ات نامفهوم"))
    }

    @Test("Unusable Persian output falls back to a clear Persian reply")
    func persianFallback() async throws {
        let provider = MockLLMProvider(
            id: "mlx",
            tier: .mlxLocal,
            scripts: [[.token("I cannot answer that."), .completed(text: "I cannot answer that.")]]
        )
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: ToolRegistry())
        let events = await collect(await manager.send("قانون جذب چیست؟"))
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected a Persian completed reply")
            return
        }
        #expect(reply.content == "ببخشید، نتونستم جواب مناسبی بدم. می‌شه یه‌جور دیگه‌ای بپرسی؟")
        #expect(await provider.state.recordedRequests().count == 2)
    }

    @Test("Persian direct commands answer in Persian")
    func persianDirectCommand() async throws {
        let now = testDate(2026, 12, 17, 10, 0)
        let recorder = DirectCallRecorder()
        let registry = ToolRegistry(tools: [
            FakeDirectTool(id: "system_settings", name: "open_settings", description: "Settings", recorder: recorder),
        ])
        let manager = ConversationManager(
            router: AIRouter(providers: [MockLLMProvider(id: "mlx", tier: .mlxLocal)]),
            registry: registry,
            now: { now }
        )
        let events = await collect(await manager.send("wifi settings ro baz kon"))
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected a Persian direct reply")
            return
        }
        #expect(reply.content == "تنظیمات وای‌فای رو باز کردم.")
    }

    @Test("Persian Phase 2 direct commands answer in Persian")
    func persianPhaseTwoCommands() async throws {
        let now = testDate(2026, 12, 17, 10, 0)
        let recorder = DirectCallRecorder()
        let registry = ToolRegistry(tools: [
            FakeDirectTool(id: "timer", name: "timer", description: "Timer", recorder: recorder),
            FakeDirectTool(id: "notes_tasks", name: "notes_tasks", description: "Notes", recorder: recorder),
            FakeDirectTool(id: "translate", name: "translate", description: "Translate", recorder: recorder),
            FakeDirectTool(id: "unit_conversion", name: "unit_conversion", description: "Units", recorder: recorder),
            FakeDirectTool(id: "live_info", name: "live_info", description: "Live Info", recorder: recorder),
            FakeDirectTool(id: "inbox", name: "inbox", description: "Inbox", recorder: recorder),
            FakeDirectTool(id: "homekit", name: "homekit", description: "Home", recorder: recorder),
        ])
        let manager = ConversationManager(
            router: AIRouter(providers: [MockLLMProvider(id: "mlx", tier: .mlxLocal)]),
            registry: registry,
            now: { now }
        )
        let timerEvents = await collect(await manager.send("تایمر ۵ دقیقه"))
        guard case .completed(let timerReply)? = timerEvents.last else {
            Issue.record("Expected a Persian timer reply")
            return
        }
        #expect(timerReply.content == "باشه، تایمر ۵ دقیقه رو گذاشتم.")
        let alarmEvents = await collect(await manager.send("آلارم ساعت ۷ صبح"))
        guard case .completed(let alarmReply)? = alarmEvents.last else {
            Issue.record("Expected a Persian alarm reply")
            return
        }
        #expect(alarmReply.content.hasPrefix("باشه، آلارم رو برای ساعت "))
        let cancelEvents = await collect(await manager.send("تایمر رو لغو کن"))
        guard case .completed(let cancelReply)? = cancelEvents.last else {
            Issue.record("Expected a Persian cancel reply")
            return
        }
        #expect(cancelReply.content == "باشه، ۱ مورد رو لغو کردم.")
        let noteEvents = await collect(await manager.send("یادداشت کن خرید نان"))
        guard case .completed(let noteReply)? = noteEvents.last else {
            Issue.record("Expected a Persian note reply")
            return
        }
        #expect(noteReply.content == "باشه، یادداشتش کردم: «خرید نان»")
        let taskEvents = await collect(await manager.send("تسک پرداخت اجاره رو اضافه کن"))
        guard case .completed(let taskReply)? = taskEvents.last else {
            Issue.record("Expected a Persian task reply")
            return
        }
        #expect(taskReply.content == "باشه، «پرداخت اجاره» رو به لیست کارهات اضافه کردم.")
        let listEvents = await collect(await manager.send("لیست کارهام رو نشون بده"))
        guard case .completed(let listReply)? = listEvents.last else {
            Issue.record("Expected a Persian task list reply")
            return
        }
        #expect(listReply.content == "لیست کارهات:\n• Pay rent")
        let translateEvents = await collect(await manager.send("ترجمه کن hello به فارسی"))
        guard case .completed(let translateReply)? = translateEvents.last else {
            Issue.record("Expected a Persian translation reply")
            return
        }
        #expect(translateReply.content == "«hello» به فارسی میشه «سلام».")
        let convertEvents = await collect(await manager.send("۱۰ کیلومتر چند مایله"))
        guard case .completed(let convertReply)? = convertEvents.last else {
            Issue.record("Expected a Persian conversion reply")
            return
        }
        #expect(convertReply.content == "۱۰ کیلومتر میشه ۶٫۲۱۴ مایل.")
        let emailEvents = await collect(await manager.send("خلاصه ایمیل‌هام رو بگو"))
        guard case .completed(let emailReply)? = emailEvents.last else {
            Issue.record("Expected a Persian email reply")
            return
        }
        #expect(emailReply.content == "خلاصه ایمیل‌های اخیر:\nAlice — Lunch: Can we meet at noon?")
        let suggestEvents = await collect(await manager.send("پیشنهاد جواب ایمیل آخر"))
        guard case .completed(let suggestReply)? = suggestEvents.last else {
            Issue.record("Expected a Persian reply suggestion")
            return
        }
        #expect(suggestReply.content == "پیشنهاد جواب برای Alice: «Thanks for reaching out. That time works for me.»")
        let rainEvents = await collect(await manager.send("فردا باران می‌آید"))
        guard case .completed(let rainReply)? = rainEvents.last else {
            Issue.record("Expected a Persian rain reply")
            return
        }
        #expect(rainReply.content == "هشدار باران: تا ۸۳٪ احتمال باران، حدود ۶٫۵ میلی‌متر بارش. بیشترین احتمال حدود ساعت ۱۹:۰۰ به وقت محلی است.")
        let trafficEvents = await collect(await manager.send("ترافیک از تهران تا کرج"))
        guard case .completed(let trafficReply)? = trafficEvents.last else {
            Issue.record("Expected a Persian traffic reply")
            return
        }
        #expect(trafficReply.content == "مسیر تهران تا کرج با ماشین حدود ۴۲ دقیقه است (حدود ۳۵ کیلومتر). ترافیک متوسطه.")
        let currencyEvents = await collect(await manager.send("قیمت دلار"))
        guard case .completed(let currencyReply)? = currencyEvents.last else {
            Issue.record("Expected a Persian currency reply")
            return
        }
        #expect(currencyReply.content == "هر دلار آمریکا حدود ۱۹۰۶۱۰۴ ریال ایران است.")
        let stockEvents = await collect(await manager.send("قیمت سهام اپل"))
        guard case .completed(let stockReply)? = stockEvents.last else {
            Issue.record("Expected a Persian stock reply")
            return
        }
        #expect(stockReply.content == "قیمت سهام Apple Inc. (AAPL) الان حدود ۳۳۷٫۵۸ دلار آمریکا است و نسبت به قیمت قبلی ۲٫۶۹٪ بالا رفته.")

        let homeListEvents = await collect(await manager.send("چراغ‌ها رو نشون بده"))
        guard case .completed(let homeListReply)? = homeListEvents.last else {
            Issue.record("Expected a Persian home device list reply")
            return
        }
        #expect(homeListReply.content == "چراغ‌ها:\nLiving Room Light (Living Room) — on, 80%")
        let powerEvents = await collect(await manager.send("چراغ پذیرایی رو روشن کن"))
        guard case .completed(let powerReply)? = powerEvents.last else {
            Issue.record("Expected a Persian power reply")
            return
        }
        #expect(powerReply.content == "پذیرایی (Living Room) رو روشن کردم.")
        let allOffEvents = await collect(await manager.send("همه چراغ‌ها رو خاموش کن"))
        guard case .completed(let allOffReply)? = allOffEvents.last else {
            Issue.record("Expected a Persian all-lights reply")
            return
        }
        #expect(allOffReply.content == "۲ چراغ رو خاموش کردم.")
        let dimEvents = await collect(await manager.send("چراغ پذیرایی رو ۵۰ درصد کن"))
        guard case .completed(let dimReply)? = dimEvents.last else {
            Issue.record("Expected a Persian brightness reply")
            return
        }
        #expect(dimReply.content == "روشنایی پذیرایی (Living Room) رو روی ۵۰٪ گذاشتم.")
        let tempEvents = await collect(await manager.send("دمای اتاق رو ۲۳ درجه کن"))
        guard case .completed(let tempReply)? = tempEvents.last else {
            Issue.record("Expected a Persian thermostat reply")
            return
        }
        #expect(tempReply.content == "دمای اتاق (Hall) رو روی ۲۳ درجه سلسیوس گذاشتم.")
        let sceneEvents = await collect(await manager.send("صحنه فیلم رو اجرا کن"))
        guard case .completed(let sceneReply)? = sceneEvents.last else {
            Issue.record("Expected a Persian scene reply")
            return
        }
        #expect(sceneReply.content == "صحنه «فیلم» رو اجرا کردم.")
        let scenesEvents = await collect(await manager.send("صحنه‌های خانه رو نشون بده"))
        guard case .completed(let scenesReply)? = scenesEvents.last else {
            Issue.record("Expected a Persian scene list reply")
            return
        }
        #expect(scenesReply.content == "صحنه‌های خانه:\nMovie Night\nGood Morning")
    }

    @Test("Persian HomeKit replies cover multi-device actions and errors")
    func persianHomeReplies() {
        let off = PersianFallbackReplies.directReply(
            for: .setHomePower(device: "all", kind: "light", on: false),
            output: .success("Turned off 2 lights.", metadata: ["count": "2", "on": "false"])
        )
        #expect(off == "۲ چراغ رو خاموش کردم.")
        let temp = PersianFallbackReplies.directReply(
            for: .setHomeTemperature(device: "all", celsius: 22.5),
            output: .success("Set 2 thermostats to 22.5°C.", metadata: ["count": "2", "celsius": "22.5"])
        )
        #expect(temp == "دمای ۲ ترموستات رو روی ۲۲٫۵ درجه سلسیوس گذاشتم.")
        let error = PersianFallbackReplies.directReply(for: .listHomeDevices(kind: nil), output: .failure("Home access is off."))
        #expect(error.contains("نتونستم"))
    }

    @Test("Identity guard answers in Persian when the question is Persian")
    func persianIdentity() async throws {
        #expect(IdentityGuard.enforcedReply("I am Qwen.", askedBy: "اسمت چیه؟") == "من استیو هستم.")
        #expect(IdentityGuard.enforcedReply("اسم من استیو است.", askedBy: "اسمت چیه؟") == "اسم من استیو است.")

        let provider = MockLLMProvider(id: "mlx", tier: .mlxLocal)
        let manager = ConversationManager(router: AIRouter(providers: [provider]), registry: ToolRegistry())
        let events = await collect(await manager.send("اسمت چیه؟"))
        guard case .completed(let reply)? = events.last else {
            Issue.record("Expected a Persian identity reply")
            return
        }
        #expect(reply.content == "من استیو هستم.")
        #expect(await provider.state.recordedRequests().isEmpty)
    }

    @Test("Persian requests prefer the multilingual local model and cloud when enabled")
    func multilingualRouting() async throws {
        let apple = MockLLMProvider(id: "apple", tier: .appleFoundationModels, scripts: [[.token("A"), .completed(text: "A")]])
        let mlx = MockLLMProvider(id: "mlx", tier: .mlxLocal, scripts: [[.token("M"), .completed(text: "M")]])
        let cloud = MockLLMProvider(id: "cloud", tier: .cloudOpenAI, scripts: [[.token("C"), .completed(text: "C")]])
        let request = LLMRequest(messages: [.user("سلام")], systemPrompt: "System", languageHint: .persian)

        let onDevice = AIRouter(providers: [apple, mlx, cloud], settings: .default)
        let onDeviceEvents = try await collect(await onDevice.stream(request))
        #expect(onDeviceEvents.contains(.token("M")))
        #expect(await apple.state.recordedRequests().isEmpty)
        #expect(await cloud.state.recordedRequests().isEmpty)

        var settings = AISettings.default
        settings.mode = .hybrid
        settings.openAI.isEnabled = true
        let hybrid = AIRouter(providers: [apple, mlx, cloud], settings: settings)
        let hybridEvents = try await collect(await hybrid.stream(request))
        #expect(hybridEvents.contains(.token("C")))
        #expect(await apple.state.recordedRequests().isEmpty)
        #expect(await mlx.state.recordedRequests().count == 1)
    }
}
