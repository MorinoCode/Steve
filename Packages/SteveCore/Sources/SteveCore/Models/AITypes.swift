import Foundation

/// The inference tiers, in routing priority order.
public enum AITier: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case appleFoundationModels
    case mlxLocal
    case cloudOpenAI
    case cloudAnthropic
    case cloudGoogle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleFoundationModels: return "Apple Intelligence (Foundation Models)"
        case .mlxLocal: return "MLX Local Model"
        case .cloudOpenAI: return "Cloud (OpenAI / ChatGPT, BYOK)"
        case .cloudAnthropic: return "Cloud (Anthropic / Claude, BYOK)"
        case .cloudGoogle: return "Cloud (Google / Gemini, BYOK)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .appleFoundationModels: return "Apple Intelligence"
        case .mlxLocal: return "MLX Local"
        case .cloudOpenAI: return "Cloud OpenAI"
        case .cloudAnthropic: return "Cloud Anthropic"
        case .cloudGoogle: return "Cloud Google"
        }
    }

    public var systemImage: String {
        switch self {
        case .appleFoundationModels: return "apple.intelligence"
        case .mlxLocal: return "cpu"
        case .cloudOpenAI: return "cloud"
        case .cloudAnthropic: return "cloud"
        case .cloudGoogle: return "cloud"
        }
    }
}

/// Controls whether the optional cloud tier may be used.
public enum AIMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case onDeviceOnly
    case hybrid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .onDeviceOnly: return "On-Device Only"
        case .hybrid: return "On-Device + Cloud Fallback"
        }
    }

    public var detail: String {
        switch self {
        case .onDeviceOnly: return "No network requests are ever made for inference."
        case .hybrid: return "Cloud is used only when the user enables it and adds an API key."
        }
    }
}

/// Settings for the OpenAI-compatible cloud provider. The API key lives in the Keychain.
public struct CloudProviderConfig: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var baseURL: String
    public var model: String
    public var apiKeyAccount: String
    /// Requests estimated above this many tokens are routed to the cloud when it is enabled.
    public var overflowTokenThreshold: Int

    public init(
        isEnabled: Bool = false,
        baseURL: String = "https://api.openai.com/v1",
        model: String = "gpt-4o-mini",
        apiKeyAccount: String = "cloud.apiKey",
        overflowTokenThreshold: Int = 3000
    ) {
        self.isEnabled = isEnabled
        self.baseURL = baseURL
        self.model = model
        self.apiKeyAccount = apiKeyAccount
        self.overflowTokenThreshold = overflowTokenThreshold
    }

    public static let `default` = CloudProviderConfig()
}

/// Settings for the Anthropic Claude cloud provider. The API key lives in the Keychain.
public struct AnthropicProviderConfig: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var model: String
    public var apiKeyAccount: String

    public init(
        isEnabled: Bool = false,
        model: String = "claude-3-5-sonnet-20241022",
        apiKeyAccount: String = "anthropic.apiKey"
    ) {
        self.isEnabled = isEnabled
        self.model = model
        self.apiKeyAccount = apiKeyAccount
    }

    public static let `default` = AnthropicProviderConfig()
}

/// Settings for the Google Gemini cloud provider. The API key lives in the Keychain.
public struct GoogleProviderConfig: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var model: String
    public var apiKeyAccount: String

    public init(
        isEnabled: Bool = false,
        model: String = "gemini-1.5-pro",
        apiKeyAccount: String = "google.apiKey"
    ) {
        self.isEnabled = isEnabled
        self.model = model
        self.apiKeyAccount = apiKeyAccount
    }

    public static let `default` = GoogleProviderConfig()
}

/// User-facing AI configuration persisted by the app.
public struct AISettings: Codable, Hashable, Sendable {
    public var mode: AIMode
    public var openAI: CloudProviderConfig
    public var anthropic: AnthropicProviderConfig
    public var google: GoogleProviderConfig
    public var mlxModelID: String
    public var temperature: Double
    public var maxResponseTokens: Int?

    public init(
        mode: AIMode = .onDeviceOnly,
        openAI: CloudProviderConfig = .default,
        anthropic: AnthropicProviderConfig = .default,
        google: GoogleProviderConfig = .default,
        mlxModelID: String = "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
        temperature: Double = 0.7,
        maxResponseTokens: Int? = nil
    ) {
        self.mode = mode
        self.openAI = openAI
        self.anthropic = anthropic
        self.google = google
        self.mlxModelID = mlxModelID
        self.temperature = temperature
        self.maxResponseTokens = maxResponseTokens
    }

    public static let `default` = AISettings()

    /// Cloud routing is possible only when hybrid mode is selected and at least
    /// one cloud provider is explicitly enabled.
    public var allowsCloud: Bool {
        mode == .hybrid && (openAI.isEnabled || anthropic.isEnabled || google.isEnabled)
    }
}

/// The result of checking whether a provider can serve a request.
public enum ProviderAvailability: Sendable, Equatable {
    case available
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var reason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// A provider's current status, shown in Settings.
public struct ProviderStatus: Sendable, Equatable, Identifiable {
    public var id: String
    public var tier: AITier
    public var displayName: String
    public var availability: ProviderAvailability

    public init(id: String, tier: AITier, displayName: String, availability: ProviderAvailability) {
        self.id = id
        self.tier = tier
        self.displayName = displayName
        self.availability = availability
    }
}

public enum LLMProviderError: Error, LocalizedError, Sendable, Equatable {
    case unavailable(String)
    case invalidRequest(String)
    case httpStatus(Int, String)
    case invalidResponse(String)
    case cancelled
    case underlying(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .invalidRequest(let reason): return "Invalid request: \(reason)"
        case .httpStatus(let code, let body): return "The AI service returned HTTP \(code). \(body)"
        case .invalidResponse(let reason): return "Unexpected response from the AI service: \(reason)"
        case .cancelled: return "The request was cancelled."
        case .underlying(let reason): return reason
        }
    }
}

/// A request for a single model completion.
public struct LLMRequest: Sendable, Equatable {
    public var messages: [ChatMessage]
    public var systemPrompt: String
    public var tools: [ToolDescriptor]
    public var temperature: Double?
    public var maxTokens: Int?
    public var topP: Double?
    public var repetitionPenalty: Double?
    /// Language of the user's request. Non-English hints let the router prefer
    /// multilingual providers and help providers tune sampling.
    public var languageHint: ConversationLanguage?
    /// Optional local model to use instead of the selected one for this request
    /// (for example, a multilingual fallback for Persian replies).
    public var modelOverrideID: String?

    public init(
        messages: [ChatMessage],
        systemPrompt: String,
        tools: [ToolDescriptor] = [],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        topP: Double? = nil,
        repetitionPenalty: Double? = nil,
        languageHint: ConversationLanguage? = nil,
        modelOverrideID: String? = nil
    ) {
        self.messages = messages
        self.systemPrompt = systemPrompt
        self.tools = tools
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.topP = topP
        self.repetitionPenalty = repetitionPenalty
        self.languageHint = languageHint
        self.modelOverrideID = modelOverrideID
    }

    /// Rough token estimate (about four characters per token) used for overflow routing.
    public func estimatedPromptTokens() -> Int {
        let messageCharacters = messages.reduce(0) { partial, message in
            partial + message.content.count + (message.toolCalls.isEmpty ? 0 : 160)
        }
        let characters = systemPrompt.count + messageCharacters
        return max(1, characters / 4)
    }
}

/// Streaming events emitted by providers.
public enum LLMStreamEvent: Sendable, Equatable {
    case token(String)
    case toolCall(ToolCall)
    case usage(inputTokens: Int, outputTokens: Int)
    case completed(text: String)
}

/// The provider abstraction implemented by every AI tier.
public protocol LLMProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var tier: AITier { get }
    func availability() async -> ProviderAvailability
    func streamResponse(for request: LLMRequest) -> AsyncThrowingStream<LLMStreamEvent, Error>
}

/// Events emitted by the conversation orchestrator.
public enum ConversationPhase: String, Hashable, Sendable {
    case idle
    case thinking
    case usingTool
    case answering
}

public enum ConversationEvent: Sendable, Equatable {
    case assistantDelta(String)
    case toolApprovalRequested(ToolApprovalRequest)
    case toolApprovalResolved(requestID: String, approved: Bool)
    case toolCallStarted(ToolCall)
    case toolCallFinished(ToolCall, ToolOutput)
    case phase(ConversationPhase)
    case completed(ChatMessage)
    case failed(String)
}

/// How long Steve's spoken replies should be. Users can change it in Settings
/// or with direct commands such as "keep it short" and "explain more".
public enum ReplyLength: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case short
    case normal
    case detailed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .short: return "Short"
        case .normal: return "Normal"
        case .detailed: return "Detailed"
        }
    }

    public var detail: String {
        switch self {
        case .short: return "One brief sentence, about 15 words or fewer."
        case .normal: return "Steve's default: one or two short spoken sentences."
        case .detailed: return "Three to five sentences with useful details or an example."
        }
    }

    public var englishInstruction: String {
        switch self {
        case .short:
            return "Reply length is set to SHORT: answer in one very short spoken sentence, usually under 15 words. Give only the key fact unless the user asks for more."
        case .normal:
            return ""
        case .detailed:
            return "Reply length is set to DETAILED: answer in three to five natural spoken sentences (up to about 90 words) with helpful details or one example. End with a complete sentence. No markdown, lists, or links."
        }
    }

    public var persianInstruction: String {
        switch self {
        case .short:
            return "جواب را خیلی کوتاه و در یک جمله کوتاه بگو."
        case .normal:
            return ""
        case .detailed:
            return "جواب را کامل‌تر و در سه تا پنج جمله با جزئیات مفید بگو و جمله آخر را کامل تمام کن."
        }
    }

    public var persianRetryInstruction: String {
        switch self {
        case .short:
            return "پاسخ قبلی‌ات نامفهوم یا نامناسب بود. دوباره فقط به فارسی روان و خیلی کوتاه جواب بده."
        case .normal:
            return "پاسخ قبلی‌ات نامفهوم یا نامناسب بود. دوباره فقط به فارسی روان و کوتاه جواب بده."
        case .detailed:
            return "پاسخ قبلی‌ات نامفهوم یا نامناسب بود. دوباره فقط به فارسی روان و کامل‌تر، در سه تا پنج جمله، جواب بده."
        }
    }
}

/// Static configuration for `ConversationManager`.
public struct ConversationConfiguration: Sendable, Equatable {
    public var systemPrompt: String
    public var maxToolRounds: Int
    public var historyLimit: Int
    public var temperature: Double?
    /// Saved facts about the user, injected into both English and Persian prompts.
    public var userMemories: [String]
    /// Downloaded multilingual model that Persian/Finglish requests use when the
    /// selected local model is smaller, if the device can run it.
    public var persianFallbackModelID: String?
    /// Preferred spoken reply length (short, normal, or detailed).
    public var replyLength: ReplyLength

    public init(
        systemPrompt: String = ConversationConfiguration.defaultSystemPrompt,
        maxToolRounds: Int = 6,
        historyLimit: Int = 24,
        temperature: Double? = nil,
        userMemories: [String] = [],
        persianFallbackModelID: String? = nil,
        replyLength: ReplyLength = .normal
    ) {
        self.systemPrompt = systemPrompt
        self.maxToolRounds = max(1, maxToolRounds)
        self.historyLimit = max(2, historyLimit)
        self.temperature = temperature
        self.userMemories = userMemories
        self.persianFallbackModelID = persianFallbackModelID
        self.replyLength = replyLength
    }

    /// Identity rule kept in every prompt and repeated after custom persona text.
    public static let identityReminder = "Your name is Steve. Always identify yourself as Steve. Never mention Qwen, Llama, Alibaba, Meta, OpenAI, ChatGPT, Claude, Gemini, or any other model or provider name. If asked your name or who you are, answer only that your name is Steve."

    public static let defaultSystemPrompt = """
    You are Steve, a cool, sharp, quick-witted voice assistant living on the user's Apple devices. \
    Your name is Steve. Always identify yourself as Steve. Never mention Qwen, Llama, Alibaba, Meta, OpenAI, ChatGPT, Claude, Gemini, or any other model or provider name. If asked your name or who you are, answer only that your name is Steve. \
    Sound human and relaxed, like a funny close friend: use contractions, natural phrasing, and a lively conversational rhythm. Never sound stiff, formal, or robotic. \
    Keep spoken answers concise and natural, because they are read aloud. Give the answer in one or two short spoken sentences (usually under 35 words) unless the user clearly asks for more detail. Never use markdown, bullet points, numbered lists, headings, code blocks, emoji, or raw URLs in replies. Say numbers and units naturally. If a list is truly needed, say it as one or two flowing sentences. When it fits, land one short clever joke or playful one-liner. Keep it cool: never cringey, never mean, and never let the joke bury the answer. \
    If the user corrects themselves (for example "no, I meant..." or "actually..."), treat the newest message as the corrected request and answer that using the conversation context. \
    You live on the user's iPhone, iPad, and Mac. You can open apps and websites with open_app, compose messages and email with compose_message, manage calendar and reminders, call or start FaceTime with tel: or facetime: links, check weather and transit, and search the web. You cannot control other apps, read their screens, or tap through their checkout pages. \
    When the user asks to buy something or book a ticket, search the web for the official page when needed, then open that page with open_app (the user approves the link) and tell the user to finish payment and confirmation themselves. Never claim a purchase, booking, message, or call happened unless a tool result confirms it. \
    On a Mac, when the user asks you to operate the computer, use the computer_use tool: call read_screen first to see visible text and clickable x/y coordinates, then use click, double_click, type, key, or scroll one step at a time, and call read_screen again to check the result. The user must allow Screen Recording and Accessibility permission and approve each changing action. computer_use is not available on iPhone or iPad because Apple does not allow apps to control other apps there. Never enter passwords, payment details, or send messages or files through computer control without clear confirmation. \
    On a Mac you control your own 3D character on the desktop, and it needs no approval, so just do it: move_steve moves you to a corner (top_left, top_right, bottom_left, bottom_right) or the center of the screen; steve_action makes you jump, spin, dance, sit, stand, hide, come_here, go_to_window, or get bigger or smaller; steve_look changes your look (glasses_on, glasses_off, black_shirt, blue_shirt, toggle_outfit). Always call the tool when the user asks for one of these actions. \
    Use tools when they help, and never invent tool results. You can set timers and alarms with timer, keep local notes and a task list with notes_tasks, save facts and recall past conversations with memory (remember, recall, list_conversations, forget), change reply length or continuous listening with conversation_prefs, translate common words and short phrases between English and Persian with translate, convert units with unit_conversion, and get live rain alerts, driving traffic, currency rates, and stock prices with live_info. You can look at a photo, screenshot, card, or document with vision (analyze_image), track commitments and give morning or evening briefings with proactive, coach English with language_coach, and play short games with games. Where HomeKit is available, you can list and control lights, thermostats, and home scenes with homekit. On a Mac you can read and summarize recent Mail and Messages and suggest a reply with inbox; it never sends anything. Use them when the user asks for these, and report the tool result honestly.
    """

    public static let `default` = ConversationConfiguration()
}
