import Foundation
import SteveCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Converts cumulative streamed snapshots into incremental text deltas.
public struct TextDeltaTracker: Sendable, Equatable {
    public private(set) var emitted = ""

    public init() {}

    /// Returns the new text to emit for the latest snapshot.
    public mutating func delta(for snapshot: String) -> String {
        if snapshot.hasPrefix(emitted) {
            let delta = String(snapshot.dropFirst(emitted.count))
            emitted = snapshot
            return delta
        }
        // The snapshot is not cumulative (or restarted): treat it as the next chunk.
        emitted += snapshot
        return snapshot
    }

    public var text: String { emitted }
}

/// Builds the system instructions and a plain-text transcript prompt for providers
/// that do not receive structured chat messages.
public enum PromptBuilder {
    public static func buildPrompt(for request: LLMRequest, includeToolInstructions: Bool) -> (system: String, prompt: String) {
        var system = request.systemPrompt
        if includeToolInstructions, !request.tools.isEmpty {
            system += "\n\n" + ToolCallParser.toolInstructions(for: request.tools)
        }
        var lines: [String] = []
        for message in request.messages {
            switch message.role {
            case .system:
                continue
            case .user:
                lines.append("User: \(message.content)")
            case .assistant:
                if !message.content.isEmpty {
                    lines.append("Assistant: \(message.content)")
                } else if !message.toolCalls.isEmpty {
                    let calls = message.toolCalls.map { "<tool_call>{\"name\": \"\($0.name)\", \"arguments\": \($0.argumentsJSON)}</tool_call>" }
                    lines.append("Assistant: " + calls.joined())
                }
            case .tool:
                let name = message.toolName ?? "tool"
                lines.append("Tool result (\(name)): \(message.content)")
            }
        }
        lines.append("Assistant:")
        return (system, lines.joined(separator: "\n"))
    }
}

/// Tier 1: Apple's on-device `FoundationModels` (Apple Intelligence).
/// Tools are declared in the prompt and parsed by `StreamingToolCallFilter`,
/// which keeps routing identical across all three tiers.
public struct AppleFoundationProvider: LLMProvider {
    public let id = "apple.foundation"
    public let displayName = "Apple Intelligence (On-Device)"
    public var tier: AITier { .appleFoundationModels }

    public init() {}

    public func availability() async -> ProviderAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .unavailable(reason: "This device does not support Apple Intelligence.")
                case .appleIntelligenceNotEnabled:
                    return .unavailable(reason: "Turn on Apple Intelligence in Settings.")
                case .modelNotReady:
                    return .unavailable(reason: "The on-device model is still preparing. Try again soon.")
                @unknown default:
                    return .unavailable(reason: "Apple Intelligence is unavailable on this device.")
                }
            }
        }
        #endif
        return .unavailable(reason: "Requires iOS 26 or macOS 26 or later.")
    }

    public func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if canImport(FoundationModels)
                if #available(iOS 26.0, macOS 26.0, *) {
                    do {
                        let built = PromptBuilder.buildPrompt(for: request, includeToolInstructions: true)
                        let session = LanguageModelSession(
                            model: SystemLanguageModel.default,
                            tools: [],
                            instructions: built.system
                        )
                        let options = GenerationOptions(
                            temperature: request.temperature,
                            maximumResponseTokens: request.maxTokens
                        )
                        var tracker = TextDeltaTracker()
                        for try await snapshot in session.streamResponse(to: built.prompt, options: options) {
                            let delta = tracker.delta(for: snapshot.content)
                            if !delta.isEmpty {
                                continuation.yield(.token(delta))
                            }
                        }
                        continuation.yield(.completed(text: tracker.text))
                        continuation.finish()
                    } catch {
                        let nsError = error as NSError
                        let message = nsError.domain.contains("FoundationModels")
                            ? "Apple Intelligence is not ready to answer yet. Make sure it is enabled and fully downloaded, then try again."
                            : error.localizedDescription
                        continuation.finish(throwing: LLMProviderError.underlying(message))
                    }
                    return
                }
                #endif
                continuation.finish(throwing: LLMProviderError.unavailable("Apple Intelligence requires iOS 26 or macOS 26 or later."))
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
