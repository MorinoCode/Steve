import Foundation
import SteveCore
import SteveVoice

/// Convenience factory for the built-in Steve tools.
public enum BuiltInTools {
    /// Creates all built-in tools. Pass an `ActionExecutor` to route app launching and
    /// message composing through platform-native UI. On macOS this includes
    /// `computer_use`; iPhone and iPad cannot control other apps.
    public static func makeAll(
        executor: (any ActionExecutor)? = nil,
        memoryStore: MemoryStore = .shared,
        preferencesStore: AssistantPreferencesStore = .shared,
        proactiveStore: ProactiveStore = .shared,
        languageCoachStore: LanguageCoachStore = .shared,
        gamesStore: GamesStore = .shared,
        workflowStore: WorkflowStore = .shared,
        screenWatcherStore: ScreenWatcherStore = .shared,
        autoReplyStore: AutoReplyStore = .shared,
        publishWidgetWeather: Bool = false
    ) -> [any SteveTool] {
        var tools: [any SteveTool] = [
            WeatherTool(publishWidgetSnapshot: publishWidgetWeather),
            TransitMetroTool(),
            AppLauncherTool(executor: executor),
            SystemSettingsTool(),
            MediaControlTool(),
            MessagingTool(executor: executor),
            CalendarTool(),
            TimerTool(),
            NotesTasksTool(),
            MemoryTool(store: memoryStore),
            ConversationPrefsTool(store: preferencesStore),
            TranslationTool(),
            UnitConversionTool(),
            LiveInfoTool(),
            WebSearchTool(),
            VisionTool(),
            DocumentChatTool(),
            WeatherAlertTool(),
            HandoffTool(),
            HealthKitStepCounter(),
            HealthKitMedicationReminder(),
            AudioFilePlayer(),
            VoiceMessageRecorder(),
            MultiModalReasoning(),
            LanguageCoachTool(store: languageCoachStore),
            GamesTool(store: gamesStore),
            ExportConversationTool(),
            DailyQuestTool(),
            KnowledgeBaseTool(),
            MoodTool()
        ]
        // Workflow recorder needs access to all other tools, so it is added
        // last after the rest of the tool list is built.
        tools.append(WorkflowRecorderTool(store: workflowStore, tools: tools))
        // Proactive briefings compose results from the base tools, so it is
        // created after them and receives the same instances.
        tools.append(ProactiveTool(store: proactiveStore, tools: tools))
        #if canImport(HomeKit)
        tools.append(HomeKitTool())
        #endif
        #if os(macOS)
        tools.append(InboxTool())
        tools.append(CompanionMoveTool())
        tools.append(CompanionActionTool())
        tools.append(CompanionLookTool())
        tools.append(MacComputerUseTool())
        tools.append(WindowManagerTool())
        tools.append(ScreenWatcherTool())
        tools.append(CalendarAutoReplyTool(store: autoReplyStore))
        tools.append(SystemStatsTool())
        #endif
        return tools
    }

    /// Identifiers of the built-in tools in display order.
    public static let identifiers: [String] = {
        var ids = [
            "weather",
            "transit_metro",
            "app_launcher",
            "system_settings",
            "media_control",
            "messaging",
            "calendar",
            "timer",
            "notes_tasks",
            "memory",
            "conversation_prefs",
            "translate",
            "unit_conversion",
            "live_info",
            "web_search",
            "vision",
            "document_chat",
            "weather_alert",
            "handoff",
            "health_step_counter",
            "health_medication_reminder",
            "audio_file_player",
            "voice_message_recorder",
            "multi_modal_reasoning",
            "direct_phone_call",
            "direct_whatsapp_message",
            "direct_email_send",
            "proactive",
            "language_coach",
            "games",
            "export_conversation",
            "daily_quest",
            "knowledge_base",
            "workflow_recorder",
            "mood"
        ]
        #if canImport(HomeKit)
        ids.append("homekit")
        #endif
        #if os(macOS)
        ids.append("inbox")
        ids.append("move_steve")
        ids.append("steve_action")
        ids.append("steve_look")
        ids.append("computer_use")
        ids.append("window_manager")
        ids.append("screen_watcher")
        ids.append("calendar_auto_reply")
        ids.append("system_stats")
        #endif
        return ids
    }()
}
