import Foundation
import SteveCore

/// Incrementslly parses Anthropic Messages API server-sent events.
/// Event types: message_start, content_block_start, content_block_delta,
/// message_stop, error. Text deltas appear in `content_block_delta.delta.text`.
public struct AnthropicSSEParser: Sendable {
    private struct Event: Decodable {
        struct Delta: Decodable {
            let text: String?
            let type: String?
        }
        struct ContentBlock: Decodable {
            let index: Int?
            let type: String?
            let text: String?
            let delta: Delta?
        }
        let type: String?
        let index: Int?
        let content_block: ContentBlock?
        let delta: Delta?
        let message: [String: String]?
        let error: [String: String]?
    }

    private var content = ""
    private var didFinish = false

    public init() {}
    public var isFinished: Bool { didFinish }
    public var streamedText: String { content }

    public mutating func consume(line: String) throws -> [LLMStreamEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return [] }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]" else {
            didFinish = true
            return [.completed(text: content)]
        }
        guard let data = payload.data(using: .utf8),
              let event = try? JSONDecoder().decode(Event.self, from: data) else {
            return []
        }
        switch event.type {
        case "error":
            if let message = event.error?["message"] {
                didFinish = true
                throw LLMProviderError.underlying(message)
            }
            return []
        case "content_block_delta":
            if let text = event.delta?.text, !text.isEmpty {
                content += text
                return [.token(text)]
            }
            return []
        case "message_stop":
            didFinish = true
            return [.completed(text: content)]
        default:
            return []
        }
    }

    private mutating func finish() -> [LLMStreamEvent] {
        guard !didFinish else { return [] }
        didFinish = true
        return [.completed(text: content)]
    }
}

/// Blocks HTTP redirects so a configured endpoint cannot silently forward the
/// API key or conversation to another host.
private final class AnthropicNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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

/// Tier: Anthropic Claude (sonnet/haiku/opus) with user-supplied API key
/// stored in the Keychain. Uses the `/v1/messages` streaming endpoint.
public struct AnthropicProvider: LLMProvider {
    public let id = "cloud.anthropic"
    public let displayName = "Cloud (Anthropic / Claude, BYOK)"
    public var tier: AITier { .cloudAnthropic }

    private let config: AnthropicProviderConfig
    private let keychain: KeychainStore
    private let session: URLSession

    public init(
        config: AnthropicProviderConfig,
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
                delegate: AnthropicNoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    public func availability() async -> ProviderAvailability {
        guard config.isEnabled else {
            return .unavailable(reason: "Anthropic cloud provider is turned off.")
        }
        guard keychain.contains(config.apiKeyAccount) else {
            return .unavailable(reason: "Add an Anthropic API key in Settings to enable Claude.")
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unavailable(reason: "Set an Anthropic model name in Settings.")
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

    private var endpointURL: URL? {
        URL(string: "https://api.anthropic.com/v1/messages")
    }

    private func buildRequest(for request: LLMRequest, apiKey: String) throws -> URLRequest {
        guard let url = endpointURL else {
            throw LLMProviderError.unavailable("Anthropic endpoint is not reachable.")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue("2023-06-02", forHTTPHeaderField: "anthropic-version")

        var messages: [[String: Any]] = []
        for message in request.messages {
            switch message.role {
            case .system:
                continue // Anthropic accepts system as top-level field
            case .user:
                messages.append(["role": "user", "content": message.content])
            case .assistant:
                messages.append(["role": "assistant", "content": message.content])
            case .tool:
                messages.append(["role": "user", "content": "[Tool result: \(message.content)]"])
            }
        }

        var body: [String: Any] = [
            "model": config.model,
            "max_tokens": request.maxTokens ?? 1024,
            "messages": messages,
            "stream": true,
        ]
        if !request.systemPrompt.isEmpty {
            body["system"] = request.systemPrompt
        }
        if let temperature = request.temperature {
            body["temperature"] = temperature
        }
        if let topP = request.topP {
            body["top_p"] = topP
        }
        if !request.tools.isEmpty {
            body["tools"] = request.tools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.description ?? "",
                    "input_schema": tool.parameters.jsonObject(),
                ]
            }
            body["tool_choice"] = "auto"
        }

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    private func run(request: LLMRequest, continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation) async throws {
        guard let apiKey = keychain.get(config.apiKeyAccount), !apiKey.isEmpty else {
            throw LLMProviderError.unavailable("Add an Anthropic API key in Settings to enable Claude.")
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

        var parser = AnthropicSSEParser()
        for try await line in bytes.lines {
            if Task.isCancelled {
                throw LLMProviderError.cancelled
            }
            for event in try parser.consume(line: line) {
                continuation.yield(event)
            }
        }
        for event in parser.finish() {
            continuation.yield(event)
        }
        continuation.finish()
    }
}
