import SwiftUI
import SteveCore
import SteveAI
import SteveTools
import SteveVoice
#if os(iOS)
import UIKit
#endif

/// Settings: AI engine mode, provider status, MLX model manager, Cloud BYOK key
/// (Keychain), wake word, per-tool plugins, web search endpoint, and privacy notes.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openURL) private var openURL

    @State private var cloudDraft = CloudProviderConfig.default
    @State private var apiKeyDraft = ""
    @State private var cloudMessage: String?
    @State private var webSearchTemplate = ""
    @State private var webSearchMessage: String?
    @State private var didLoadDrafts = false
    @State private var memoryDraft = ""
    @State private var editingMemoryID: UUID?
    @State private var editingMemoryText = ""
    @State private var persianVoiceStatus: PersianVoiceStatus?
    #if os(macOS)
    @State private var screenRecordingGranted = MacComputerUsePermissions.hasScreenRecording
    @State private var controlAccessGranted = MacComputerUsePermissions.hasControlAccess
    @State private var computerUseTestMessage: String?
    @State private var isTestingComputerUse = false
    #endif

    private var toolInfos: [ToolInfo] {
        var infos = [
            ToolInfo(id: "weather", title: "Weather", detail: "Live conditions and forecasts (WeatherKit, with a labeled fallback when unavailable).", systemImage: "cloud.sun.fill"),
            ToolInfo(id: "transit_metro", title: "Transit & Metro", detail: "Routes and departures with MapKit Transit plus pluggable city providers.", systemImage: "tram.fill"),
            ToolInfo(id: "app_launcher", title: "App Launcher", detail: "Opens apps, websites, and system URLs on request.", systemImage: "app.badge.fill"),
            ToolInfo(id: "system_settings", title: "System Settings", detail: "Opens macOS Settings panes by name (Wi-Fi, Bluetooth, Display, Sound, and more); opens Steve's settings on iPhone and iPad.", systemImage: "gearshape.fill"),
            ToolInfo(id: "media_control", title: "Media Control", detail: "Plays, pauses, and skips music in the active now-playing app. On Mac, needs Accessibility permission.", systemImage: "playpause.fill"),
            ToolInfo(id: "messaging", title: "Messages & Mail", detail: "Drafts messages and emails in the system composer for you to review and send.", systemImage: "envelope.fill"),
            ToolInfo(id: "calendar", title: "Calendar & Reminders", detail: "Reads and creates events and reminders with EventKit.", systemImage: "calendar"),
            ToolInfo(id: "timer", title: "Timers & Alarms", detail: "Sets, lists, and cancels timers and alarms. Steve shows and speaks an alert when one rings while Steve is running.", systemImage: "timer"),
            ToolInfo(id: "notes_tasks", title: "Notes & Tasks", detail: "Keeps quick notes and a task list on this device so you can add, list, complete, and delete items.", systemImage: "checklist"),
            ToolInfo(id: "memory", title: "Memory & Past Conversations", detail: "Saves facts about you, recalls them, and keeps short summaries of past conversations on this device. Supports “remember that…”, “remember when I said…”, and “summarize my past conversations”.", systemImage: "brain.head.profile"),
            ToolInfo(id: "conversation_prefs", title: "Reply Style & Continuous Mode", detail: "Changes reply length (short, normal, detailed) and continuous conversation after replies, by voice or in Settings.", systemImage: "text.bubble.fill"),
            ToolInfo(id: "translate", title: "Translate", detail: "Translates common words and short phrases offline between English and Persian.", systemImage: "character.book.closed.fill"),
            ToolInfo(id: "unit_conversion", title: "Unit Converter", detail: "Converts length, weight, temperature, volume, speed, time, and data units.", systemImage: "arrow.left.arrow.right.square"),
            ToolInfo(id: "live_info", title: "Live Info", detail: "Checks rain alerts, driving traffic and travel time, currency exchange rates, and stock prices online.", systemImage: "chart.line.uptrend.xyaxis"),
            ToolInfo(id: "web_search", title: "Web Search", detail: "Searches with DuckDuckGo or your custom search endpoint.", systemImage: "magnifyingglass"),
            ToolInfo(id: "vision", title: "Vision", detail: "Reads text and labels from a photo, screenshot, card, or document with on-device OCR and explains, summarizes, translates, or answers questions about it.", systemImage: "eye.fill"),
            ToolInfo(id: "proactive", title: "Proactive Briefings & Follow-ups", detail: "Builds morning or evening briefings from weather, calendar, tasks, and inbox, and tracks follow-ups you promise to do.", systemImage: "bell.badge.fill"),
            ToolInfo(id: "language_coach", title: "English Coach", detail: "Starts short English practice, checks your sentences, gives tips, and tracks progress.", systemImage: "graduationcap.fill"),
            ToolInfo(id: "games", title: "Games", detail: "Plays rock-paper-scissors, word guessing, and trivia with a local score.", systemImage: "gamecontroller.fill"),
        ]
        #if canImport(HomeKit)
        infos.append(ToolInfo(id: "homekit", title: "Home (HomeKit)", detail: "Lists and controls HomeKit lights, thermostats, and scenes through Apple Home: turns lights on or off, sets brightness, sets thermostat temperature, and runs scenes. Needs Home access permission.", systemImage: "house.fill"))
        #endif
        #if os(macOS)
        infos.append(ToolInfo(id: "inbox", title: "Inbox (Mac)", detail: "Reads recent Mail and Messages only when you ask, summarizes them, and suggests a short reply without sending. Needs Automation access for Mail and Full Disk Access for Messages.", systemImage: "tray.full.fill"))
        infos.append(ToolInfo(id: "move_steve", title: "Move Steve (Mac)", detail: "Moves your 3D character to a corner or the center of the desktop when you ask him to move.", systemImage: "arrow.up.and.down.and.arrow.left.and.right"))
        infos.append(ToolInfo(id: "steve_action", title: "Steve Actions (Mac)", detail: "Makes your 3D character jump, spin, dance, sit, stand, hide, come to the center, go near the front window, or change size when you ask.", systemImage: "figure.wave"))
        infos.append(ToolInfo(id: "steve_look", title: "Steve Look (Mac)", detail: "Changes your 3D character's glasses, black turtleneck, or blue shirt when you ask.", systemImage: "eyeglasses"))
        infos.append(ToolInfo(id: "computer_use", title: "Computer Use (Mac)", detail: "Reads visible screen text with OCR and clicks, types, scrolls, and presses keys when you allow each action. Needs Screen Recording and Accessibility permission.", systemImage: "cursorarrow"))
        #endif
        return infos
    }

    var body: some View {
        ZStack {
            SteveTheme.background.ignoresSafeArea()
            Form {
                aiEngineSection
                generationSection
                localModelSection
                cloudSection
                speechLanguageSection
                persianVoiceSection
                replyLengthSection
                wakeWordSection
                stevePresenceSection
                memorySection
                conversationMemorySection
                routinesSection
                proactiveSection
                syncSection
                #if os(macOS)
                computerUseSection
                #endif
                pluginsSection
                actionSafetySection
                privacySection
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .scrollContentBackground(.hidden)
            .tint(SteveTheme.purple)
        }
        .navigationTitle("Settings")
        .onAppear {
            guard !didLoadDrafts else { return }
            didLoadDrafts = true
            cloudDraft = services.aiSettings.cloud
            webSearchTemplate = services.settingsStore.webSearchEndpoint
            persianVoiceStatus = PersianVoiceSupport.status()
            #if os(macOS)
            refreshComputerUsePermissions()
            #endif
            services.refreshHistoryList()
            services.refreshComputerUseSessionState()
        }
    }

    // MARK: - AI engine

    private var aiEngineSection: some View {
        Section {
            Picker("Mode", selection: Binding(
                get: { services.aiSettings.mode },
                set: { services.setAIMode($0) }
            )) {
                ForEach(AIMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Text(services.aiSettings.mode.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            ForEach(services.providerStatuses) { status in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: status.tier.systemImage)
                        .foregroundStyle(SteveTheme.purple)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.displayName).font(.subheadline.weight(.semibold))
                        if status.availability.isAvailable {
                            Text("Available").font(.footnote).foregroundStyle(.green)
                        } else {
                            Text(status.availability.reason ?? "Unavailable")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Circle()
                        .fill(status.availability.isAvailable ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 9, height: 9)
                        .padding(.top, 5)
                        .accessibilityLabel(status.availability.isAvailable ? "Available" : "Unavailable")
                }
            }

            Button("Refresh Status") {
                Task { await services.refreshProviderStatuses() }
            }
            .accessibilityIdentifier("settings.refreshStatus")
        } header: {
            Text("AI Engine")
        } footer: {
            Text("Routing priority: Apple Intelligence (Foundation Models) → MLX local model → optional Cloud (only if cloud is enabled and a key is saved).")
        }
    }

    private var generationSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Temperature")
                    Spacer()
                    Text(String(format: "%.2f", services.aiSettings.temperature))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { services.aiSettings.temperature },
                        set: { newValue in
                            var updated = services.aiSettings
                            updated.temperature = newValue
                            services.updateAISettings(updated)
                        }
                    ),
                    in: 0...1.5,
                    step: 0.05
                )
            }
        } header: {
            Text("Generation")
        } footer: {
            Text("Lower values are more focused; higher values are more creative. Applied to on-device and cloud requests.")
        }
    }

    // MARK: - MLX

    private var mlxDownloadButtonTitle: String {
        if case .failed = services.localModelPreparationState {
            return "Try Download Again"
        }
        return "Download & Load Model"
    }

    private var localModelSection: some View {
        Section {
            if !MLXModelCatalog.hasSufficientRAM {
                Label(
                    "This device has less than 8 GB of RAM. Local MLX models may not run well.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
            }

            Picker("Model", selection: Binding(
                get: { services.aiSettings.mlxModelID },
                set: { newValue in
                    var updated = services.aiSettings
                    updated.mlxModelID = newValue
                    services.updateAISettings(updated)
                }
            )) {
                ForEach(MLXModelCatalog.curated) { entry in
                    Text("\(entry.displayName) · ~\(String(format: "%.1f", entry.approximateSizeGB)) GB")
                        .tag(entry.id)
                }
            }

            let recommendedID = MLXModelCatalog.deviceRecommendedModelID
            if let recommended = MLXModelCatalog.entry(for: recommendedID) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Recommended on this device: \(recommended.displayName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if services.aiSettings.mlxModelID != recommendedID {
                        Button("Use") {
                            var updated = services.aiSettings
                            updated.mlxModelID = recommendedID
                            services.updateAISettings(updated)
                        }
                        .accessibilityIdentifier("settings.useRecommendedModel")
                    }
                }
                .accessibilityIdentifier("settings.modelRecommendation")
            }

            Text(MLXModelCatalog.isModelDownloaded(services.aiSettings.mlxModelID) ? "Model files found in the local cache." : "Model is not downloaded yet. It downloads once from Hugging Face when you load it.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            switch services.localModelPreparationState {
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Text("Downloading and loading… \(Int(progress * 100))%")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            case .retrying(let seconds, let attempt, let totalAttempts):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Retrying in \(seconds)s (attempt \(attempt) of \(totalAttempts))…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            case .idle, .failed:
                if !MLXModelCatalog.isSupportedOnThisDevice {
                    Text("Local MLX models are not supported in the iOS Simulator.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    if case .failed(let message) = services.localModelPreparationState {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    HStack {
                        Button(mlxDownloadButtonTitle) {
                            services.prepareMLXModel()
                        }
                        Button("Unload") {
                            services.unloadMLXModel()
                        }
                    }
                }
            }
        } header: {
            Text("Local MLX Model")
        } footer: {
            Text("Runs quantized LLMs with MLX Swift on Apple Silicon (Metal GPU). On-device only — nothing leaves your device. Devices with 16 GB of RAM or more are offered Qwen3 4B Instruct 2507 for better answers and clearer Persian/Finglish replies; Qwen 2.5 1.5B stays the fast fallback on smaller devices. When Qwen3 4B is downloaded, Persian and Finglish requests use it automatically even if a smaller model is selected. Direct commands like opening apps, websites, search, music, reminders, settings panes, timers, notes, translation, unit conversion, inbox summaries, and live info work without the model.")
        }
    }

    // MARK: - Cloud BYOK

    private var cloudSection: some View {
        Section {
            Toggle("Enable Cloud Fallback", isOn: $cloudDraft.isEnabled)

            VStack(alignment: .leading, spacing: 4) {
                Text("Base URL").font(.footnote).foregroundStyle(.secondary)
                TextField("https://api.openai.com/v1", text: $cloudDraft.baseURL)
                    .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Model").font(.footnote).foregroundStyle(.secondary)
                TextField("gpt-4o-mini", text: $cloudDraft.model)
                    .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("API Key").font(.footnote).foregroundStyle(.secondary)
                SecureField("Stored in the Keychain", text: $apiKeyDraft)
                    .autocorrectionDisabled()
            }

            HStack {
                Button("Save Cloud Settings") {
                    saveCloud()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("settings.saveCloud")
                if services.cloudKeySaved {
                    Button("Remove Key", role: .destructive) {
                        services.removeCloudKey()
                        apiKeyDraft = ""
                        cloudMessage = "API key removed from the Keychain."
                    }
                    .buttonStyle(.bordered)
                }
            }

            Label(
                services.cloudKeySaved ? "API key saved in Keychain" : "No API key saved",
                systemImage: services.cloudKeySaved ? "checkmark.shield.fill" : "key"
            )
            .font(.footnote)
            .foregroundStyle(services.cloudKeySaved ? Color.green : Color.secondary)

            if let cloudMessage {
                Text(cloudMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Cloud (BYOK)")
        } footer: {
            Text("Off by default. Cloud is used only when the app is in hybrid mode, cloud fallback is enabled, and a key is saved. When enabled, Persian and Finglish requests prefer cloud over the small local models. The key is stored with kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly and is sent only to the endpoint you configure. Remote URLs must use https://; http:// is allowed only for localhost or a private network. Changing the base URL removes the saved key, so enter it again.")
        }
    }

    private func saveCloud() {
        cloudDraft.baseURL = cloudDraft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudDraft.model = cloudDraft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try services.saveCloudSettings(cloudDraft, apiKey: key.isEmpty ? nil : key)
            apiKeyDraft = ""
            cloudMessage = "Cloud settings saved."
        } catch {
            cloudMessage = "Could not save cloud settings: \(error.localizedDescription)"
        }
    }

    // MARK: - Language

    private var speechLanguageSection: some View {
        Section {
            Picker("Speech Language", selection: Binding(
                get: { services.speechLanguage },
                set: { services.setSpeechLanguage($0) }
            )) {
                ForEach(SpeechLanguage.allCases) { language in
                    Text(language.title).tag(language)
                }
            }
            .accessibilityIdentifier("settings.speechLanguage")
            Text("Replies follow the language of each request: English, Persian, or Finglish. Persian and Finglish replies are checked and retried, then fall back to a clear Persian reply when the local model output is unusable. Common small talk, identity, math, and direct commands are answered in Persian without the model. Persian replies use an Apple Persian system voice.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Language")
        } footer: {
            Text("Speech recognition listens in the selected language. The wake word “Hey Steve” stays English. The natural neural voice is English-only; for Persian, install a Persian system voice in System Settings → Accessibility → Spoken Content → System Voice → Manage Voices. Finglish is recognized as English and answered in Persian. For the best Persian quality on 16 GB of RAM or more, download Qwen3 4B in the model list; with cloud fallback enabled, Persian requests use cloud first.")
        }
    }

    // MARK: - Persian voice

    private var persianVoiceSection: some View {
        Section {
            if let status = persianVoiceStatus {
                Label(
                    status.summary,
                    systemImage: status.hasPersianVoice ? "waveform" : "waveform.badge.exclamationmark"
                )
                .font(.footnote)
                .foregroundStyle(status.isNatural ? Color.green : Color.secondary)
                .accessibilityIdentifier("settings.persianVoice.status")

                if !status.isNatural {
                    Text("Install a more natural Persian voice")
                        .font(.subheadline.weight(.semibold))
                    ForEach(Array(status.installSteps.enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). \(step)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(status.settingsPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Button("Refresh Voice Status") {
                        persianVoiceStatus = PersianVoiceSupport.status()
                    }
                    Button("Open Voice Settings") {
                        openVoiceSettings()
                    }
                    .accessibilityIdentifier("settings.persianVoice.openSettings")
                    Button("Preview Voice") {
                        services.previewPersianVoice()
                    }
                    .accessibilityIdentifier("settings.persianVoice.preview")
                }
                .font(.footnote)
                if let selected = status.selected {
                    Text("Using: \(selected.displayName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Checking installed Persian voices…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Persian Voice")
        } footer: {
            Text("The bundled neural TTS engine (FluidAudio 0.18.7) has no Persian voice model yet, so Steve uses the best installed Apple fa-IR voice automatically, and falls back to another voice if none is installed. A Premium, Enhanced, or Siri Natural Persian voice sounds most natural.")
        }
    }

    private func openVoiceSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess") {
            openURL(url)
        }
        #endif
    }

    // MARK: - Reply length

    private var replyLengthSection: some View {
        Section {
            Picker("Reply Length", selection: Binding(
                get: { services.replyLength },
                set: { services.setReplyLength($0) }
            )) {
                ForEach(ReplyLength.allCases) { length in
                    Text(length.title).tag(length)
                }
            }
            .accessibilityIdentifier("settings.replyLength")
            Text(services.replyLength.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Conversation")
        } footer: {
            Text("Controls how long Steve's answers are, on every engine. Say “keep it short” to make answers brief, “explain more” for a fuller answer, or “normal replies” to go back to normal. Detailed and short modes also adjust the reply length instruction and token limit.")
        }
    }

    // MARK: - Memory

    private var memorySection: some View {
        Section {
            if services.memories.isEmpty {
                Text("No saved memories yet. Say or type things like “My name is Sara” or “Remember that I prefer tea.”")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.memory.empty")
            } else {
                ForEach(services.memories) { fact in
                    VStack(alignment: .leading, spacing: 6) {
                        if editingMemoryID == fact.id {
                            TextField("Memory", text: $editingMemoryText)
                                .accessibilityIdentifier("settings.memory.editField")
                            HStack {
                                Button("Save") {
                                    services.updateMemory(id: fact.id, text: editingMemoryText)
                                    editingMemoryID = nil
                                }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("settings.memory.save")
                                Button("Cancel") {
                                    editingMemoryID = nil
                                }
                                .buttonStyle(.bordered)
                            }
                        } else {
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        if fact.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.caption2)
                                                .foregroundStyle(SteveTheme.purple)
                                        }
                                        Text(fact.text)
                                            .font(.subheadline)
                                    }
                                    Text(fact.createdAt, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    services.toggleMemoryPinned(id: fact.id)
                                } label: {
                                    Image(systemName: fact.isPinned ? "pin.fill" : "pin")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(fact.isPinned ? "Unpin memory" : "Pin memory")
                                .accessibilityIdentifier("settings.memory.pin")
                                Button {
                                    editingMemoryID = fact.id
                                    editingMemoryText = fact.text
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Edit memory")
                                .accessibilityIdentifier("settings.memory.edit")
                                Button(role: .destructive) {
                                    services.deleteMemory(id: fact.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Delete memory")
                                .accessibilityIdentifier("settings.memory.delete")
                            }
                        }
                    }
                }
                Button("Clear All Memories", role: .destructive) {
                    services.clearMemories()
                }
                .accessibilityIdentifier("settings.memory.clear")
            }
            HStack {
                TextField("Add a memory (for example: I prefer window seats)", text: $memoryDraft)
                    .onSubmit(addMemoryDraft)
                    .accessibilityIdentifier("settings.memory.input")
                Button("Add") {
                    addMemoryDraft()
                }
                .disabled(memoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("settings.memory.add")
            }
        } header: {
            Text("Memory")
        } footer: {
            Text("Facts like your name and preferences are saved on this device and added to Steve's instructions so it remembers you across conversations. Steve saves them automatically when you tell it something about yourself or say “remember that…”. You can add, review, or delete any memory here at any time.")
        }
    }

    private func addMemoryDraft() {
        let text = memoryDraft
        services.addMemory(text)
        memoryDraft = ""
    }

    private var conversationMemorySection: some View {
        Section {
            if services.conversationSummaries.isEmpty {
                Text("No past conversation summaries yet. Short summaries are saved on this device after you talk with Steve so you can ask about them later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.conversationMemory.empty")
            } else {
                ForEach(services.conversationSummaries) { summary in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.title)
                                .font(.subheadline.weight(.semibold))
                            Text(summary.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(summary.updatedAt, style: .date)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            services.deleteConversationSummary(id: summary.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete conversation summary")
                        .accessibilityIdentifier("settings.conversationMemory.delete")
                    }
                }
                Button("Clear Conversation Summaries", role: .destructive) {
                    services.clearConversationSummaries()
                }
                .accessibilityIdentifier("settings.conversationMemory.clear")
            }
        } header: {
            Text("Past Conversations")
        } footer: {
            Text("Steve keeps a short summary of each conversation on this device so you can ask “remember when I said…” or “summarize my past conversations”. Summaries are separate from chat history and can be deleted here at any time.")
        }
    }

    // MARK: - Routines

    private var routinesSection: some View {
        Section {
            if services.routines.isEmpty {
                Text("No routines yet. Try saying “make a morning routine: weather, then my calendar” or “run my morning routine” in the chat.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.routines.empty")
            } else {
                ForEach(services.routines) { routine in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(routine.name)
                                .font(.subheadline.weight(.semibold))
                            Text(routine.steps.map(\.label).joined(separator: " → "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Run") {
                            services.runRoutine(routine)
                        }
                        .buttonStyle(.bordered)
                        .font(.footnote)
                        .accessibilityIdentifier("settings.routine.run")
                        Button(role: .destructive) {
                            services.deleteRoutine(id: routine.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("settings.routine.delete")
                    }
                }
            }
        } header: {
            Text("Routines")
        } footer: {
            Text("Routines run their steps in order through the same approval rules as direct commands. If you deny a step, the routine stops and reports what ran.")
        }
    }

    // MARK: - Proactive

    private var proactiveSection: some View {
        Section {
            Toggle("Scheduled briefings", isOn: Binding(
                get: { services.briefingPreferences.enabled },
                set: { services.setBriefingEnabled($0) }
            ))
            .accessibilityIdentifier("settings.proactive.briefingEnabled")

            HStack {
                Text("Morning briefing")
                Spacer()
                DatePicker("Morning briefing", selection: Binding(
                    get: { dateForTime(hour: services.briefingPreferences.morningHour, minute: services.briefingPreferences.morningMinute) },
                    set: { setMorningTime($0) }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
            }
            HStack {
                Text("Evening briefing")
                Spacer()
                DatePicker("Evening briefing", selection: Binding(
                    get: { dateForTime(hour: services.briefingPreferences.eveningHour, minute: services.briefingPreferences.eveningMinute) },
                    set: { setEveningTime($0) }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
            }
            Toggle("Include weather", isOn: briefingBinding(\.includeWeather))
            Toggle("Include calendar", isOn: briefingBinding(\.includeCalendar))
            Toggle("Include tasks", isOn: briefingBinding(\.includeTasks))
            Toggle("Include inbox (Mac)", isOn: briefingBinding(\.includeInbox))

            Button("Brief Me Now") {
                services.assistant.send(prompt: "morning briefing")
            }
            .accessibilityIdentifier("settings.proactive.briefNow")

            if !services.followUps.isEmpty {
                Text("Follow-ups")
                    .font(.subheadline.weight(.semibold))
                ForEach(services.followUps) { item in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.subheadline)
                                .strikethrough(item.isCompleted)
                                .foregroundStyle(item.isCompleted ? .secondary : .primary)
                            Text(item.isCompleted ? "Done" : "Due \(item.dueDate.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !item.isCompleted {
                            Button {
                                services.completeFollowUp(id: item.id)
                            } label: {
                                Image(systemName: "checkmark.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Complete follow-up")
                            .accessibilityIdentifier("settings.followup.complete")
                        }
                        Button(role: .destructive) {
                            services.deleteFollowUp(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete follow-up")
                        .accessibilityIdentifier("settings.followup.delete")
                    }
                }
            }
        } header: {
            Text("Proactive Assistant")
        } footer: {
            Text("Steve checks due briefings and follow-ups while it is running and when it becomes idle, speaks them in the chat, and schedules local notifications for open follow-ups and the next briefing. Say “remind me to follow up with Sara tomorrow at 9 am” to add one. Briefings use weather, calendar, tasks, and inbox data only when their toggles are on.")
        }
    }

    private func dateForTime(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private func setMorningTime(_ date: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        services.updateBriefingPreferences {
            $0.morningHour = parts.hour ?? 8
            $0.morningMinute = parts.minute ?? 0
        }
    }

    private func setEveningTime(_ date: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        services.updateBriefingPreferences {
            $0.eveningHour = parts.hour ?? 20
            $0.eveningMinute = parts.minute ?? 0
        }
    }

    private func briefingBinding(_ keyPath: WritableKeyPath<BriefingPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { services.briefingPreferences[keyPath: keyPath] },
            set: { newValue in
                services.updateBriefingPreferences { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    // MARK: - Cross-device sync

    private var syncSection: some View {
        Section {
            Toggle("Sync with iCloud", isOn: Binding(
                get: { services.cloudSyncEnabled },
                set: { services.setCloudSyncEnabled($0) }
            ))
            .accessibilityIdentifier("settings.sync.enabled")

            if let status = services.syncStatus {
                Text(status.hasRemoteSnapshot
                    ? "Remote snapshot found with \(status.remoteFactCount) memory items and \(status.remoteSummaryCount) conversation summaries."
                    : "No remote snapshot found yet. This device will publish one on the next sync.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let last = status.lastSyncDate {
                    Text("Last sync: \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if services.isConversationSyncing {
                Text("Syncing full chat transcripts with iCloud…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let last = services.lastConversationSyncDate {
                Text("Last transcript sync: \(last.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = services.conversationSyncError {
                Text("Transcript sync: \(error)")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("settings.sync.transcriptError")
            }
            Button("Sync Now") {
                services.syncNow()
            }
            .disabled(!services.cloudSyncEnabled)
            .accessibilityIdentifier("settings.sync.now")
        } header: {
            Text("Cross-Device Sync")
        } footer: {
            Text("Uses iCloud key-value storage to sync memory facts, conversation summaries, reply preferences, and which conversation is active, plus the CloudKit private database to sync full chat transcripts between iPhone, iPad, and Mac signed in to the same Apple Account. Deleted conversations stay deleted on all devices. If iCloud is unavailable, sync stays local and shows no remote snapshot.")
        }
    }

    // MARK: - Steve presence

    private var stevePresenceSection: some View {
        Section {
            Toggle("Focus Mode", isOn: Binding(
                get: { services.focusModeEnabled },
                set: { services.setFocusMode($0) }
            ))
            .accessibilityIdentifier("settings.focusMode")
            #if os(macOS)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Desktop Size")
                    Spacer()
                    Text("\(Int((services.avatarConfig.scale * 100).rounded()))%")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { services.avatarConfig.scale },
                        set: { services.setAvatarScale($0) }
                    ),
                    in: 0.6...1.4,
                    step: 0.05
                )
                .accessibilityLabel("Desktop Size")
                .accessibilityIdentifier("settings.desktopScale")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Desktop Opacity")
                    Spacer()
                    Text("\(Int((services.desktopCompanionOpacity * 100).rounded()))%")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { services.desktopCompanionOpacity },
                        set: { services.setDesktopCompanionOpacity($0) }
                    ),
                    in: 0.3...1.0,
                    step: 0.05
                )
                .accessibilityLabel("Desktop Opacity")
                .accessibilityIdentifier("settings.desktopOpacity")
            }
            #endif
        } header: {
            Text("Steve Presence")
        } footer: {
            #if os(macOS)
            Text("Focus Mode hides Steve's 3D character from the desktop and the in-app stage so only the chat is visible; wake word, shortcuts, and voice replies keep working. Desktop Size and Opacity control the floating desktop companion window. Size also uses the percentage shown in Customize.")
            #else
            Text("Focus Mode hides Steve's 3D stage so only the chat is visible; wake word, shortcuts, and voice replies keep working.")
            #endif
        }
    }

    // MARK: - Wake word

    private var wakeWordSection: some View {
        Section {
            Toggle("Wake Word (“Steve”)", isOn: Binding(
                get: { services.wakeWordEnabled },
                set: { services.setWakeWordEnabled($0) }
            ))
            Label(services.wakeWordDetector.engineDescription, systemImage: services.wakeWordDetector.usesTrainedModel ? "waveform.badge.magnifyingglass" : "waveform")
                .font(.footnote)
                .foregroundStyle(services.wakeWordDetector.usesTrainedModel ? Color.green : Color.secondary)
                .accessibilityIdentifier("settings.wakeWord.engine")
            Toggle("Keep listening after replies", isOn: Binding(
                get: { services.continueConversation },
                set: { services.setContinueConversation($0) }
            ))
            .accessibilityIdentifier("settings.continueConversation")
            if let message = services.wakeWordErrorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("settings.wakeWordError")
                Button("Open Privacy Settings") {
                    openVoicePermissionsSettings()
                }
                .font(.footnote)
                .accessibilityIdentifier("settings.openVoicePermissions")
            }
        } header: {
            Text("Voice Activation")
        } footer: {
            Text(wakeWordFooterText)
        }
    }

    private var wakeWordFooterText: String {
        let base = "Say “Steve” or “Hey Steve” to start listening. Steve asks for Microphone and Speech Recognition permission the first time it listens. After Steve answers, it keeps listening for your next request for a few seconds; stay quiet and it goes back to waiting for the wake word. On iPhone and iPad Apple does not allow third-party always-on background listening, so the wake word works while Steve is open. On Mac it works while Steve is running. For hands-free use when Steve is closed, say “Hey Siri, talk to Steve”."
        if services.wakeWordDetector.usesTrainedModel {
            return base + " The bundled trained CoreML wake-word model runs on device for low-power detection. If you add your own SteveWakeWord.mlmodelc to the app, Steve uses that model instead."
        }
        return base + " No trained CoreML model is bundled in this build, so Steve uses on-device speech recognition to detect the word."
    }

    /// Opens the system privacy pane where Microphone / Speech Recognition can be enabled.
    private func openVoicePermissionsSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            openURL(url)
        }
        #endif
    }

    // MARK: - Computer use (Mac)

    #if os(macOS)
    private var computerUseSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "rectangle.dashed.badge.record")
                    .foregroundStyle(SteveTheme.purple)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screen Recording").font(.subheadline.weight(.semibold))
                    Text(screenRecordingGranted ? "Allowed" : "Not granted")
                        .font(.footnote)
                        .foregroundStyle(screenRecordingGranted ? .green : .secondary)
                }
                Spacer()
                if !screenRecordingGranted {
                    Button("Request") {
                        _ = MacComputerUsePermissions.requestScreenRecording()
                        refreshComputerUsePermissions()
                        if !screenRecordingGranted, let url = MacComputerUsePermissions.screenRecordingSettingsURL {
                            openURL(url)
                        }
                    }
                    .accessibilityIdentifier("settings.requestScreenRecording")
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "cursorarrow")
                    .foregroundStyle(SteveTheme.purple)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility (Control)").font(.subheadline.weight(.semibold))
                    Text(controlAccessGranted ? "Allowed" : "Not granted")
                        .font(.footnote)
                        .foregroundStyle(controlAccessGranted ? .green : .secondary)
                }
                Spacer()
                if !controlAccessGranted {
                    Button("Request") {
                        _ = MacComputerUsePermissions.requestControlAccess()
                        refreshComputerUsePermissions()
                        if !controlAccessGranted, let url = MacComputerUsePermissions.accessibilitySettingsURL {
                            openURL(url)
                        }
                    }
                    .accessibilityIdentifier("settings.requestControlAccess")
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            Button("Refresh Permissions") {
                refreshComputerUsePermissions()
            }
            .accessibilityIdentifier("settings.refreshComputerUsePermissions")

            VStack(alignment: .leading, spacing: 4) {
                Text("How to enable")
                    .font(.subheadline.weight(.semibold))
                Text("1. Click Request for Screen Recording above and allow Steve in System Settings → Privacy & Security → Screen Recording.")
                Text("2. Click Request for Accessibility above and turn on Steve in Privacy & Security → Accessibility.")
                Text("3. If macOS asks, quit and reopen Steve, then click Refresh Permissions.")
                Text("4. Click Test Read Screen below. If it shows text from your screen, Computer Use is ready.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Open Screen Recording Settings") {
                    if let url = MacComputerUsePermissions.screenRecordingSettingsURL {
                        openURL(url)
                    }
                }
                .accessibilityIdentifier("settings.openScreenRecordingSettings")
                Button("Open Accessibility Settings") {
                    if let url = MacComputerUsePermissions.accessibilitySettingsURL {
                        openURL(url)
                    }
                }
                .accessibilityIdentifier("settings.openAccessibilitySettings")
            }

            HStack {
                Button(isTestingComputerUse ? "Reading Screen…" : "Test Read Screen") {
                    testReadScreen()
                }
                .disabled(isTestingComputerUse)
                .accessibilityIdentifier("settings.testReadScreen")
            }
            if let computerUseTestMessage {
                Text(computerUseTestMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.computerUseTestResult")
            }

            Divider()

            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let active = ComputerUseSession.shared.isActive()
                let remaining = max(0, Int(ComputerUseSession.shared.remainingSeconds().rounded(.up)))
                VStack(alignment: .leading, spacing: 6) {
                    if active {
                        Label(
                            String(format: "Session active · %d:%02d remaining", remaining / 60, remaining % 60),
                            systemImage: "timer"
                        )
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("settings.computerUseSession.status")
                        Button("Stop Session") {
                            services.stopComputerUseSession()
                        }
                        .accessibilityIdentifier("settings.computerUseSession.stop")
                    } else {
                        Text("No active computer-use session. Clicking, typing, scrolling, and key presses ask for approval one action at a time until you allow a 5-minute session.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Start 5-Minute Session") {
                            services.startComputerUseSession()
                        }
                        .accessibilityIdentifier("settings.computerUseSession.start")
                    }
                }
            }

            Text("Recent Actions")
                .font(.subheadline.weight(.semibold))
            if services.computerUseRecords.isEmpty {
                Text("No computer-use actions recorded yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.computerUseJournal.empty")
            } else {
                ForEach(Array(services.computerUseRecords.prefix(8))) { record in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: record.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(record.succeeded ? .green : .red)
                            .font(.caption)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(record.action) · \(record.timestamp.formatted(date: .omitted, time: .shortened))")
                                .font(.caption.weight(.semibold))
                            Text(record.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                Button("Clear Journal") {
                    ComputerUseJournal.shared.clearRecords()
                    services.refreshComputerUseSessionState()
                }
                .font(.footnote)
                .accessibilityIdentifier("settings.computerUseJournal.clear")
            }
        } header: {
            Text("Computer Use (Mac)")
        } footer: {
            Text("Lets Steve read visible text on the main screen with OCR and click, type, scroll, or press keys when you approve each action. Requires Screen Recording and Accessibility permission. Apple does not allow apps to control other apps on iPhone or iPad. Reading other apps' UI elements is blocked by App Sandbox, so Steve uses screen OCR. After changing a permission, click Refresh Permissions, then Test Read Screen. During a 5-minute approval session, changing actions run without a separate prompt and every action is added to the journal; use Stop Session or say “Hey Steve, stop” to end it.")
        }
    }

    private func refreshComputerUsePermissions() {
        screenRecordingGranted = MacComputerUsePermissions.hasScreenRecording
        controlAccessGranted = MacComputerUsePermissions.hasControlAccess
    }

    private func testReadScreen() {
        guard !isTestingComputerUse else { return }
        isTestingComputerUse = true
        computerUseTestMessage = nil
        let registry = services.toolRegistry
        Task { @MainActor in
            let call = ToolCall(name: "computer_use", arguments: ["action": .string("read_screen")])
            let output = await registry.execute(call).output
            isTestingComputerUse = false
            refreshComputerUsePermissions()
            if output.isError {
                computerUseTestMessage = "Test failed: \(output.content)"
            } else {
                let preview = output.content.trimmingCharacters(in: .whitespacesAndNewlines)
                computerUseTestMessage = preview.isEmpty
                    ? "Read screen worked, but no text was found on screen."
                    : "Read screen worked. Steve sees:\n\(String(preview.prefix(500)))"
            }
        }
    }
    #endif

    // MARK: - Plugins

    private var pluginsSection: some View {
        Section {
            ForEach(toolInfos) { info in
                Toggle(isOn: Binding(
                    get: { services.pluginStates[info.id] ?? true },
                    set: { services.setPluginEnabled(info.id, enabled: $0) }
                )                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(info.title, systemImage: info.systemImage)
                            .font(.subheadline.weight(.semibold))
                        Text(info.detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.plugin.\(info.id)")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Web Search Endpoint").font(.subheadline.weight(.semibold))
                TextField("https://example.com/search?q={query}", text: $webSearchTemplate)
                    .autocorrectionDisabled()
                HStack {
                    Button("Save Endpoint") {
                        services.applyWebSearchEndpoint(webSearchTemplate)
                        webSearchMessage = "Search endpoint saved."
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("settings.saveEndpoint")
                    if !webSearchTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Use DuckDuckGo") {
                            webSearchTemplate = ""
                            services.applyWebSearchEndpoint("")
                            webSearchMessage = "Using DuckDuckGo."
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let webSearchMessage {
                    Text(webSearchMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Plugins & Tools")
        } footer: {
            Text("Disabled tools are hidden from the AI and cannot be called. Use {query} in a custom GET endpoint template. Leave empty to use DuckDuckGo.")
        }
    }

    // MARK: - Action safety

    private var actionSafetySection: some View {
        Section {
            Toggle("Ask before actions that create or change things", isOn: Binding(
                get: { services.asksBeforeActions },
                set: { services.setAsksBeforeActions($0) }
            ))
            .accessibilityIdentifier("settings.asksBeforeActions")
        } header: {
            Text("Action Safety")
        } footer: {
            Text("Steve shows the exact action and waits for you to allow it before it creates a calendar event or reminder, opens a message draft, opens a link, or clicks, types, scrolls, or presses keys on your Mac. If you do not answer, the action is denied. Weather, transit, web search, calendar lists, reading the screen, and opening apps by name do not ask.")
        }
    }

    // MARK: - Privacy

    private var privacySection: some View {
        Section {
            Label("API keys are stored only in the Keychain.", systemImage: "lock.shield.fill")
            Label("Speech recognition prefers on-device processing.", systemImage: "waveform")
            Label(cloudDataFlowNote, systemImage: "cloud")
            Label("On-Device Only mode makes no inference network requests.", systemImage: "iphone")
            Label("Messages and emails are opened as drafts for you to confirm.", systemImage: "envelope.badge.shield.half.filled")
            HStack {
                Text("Version")
                Spacer()
                Text(appVersion)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Privacy & About")
        }
    }

    /// Plain-language summary of where a request can go, based on the current settings.
    private var cloudDataFlowNote: String {
        guard services.aiSettings.allowsCloud else {
            return "Cloud fallback is off. Prompts stay on this device."
        }
        guard services.cloudKeySaved else {
            return "Cloud fallback is on but has no saved key. Prompts stay on this device."
        }
        let host = (try? CloudEndpoint.normalizeBaseURL(services.aiSettings.cloud.baseURL))
            .flatMap { URL(string: $0)?.host } ?? "your cloud endpoint"
        return "Text requests can go to \(host) only when no on-device model answers. Microphone audio is never sent to that endpoint."
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

private struct ToolInfo: Identifiable {
    let id: String
    let title: String
    let detail: String
    let systemImage: String
}
