import AppIntents
import Foundation
import SteveCore

/// Siri, Shortcuts, Action Button, and Control Center intent: sends a prompt to
/// Steve and opens the app.
struct AskSteveIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Steve"
    static let description = IntentDescription("Ask Steve a question or give it a request.")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Prompt")
    var prompt: String

    init() {}

    init(prompt: String) {
        self.prompt = prompt
    }

    func perform() async throws -> some IntentResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            SteveSharedStorage.enqueuePrompt(trimmed)
            NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        }
        return .result()
    }
}

/// Siri, Shortcuts, and Control Center intent: sends shared text or a link to Steve.
struct SendToSteveIntent: AppIntent {
    static let title: LocalizedStringResource = "Send to Steve"
    static let description = IntentDescription("Send text or a link to Steve to summarize, translate, or save.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Text or Link",
        requestValueDialog: IntentDialog("What should I send to Steve?")
    )
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$text) to Steve")
    }

    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $text.needsValueError(IntentDialog("What should I send to Steve?"))
        }
        let item: SharedIngestItem
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
           let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            item = SharedIngestItem(kind: .link, urlString: trimmed, source: "shortcut")
        } else {
            item = SharedIngestItem(kind: .text, text: trimmed, source: "shortcut")
        }
        SteveSharedStorage.enqueueIngest(item)
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: starts a timer through Steve.
struct SetSteveTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Set a Timer in Steve"
    static let description = IntentDescription("Starts a countdown timer in Steve.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Minutes",
        description: "How long the timer should run, in minutes.",
        inclusiveRange: (1, 1440),
        requestValueDialog: IntentDialog("How many minutes should the timer run?")
    )
    var durationMinutes: Int

    @Parameter(title: "Label")
    var label: String?

    init() {}

    init(durationMinutes: Int, label: String? = nil) {
        self.durationMinutes = durationMinutes
        self.label = label
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Set a timer for \(\.$durationMinutes) minutes in Steve")
    }

    func perform() async throws -> some IntentResult {
        guard (1...1440).contains(durationMinutes) else {
            throw $durationMinutes.needsValueError(IntentDialog("How many minutes should the timer run?"))
        }
        let minutes = durationMinutes
        let cleanLabel = (label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = cleanLabel.isEmpty
            ? "Set a timer for \(minutes) minutes"
            : "Set a timer for \(minutes) minutes called \(cleanLabel)"
        SteveSharedStorage.enqueuePrompt(prompt)
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: adds a quick note in Steve.
struct AddSteveNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Note in Steve"
    static let description = IntentDescription("Adds a quick note to Steve's notes.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Note",
        requestValueDialog: IntentDialog("What should the note say?")
    )
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Add note \(\.$text) in Steve")
    }

    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $text.needsValueError(IntentDialog("What should the note say?"))
        }
        SteveSharedStorage.enqueuePrompt("add note \(trimmed)")
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: adds a task in Steve.
struct AddSteveTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Task in Steve"
    static let description = IntentDescription("Adds a task to Steve's task list.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Task",
        requestValueDialog: IntentDialog("What is the task?")
    )
    var text: String

    init() {}

    init(text: String) {
        self.text = text
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Add task \(\.$text) in Steve")
    }

    func perform() async throws -> some IntentResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $text.needsValueError(IntentDialog("What is the task?"))
        }
        SteveSharedStorage.enqueuePrompt("add task \(trimmed)")
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: runs a saved routine by name.
struct RunSteveRoutineIntent: AppIntent {
    static let title: LocalizedStringResource = "Run a Routine in Steve"
    static let description = IntentDescription("Runs a saved routine in Steve.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Routine",
        requestValueDialog: IntentDialog("Which routine should I run?")
    )
    var routineName: String

    init() {}

    init(routineName: String) {
        self.routineName = routineName
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Run routine \(\.$routineName) in Steve")
    }

    func perform() async throws -> some IntentResult {
        let trimmed = routineName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $routineName.needsValueError(IntentDialog("Which routine should I run?"))
        }
        SteveSharedStorage.enqueuePrompt("run routine \(trimmed)")
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: adds a reminder with an optional time phrase.
struct AddSteveReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Reminder in Steve"
    static let description = IntentDescription("Adds a reminder to your calendar reminders through Steve.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Reminder",
        requestValueDialog: IntentDialog("What should I remind you about?")
    )
    var title: String

    @Parameter(
        title: "When",
        description: "Optional time, for example tomorrow at 9 am or in 2 hours.",
        requestValueDialog: IntentDialog("When should I remind you?")
    )
    var when: String?

    init() {}

    init(title: String, when: String? = nil) {
        self.title = title
        self.when = when
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Remind me to \(\.$title) \(\.$when) in Steve")
    }

    func perform() async throws -> some IntentResult {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            throw $title.needsValueError(IntentDialog("What should I remind you about?"))
        }
        let cleanWhen = (when ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = cleanWhen.isEmpty
            ? "remind me to \(cleanTitle)"
            : "remind me to \(cleanTitle) \(cleanWhen)"
        SteveSharedStorage.enqueuePrompt(prompt)
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: saves a fact in Steve's memory.
struct RememberInSteveIntent: AppIntent {
    static let title: LocalizedStringResource = "Remember in Steve"
    static let description = IntentDescription("Saves a fact in Steve's memory.")
    static var openAppWhenRun: Bool { true }

    @Parameter(
        title: "Fact",
        requestValueDialog: IntentDialog("What should I remember?")
    )
    var fact: String

    init() {}

    init(fact: String) {
        self.fact = fact
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Remember \(\.$fact) in Steve")
    }

    func perform() async throws -> some IntentResult {
        let trimmed = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw $fact.needsValueError(IntentDialog("What should I remember?"))
        }
        SteveSharedStorage.enqueuePrompt("remember that \(trimmed)")
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri and Shortcuts intent: asks for the daytime briefing (morning or evening).
struct SteveBriefingIntent: AppIntent {
    static let title: LocalizedStringResource = "Get a Briefing in Steve"
    static let description = IntentDescription("Gives your weather, calendar, task, and follow-up briefing from Steve.")
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult {
        SteveSharedStorage.enqueuePrompt("give me a briefing")
        NotificationCenter.default.post(name: .stevePendingPrompt, object: nil)
        return .result()
    }
}

/// Siri, Shortcuts, and Control Center intent: opens Steve and starts listening.
struct OpenSteveIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Steve"
    static let description = IntentDescription("Open Steve and start listening right away.")
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult {
        SteveSharedStorage.requestStartListening()
        NotificationCenter.default.post(name: .steveStartListening, object: nil)
        return .result()
    }
}
