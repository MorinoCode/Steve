import CoreGraphics
import Foundation
import Observation
import SwiftData
import SwiftUI
import UserNotifications
import SteveCore
import SteveAI
import SteveTools
import SteveVoice
import SteveAvatar3D

/// Progress of the on-device MLX model download and load.
enum LocalModelPreparationState: Equatable, Sendable {
    case idle
    case downloading(progress: Double)
    case retrying(seconds: Int, attempt: Int, totalAttempts: Int)
    case failed(String)
}

/// Composition root for the whole app: persistence, avatar, AI router, voice
/// pipeline, tools, plugins, and settings.
@MainActor
@Observable
final class AppServices {
    static let shared = AppServices()

    // MARK: Persistence

    let modelContainer: ModelContainer?
    let settingsStore: SettingsStore
    let memoryStore: MemoryStore
    let preferencesStore: AssistantPreferencesStore
    let routineStore: RoutineStore
    let proactiveStore: ProactiveStore
    let stageAppearanceStore: StageAppearanceStore
    let syncService: CrossDeviceSyncService
    let conversationTombstones: ConversationTombstoneStore
    let conversationRemote: (any ConversationRemoteStore)?

    // MARK: Avatar

    private(set) var avatarConfig: AvatarConfig
    let avatarController: AvatarRigController

    // MARK: AI

    private(set) var aiSettings: AISettings
    let mlxProvider: MLXLocalProvider
    private(set) var router: AIRouter
    private(set) var conversationManager: ConversationManager
    let toolRegistry: ToolRegistry
    let executor: SystemActionExecutor

    // MARK: Voice

    let audioSession = AudioSessionController()
    let speechRecognizer: SpeechRecognizer
    let voiceSynthesizer = VoiceSynthesizer()
    let wakeWordDetector = WakeWordDetector()
    let voiceMessageRecorder = VoiceMessageRecorder()

    // MARK: Live Activity

    let liveActivity = LiveActivityController()

    /// Local storage for recorded workflows.
    public let workflowStore: WorkflowStore

    /// Local storage for screen watchers.
    public let screenWatcherStore: ScreenWatcherStore

    /// Local storage for calendar auto-replies.
    public let autoReplyStore: AutoReplyStore

    // MARK: Action approval

    /// Shows the Allow/Deny prompt for model-requested side-effect actions.
    let actionApprovals = ActionApprovalCenter()

    // MARK: Observable UI state

    private(set) var onboardingComplete: Bool
    private(set) var providerStatuses: [ProviderStatus] = []
    private(set) var cloudKeySaved = false
    /// True when any cloud provider API key is saved in the Keychain.
    var anyCloudKeySaved: Bool {
        KeychainStore().contains(aiSettings.openAI.apiKeyAccount)
            || KeychainStore().contains(aiSettings.anthropic.apiKeyAccount)
            || KeychainStore().contains(aiSettings.google.apiKeyAccount)
    }
    private(set) var localModelPreparationState: LocalModelPreparationState = .idle
    var pluginStates: [String: Bool] = [:]
    private(set) var asksBeforeActions: Bool
    var wakeWordEnabled: Bool
    private(set) var continueConversation: Bool
    /// Opacity of the macOS desktop companion window in `0.3...1.0`.
    private(set) var desktopCompanionOpacity: Double
    /// Focus Mode hides Steve's on-screen character while voice, wake word,
    /// and shortcuts keep working.
    private(set) var focusModeEnabled: Bool
    private(set) var wakeWordErrorMessage: String?
    private(set) var speechLanguage: SpeechLanguage = .english
    /// High contrast mode increases border and text contrast for accessibility.
    private(set) var highContrastEnabled: Bool = false
    /// Whether local weather alerts are enabled.
    private(set) var weatherAlertsEnabled: Bool = false
    /// Active weather alerts loaded from the shared store.
    private(set) var weatherAlerts: [WeatherAlert] = []
    /// Persists weather alerts in the shared App Group defaults.
    let weatherAlertStore: WeatherAlertStore
    /// Whether location-based reminders are enabled.
    private(set) var locationTriggersEnabled: Bool = false
    /// Follow-ups that have a location trigger.
    private(set) var locationTriggers: [FollowUpItem] = []
    /// Whether Switch Control support is enabled for switch users.
    private(set) var switchControlEnabled: Bool = false
    /// Whether auto-scanning through interactive elements is active.
    private(set) var switchControlScanningEnabled: Bool = false
    /// Auto-scan speed in seconds per item.
    private(set) var switchControlScanSpeed: Double = 2.0
    /// Current index in the auto-scan sequence.
    private(set) var switchControlCurrentItemIndex: Int = 0
    /// Whether visual sound indicators (flashing borders, subtitles) are on.
    private(set) var visualSoundIndicatorsEnabled: Bool = false
    /// Whether audio is routed to hearing devices (MFi hearing aids/AirPods).
    private(set) var hearingAidRoutingEnabled: Bool = false
    /// Manages location-based trigger monitoring for follow-ups.
    let locationTriggerManager: LocationTriggerManager
    private(set) var replyLength: ReplyLength = .normal
    private(set) var memories: [MemoryFact] = []
    private(set) var conversationSummaries: [ConversationSummary] = []
    private(set) var routines: [Routine] = []
    private(set) var followUps: [FollowUpItem] = []
    private(set) var briefingPreferences: BriefingPreferences = .default
    private(set) var conversationHistory: [ConversationHistoryItem] = []
    private(set) var activeConversationID: UUID?
    private(set) var cloudSyncEnabled: Bool
    private(set) var syncStatus: CrossDeviceSyncStatus?
    private(set) var lastConversationSyncDate: Date?
    private(set) var conversationSyncError: String?
    private(set) var stageAppearance: DayNightMode = .automatic
    private(set) var computerUseSessionActive: Bool = false
    private(set) var computerUseRemainingSeconds: Int = 0
    private(set) var computerUseRecords: [ComputerUseRecord] = []
    /// When true, Steve's avatar accessories and colors change with the season.
    private(set) var seasonalOutfitEnabled: Bool
    private var clearedConversationAt: Date?
    private var proactiveTask: Task<Void, Never>?
    private var syncTask: Task<Void, Never>?
    private var syncObserver: NSObjectProtocol?
    private var isSyncing = false
    private var conversationSyncTask: Task<Void, Never>?
    private(set) var isConversationSyncing = false
    private var wakeStartGeneration = 0

    // MARK: Assistant (lazy to avoid an init cycle)

    private var assistantStorage: AssistantViewModel?
    var assistant: AssistantViewModel {
        if let existing = assistantStorage {
            return existing
        }
        let created = AssistantViewModel(services: self)
        assistantStorage = created
        return created
    }

    private var notificationTokens: [NSObjectProtocol] = []
    private var mlxPreparationTask: Task<Void, Never>?
    private var didBootstrap = false
    /// True when launched with `-steve.uiTestMode YES` in DEBUG builds. UI tests
    /// use simulated speech, a deterministic local model, an in-memory store,
    /// and no Wake Word, so they never show permission prompts or touch real
    /// user history.
    let isUITestMode: Bool
    #if DEBUG
    /// True when UI tests launch with `-steve.uiTestHoldSpeaking YES`, so the
    /// assistant stays in the speaking state without audio for barge-in tests.
    let uiTestHoldSpeaking: Bool
    #endif

    // MARK: - Init

    private init() {
        let store = SettingsStore()
        let loadedSettings = store.loadAISettings()
        #if DEBUG
        let uiTestMode = UserDefaults.standard.bool(forKey: "steve.uiTestMode")
        #else
        let uiTestMode = false
        #endif
        let loadedLanguage: SpeechLanguage = uiTestMode ? .english : store.speechLanguage
        let memoryStore = uiTestMode ? MemoryStore(inMemory: true) : MemoryStore.shared
        let preferencesStore = uiTestMode ? AssistantPreferencesStore(inMemory: true) : AssistantPreferencesStore.shared
        let routineStore = uiTestMode ? RoutineStore(inMemory: true) : RoutineStore.shared
        let proactiveStore = uiTestMode ? ProactiveStore(inMemory: true) : ProactiveStore.shared
        let languageCoachStore = uiTestMode ? LanguageCoachStore(inMemory: true) : LanguageCoachStore.shared
        let gamesStore = uiTestMode ? GamesStore(inMemory: true) : GamesStore.shared
        let stageAppearanceStore = uiTestMode ? StageAppearanceStore(inMemory: true) : StageAppearanceStore.shared
        let syncService = uiTestMode
            ? CrossDeviceSyncService(store: InMemoryKeyValueSyncStore())
            : CrossDeviceSyncService(store: UbiquitousKeyValueSyncStore(), localDefaults: .standard)
        let conversationTombstones = uiTestMode
            ? ConversationTombstoneStore(inMemory: true)
            : ConversationTombstoneStore()
        let conversationRemote: (any ConversationRemoteStore)? = uiTestMode
            ? InMemoryConversationRemoteStore()
            : CloudKitConversationRemoteStore()
        let loadedMemories = memoryStore.loadFacts()
        let loadedSummaries = memoryStore.loadConversationSummaries()
        let loadedReplyLength = uiTestMode ? ReplyLength.normal : preferencesStore.loadReplyLength()
        let loadedContinueConversation = uiTestMode ? false : preferencesStore.loadContinueConversation()
        self.isUITestMode = uiTestMode
        #if DEBUG
        self.uiTestHoldSpeaking = uiTestMode && UserDefaults.standard.bool(forKey: "steve.uiTestHoldSpeaking")
        #endif
        self.speechRecognizer = SpeechRecognizer(
            locale: Locale(identifier: loadedLanguage.localeIdentifier),
            simulated: uiTestMode
        )
        self.settingsStore = store
        self.weatherAlertStore = WeatherAlertStore.shared
        self.locationTriggerManager = LocationTriggerManager.shared
        self.memoryStore = memoryStore
        self.preferencesStore = preferencesStore
        self.routineStore = routineStore
        self.proactiveStore = proactiveStore
        self.stageAppearanceStore = stageAppearanceStore
        self.syncService = syncService
        self.workflowStore = WorkflowStore.shared
        self.screenWatcherStore = ScreenWatcherStore.shared
        self.autoReplyStore = AutoReplyStore.shared
        self.conversationTombstones = conversationTombstones
        self.conversationRemote = conversationRemote
        self.aiSettings = loadedSettings
        self.onboardingComplete = store.onboardingCompleted
        self.asksBeforeActions = store.asksBeforeActions
        self.wakeWordEnabled = uiTestMode ? false : store.wakeWordEnabled
        self.continueConversation = loadedContinueConversation
        self.desktopCompanionOpacity = uiTestMode ? 1.0 : store.desktopCompanionOpacity
        self.focusModeEnabled = uiTestMode ? false : store.focusModeEnabled
        self.switchControlEnabled = uiTestMode ? false : store.switchControlEnabled
        self.switchControlScanningEnabled = uiTestMode ? false : store.switchControlScanningEnabled
        self.switchControlScanSpeed = uiTestMode ? 2.0 : store.switchControlScanSpeed
        self.visualSoundIndicatorsEnabled = uiTestMode ? false : store.visualSoundIndicatorsEnabled
        self.hearingAidRoutingEnabled = uiTestMode ? false : store.hearingAidRoutingEnabled
        self.speechLanguage = loadedLanguage
        self.replyLength = loadedReplyLength
        self.memories = loadedMemories
        self.conversationSummaries = loadedSummaries
        self.routines = routineStore.loadRoutines()
        self.followUps = proactiveStore.listFollowUps(includeCompleted: true)
        self.briefingPreferences = proactiveStore.loadBriefingPreferences()
        self.cloudSyncEnabled = uiTestMode ? false : store.cloudSyncEnabled
        self.syncStatus = syncService.status()
        self.stageAppearance = uiTestMode ? .automatic : stageAppearanceStore.load()
        self.clearedConversationAt = uiTestMode ? nil : store.clearedConversationAt
        self.seasonalOutfitEnabled = uiTestMode ? false : UserDefaults.standard.bool(forKey: "steve.seasonalOutfitEnabled")
        self.computerUseSessionActive = ComputerUseSession.shared.isActive()
        self.computerUseRemainingSeconds = Int(ComputerUseSession.shared.remainingSeconds().rounded(.up))
        self.computerUseRecords = ComputerUseJournal.shared.recentRecords(limit: 20)

        // SwiftData container stays local and deterministic. Full conversation
        // transcripts sync through `CloudKitConversationRemoteStore`, which merges
        // records by conversation id and keeps deletions as tombstones.
        let container: ModelContainer?
        if uiTestMode {
            container = try? StevePersistence.makeInMemoryContainer()
        } else {
            container = try? StevePersistence.makeContainer()
        }
        self.modelContainer = container

        // Load the active avatar configuration.
        var config = AvatarConfig.default
        if let context = container?.mainContext {
            let descriptor = FetchDescriptor<AvatarProfile>()
            if let profiles = try? context.fetch(descriptor),
               let profile = profiles.first(where: { $0.isActive }) ?? profiles.first {
                let loaded = profile.loadConfig()
                let migrated = loaded.migratedFromLegacyVoiceDefaults()
                config = migrated
                if migrated != loaded {
                    profile.store(migrated)
                    try? context.save()
                }
            }
        }
        self.avatarConfig = config
        self.avatarController = AvatarRigController(config: config)

        let executor = SystemActionExecutor()
        self.executor = executor
        let registry = ToolRegistry(tools: BuiltInTools.makeAll(
            executor: executor,
            memoryStore: memoryStore,
            preferencesStore: preferencesStore,
            proactiveStore: proactiveStore,
            languageCoachStore: languageCoachStore,
            gamesStore: gamesStore,
            workflowStore: workflowStore,
            screenWatcherStore: screenWatcherStore,
            autoReplyStore: autoReplyStore,
            publishWidgetWeather: !uiTestMode
        ))
        self.toolRegistry = registry

        let mlxProvider = MLXLocalProvider(modelID: loadedSettings.mlxModelID)
        self.mlxProvider = mlxProvider
        let router = AIRouter(
            providers: Self.makeProviders(uiTestMode: uiTestMode, mlxProvider: mlxProvider, settings: loadedSettings),
            settings: loadedSettings
        )
        self.router = router

        let approvals = actionApprovals
        let approvalPolicy = Self.makeApprovalPolicy(asksBeforeActions: store.asksBeforeActions)
        self.conversationManager = ConversationManager(
            router: router,
            registry: registry,
            configuration: Self.makeConversationConfiguration(
                avatarConfig: config,
                aiSettings: loadedSettings,
                memories: loadedMemories,
                replyLength: loadedReplyLength
            ),
            approvalPolicy: approvalPolicy,
            approvalHandler: { request in await approvals.request(request) },
            preferencesStore: preferencesStore,
            memoryStore: memoryStore,
            routineStore: routineStore
        )

        for id in BuiltInTools.identifiers {
            pluginStates[id] = true
        }
        liveActivity.setEnabled(!uiTestMode)
        observeNotifications()
        wakeWordDetector.onError = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self, self.wakeWordEnabled else { return }
                self.handleWakeWordFailure(message)
            }
        }
        #if DEBUG
        if uiTestMode, UserDefaults.standard.object(forKey: "steve.uiTestVoiceProgress") != nil {
            let progress = min(max(UserDefaults.standard.double(forKey: "steve.uiTestVoiceProgress"), 0), 1)
            voiceSynthesizer.setNeuralVoiceStatusForTesting(.preparing(progress: progress))
        }
        #endif
        #if DEBUG
        Self.stageUITestSharedIngestIfNeeded(uiTestMode: uiTestMode)
        #endif
    }

    #if DEBUG
    /// Stages one or more comma-separated Share Sheet fixtures in the shared
    /// ingest queue for UI tests. Staging launches run with
    /// `-steve.ignoreSharedRequests YES`, so the app writes the queue and exits;
    /// the next launch consumes every item in order through the normal
    /// `handleIncomingPrompt()` path.
    private static func stageUITestSharedIngestIfNeeded(uiTestMode: Bool) {
        guard uiTestMode,
              let rawFixtures = UserDefaults.standard.string(forKey: "steve.uiTestShareFixture") else { return }
        let fixtures = rawFixtures
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !fixtures.isEmpty else { return }
        SteveSharedStorage.clearPendingIngest()
        for fixture in fixtures {
            if let item = uiTestSharedIngestItem(fixture: fixture) {
                SteveSharedStorage.enqueueIngest(item)
            }
        }
    }

    private static func uiTestSharedIngestItem(fixture: String) -> SharedIngestItem? {
        switch fixture {
        case "text":
            return SharedIngestItem(
                kind: .text,
                text: "Shared note from Safari: buy two tickets for Friday",
                source: "shareSheet"
            )
        case "link":
            return SharedIngestItem(
                kind: .link,
                urlString: "https://example.com/steve-shared-link",
                source: "shareSheet"
            )
        case "image":
            guard let data = uiTestSharedImageData(),
                  let path = SteveSharedStorage.storeSharedImageData(data, fileName: "shared-image", fileExtension: "jpg") else {
                return nil
            }
            return SharedIngestItem(kind: .image, filePath: path, source: "shareSheet")
        default:
            return nil
        }
    }

    private static func uiTestSharedImageData() -> Data? {
        let width = 32
        let height = 32
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.55, green: 0.36, blue: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        return VisionImageAnalyzer.downscaledJPEGData(from: image, maxDimension: 32, quality: 0.9)
    }
    #endif

    // MARK: - Lifecycle

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        loadPluginConfig()
        applyWebSearchEndpoint(settingsStore.webSearchEndpoint, persist: false)
        cloudKeySaved = isUITestMode ? false : anyCloudKeySaved
        liveActivity.configure(primary: avatarConfig.primaryColor, accent: avatarConfig.accentColor)
        if !isUITestMode {
            // Warm the natural voice in the background so the first reply is quick.
            voiceSynthesizer.prepareNeuralVoiceIfNeeded(settings: avatarConfig.voice)
            writeWidgetSnapshot()
            await restoreLatestConversation()
            refreshHistory()
            setupSync()
            startProactiveScheduler()
            refreshComputerUseSessionState()
            refreshLocationTriggers()
            setupLocationTriggerManager()
        }
        await refreshProviderStatuses()
        if !isUITestMode {
            prepareLocalModelOnLaunchIfNeeded()
        }

        if onboardingComplete {
            handleIncomingPrompt()
        }
        if wakeWordEnabled && onboardingComplete {
            startWakeWord()
        }
        if seasonalOutfitEnabled && onboardingComplete {
            applySeasonalOutfit()
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        #if os(iOS)
        switch phase {
        case .active:
            if wakeWordEnabled && onboardingComplete {
                startWakeWord()
            }
            // Pick up items sent from the Share Sheet or Shortcuts while away.
            if onboardingComplete {
                handleIncomingPrompt()
            }
        case .background:
            stopWakeWord()
        default:
            break
        }
        #else
        _ = phase
        #endif
    }

    func completeOnboarding() {
        onboardingComplete = true
        settingsStore.onboardingCompleted = true
        if wakeWordEnabled {
            // Starts the listener; the system asks for Microphone and Speech
            // Recognition permission here if the user has not granted them yet.
            startWakeWord()
        }
        NotificationCenter.default.post(name: .steveOnboardingCompleted, object: nil)
        // Process any Share Sheet or Shortcut request that arrived before onboarding finished.
        handleIncomingPrompt()
    }

    // MARK: - AI settings

    func refreshProviderStatuses() async {
        providerStatuses = await router.statuses()
    }

    func updateAISettings(_ newSettings: AISettings) {
        aiSettings = newSettings
        settingsStore.saveAISettings(newSettings)
        let newModelID = newSettings.mlxModelID
        let provider = mlxProvider
        Task {
            await provider.setModelID(newModelID)
        }
        router = AIRouter(
            providers: Self.makeProviders(uiTestMode: isUITestMode, mlxProvider: provider, settings: newSettings),
            settings: newSettings
        )
        let approvals = actionApprovals
        let approvalPolicy = Self.makeApprovalPolicy(asksBeforeActions: asksBeforeActions)
        conversationManager = ConversationManager(
            router: router,
            registry: toolRegistry,
            configuration: makeConversationConfiguration(),
            approvalPolicy: approvalPolicy,
            approvalHandler: { request in await approvals.request(request) },
            preferencesStore: preferencesStore,
            memoryStore: memoryStore,
            routineStore: routineStore
        )
        Task {
            await refreshProviderStatuses()
        }
    }

    func setAIMode(_ mode: AIMode) {
        var updated = aiSettings
        updated.mode = mode
        updateAISettings(updated)
    }

    func saveCloudSettings(_ config: CloudProviderConfig, apiKey: String?) throws {
        var config = config
        config.baseURL = try CloudEndpoint.normalizeBaseURL(config.baseURL)
        let previousBaseURL = (try? CloudEndpoint.normalizeBaseURL(aiSettings.openAI.baseURL))
            ?? aiSettings.openAI.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpointChanged = previousBaseURL != config.baseURL
        if !isUITestMode {
            let keychain = KeychainStore()
            if endpointChanged {
                // Never send a saved key to a new endpoint.
                try? keychain.delete(config.apiKeyAccount)
            }
            if let apiKey {
                let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    try keychain.delete(config.apiKeyAccount)
                } else {
                    try keychain.set(trimmed, for: config.apiKeyAccount)
                }
            }
            cloudKeySaved = anyCloudKeySaved
        }
        var updated = aiSettings
        updated.openAI = config
        updateAISettings(updated)
    }

    func saveAnthropicSettings(_ config: AnthropicProviderConfig, apiKey: String?) throws {
        var config = config
        if !isUITestMode {
            let keychain = KeychainStore()
            if let apiKey {
                let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    try keychain.delete(config.apiKeyAccount)
                } else {
                    try keychain.set(trimmed, for: config.apiKeyAccount)
                }
            }
        }
        var updated = aiSettings
        updated.anthropic = config
        updateAISettings(updated)
    }

    func saveGoogleSettings(_ config: GoogleProviderConfig, apiKey: String?) throws {
        var config = config
        if !isUITestMode {
            let keychain = KeychainStore()
            if let apiKey {
                let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    try keychain.delete(config.apiKeyAccount)
                } else {
                    try keychain.set(trimmed, for: config.apiKeyAccount)
                }
            }
        }
        var updated = aiSettings
        updated.google = config
        updateAISettings(updated)
    }

    func setAsksBeforeActions(_ enabled: Bool) {
        asksBeforeActions = enabled
        settingsStore.asksBeforeActions = enabled
        let manager = conversationManager
        let policy = Self.makeApprovalPolicy(asksBeforeActions: enabled)
        Task {
            await manager.updateApprovalPolicy(policy)
        }
        if !enabled {
            actionApprovals.denyPending()
        }
    }

    func removeCloudKey() {
        if !isUITestMode {
            try? KeychainStore().delete(aiSettings.openAI.apiKeyAccount)
            try? KeychainStore().delete(aiSettings.anthropic.apiKeyAccount)
            try? KeychainStore().delete(aiSettings.google.apiKeyAccount)
        }
        cloudKeySaved = false
        Task {
            await refreshProviderStatuses()
        }
    }

    /// Starts the local MLX download when no on-device engine is ready yet, so a
    /// fresh install can answer locally without a manual setup step.
    private func prepareLocalModelOnLaunchIfNeeded() {
        guard mlxPreparationTask == nil,
              MLXModelCatalog.isSupportedOnThisDevice,
              MLXModelCatalog.hasSufficientRAM,
              !MLXModelCatalog.isModelDownloaded(aiSettings.mlxModelID) else { return }
        if case .failed = localModelPreparationState { return }
        let appleReady = providerStatuses.first(where: { $0.tier == .appleFoundationModels })?.availability.isAvailable ?? false
        guard !appleReady else { return }
        prepareMLXModel()
    }

    /// Downloads (if needed) and loads the selected local MLX model. A failed
    /// attempt is retried automatically after 2s and then 5s.
    func prepareMLXModel() {
        guard mlxPreparationTask == nil else { return }
        localModelPreparationState = .downloading(progress: 0)
        let provider = mlxProvider
        mlxPreparationTask = Task { [weak self] in
            guard let self else { return }
            let totalAttempts = 3
            for attempt in 1...totalAttempts {
                do {
                    try await provider.prepareModel { fraction in
                        Task { @MainActor in
                            guard case .downloading = self.localModelPreparationState else { return }
                            self.localModelPreparationState = .downloading(progress: fraction)
                        }
                    }
                    self.localModelPreparationState = .idle
                    break
                } catch {
                    if Task.isCancelled {
                        self.localModelPreparationState = .idle
                        break
                    }
                    guard attempt < totalAttempts else {
                        self.localModelPreparationState = .failed(error.localizedDescription)
                        break
                    }
                    let delay: TimeInterval = attempt == 1 ? 2 : 5
                    self.localModelPreparationState = .retrying(
                        seconds: Int(delay),
                        attempt: attempt + 1,
                        totalAttempts: totalAttempts
                    )
                    do {
                        try await Task.sleep(for: .seconds(delay))
                    } catch {
                        self.localModelPreparationState = .idle
                        break
                    }
                }
            }
            self.mlxPreparationTask = nil
            await self.refreshProviderStatuses()
        }
    }

    func unloadMLXModel() {
        let provider = mlxProvider
        Task {
            await provider.unloadModel()
            await self.refreshProviderStatuses()
        }
    }

    func makeConversationConfiguration() -> ConversationConfiguration {
        Self.makeConversationConfiguration(
            avatarConfig: avatarConfig,
            aiSettings: aiSettings,
            memories: memories,
            replyLength: replyLength
        )
    }

    private static func makeApprovalPolicy(asksBeforeActions: Bool) -> ToolApprovalPolicy {
        ToolApprovalPolicy(
            asksBeforeActions: asksBeforeActions,
            computerUseSession: .shared,
            computerUseJournal: .shared
        )
    }

    private static func makeConversationConfiguration(
        avatarConfig: AvatarConfig,
        aiSettings: AISettings,
        memories: [MemoryFact],
        replyLength: ReplyLength
    ) -> ConversationConfiguration {
        var configuration = ConversationConfiguration.default
        var prompt = ConversationConfiguration.defaultSystemPrompt + " " + avatarConfig.personaInstruction + " " + ConversationConfiguration.identityReminder
        let ordered = memories.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.createdAt < rhs.createdAt
        }
        let facts = ordered
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !facts.isEmpty {
            prompt += "\n\nLong-term memory about the user (use it naturally when relevant; never list it unless asked):\n"
            prompt += facts.map { "- \($0)" }.joined(separator: "\n")
        }
        configuration.systemPrompt = prompt
        configuration.temperature = aiSettings.temperature
        configuration.userMemories = facts
        configuration.persianFallbackModelID = MLXModelCatalog.persianFallbackModelID(
            selectedModelID: aiSettings.mlxModelID
        )
        configuration.replyLength = replyLength
        return configuration
    }

    // MARK: - Language and memory

    func setSpeechLanguage(_ language: SpeechLanguage) {
        speechLanguage = language
        if !isUITestMode {
            settingsStore.speechLanguage = language
        }
        speechRecognizer.updateLocale(Locale(identifier: language.localeIdentifier))
    }

    func setHighContrastEnabled(_ enabled: Bool) {
        highContrastEnabled = enabled
        if !isUITestMode {
            settingsStore.highContrastEnabled = enabled
        }
    }

    func setWeatherAlertsEnabled(_ enabled: Bool) {
        weatherAlertsEnabled = enabled
        weatherAlerts = weatherAlertStore.listAlerts()
    }

    func setLocationTriggersEnabled(_ enabled: Bool) {
        locationTriggersEnabled = enabled
        refreshLocationTriggers()
        if enabled {
            locationTriggerManager.startMonitoring()
        } else {
            locationTriggerManager.stopMonitoring()
        }
    }

    func setSwitchControlEnabled(_ enabled: Bool) {
        switchControlEnabled = enabled
        if !isUITestMode {
            settingsStore.switchControlEnabled = enabled
        }
    }

    func setSwitchControlScanningEnabled(_ enabled: Bool) {
        switchControlScanningEnabled = enabled
        if !isUITestMode {
            settingsStore.switchControlScanningEnabled = enabled
        }
        if enabled {
            switchControlCurrentItemIndex = 0
        }
    }

    func setSwitchControlScanSpeed(_ speed: Double) {
        switchControlScanSpeed = max(0.5, min(5.0, speed))
        if !isUITestMode {
            settingsStore.switchControlScanSpeed = switchControlScanSpeed
        }
    }

    func switchControlAdvance() {
        switchControlCurrentItemIndex += 1
    }

    func switchControlActivate() {
        // Post a notification so the currently scanned view can handle activation.
        NotificationCenter.default.post(name: .switchControlActivate, object: nil)
    }

    func setVisualSoundIndicatorsEnabled(_ enabled: Bool) {
        visualSoundIndicatorsEnabled = enabled
        if !isUITestMode {
            settingsStore.visualSoundIndicatorsEnabled = enabled
        }
    }

    func setHearingAidRoutingEnabled(_ enabled: Bool) {
        hearingAidRoutingEnabled = enabled
        voiceSynthesizer.hearingAidRoutingEnabled = enabled
        if !isUITestMode {
            settingsStore.hearingAidRoutingEnabled = enabled
        }
    }

    private func refreshLocationTriggers() {
        let all = ProactiveStore.shared.listFollowUps(includeCompleted: false)
        locationTriggers = all.filter { $0.hasLocationTrigger }
    }

    private func setupLocationTriggerManager() {
        locationTriggerManager.setOnLocationTriggered { [weak self] item in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Deliver the follow-up as a spoken announcement
                self.services.assistant.announceProactive(text: item.text)
            }
        }
        if locationTriggersEnabled {
            locationTriggerManager.startMonitoring()
        }
    }

    /// Saves facts the user states about themselves (name, preferences,
    /// "remember that ...") and refreshes the system prompt.
    func rememberFromUserMessage(_ text: String) {
        let facts = MemoryExtractor.extract(from: text)
        guard !facts.isEmpty else { return }
        let source: MemoryFactSource = Self.isExplicitRememberRequest(text) ? .explicit : .automatic
        guard memoryStore.addFacts(facts, source: source) > 0 else { return }
        refreshMemoryState()
    }

    private static func isExplicitRememberRequest(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = ["remember that", "remember i ", "remember my ", "remember me ", "یادت باشه", "یادت باشد", "به خاطر بسپار", "yadet bashe", "be khatere bespar"]
        return markers.contains { lower.contains($0) }
    }

    func addMemory(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard memoryStore.addFact(trimmed, source: .explicit)?.inserted == true else { return }
        refreshMemoryState()
    }

    func updateMemory(id: UUID, text: String) {
        guard memoryStore.updateFact(id: id, newText: text) != nil else { return }
        refreshMemoryState()
    }

    func toggleMemoryPinned(id: UUID) {
        guard let fact = memories.first(where: { $0.id == id }) else { return }
        guard memoryStore.setFactPinned(id: id, pinned: !fact.isPinned) != nil else { return }
        refreshMemoryState()
    }

    func deleteMemory(id: UUID) {
        guard memoryStore.deleteFact(id: id) != nil else { return }
        refreshMemoryState()
    }

    func clearMemories() {
        guard memoryStore.clearFacts() > 0 else { return }
        refreshMemoryState()
    }

    func deleteConversationSummary(id: UUID) {
        guard memoryStore.deleteConversationSummary(id: id) else { return }
        refreshMemoryState()
    }

    func clearConversationSummaries() {
        guard memoryStore.clearConversationSummaries() > 0 else { return }
        refreshMemoryState()
    }

    private func refreshMemoryState() {
        memories = memoryStore.loadFacts()
        conversationSummaries = memoryStore.loadConversationSummaries()
        updateConversationConfigurationFromState()
        scheduleSyncExport()
    }

    private func refreshPreferencesFromStore() {
        let newLength = preferencesStore.loadReplyLength()
        let newContinue = preferencesStore.loadContinueConversation()
        let lengthChanged = newLength != replyLength
        replyLength = newLength
        continueConversation = newContinue
        if lengthChanged {
            updateConversationConfigurationFromState()
        }
        scheduleSyncExport()
    }

    private func updateConversationConfigurationFromState() {
        let configuration = makeConversationConfiguration()
        let manager = conversationManager
        Task {
            await manager.updateConfiguration(configuration)
        }
    }

    // MARK: - Avatar settings

    /// Sets the avatar scale in `0.6...1.4` and persists it. On macOS this also
    /// changes the desktop companion window size.
    func setAvatarScale(_ scale: Double) {
        let clamped = min(max(scale, 0.6), 1.4)
        guard abs(avatarConfig.scale - clamped) > 0.0001 else { return }
        var config = avatarConfig
        config.scale = clamped
        updateAvatarConfig(config)
    }

    func adjustAvatarScale(by delta: Double) {
        setAvatarScale(avatarConfig.scale + delta)
    }

    func setDesktopCompanionOpacity(_ opacity: Double) {
        let clamped = min(max(opacity, 0.3), 1.0)
        desktopCompanionOpacity = clamped
        if !isUITestMode {
            settingsStore.desktopCompanionOpacity = clamped
        }
    }

    func setFocusMode(_ enabled: Bool) {
        guard focusModeEnabled != enabled else { return }
        focusModeEnabled = enabled
        if !isUITestMode {
            settingsStore.focusModeEnabled = enabled
        }
        NotificationCenter.default.post(
            name: .steveFocusModeChanged,
            object: nil,
            userInfo: ["enabled": enabled]
        )
    }

    /// Applies a `steve_look` appearance command to the active avatar config.
    private func applyCompanionAppearance(_ raw: String) {
        guard let change = SteveCompanionAppearanceChange(rawValue: raw) else { return }
        var config = avatarConfig
        switch change {
        case .glassesOn:
            config.setAccessory(.roundGlasses, enabled: true)
        case .glassesOff:
            config.setAccessory(.roundGlasses, enabled: false)
        case .blackShirt:
            config.setAccessory(.turtleneck, enabled: true)
        case .blueShirt:
            config.setAccessory(.turtleneck, enabled: false)
        case .toggleOutfit:
            config.setAccessory(.turtleneck, enabled: !config.hasAccessory(.turtleneck))
        }
        guard config != avatarConfig else { return }
        updateAvatarConfig(config)
    }

    func updateAvatarConfig(_ newConfig: AvatarConfig) {
        var config = newConfig
        config.updatedAt = Date()
        avatarConfig = config
        avatarController.updateConfig(config)
        persistAvatar(config)
        liveActivity.configure(primary: config.primaryColor, accent: config.accentColor)
        writeWidgetSnapshot()
        let configuration = makeConversationConfiguration()
        Task {
            await conversationManager.updateConfiguration(configuration)
        }
        if !isUITestMode {
            if NeuralVoiceCatalog.neuralVoiceID(for: config.voice.voiceIdentifier) != nil {
                voiceSynthesizer.prepareNeuralVoiceIfNeeded(settings: config.voice)
            } else if config.voice.voiceIdentifier != nil {
                // The user chose an Apple system voice; switch any reply that is
                // still waiting for a natural-voice download right away.
                voiceSynthesizer.switchToAppleVoiceNow(settings: config.voice)
            }
        }
    }

    private func persistAvatar(_ config: AvatarConfig) {
        guard let context = modelContainer?.mainContext else { return }
        let descriptor = FetchDescriptor<AvatarProfile>()
        let profiles = (try? context.fetch(descriptor)) ?? []
        let profile: AvatarProfile
        if let active = profiles.first(where: { $0.isActive }) ?? profiles.first {
            profile = active
            profile.isActive = true
        } else {
            profile = AvatarProfile(config: config, isActive: true)
            context.insert(profile)
        }
        profile.store(config)
        do {
            try context.save()
        } catch {
            SteveLog.logger(.persistence).error("Avatar save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Plugins and search endpoint

    func loadPluginConfig() {
        guard let context = modelContainer?.mainContext else {
            applyPluginStatesToRegistry()
            return
        }
        let descriptor = FetchDescriptor<PluginConfig>()
        if let configs = try? context.fetch(descriptor) {
            for config in configs where BuiltInTools.identifiers.contains(config.pluginID) {
                pluginStates[config.pluginID] = config.isEnabled
            }
        }
        applyPluginStatesToRegistry()
    }

    func setPluginEnabled(_ id: String, enabled: Bool) {
        pluginStates[id] = enabled
        if let context = modelContainer?.mainContext {
            let descriptor = FetchDescriptor<PluginConfig>()
            let configs = (try? context.fetch(descriptor)) ?? []
            if let existing = configs.first(where: { $0.pluginID == id }) {
                existing.isEnabled = enabled
                existing.updatedAt = Date()
            } else {
                context.insert(PluginConfig(pluginID: id, isEnabled: enabled))
            }
            try? context.save()
        }
        let registry = toolRegistry
        Task {
            await registry.setEnabled(enabled, for: id)
        }
    }

    private func applyPluginStatesToRegistry() {
        let states = pluginStates
        let registry = toolRegistry
        Task {
            for id in BuiltInTools.identifiers {
                await registry.setEnabled(states[id] ?? true, for: id)
            }
        }
    }

    func applyWebSearchEndpoint(_ template: String, persist: Bool = true) {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if persist {
            settingsStore.webSearchEndpoint = trimmed
        }
        let tool: WebSearchTool
        if trimmed.isEmpty {
            tool = WebSearchTool()
        } else {
            tool = WebSearchTool(provider: CustomEndpointSearchProvider(endpointTemplate: trimmed))
        }
        let registry = toolRegistry
        Task {
            await registry.register(tool)
        }
    }

    // MARK: - Wake word

    func setWakeWordEnabled(_ enabled: Bool) {
        wakeWordEnabled = enabled
        settingsStore.wakeWordEnabled = enabled
        wakeWordErrorMessage = nil
        if enabled {
            startWakeWord()
        } else {
            stopWakeWord()
        }
    }

    func setContinueConversation(_ enabled: Bool) {
        continueConversation = enabled
        preferencesStore.saveContinueConversation(enabled)
    }

    /// Speaks a short Persian sample with the best installed Persian voice so
    /// the user can hear the current voice quality before installing a better one.
    func previewPersianVoice() {
        voiceSynthesizer.stop()
        voiceSynthesizer.speak("سلام! من استیو هستم. چطور می‌توانم کمکتان کنم؟", settings: avatarConfig.voice)
    }

    func setReplyLength(_ length: ReplyLength) {
        replyLength = length
        preferencesStore.saveReplyLength(length)
        updateConversationConfigurationFromState()
    }

    private func startWakeWord() {
        let detector = wakeWordDetector
        wakeStartGeneration &+= 1
        let generation = wakeStartGeneration
        wakeWordErrorMessage = nil
        Task { [weak self] in
            do {
                try await detector.start()
            } catch {
                guard let self, self.wakeStartGeneration == generation, self.wakeWordEnabled else { return }
                self.handleWakeWordFailure(error.localizedDescription)
            }
        }
    }

    private func stopWakeWord() {
        wakeStartGeneration &+= 1
        wakeWordDetector.stop()
    }

    private func handleWakeWordFailure(_ message: String) {
        stopWakeWord()
        wakeWordErrorMessage = message
        wakeWordEnabled = false
        settingsStore.wakeWordEnabled = false
    }

    // MARK: - Conversations and history

    /// Loads the most recently updated `ConversationSession` into the manager
    /// and transcript UI. A cleared chat starts empty; old sessions stay in History.
    private func restoreLatestConversation() async {
        guard let context = modelContainer?.mainContext else { return }
        let descriptor = FetchDescriptor<ConversationSession>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        do {
            let sessions = try context.fetch(descriptor)
            refreshHistory(from: sessions)
            guard let session = sessions.first else { return }
            if let cleared = clearedConversationAt, session.updatedAt <= cleared {
                await conversationManager.reset()
                return
            }
            let stored = session.loadMessages()
            guard !stored.isEmpty else { return }
            // Never overwrite an active conversation with the stored transcript.
            guard await conversationManager.history().isEmpty else { return }
            await conversationManager.loadHistory(stored)
            let visible = stored.filter { $0.role == .user || $0.role == .assistant }
            assistant.restore(messages: visible)
            activeConversationID = session.id
        } catch {
            SteveLog.logger(.persistence).error("Conversation restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refreshHistory(from sessions: [ConversationSession]? = nil) {
        let all: [ConversationSession]
        if let sessions {
            all = sessions
        } else if let context = modelContainer?.mainContext {
            let descriptor = FetchDescriptor<ConversationSession>(
                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
            )
            all = (try? context.fetch(descriptor)) ?? []
        } else {
            all = []
        }
        conversationHistory = all.map { session in
            ConversationHistorySearch.makeItem(
                id: session.id,
                title: session.title,
                messages: session.loadMessages(),
                createdAt: session.createdAt,
                updatedAt: session.updatedAt,
                topics: session.topics
            )
        }
    }

    func refreshHistoryList() {
        refreshHistory()
    }

    func searchHistory(_ query: String) -> [ConversationHistoryItem] {
        ConversationHistorySearch.search(items: conversationHistory, query: query)
    }

    func persistConversation(messages: [ChatMessage]) {
        guard let context = modelContainer?.mainContext, !messages.isEmpty else { return }
        let all = (try? context.fetch(FetchDescriptor<ConversationSession>())) ?? []
        let session: ConversationSession
        if let activeID = activeConversationID, let existing = all.first(where: { $0.id == activeID }) {
            session = existing
        } else {
            let created = ConversationSession(title: "Conversation")
            context.insert(created)
            session = created
            activeConversationID = created.id
        }
        if let firstUser = messages.first(where: { $0.role == .user }), session.title == "Conversation" || session.messagesData.isEmpty {
            session.title = String(firstUser.content.prefix(48))
        }
        session.topics = inferTopics(from: messages)
        session.store(messages: messages)
        do {
            try context.save()
        } catch {
            SteveLog.logger(.persistence).error("Conversation save failed: \(error.localizedDescription, privacy: .public)")
        }
        if let summary = ConversationSummarizer.summarize(
            messages: messages,
            id: session.id,
            title: session.title,
            createdAt: session.createdAt,
            updatedAt: Date()
        ) {
            memoryStore.upsertConversationSummary(summary, notify: false)
            conversationSummaries = memoryStore.loadConversationSummaries()
        }
        if let lastReply = messages.last(where: { $0.role == .assistant })?.content {
            writeWidgetSnapshot(lastReply: String(lastReply.prefix(160)))
        }
        refreshHistory()
        scheduleSyncExport()
    }

    /// Keeps saved sessions in History and starts a fresh chat in the main view.
    func clearPersistedConversation() {
        let now = Date()
        clearedConversationAt = now
        activeConversationID = nil
        if !isUITestMode {
            settingsStore.clearedConversationAt = now
        }
        refreshHistory()
        scheduleSyncExport()
    }

    /// Loads a saved conversation back into the chat and makes it active again.
    func resumeConversation(id: UUID) async {
        guard let context = modelContainer?.mainContext else { return }
        let all = (try? context.fetch(FetchDescriptor<ConversationSession>())) ?? []
        guard let session = all.first(where: { $0.id == id }) else { return }
        let stored = session.loadMessages()
        let visible = stored.filter { $0.role == .user || $0.role == .assistant }
        await conversationManager.loadHistory(stored)
        assistant.loadConversation(messages: visible)
        activeConversationID = session.id
        session.store(messages: stored)
        try? context.save()
        clearedConversationAt = nil
        if !isUITestMode {
            settingsStore.clearedConversationAt = nil
        }
        refreshHistory()
        scheduleSyncExport()
    }

    func deleteHistoryItem(id: UUID) async {
        guard let context = modelContainer?.mainContext else { return }
        let all = (try? context.fetch(FetchDescriptor<ConversationSession>())) ?? []
        guard let session = all.first(where: { $0.id == id }) else { return }
        context.delete(session)
        try? context.save()
        conversationTombstones.record(id: id, at: Date())
        memoryStore.deleteConversationSummary(id: id)
        conversationSummaries = memoryStore.loadConversationSummaries()
        if activeConversationID == id {
            activeConversationID = nil
            assistant.clearAfterHistoryDeletion()
            await conversationManager.reset()
        }
        refreshHistory()
        scheduleSyncExport()
        updateConversationConfigurationFromState()
    }

    // MARK: - Notifications and widgets

    private func observeNotifications() {
        let center = NotificationCenter.default
        let pendingToken = center.addObserver(forName: .stevePendingPrompt, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleIncomingPrompt()
            }
        }
        let listeningToken = center.addObserver(forName: .steveStartListening, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleIncomingPrompt()
            }
        }
        let appearanceToken = center.addObserver(forName: .steveCompanionAppearance, object: nil, queue: .main) { [weak self] note in
            let raw = (note.userInfo?["change"] as? String) ?? ""
            Task { @MainActor [weak self] in
                self?.applyCompanionAppearance(raw)
            }
        }
        let timerToken = center.addObserver(forName: .steveTimerFired, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?["kind"] as? String) ?? "timer"
            let label = (note.userInfo?["label"] as? String) ?? ""
            Task { @MainActor [weak self] in
                self?.assistant.announceTimerFired(kind: kind, label: label)
            }
        }
        let memoryToken = center.addObserver(forName: .steveMemoryStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshMemoryState()
            }
        }
        let preferencesToken = center.addObserver(forName: .steveAssistantPreferencesChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPreferencesFromStore()
            }
        }
        let routineToken = center.addObserver(forName: .steveRoutineStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshRoutineState()
            }
        }
        let proactiveToken = center.addObserver(forName: .steveProactiveChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshProactiveState()
                self?.scheduleProactiveNotifications(requestAuthorization: true)
            }
        }
        let sessionToken = center.addObserver(forName: .steveComputerUseSessionChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshComputerUseSessionState()
            }
        }
        let stageToken = center.addObserver(forName: .steveStageAppearanceChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isUITestMode else { return }
                self.stageAppearance = self.stageAppearanceStore.load()
            }
        }
        notificationTokens = [pendingToken, listeningToken, appearanceToken, timerToken, memoryToken, preferencesToken, routineToken, proactiveToken, sessionToken, stageToken]
    }

    private var ignoresSharedRequests: Bool {
        UserDefaults.standard.bool(forKey: "steve.ignoreSharedRequests")
    }

    /// True when another Share Sheet item is waiting for its turn.
    var hasPendingSharedIngest: Bool {
        guard !ignoresSharedRequests else { return false }
        return !SteveSharedStorage.pendingIngestItems().isEmpty
    }

    func handleIncomingPrompt() {
        guard !ignoresSharedRequests else { return }
        if let prompt = SteveSharedStorage.consumePendingPrompt() {
            assistant.send(prompt: prompt)
        } else if SteveSharedStorage.consumeStartListeningRequest() {
            assistant.startListening()
        } else {
            processQueuedSharedIngestIfIdle()
        }
    }

    /// Consumes queued Share Sheet items in FIFO order, one turn at a time.
    /// Called after each assistant turn finishes so every item queued while
    /// Steve was closed gets processed.
    func processQueuedSharedIngestIfIdle() {
        guard onboardingComplete, !ignoresSharedRequests, assistant.flow == .idle else { return }
        while let item = SteveSharedStorage.consumePendingIngest() {
            if assistant.ingest(item) {
                break
            }
        }
    }

    private static func makeProviders(
        uiTestMode: Bool,
        mlxProvider: MLXLocalProvider,
        settings: AISettings
    ) -> [any LLMProvider] {
        #if DEBUG
        if uiTestMode {
            return [LocalTestStubProvider()]
        }
        #endif
        return [
            AppleFoundationProvider(),
            mlxProvider,
            CloudBYOKProvider(config: settings.openAI),
            AnthropicProvider(config: settings.anthropic),
            GoogleProvider(config: settings.google),
        ]
    }

    private func writeWidgetSnapshot(lastReply: String? = nil) {
        guard !isUITestMode else { return }
        let trimmedPrompt = avatarConfig.personaPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        SteveSharedStorage.updateWidgetSnapshot(
            primary: avatarConfig.primaryColor.hexString,
            accent: avatarConfig.accentColor.hexString,
            prompt: trimmedPrompt.isEmpty ? "Ask Steve anything" : String(trimmedPrompt.prefix(60)),
            lastReply: lastReply
        )
    }

    // MARK: - Routines

    private func refreshRoutineState() {
        routines = routineStore.loadRoutines()
    }

    func deleteRoutine(id: UUID) {
        guard routineStore.delete(id: id) != nil else { return }
        refreshRoutineState()
    }

    func runRoutine(_ routine: Routine) {
        assistant.send(prompt: "run routine \(routine.name)")
    }

    // MARK: - Proactive assistant

    private func refreshProactiveState() {
        followUps = proactiveStore.listFollowUps(includeCompleted: true)
        briefingPreferences = proactiveStore.loadBriefingPreferences()
    }

    func setBriefingEnabled(_ enabled: Bool) {
        var prefs = proactiveStore.loadBriefingPreferences()
        prefs.enabled = enabled
        proactiveStore.saveBriefingPreferences(prefs)
        refreshProactiveState()
        scheduleProactiveNotifications(requestAuthorization: enabled)
    }

    func updateBriefingPreferences(_ update: (inout BriefingPreferences) -> Void) {
        var prefs = proactiveStore.loadBriefingPreferences()
        update(&prefs)
        proactiveStore.saveBriefingPreferences(prefs)
        refreshProactiveState()
        scheduleProactiveNotifications(requestAuthorization: prefs.enabled)
    }

    func completeFollowUp(id: UUID) {
        guard proactiveStore.completeFollowUp(id: id) != nil else { return }
        refreshProactiveState()
        scheduleProactiveNotifications(requestAuthorization: false)
    }

    func deleteFollowUp(id: UUID) {
        guard proactiveStore.deleteFollowUp(id: id) != nil else { return }
        refreshProactiveState()
        scheduleProactiveNotifications(requestAuthorization: false)
    }

    private func startProactiveScheduler() {
        guard !isUITestMode, proactiveTask == nil else { return }
        proactiveTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkProactive()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Delivers a due follow-up or scheduled briefing when Steve is idle.
    func checkProactive() async {
        guard !isUITestMode, onboardingComplete else { return }
        let assistant = self.assistant
        guard assistant.flow == .idle else { return }
        let prefs = proactiveStore.loadBriefingPreferences()
        let items = proactiveStore.listFollowUps(includeCompleted: false)
        let now = Date()
        let plan = ProactivePlanner.plan(
            items: items,
            preferences: prefs,
            at: now,
            lastMorningBriefing: settingsStore.lastMorningBriefing,
            lastEveningBriefing: settingsStore.lastEveningBriefing
        )
        if let period = plan.briefingPeriod {
            let call = ToolCall(name: "proactive", arguments: [
                "action": .string("briefing"),
                "period": .string(period.rawValue),
            ])
            let output = await toolRegistry.execute(call).output
            guard !output.isError else { return }
            if period == .morning {
                settingsStore.lastMorningBriefing = now
            } else {
                settingsStore.lastEveningBriefing = now
            }
            assistant.announceProactive(text: output.content)
            scheduleProactiveNotifications(requestAuthorization: false)
            return
        }
        if let due = plan.dueFollowUps.first {
            proactiveStore.markNotified(id: due.id, at: now)
            refreshProactiveState()
            assistant.announceProactive(text: "Follow-up: \(due.text)")
            scheduleProactiveNotifications(requestAuthorization: false)
        }
    }

    /// Schedules local notifications for open follow-ups and the next briefing.
    private func scheduleProactiveNotifications(requestAuthorization: Bool) {
        guard !isUITestMode else { return }
        let center = UNUserNotificationCenter.current()
        let store = proactiveStore
        Task { @MainActor in
            let settings = await center.notificationSettings()
            if requestAuthorization, settings.authorizationStatus == .notDetermined {
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                guard granted else { return }
            } else if !requestAuthorization {
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            }
            let pending = await center.pendingNotificationRequests()
            let oldIDs = pending.map(\.identifier).filter {
                $0.hasPrefix("steve.followup.") || $0.hasPrefix("steve.briefing.")
            }
            center.removePendingNotificationRequests(withIdentifiers: oldIDs)
            let prefs = store.loadBriefingPreferences()
            if prefs.enabled, let next = ProactivePlanner.nextBriefing(after: Date(), preferences: prefs) {
                let content = UNMutableNotificationContent()
                content.title = "Steve"
                content.body = "\(next.period == .morning ? "Morning" : "Evening") briefing is ready. Tap to hear it."
                content.sound = .default
                let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: next.date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                try? await center.add(UNNotificationRequest(
                    identifier: "steve.briefing.\(next.period.rawValue)",
                    content: content,
                    trigger: trigger
                ))
            }
            for item in store.listFollowUps(includeCompleted: false) where item.dueDate > Date() {
                let content = UNMutableNotificationContent()
                content.title = "Steve follow-up"
                content.body = item.text
                content.sound = .default
                let interval = max(1, item.dueDate.timeIntervalSinceNow)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                try? await center.add(UNNotificationRequest(
                    identifier: "steve.followup.\(item.id.uuidString)",
                    content: content,
                    trigger: trigger
                ))
            }
        }
    }

    // MARK: - Cross-device sync

    private func setupSync() {
        guard cloudSyncEnabled, !isUITestMode else {
            syncStatus = syncService.status()
            return
        }
        if syncObserver == nil {
            syncObserver = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: NSUbiquitousKeyValueStore.default,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.performSync()
                    self?.scheduleConversationCloudSync()
                }
            }
        }
        performSync()
        scheduleConversationCloudSync()
    }

    // MARK: - Full conversation sync (CloudKit)

    private func scheduleConversationCloudSync() {
        guard cloudSyncEnabled, !isUITestMode, conversationRemote != nil else { return }
        guard FileManager.default.ubiquityIdentityToken != nil else { return }
        conversationSyncTask?.cancel()
        conversationSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await self?.performConversationCloudSync()
        }
    }

    /// Pushes local conversations and deletions to iCloud and merges remote
    /// transcripts into the local SwiftData store. Runs on the main actor because
    /// it reads and updates the app's SwiftData context.
    private func performConversationCloudSync() async {
        guard cloudSyncEnabled, !isUITestMode, !isConversationSyncing,
              let remote = conversationRemote, let context = modelContainer?.mainContext,
              FileManager.default.ubiquityIdentityToken != nil else { return }
        isConversationSyncing = true
        defer { isConversationSyncing = false }
        do {
            let localSessions = try context.fetch(FetchDescriptor<ConversationSession>())
            let localAlive = localSessions.map { session in
                ConversationSnapshot(
                    id: session.id,
                    title: session.title,
                    createdAt: session.createdAt,
                    updatedAt: session.updatedAt,
                    messagesData: session.messagesData
                )
            }
            let localTombstones = conversationTombstones.load()
            let remoteRecords = try await remote.fetchAll()
            let plan = ConversationSyncMerger.merge(
                localAlive: localAlive,
                localTombstones: localTombstones,
                remote: remoteRecords
            )

            let currentSessions = try context.fetch(FetchDescriptor<ConversationSession>())
            var needsSave = false
            var deletedActiveConversation = false
            for id in plan.localDeletions {
                if let session = currentSessions.first(where: { $0.id == id }) {
                    context.delete(session)
                    needsSave = true
                }
                if activeConversationID == id {
                    deletedActiveConversation = true
                }
            }
            for snapshot in plan.localUpserts {
                if let existing = currentSessions.first(where: { $0.id == snapshot.id }) {
                    existing.title = snapshot.title
                    existing.createdAt = snapshot.createdAt
                    existing.updatedAt = snapshot.updatedAt
                    existing.messagesData = snapshot.messagesData
                } else {
                    let created = ConversationSession(title: snapshot.title, createdAt: snapshot.createdAt)
                    created.id = snapshot.id
                    created.updatedAt = snapshot.updatedAt
                    created.messagesData = snapshot.messagesData
                    context.insert(created)
                }
                needsSave = true
            }
            if needsSave {
                try context.save()
            }
            if deletedActiveConversation {
                activeConversationID = nil
                assistant.clearAfterHistoryDeletion()
                await conversationManager.reset()
            }

            if !plan.remoteUploads.isEmpty {
                try await remote.save(plan.remoteUploads)
            }
            conversationTombstones.replace(with: plan.tombstones)
            lastConversationSyncDate = Date()
            conversationSyncError = nil
            refreshHistory()
        } catch {
            conversationSyncError = error.localizedDescription
            SteveLog.logger(.persistence).error("Conversation iCloud sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func performSync() {
        guard cloudSyncEnabled, !isUITestMode, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let result = syncService.sync(
            memoryStore: memoryStore,
            preferencesStore: preferencesStore,
            activeConversationID: activeConversationID
        )
        syncStatus = syncService.status()
        if result.importedFacts > 0 || result.importedSummaries > 0 || result.preferencesChanged {
            memories = memoryStore.loadFacts()
            conversationSummaries = memoryStore.loadConversationSummaries()
            refreshPreferencesFromStore()
            updateConversationConfigurationFromState()
        }
        if let remoteID = result.activeConversationID, remoteID != activeConversationID {
            Task { @MainActor [weak self] in
                guard let self, self.assistant.messages.isEmpty else { return }
                await self.resumeConversation(id: remoteID)
            }
        }
    }

    private func scheduleSyncExport() {
        guard cloudSyncEnabled, !isUITestMode, !isSyncing else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.performSync()
            self?.scheduleConversationCloudSync()
        }
    }

    func setCloudSyncEnabled(_ enabled: Bool) {
        cloudSyncEnabled = enabled
        if !isUITestMode {
            settingsStore.cloudSyncEnabled = enabled
        }
        if enabled {
            setupSync()
        } else {
            if let observer = syncObserver {
                NotificationCenter.default.removeObserver(observer)
                syncObserver = nil
            }
            syncStatus = syncService.status()
        }
    }

    func syncNow() {
        performSync()
        scheduleConversationCloudSync()
    }

    // MARK: - Mac computer-use session

    func refreshComputerUseSessionState() {
        computerUseSessionActive = ComputerUseSession.shared.isActive()
        computerUseRemainingSeconds = Int(ComputerUseSession.shared.remainingSeconds().rounded(.up))
        computerUseRecords = ComputerUseJournal.shared.recentRecords(limit: 20)
    }

    func startComputerUseSession(duration: TimeInterval = ComputerUseSession.defaultDuration) {
        ComputerUseSession.shared.start(duration: duration)
        refreshComputerUseSessionState()
    }

    func stopComputerUseSession() {
        ComputerUseSession.shared.stop()
        refreshComputerUseSessionState()
    }

    // MARK: - Stage look

    func setStageAppearance(_ mode: DayNightMode) {
        stageAppearance = mode
        if !isUITestMode {
            stageAppearanceStore.save(mode)
        }
    }

    /// Local-only usage statistics computed from saved conversations.
    public var usageStats: UsageStats {
        UsageStatsStore(modelContainer: modelContainer).computeStats()
    }

    var isNightNow: Bool {
        stageAppearance.isNight(at: Date())
    }

    /// Toggles seasonal avatar outfit changes on or off and persists the choice.
    func setSeasonalOutfitEnabled(_ enabled: Bool) {
        guard seasonalOutfitEnabled != enabled else { return }
        seasonalOutfitEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "steve.seasonalOutfitEnabled")
        if enabled {
            applySeasonalOutfit()
        }
    }

    /// Changes avatar accessories and colors based on the current date when
    /// seasonal outfits are enabled. Winter (December) gets a halo and cool
    /// colors; October gets warm amber; summer gets teal; spring gets pastel.
    private func applySeasonalOutfit() {
        let month = Calendar.current.component(.month, from: Date())
        var config = avatarConfig
        var changed = false

        switch month {
        case 12, 1, 2: // Winter
            if !config.hasAccessory(.halo) {
                config.setAccessory(.halo, enabled: true)
                changed = true
            }
            if config.accentColor != .stevePurpleDeep {
                config.accentColor = .stevePurpleDeep
                changed = true
            }
            config.glowIntensity = max(config.glowIntensity, 0.8)
        case 10: // Halloween / Autumn
            if config.accentColor != .warmAmber {
                config.accentColor = .warmAmber
                changed = true
            }
            config.glowIntensity = max(config.glowIntensity, 0.7)
        case 6, 7, 8: // Summer
            if config.accentColor != .steveTeal {
                config.accentColor = .steveTeal
                changed = true
            }
            config.glowIntensity = min(config.glowIntensity, 0.5)
        case 3, 4, 5: // Spring
            if config.accentColor != .stevePurple {
                config.accentColor = .stevePurple
                changed = true
            }
            config.glowIntensity = 0.55
        default:
            break
        }

        if changed {
            config.updatedAt = Date()
            avatarConfig = config
            avatarController.updateConfig(config)
            persistAvatar(config)
            liveActivity.configure(primary: config.primaryColor, accent: config.accentColor)
            writeWidgetSnapshot()
        }
    }

    /// Infers topic tags from user messages using keyword matching, for
    /// filtering and labeling in the History browser.
    private func inferTopics(from messages: [ChatMessage]) -> [String] {
        let userText = messages
            .filter { $0.role == .user }
            .map { $0.content.lowercased() }
            .joined(separator: " ")
        guard !userText.isEmpty else { return [] }

        let topicKeywords: [String: [String]] = [
            "weather": ["weather", "rain", "temperature", "forecast", "هوا", "آب و هوا", "دما", "باران"],
            "calendar": ["calendar", "event", "meeting", "appointment", "schedule", "تقویم", "جلسه", "یادآوری"],
            "reminders": ["remind", "reminder", "follow up", "یادم بنداز", "پیگیری"],
            "timer": ["timer", "alarm", "countdown", "تایمر", "آلارم"],
            "notes": ["note", "notes", "task", "tasks", "یادداشت", "تسک"],
            "memory": ["remember", "recall", "forget", "memory", "یادت", "حافظه", "فراموش"],
            "translation": ["translate", "ترجمه", "conversion", "convert"],
            "web search": ["search", "google", "look up", "جستجو", "اخبار"],
            "homekit": ["light", "thermostat", "scene", "چراغ", "ترموستات", "homekit"],
            "computer use": ["click", "type", "scroll", "screen", "read screen", "computer_use"],
            "proactive": ["briefing", "follow up", "follow-up", "بریفینگ", "پیگیری"],
            "games": ["game", "play", "trivia", "rock paper", "بازی", "حدس کلمه"],
            "vision": ["image", "photo", "screenshot", "vision", "عکس", "تصویر", "اسکرین"],
            "coding": ["code", "swift", "programming", "script", "کدنویسی", "اسکریپت"],
            "math": ["calculate", "convert", "how much", "price", "قیمت", "دلار"],
        ]

        var found: [String] = []
        for (topic, keywords) in topicKeywords {
            if keywords.contains { userText.contains($0) } {
                found.append(topic)
            }
        }
        return found
    }
}

extension View {
    /// Injects the shared service graph and assistant view model into a SwiftUI hierarchy.
    @MainActor
    func steveEnvironment(_ services: AppServices) -> some View {
        environment(services).environment(services.assistant)
    }
}
