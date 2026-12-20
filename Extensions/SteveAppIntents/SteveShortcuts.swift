import AppIntents

/// Registers Steve's App Shortcuts with Siri, Spotlight, and the Shortcuts app.
/// Phrases always include the application name, as required by `AppShortcutsProvider`.
/// Open-ended values (text, links, minutes) cannot be interpolated into App Shortcut
/// phrases: the metadata processor accepts only `AppEntity` and `AppEnum` tokens there.
/// The intents declare those inputs as required parameters instead, so Siri asks for
/// them before running and the Shortcuts app shows editable fields for them.
struct SteveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskSteveIntent(),
            phrases: [
                "Ask \(.applicationName) a question",
            ],
            shortTitle: "Ask Steve",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: OpenSteveIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Talk to \(.applicationName)",
            ],
            shortTitle: "Open Steve",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: SendToSteveIntent(),
            phrases: [
                "Send to \(.applicationName)",
            ],
            shortTitle: "Send to Steve",
            systemImageName: "square.and.arrow.up"
        )
        AppShortcut(
            intent: SetSteveTimerIntent(),
            phrases: [
                "Set a timer in \(.applicationName)",
            ],
            shortTitle: "Set Timer",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: AddSteveNoteIntent(),
            phrases: [
                "Add a note in \(.applicationName)",
            ],
            shortTitle: "Add Note",
            systemImageName: "note.text"
        )
        AppShortcut(
            intent: AddSteveTaskIntent(),
            phrases: [
                "Add a task in \(.applicationName)",
            ],
            shortTitle: "Add Task",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: RunSteveRoutineIntent(),
            phrases: [
                "Run a routine in \(.applicationName)",
            ],
            shortTitle: "Run Routine",
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: AddSteveReminderIntent(),
            phrases: [
                "Remind me in \(.applicationName)",
            ],
            shortTitle: "Add Reminder",
            systemImageName: "bell"
        )
        AppShortcut(
            intent: RememberInSteveIntent(),
            phrases: [
                "Remember in \(.applicationName)",
            ],
            shortTitle: "Remember",
            systemImageName: "brain.head.profile"
        )
        AppShortcut(
            intent: SteveBriefingIntent(),
            phrases: [
                "Get my briefing in \(.applicationName)",
            ],
            shortTitle: "Daily Briefing",
            systemImageName: "sun.horizon"
        )
    }
}
