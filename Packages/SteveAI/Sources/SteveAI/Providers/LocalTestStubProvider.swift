#if DEBUG
import Foundation
import SteveCore

/// DEBUG-only deterministic local provider for UI tests on macOS and the iOS
/// Simulator. It never loads models, touches the network, or asks for permissions.
public struct LocalTestStubProvider: LLMProvider {
    public nonisolated let id = "simulator.local.stub"
    public nonisolated let displayName = "Simulator Local Test Model"
    public nonisolated var tier: AITier { .mlxLocal }

    public init() {}

    public func availability() async -> ProviderAvailability {
        .available
    }

    public nonisolated func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        let prompt = request.messages.last(where: { $0.role == .user })?.content.lowercased() ?? ""
        let toolResult = request.messages.last(where: { $0.role == .tool })?.content
        if prompt.contains("calendar event"), toolResult == nil {
            // Requests a side-effect tool so UI tests can check the approval prompt
            // without touching EventKit: the denied path runs before any tool call.
            let call = ToolCall(
                id: "uitest_approval",
                name: "calendar",
                arguments: [
                    "action": .string("create_event"),
                    "title": .string("Dentist"),
                    "start": .string("2026-12-18 10:00"),
                ]
            )
            return AsyncThrowingStream { continuation in
                let task = Task {
                    try? await Task.sleep(for: .milliseconds(180))
                    if Task.isCancelled {
                        continuation.finish(throwing: LLMProviderError.cancelled)
                        return
                    }
                    continuation.yield(.usage(inputTokens: request.estimatedPromptTokens(), outputTokens: 4))
                    continuation.yield(.toolCall(call))
                    continuation.yield(.completed(text: ""))
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        let answer: String
        if prompt.contains("calendar event"), let toolResult {
            answer = toolResult.contains("did not allow") ? "Okay, I won't create the event." : "Calendar event created."
        } else if prompt.contains("name") || prompt.contains("اسم") {
            answer = "My name is Steve."
        } else if prompt.contains("2+2") || prompt.contains("two plus two") || prompt.contains("2 plus 2") {
            answer = "Two plus two equals four."
        } else if prompt.contains("weather") {
            answer = "Steve local test answer: the weather looks clear."
        } else {
            answer = "Hello from Steve."
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled {
                    continuation.finish(throwing: LLMProviderError.cancelled)
                    return
                }
                continuation.yield(.usage(inputTokens: request.estimatedPromptTokens(), outputTokens: max(1, answer.count / 4)))
                continuation.yield(.token(answer))
                continuation.yield(.completed(text: answer))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
