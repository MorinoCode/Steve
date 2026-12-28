import Foundation
import SteveCore

/// Incrementslly parses Google Gemini streamGenerateContent server-sent events.
/// Response JSON has `candidates[].content.parts[].text` for text deltas.
public struct GoogleSSEParser: Sendable {
    private struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
            }
            let parts: [Part]?
        }
        let content: Content?
    }
    private struct Response: Decodable {
        let candidates: [Candidate]?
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
        // Gemini sometimes wraps multiple JSON objects in one data block.
        guard let data = payload.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data),
              let candidates = response.candidates else {
            return []
        }
        var events: [LLMStreamEvent] = []
        for candidate in candidates {
            guard let parts = candidate.content?.parts else { continue }
            for part in parts {
                if let text = part.text, !text.isEmpty {
                    content += text
                    events.append(.token(text))
                }
            }
        }
        return events
    }

    private mutating func finish() -> [LLMStreamEvent] {
        guard !didFinish else { return [] }
        didFinish = true
        return [.completed(text: content)]
    }
}

/// Blocks HTTP redirects so a configured endpoint cannot silently forward the
/// API key or conversation to another host.
private final class GoogleNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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

/// Tier: Google Gemini with user-supplied API key stored in the Keychain.
/// Uses the `streamGenerateContent` REST endpoint.
public struct GoogleProvider: LLMProvider {
    public let id = "cloud.google"
    public let displayName = "Cloud (Google / Gemini, BYOK)"
    public var tier: AITier { .cloudGoogle }

    private let config: GoogleProviderConfig
    private let keychain: KeychainStore
    private let session: URLSession

    public init(
        config: GoogleProviderConfig,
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
                delegate: GoogleNoRedirectDelegate(),
                delegateQueue: nil
            )
        }
    }

    public func availability() async -> ProviderAvailability {
        guard config.isEnabled else {
            return .unavailable(reason: "Google cloud provider is turned off.")
        }
        guard keychain.contains(config.apiKeyAccount) else {
            return .unavailable(reason: "Add a Google API key in Settings to enable Gemini.")
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unavailable(reason: "Set a Google model name in Settings.")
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
        guard let apiKey = try? keychain.get(config.apiKeyAccount),
              !apiKey.isEmpty else { return nil }
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(config.model):streamGenerateContent")
        components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        return components?.url
    }

    private func buildRequest(for request: LLMRequest) throws -> URLRequest {
        guard let url = endpointURL else {
            throw LLMProviderError.unavailable("Google Gemini endpoint is not reachable.")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 60
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var contents: [[String: Any]] = []
        for message in request.messages {
            switch message.role {
            case .system:
                // Gemini handles system instruction separately
                continue
            case .user:
                contents.append(["role": "user", "parts": [["text": message.content]]])
            case .assistant:
                contents.append(["role": "model", "parts": [["text": message.content]]])
            case .tool:
                contents.append(["role": "user", "parts": [["text": "[Tool result: \(message.content)]"]]])
            }
        }

        var body: [String: Any] = [
            "contents": contents,
        ]
        if !request.systemPrompt.isEmpty {
            body["systemInstruction"] = ["parts": [["text": request.systemPrompt]]]
        }
        var generationConfig: [String: Any] = [:]
        if let temperature = request.temperature {
            generationConfig["temperature"] = temperature
        }
        if let topP = request.topP {
            generationConfig["topP"] = topP
        }
        if let maxTokens = request.maxTokens {
            generationConfig["maxOutputTokens"] = maxTokens
        }
        if !generationConfig.isEmpty {
            body["generationConfig"] = generationConfig
        }

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    private func run(request: LLMRequest, continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation) async throws {
        guard let apiKey = keychain.get(config.apiKeyAccount), !apiKey.isEmpty else {
            throw LLMProviderError.unavailable("Add a Google API key in Settings to enable Gemini.")
        }
        let urlRequest = try buildRequest(for: request)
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

        var parser = GoogleSSEParser()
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
