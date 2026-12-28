import Foundation
import SteveCore

/// Incrementally parses OpenAI-compatible `/chat/completions` server-sent events
/// (content deltas, streamed tool-call arguments, and usage).
public struct OpenAISSEParser: Sendable {
    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                struct ToolCallDelta: Decodable {
                    struct Function: Decodable {
                        let name: String?
                        let arguments: String?
                    }

                    let index: Int?
                    let id: String?
                    let function: Function?
                }

                let content: String?
                let tool_calls: [ToolCallDelta]?
            }

            let delta: Delta?
            let finish_reason: String?
        }

        struct Usage: Decodable {
            let prompt_tokens: Int?
            let completion_tokens: Int?
        }

        let choices: [Choice]?
        let usage: Usage?
    }

    private struct PartialCall {
        var id: String
        var name: String
        var arguments: String
    }

    private var partials: [Int: PartialCall] = [:]
    private var content = ""
    private var didFinish = false

    public init() {}

    public var isFinished: Bool { didFinish }
    public var streamedText: String { content }

    /// Consumes one SSE line and returns the events it produced.
    public mutating func consume(line: String) -> [LLMStreamEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return [] }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            return finish()
        }
        guard let data = payload.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(Chunk.self, from: data) else {
            return []
        }

        var events: [LLMStreamEvent] = []
        if let usage = chunk.usage, let input = usage.prompt_tokens, let output = usage.completion_tokens {
            events.append(.usage(inputTokens: input, outputTokens: output))
        }
        for choice in chunk.choices ?? [] {
            if let delta = choice.delta?.content, !delta.isEmpty {
                content += delta
                events.append(.token(delta))
            }
            for call in choice.delta?.tool_calls ?? [] {
                let index = call.index ?? 0
                var partial = partials[index] ?? PartialCall(id: call.id ?? UUID().uuidString, name: "", arguments: "")
                if let id = call.id, !id.isEmpty {
                    partial.id = id
                }
                if let name = call.function?.name {
                    partial.name += name
                }
                if let arguments = call.function?.arguments {
                    partial.arguments += arguments
                }
                partials[index] = partial
            }
        }
        return events
    }

    /// Flushes accumulated tool calls and the completion event. Idempotent.
    public mutating func finish() -> [LLMStreamEvent] {
        guard !didFinish else { return [] }
        didFinish = true
        var events: [LLMStreamEvent] = []
        for index in partials.keys.sorted() {
            guard let partial = partials[index], !partial.name.isEmpty else { continue }
            let trimmed = partial.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            let argumentsJSON = trimmed.isEmpty ? "{}" : partial.arguments
            events.append(.toolCall(ToolCall(id: partial.id, name: partial.name, argumentsJSON: argumentsJSON)))
        }
        partials = [:]
        events.append(.completed(text: content))
        return events
    }
}

/// Blocks HTTP redirects so a configured endpoint cannot silently forward the
/// API key or conversation to another host.
private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Tier 3 (optional, off by default): OpenAI-compatible chat completions with a
/// user-supplied base URL, model, and API key stored in the Keychain.
public struct CloudBYOKProvider: LLMProvider {
    public let id = "cloud.byok"
    public let displayName = "Cloud (OpenAI-compatible)"
    public var tier: AITier { .cloudOpenAI }

    private let config: CloudProviderConfig
    private let keychain: KeychainStore
    private let session: URLSession

    public init(
        config: CloudProviderConfig,
        keychain: KeychainStore = KeychainStore(),
        session: URLSession? = nil
    ) {
        self.config = config
        self.keychain = keychain
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            self.session = URLSession(
                configuration: configuration,
                delegate: NoRedirectSessionDelegate(),
                delegateQueue: nil
            )
        }
    }

    public func availability() async -> ProviderAvailability {
        guard config.isEnabled else {
            return .unavailable(reason: "Cloud fallback is turned off.")
        }
        do {
            _ = try CloudEndpoint.normalizeBaseURL(config.baseURL)
        } catch {
            return .unavailable(reason: "The cloud base URL is not valid. \(error.localizedDescription)")
        }
        guard keychain.contains(config.apiKeyAccount) else {
            return .unavailable(reason: "Add an API key in Settings to enable cloud fallback.")
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unavailable(reason: "Set a cloud model name in Settings.")
        }
        return .available
    }

    public func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.run(request: request, continuation: continuation)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Networking

    private func chatCompletionsURL() -> URL? {
        try? CloudEndpoint.chatCompletionsURL(baseURL: config.baseURL)
    }

    func buildRequest(for request: LLMRequest, apiKey: String) throws -> URLRequest {
        guard let url = chatCompletionsURL() else {
            throw LLMProviderError.unavailable("The cloud base URL is not valid.")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        var messages: [[String: Any]] = []
        if !request.systemPrompt.isEmpty {
            messages.append(["role": "system", "content": request.systemPrompt])
        }
        for message in request.messages {
            switch message.role {
            case .system:
                continue
            case .user:
                messages.append(["role": "user", "content": message.content])
            case .assistant:
                var entry: [String: Any] = ["role": "assistant", "content": message.content]
                if !message.toolCalls.isEmpty {
                    entry["tool_calls"] = message.toolCalls.map { call -> [String: Any] in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": ["name": call.name, "arguments": call.argumentsJSON],
                        ]
                    }
                }
                messages.append(entry)
            case .tool:
                messages.append([
                    "role": "tool",
                    "tool_call_id": message.toolCallID ?? "",
                    "content": message.content,
                ])
            }
        }

        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "stream": true,
        ]
        if let temperature = request.temperature {
            body["temperature"] = temperature
        }
        if let maxTokens = request.maxTokens {
            body["max_tokens"] = maxTokens
        }
        if !request.tools.isEmpty {
            body["tools"] = request.tools.map { tool -> [String: Any] in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.parameters.jsonObject(),
                    ],
                ]
            }
            body["tool_choice"] = "auto"
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    private func run(request: LLMRequest, continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation) async throws {
        guard let apiKey = keychain.get(config.apiKeyAccount), !apiKey.isEmpty else {
            throw LLMProviderError.unavailable("Add an API key in Settings to enable cloud fallback.")
        }
        let urlRequest = try buildRequest(for: request, apiKey: apiKey)
        let (bytes, response) = try await session.bytes(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw LLMProviderError.invalidResponse("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            var errorBody = ""
            for try await line in bytes.lines.prefix(6) {
                errorBody += line
            }
            throw LLMProviderError.httpStatus(http.statusCode, String(errorBody.prefix(300)))
        }

        var parser = OpenAISSEParser()
        for try await line in bytes.lines {
            if Task.isCancelled {
                throw LLMProviderError.cancelled
            }
            for event in parser.consume(line: line) {
                continuation.yield(event)
            }
        }
        for event in parser.finish() {
            continuation.yield(event)
        }
        continuation.finish()
    }
}
