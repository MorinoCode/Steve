import Foundation
import SteveCore

public enum AIRouterError: Error, LocalizedError, Sendable, Equatable {
    case noProviderAvailable(String)

    public var errorDescription: String? {
        switch self {
        case .noProviderAvailable(let reason): return reason
        }
    }
}

/// On-device-first router across the three inference tiers:
/// 1. Apple Foundation Models (Apple Intelligence)
/// 2. MLX Swift local model
/// 3. Optional OpenAI-compatible cloud (only in hybrid mode with an explicit key)
///
/// When a provider fails before emitting any token, the next available provider is
/// tried. Cloud is never contacted unless the user enabled hybrid mode and cloud fallback.
public actor AIRouter {
    private let providers: [any LLMProvider]
    private var settings: AISettings
    private let logger = SteveLog.logger(.ai)

    public init(providers: [any LLMProvider], settings: AISettings = .default) {
        self.providers = providers
        self.settings = settings
    }

    public func update(settings: AISettings) {
        self.settings = settings
    }

    public func currentSettings() -> AISettings {
        settings
    }

    /// Availability for every provider, ordered by tier priority.
    public func statuses() async -> [ProviderStatus] {
        var result: [ProviderStatus] = []
        for tier in AITier.allCases {
            for provider in providers where provider.tier == tier {
                let availability = await availability(for: provider)
                result.append(
                    ProviderStatus(
                        id: provider.id,
                        tier: provider.tier,
                        displayName: provider.displayName,
                        availability: availability
                    )
                )
            }
        }
        return result
    }

    /// Returns the provider that would serve this request right now.
    public func selectProvider(for request: LLMRequest) async -> (any LLMProvider)? {
        await candidates(for: request).first
    }

    /// Streams a completion. See the type documentation for routing and fallback rules.
    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.runStream(request: request, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Routing

    private func availability(for provider: any LLMProvider) async -> ProviderAvailability {
        if [AITier.cloudOpenAI, .cloudAnthropic, .cloudGoogle].contains(provider.tier), !settings.allowsCloud {
            let reason = settings.mode == .onDeviceOnly
                ? "Off: On-Device Only mode is selected."
                : "Off: Cloud fallback is disabled."
            return .unavailable(reason: reason)
        }
        return await provider.availability()
    }

    private func candidates(for request: LLMRequest) async -> [any LLMProvider] {
        var apple: [any LLMProvider] = []
        var local: [any LLMProvider] = []
        var cloud: [any LLMProvider] = []
        for tier in [AITier.appleFoundationModels, .mlxLocal, .cloudOpenAI, .cloudAnthropic, .cloudGoogle] {
            for provider in providers where provider.tier == tier {
                switch tier {
                case .cloudOpenAI, .cloudAnthropic, .cloudGoogle: cloud.append(provider)
                case .mlxLocal: local.append(provider)
                case .appleFoundationModels: apple.append(provider)
                }
            }
        }

        // Persian/Finglish replies try the multilingual local model before
        // Apple Foundation Models, and prefer cloud when the user enabled it.
        let isMultilingual = request.languageHint != nil && request.languageHint != .english
        let onDevice = isMultilingual ? local + apple : apple + local
        // Heavy or overflow prompts prefer the cloud tier when the user enabled it.
        let openAIThreshold = settings.openAI.overflowTokenThreshold
        let isOverflow = request.estimatedPromptTokens() > openAIThreshold
        let prefersCloud = (isOverflow || isMultilingual) && !cloud.isEmpty
        let ordered = prefersCloud ? cloud + onDevice : onDevice + cloud

        var available: [any LLMProvider] = []
        for provider in ordered {
            if await availability(for: provider).isAvailable {
                available.append(provider)
            }
        }
        return available
    }

    private func unavailableMessage() async -> String {
        let statuses = await statuses()
        let details = statuses
            .map { "\($0.tier.shortTitle): \($0.availability.reason ?? "Available")" }
            .joined(separator: " ")
        return "No AI engine is available right now. \(details)"
    }

    private func runStream(
        request: LLMRequest,
        continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) async {
        let available = await candidates(for: request)
        guard !available.isEmpty else {
            continuation.finish(throwing: AIRouterError.noProviderAvailable(await unavailableMessage()))
            return
        }

        var lastError: Error?
        for provider in available {
            if Task.isCancelled {
                continuation.finish(throwing: LLMProviderError.cancelled)
                return
            }
            var yieldedOutput = false
            do {
                for try await event in provider.streamResponse(for: request) {
                    switch event {
                    case .token, .toolCall:
                        yieldedOutput = true
                    case .usage, .completed:
                        break
                    }
                    continuation.yield(event)
                }
                continuation.finish()
                return
            } catch {
                if Task.isCancelled || error is CancellationError {
                    continuation.finish(throwing: LLMProviderError.cancelled)
                    return
                }
                lastError = error
                logger.error("Provider \(provider.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                if yieldedOutput {
                    // Part of the answer was already streamed, so a silent retry would duplicate it.
                    continuation.finish(throwing: error)
                    return
                }
            }
        }
        continuation.finish(throwing: lastError ?? AIRouterError.noProviderAvailable("The AI provider failed."))
    }
}
