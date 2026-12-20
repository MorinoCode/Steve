import Foundation
import MLXLLM
import MLXLMCommon
import SteveCore

/// Curated MLX models and device capability checks.
public enum MLXModelCatalog {
    public struct Entry: Sendable, Identifiable, Hashable {
        public let id: String
        public let displayName: String
        public let approximateSizeGB: Double

        public init(id: String, displayName: String, approximateSizeGB: Double) {
            self.id = id
            self.displayName = displayName
            self.approximateSizeGB = approximateSizeGB
        }
    }

    public static let curated: [Entry] = [
        Entry(id: "mlx-community/Qwen2.5-0.5B-Instruct-4bit", displayName: "Qwen 2.5 0.5B Instruct (4-bit)", approximateSizeGB: 0.4),
        Entry(id: "mlx-community/Qwen2.5-1.5B-Instruct-4bit", displayName: "Qwen 2.5 1.5B Instruct (4-bit)", approximateSizeGB: 1.0),
        Entry(id: "mlx-community/Qwen2.5-3B-Instruct-4bit", displayName: "Qwen 2.5 3B Instruct (4-bit)", approximateSizeGB: 1.9),
        Entry(id: "mlx-community/Qwen3-4B-Instruct-2507-4bit", displayName: "Qwen3 4B Instruct 2507 (4-bit)", approximateSizeGB: 2.3),
        Entry(id: "mlx-community/Llama-3.2-3B-Instruct-4bit", displayName: "Llama 3.2 3B Instruct (4-bit)", approximateSizeGB: 2.0),
    ]

    /// Fast local model used as the default and as the fallback on smaller devices.
    public static let recommendedModelID = "mlx-community/Qwen2.5-1.5B-Instruct-4bit"
    /// Better-quality multilingual model recommended on devices with at least 16 GB of RAM.
    /// It produces clear Persian/Finglish replies where the smaller 1.5B/3B models struggle.
    public static let higherQualityModelID = "mlx-community/Qwen3-4B-Instruct-2507-4bit"
    /// Devices with this much RAM get the 3B model recommendation.
    public static let higherQualityRAMBytes: UInt64 = 16 * 1024 * 1024 * 1024
    /// Local models are recommended on devices with at least 8 GB of RAM.
    public static let minimumRAMBytes: UInt64 = 8 * 1024 * 1024 * 1024

    /// Picks the local model that fits the device RAM: the multilingual 4B model
    /// on 16 GB or more, and the fast 1.5B model otherwise.
    public static func recommendedModelID(forRAMBytes bytes: UInt64) -> String {
        bytes >= higherQualityRAMBytes ? higherQualityModelID : recommendedModelID
    }

    /// Returns the downloaded multilingual 4B model for Persian/Finglish replies
    /// when the selected model is a smaller one and this device can run it.
    public static func persianFallbackModelID(
        selectedModelID: String,
        ramBytes: UInt64 = deviceRAMBytes,
        isDownloaded: Bool = isModelDownloaded(higherQualityModelID),
        isSupported: Bool = isSupportedOnThisDevice
    ) -> String? {
        guard selectedModelID != higherQualityModelID,
              isSupported,
              ramBytes >= higherQualityRAMBytes,
              isDownloaded else { return nil }
        return higherQualityModelID
    }

    public static var deviceRecommendedModelID: String {
        recommendedModelID(forRAMBytes: deviceRAMBytes)
    }

    public static var deviceRAMBytes: UInt64 {
        ProcessInfo.processInfo.physicalMemory
    }

    public static var hasSufficientRAM: Bool {
        deviceRAMBytes >= minimumRAMBytes
    }

    /// MLX's Metal backend is not available in the iOS Simulator and crashes
    /// during model loading, so local MLX inference is disabled there.
    public static var isSupportedOnThisDevice: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// True when the model files are already present in the Hugging Face cache.
    /// MLX's default hub downloads into the user caches directory under `models/`.
    public static func isModelDownloaded(_ id: String) -> Bool {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        let directory = caches
            .appendingPathComponent("models")
            .appendingPathComponent(id)
        let configPath = directory.appendingPathComponent("config.json").path
        return FileManager.default.fileExists(atPath: configPath)
    }

    public static func entry(for id: String) -> Entry? {
        curated.first { $0.id == id }
    }
}

/// Owns the loaded MLX model container. Loading downloads weights from Hugging Face
/// on first use and reports progress.
public actor MLXModelStore {
    /// Keeps up to two loaded models so switching between the fast default model
    /// and the Persian fallback model does not reload from disk every time.
    private var containers: [String: ModelContainer] = [:]
    private var loadedOrder: [String] = []
    private var loadingModelID: String?
    private var loadTask: Task<ModelContainer, Error>?

    public init() {}

    public func isLoaded(modelID: String) -> Bool {
        containers[modelID] != nil
    }

    public func load(modelID: String, progress: @escaping @Sendable (Double) -> Void) async throws -> ModelContainer {
        #if targetEnvironment(simulator)
        throw LLMProviderError.underlying("MLX local models are not supported in the iOS Simulator.")
        #else
        if let existing = containers[modelID] {
            touch(modelID)
            progress(1.0)
            return existing
        }
        if loadingModelID == modelID, let loadTask {
            let loaded = try await loadTask.value
            progress(1.0)
            return loaded
        }
        if loadingModelID != modelID {
            loadTask?.cancel()
            loadTask = nil
            loadingModelID = nil
        }
        let factory = LLMModelFactory.shared
        let configuration = ModelConfiguration(id: modelID)
        let task = Task<ModelContainer, Error> {
            try await factory.loadContainer(configuration: configuration) { update in
                progress(update.fractionCompleted)
            }
        }
        loadTask = task
        loadingModelID = modelID
        do {
            let loaded = try await task.value
            if loadingModelID == modelID {
                loadTask = nil
                loadingModelID = nil
            }
            containers[modelID] = loaded
            touch(modelID)
            while loadedOrder.count > 2 {
                let evicted = loadedOrder.removeFirst()
                containers.removeValue(forKey: evicted)
            }
            progress(1.0)
            return loaded
        } catch {
            if loadingModelID == modelID {
                loadTask = nil
                loadingModelID = nil
            }
            throw error
        }
        #endif
    }

    public func unload() {
        loadTask?.cancel()
        loadTask = nil
        loadingModelID = nil
        containers.removeAll()
        loadedOrder.removeAll()
    }

    private func touch(_ modelID: String) {
        loadedOrder.removeAll { $0 == modelID }
        loadedOrder.append(modelID)
    }
}

/// Tier 2: local inference with MLX Swift (`MLXLLM` + `MLXLMCommon`).
public actor MLXLocalProvider: LLMProvider {
    public nonisolated let id = "mlx.local"
    public nonisolated let displayName = "MLX Local Model"
    public nonisolated var tier: AITier { .mlxLocal }

    private var modelID: String
    private let store: MLXModelStore
    private let logger = SteveLog.logger(.ai)

    public init(modelID: String = MLXModelCatalog.recommendedModelID, store: MLXModelStore = MLXModelStore()) {
        self.modelID = modelID
        self.store = store
    }

    public func setModelID(_ newModelID: String) {
        if newModelID != modelID {
            modelID = newModelID
        }
    }

    public func currentModelID() -> String {
        modelID
    }

    public func isModelDownloaded() async -> Bool {
        MLXModelCatalog.isModelDownloaded(modelID)
    }

    /// Downloads (if needed) and loads the selected model, reporting fraction progress.
    public func prepareModel(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await store.load(modelID: modelID, progress: progress)
    }

    public func unloadModel() async {
        await store.unload()
    }

    public func availability() async -> ProviderAvailability {
        guard MLXModelCatalog.isSupportedOnThisDevice else {
            return .unavailable(reason: "MLX local models are not supported in the iOS Simulator.")
        }
        guard MLXModelCatalog.hasSufficientRAM else {
            let gigabytes = Double(MLXModelCatalog.deviceRAMBytes) / 1_073_741_824.0
            return .unavailable(reason: "Local models need at least 8 GB of RAM (this device has \(String(format: "%.1f", gigabytes)) GB).")
        }
        if await store.isLoaded(modelID: modelID) {
            return .available
        }
        guard MLXModelCatalog.isModelDownloaded(modelID) else {
            return .unavailable(reason: "Download the local model in Settings to use MLX on-device inference.")
        }
        return .available
    }

    public nonisolated func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error> {
        #if targetEnvironment(simulator)
        return AsyncThrowingStream { continuation in
            continuation.finish(throwing: LLMProviderError.underlying("MLX local models are not supported in the iOS Simulator."))
        }
        #else
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.generate(request: request, continuation: continuation)
                } catch {
                    if error is CancellationError { return }
                    continuation.finish(throwing: LLMProviderError.underlying(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        #endif
    }

    /// Full system prompt plus the structured chat transcript. `ChatSession`'s
    /// single-prompt helpers replace the session messages and drop the system
    /// instructions, so the provider builds and sends the transcript itself.
    public static func chatTranscript(
        system: String,
        messages: [ChatMessage]
    ) -> [(role: String, content: String)] {
        var transcript: [(role: String, content: String)] = [("system", system)]
        for message in messages {
            switch message.role {
            case .system:
                continue
            case .user:
                transcript.append(("user", message.content))
            case .assistant:
                var content = message.content
                if !message.toolCalls.isEmpty {
                    let calls = message.toolCalls.map { call in
                        "<tool_call>{\"name\": \"\(call.name)\", \"arguments\": \(call.argumentsJSON)}</tool_call>"
                    }.joined(separator: "\n")
                    content = content.isEmpty ? calls : content + "\n" + calls
                }
                transcript.append(("assistant", content))
            case .tool:
                let name = message.toolName ?? "tool"
                transcript.append(("tool", "(\(name)) \(message.content)"))
            }
        }
        return transcript
    }

    private func generate(
        request: LLMRequest,
        continuation: AsyncThrowingStream<LLMStreamEvent, Error>.Continuation
    ) async throws {
        let targetModelID = request.modelOverrideID ?? modelID
        let container = try await loadedContainer(modelID: targetModelID)
        var system = request.systemPrompt
        if !request.tools.isEmpty {
            system += "\n\n" + ToolCallParser.toolInstructions(for: request.tools)
        }
        let transcript = Self.chatTranscript(system: system, messages: request.messages)
        let parameters = GenerateParameters(
            maxTokens: request.maxTokens ?? 320,
            temperature: Float(request.temperature ?? 0.6),
            topP: Float(request.topP ?? 0.9),
            repetitionPenalty: Float(request.repetitionPenalty ?? 1.05),
            repetitionContextSize: 64
        )
        let startedAt = Date()
        let result = try await container.perform { context -> (text: String, tokens: Int) in
            let chat = transcript.map { entry -> Chat.Message in
                switch entry.role {
                case "system": return .system(entry.content)
                case "assistant": return .assistant(entry.content)
                case "tool": return .tool(entry.content)
                default: return .user(entry.content)
                }
            }
            let input = try await context.processor.prepare(input: UserInput(chat: chat))
            let iterator = try TokenIterator(input: input, model: context.model, parameters: parameters)
            var detokenizer = NaiveStreamingDetokenizer(tokenizer: context.tokenizer)
            var extraEOS = Set(
                context.configuration.extraEOSTokens.compactMap { context.tokenizer.convertTokenToId($0) }
            )
            // Some chat models list several stop tokens; the generic ModelConfiguration
            // only knows the single EOS token from config.json.
            for marker in ["<|im_end|>", "<|endoftext|>"] {
                if let id = context.tokenizer.convertTokenToId(marker) {
                    extraEOS.insert(id)
                }
            }
            var text = ""
            var tokenCount = 0
            for token in iterator {
                if Task.isCancelled { break }
                if token == context.tokenizer.unknownTokenId
                    || token == context.tokenizer.eosTokenId
                    || extraEOS.contains(token) {
                    break
                }
                tokenCount += 1
                detokenizer.append(token: token)
                if let chunk = detokenizer.next(), !chunk.isEmpty {
                    text += chunk
                    continuation.yield(.token(chunk))
                }
            }
            return (text, tokenCount)
        }
        let fullText = result.text
        let elapsed = Date().timeIntervalSince(startedAt)
        logger.debug("MLX \(targetModelID, privacy: .public) generated \(result.tokens, privacy: .public) tokens in \(String(format: "%.2f", elapsed), privacy: .public)s")
        if Task.isCancelled {
            continuation.finish(throwing: LLMProviderError.cancelled)
            return
        }
        continuation.yield(.completed(text: fullText))
        continuation.finish()
    }

    private func loadedContainer(modelID targetModelID: String) async throws -> ModelContainer {
        try await store.load(modelID: targetModelID) { _ in }
    }
}
