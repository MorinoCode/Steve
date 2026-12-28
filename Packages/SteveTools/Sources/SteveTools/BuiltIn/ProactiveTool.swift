import Foundation
import SteveCore

/// Follow-ups and proactive briefings. The briefing composes a short local
/// summary from the tools passed into the initializer and skips a section
/// cleanly when a tool is missing or fails.
public struct ProactiveTool: SteveTool {
    public let id = "proactive"
    public let name = "proactive"
    public let description = "Track follow-ups and give a short morning or evening briefing. Actions: add_followup (text, due such as 'tomorrow 9 am', 'in 2 hours', or 'YYYY-MM-DD HH:mm'), list_followups, complete_followup (id or query), delete_followup (id or query), briefing (optional period: morning, evening, or auto; optional city), set_briefing (enabled, morning_hour/minute, evening_hour/minute, include_weather/calendar/tasks/inbox), get_briefing. Use when the user asks to be reminded to follow up on something, asks what they should do today, asks for a morning or evening briefing, or wants to change briefing times."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: [
                        "add_followup", "list_followups", "complete_followup", "delete_followup",
                        "briefing", "set_briefing", "get_briefing", "check_location_triggers",
                    ]
                ),
                "text": .string("Follow-up text, or words to match for complete/delete."),
                "query": .string("Optional words to match for complete/delete."),
                "id": .string("Follow-up id (UUID) for complete or delete."),
                "due": .string("When the follow-up is due, for example 'tomorrow 9 am', 'in 2 hours', or '2026-12-19 09:00'."),
                "due_seconds": .number("Seconds from now for the follow-up due date."),
                "source": .string("Where the follow-up came from. Defaults to 'user'."),
                "location_city": .string("Optional city for a location-based trigger (arrive or leave)."),
                "location_event": .string("Location event: arrive or leave. Defaults to arrive.", enumValues: ["arrive", "leave"]),
                "period": .string("Briefing period.", enumValues: ["morning", "evening", "auto"]),
                "city": .string("Optional city for the weather part of a briefing."),
                "enabled": .boolean("Whether scheduled briefings are on."),
                "morning_hour": .integer("Morning briefing hour, 0 to 23."),
                "morning_minute": .integer("Morning briefing minute, 0 to 59."),
                "evening_hour": .integer("Evening briefing hour, 0 to 23."),
                "evening_minute": .integer("Evening briefing minute, 0 to 59."),
                "include_weather": .boolean("Include weather in briefings."),
                "include_calendar": .boolean("Include calendar events in briefings."),
                "include_tasks": .boolean("Include the task list in briefings."),
                "include_inbox": .boolean("Include a short inbox summary in briefings."),
                "include_completed": .boolean("For list_followups: include completed items."),
            ],
            required: ["action"]
        )
    }

    private let store: ProactiveStore
    private let tools: [any SteveTool]
    private let now: @Sendable () -> Date
    private let calendar: Calendar

    public init(
        store: ProactiveStore = .shared,
        tools: [any SteveTool] = [],
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.store = store
        self.tools = tools
        self.now = now
        self.calendar = calendar
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_followup":
            return addFollowUp(arguments)
        case "list_followups":
            return listFollowUps(arguments)
        case "complete_followup":
            return completeFollowUp(arguments)
        case "delete_followup":
            return deleteFollowUp(arguments)
        case "briefing":
            return await composeBriefing(arguments)
        case "set_briefing":
            return setBriefing(arguments)
        case "get_briefing":
            return getBriefing()
        case "check_location_triggers":
            return checkLocationTriggers(arguments)
        default:
            return .failure("Unknown proactive action '\(action)'. Use add_followup, list_followups, complete_followup, delete_followup, briefing, set_briefing, get_briefing, or check_location_triggers.")
        }
    }

    // MARK: - Follow-ups

    private func addFollowUp(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let text = arguments.optionalString("text") ?? arguments.optionalString("query") else {
            return .failure("Tell me what to follow up on.")
        }
        guard text.count <= 500 else {
            return .failure("That follow-up is too long. Keep it under 500 characters.")
        }
        let current = now()
        let dueDate: Date
        if let seconds = arguments.optionalDouble("due_seconds") {
            guard seconds > 0 else {
                return .failure("The due time must be in the future.")
            }
            dueDate = current.addingTimeInterval(seconds)
        } else if let rawDue = arguments.optionalString("due") ?? arguments.optionalString("due_date") {
            guard let parsed = ProactiveDateParser.parse(rawDue, now: current, calendar: calendar) else {
                return .failure("I couldn't understand the due time '\(rawDue)'. Use something like 'tomorrow 9 am', 'in 2 hours', or '2026-12-19 09:00'.")
            }
            dueDate = parsed
        } else {
            return .failure("Tell me when to follow up, for example 'tomorrow 9 am' or 'in 2 hours'.")
        }
        guard let item = store.addFollowUp(
            text: text,
            dueDate: dueDate,
            source: arguments.optionalString("source") ?? "user",
            createdAt: current,
            locationTrigger: {
                guard let city = arguments.optionalString("location_city"), !city.isEmpty else { return nil }
                let eventRaw = arguments.optionalString("location_event") ?? "arrive"
                let event = LocationEvent(rawValue: eventRaw) ?? .arrive
                return LocationTrigger(city: city, event: event)
            }(),
            recurrence: {
                let raw = (arguments.optionalString("recurrence") ?? "none").lowercased()
                return Recurrence(rawValue: raw) ?? .none
            }()
        ) else {
            return .failure("Tell me what to follow up on.")
        }
        var metadata: [String: String] = [
            "id": item.id.uuidString,
            "text": item.text,
            "dueDate": ISO8601DateFormatter().string(from: item.dueDate),
            "source": item.source,
            "recurrence": item.recurrence.rawValue
        ]
        if let trigger = item.locationTrigger {
            metadata["location_city"] = trigger.city
            metadata["location_event"] = trigger.event.rawValue
        }
        let recurrenceText = item.recurrence == .none ? "" : " (repeats \(item.recurrence.title.lowercased()))"
        return .success(
            "Follow-up saved: '\(item.text)' for \(Self.formatDateTime(item.dueDate, calendar: calendar))\(recurrenceText)\(item.locationTrigger.map { " — \($0.displayText)" } ?? "").",
            metadata: metadata
        )
    }

    private func listFollowUps(_ arguments: [String: SendableValue]) -> ToolOutput {
        let includeCompleted = arguments.optionalBool("include_completed") ?? false
        let items = store.listFollowUps(includeCompleted: includeCompleted)
        guard !items.isEmpty else {
            return .success(
                includeCompleted ? "No follow-ups saved yet." : "No open follow-ups. You're all clear.",
                metadata: ["count": "0", "open": "0", "items": ""]
            )
        }
        let itemLines = items.map { item -> String in
            let due = Self.formatDateTime(item.dueDate, calendar: calendar)
            if let completedAt = item.completedAt {
                return "\(item.text) — done \(Self.formatDateTime(completedAt, calendar: calendar))"
            }
            let overdue = item.dueDate < now() ? " (overdue)" : ""
            let locationText = item.locationTrigger.map { " [\($0.displayText)]" } ?? ""
            let recurrenceText = item.recurrence == .none ? "" : " [\(item.recurrence.title)]"
            return "\(item.text) — due \(due)\(overdue)\(recurrenceText)\(locationText)"
        }
        let openCount = items.filter { !$0.isCompleted }.count
        return .success(
            "Follow-ups:\n" + itemLines.map { "• \($0)" }.joined(separator: "\n"),
            metadata: [
                "count": String(items.count),
                "open": String(openCount),
                "items": itemLines.joined(separator: "\n"),
            ]
        )
    }

    private func completeFollowUp(_ arguments: [String: SendableValue]) -> ToolOutput {
        let current = now()
        if let rawID = arguments.optionalString("id") {
            guard let uuid = UUID(uuidString: rawID) else {
                return .failure("That follow-up id is not valid.")
            }
            guard let item = store.followUp(id: uuid) else {
                return .failure("I couldn't find a follow-up with that id.")
            }
            if let completedAt = item.completedAt {
                return .success(
                    "Follow-up '\(item.text)' is already done.",
                    metadata: [
                        "id": item.id.uuidString,
                        "text": item.text,
                        "alreadyCompleted": "true",
                        "completedAt": ISO8601DateFormatter().string(from: completedAt),
                    ]
                )
            }
            guard let updated = store.completeFollowUp(id: uuid, at: current) else {
                return .failure("I couldn't update that follow-up.")
            }
            if updated.recurrence != .none, let nextDue = updated.nextDueDate(after: current) {
                return .success(
                    "Marked follow-up done: '\(item.text)'. Next occurrence: \(Self.formatDateTime(nextDue, calendar: calendar)) \(updated.recurrence.title.lowercased()).",
                    metadata: [
                        "id": updated.id.uuidString,
                        "text": updated.text,
                        "completedAt": ISO8601DateFormatter().string(from: current),
                        "recurrence": updated.recurrence.rawValue,
                        "nextDueDate": ISO8601DateFormatter().string(from: nextDue)
                    ]
                )
            }
            return .success(
                "Marked follow-up done: '\(updated.text)'.",
                metadata: [
                    "id": updated.id.uuidString,
                    "text": updated.text,
                    "completedAt": ISO8601DateFormatter().string(from: current),
                ]
            )
        }

        guard let query = arguments.optionalString("query") ?? arguments.optionalString("text") else {
            return .failure("Tell me which follow-up is done.")
        }
        let openMatches = store.findFollowUps(matching: query, includeCompleted: false)
        if openMatches.isEmpty {
            let allMatches = store.findFollowUps(matching: query, includeCompleted: true)
            if let done = allMatches.first(where: \.isCompleted) {
                return .success(
                    "Follow-up '\(done.text)' is already done.",
                    metadata: [
                        "id": done.id.uuidString,
                        "text": done.text,
                        "alreadyCompleted": "true",
                    ]
                )
            }
            return .failure("I couldn't find an open follow-up matching '\(query)'.")
        }
        guard openMatches.count == 1 else {
            return .failure("More than one follow-up matches '\(query)'. Say the full text.")
        }
        guard let updated = store.completeFollowUp(id: openMatches[0].id, at: current) else {
            return .failure("I couldn't update that follow-up.")
        }
        if updated.recurrence != .none, let nextDue = updated.nextDueDate(after: current) {
            return .success(
                "Marked follow-up done: '\(openMatches[0].text)'. Next occurrence: \(Self.formatDateTime(nextDue, calendar: calendar)) \(updated.recurrence.title.lowercased()).",
                metadata: [
                    "id": updated.id.uuidString,
                    "text": updated.text,
                    "completedAt": ISO8601DateFormatter().string(from: current),
                    "recurrence": updated.recurrence.rawValue,
                    "nextDueDate": ISO8601DateFormatter().string(from: nextDue)
                ]
            )
        }
        return .success(
            "Marked follow-up done: '\(updated.text)'.",
            metadata: [
                "id": updated.id.uuidString,
                "text": updated.text,
                "completedAt": ISO8601DateFormatter().string(from: current),
            ]
        )
    }

    private func deleteFollowUp(_ arguments: [String: SendableValue]) -> ToolOutput {
        if let rawID = arguments.optionalString("id") {
            guard let uuid = UUID(uuidString: rawID) else {
                return .failure("That follow-up id is not valid.")
            }
            guard let removed = store.deleteFollowUp(id: uuid) else {
                return .failure("I couldn't find a follow-up with that id.")
            }
            return .success("Deleted follow-up: '\(removed.text)'.", metadata: ["id": removed.id.uuidString, "text": removed.text])
        }
        guard let query = arguments.optionalString("query") ?? arguments.optionalString("text") else {
            return .failure("Tell me which follow-up to delete.")
        }
        let matches = store.findFollowUps(matching: query, includeCompleted: true)
        guard !matches.isEmpty else {
            return .failure("I couldn't find a follow-up matching '\(query)'.")
        }
        guard matches.count == 1 else {
            return .failure("More than one follow-up matches '\(query)'. Say the full text.")
        }
        guard let removed = store.deleteFollowUp(id: matches[0].id) else {
            return .failure("I couldn't delete that follow-up.")
        }
        return .success("Deleted follow-up: '\(removed.text)'.", metadata: ["id": removed.id.uuidString, "text": removed.text])
    }

    // MARK: - Location triggers

    private func checkLocationTriggers(_ arguments: [String: SendableValue]) -> ToolOutput {
        #if os(iOS) || os(macOS)
        LocationTriggerManager.shared.startMonitoring()
        #endif
        let pending = store.listFollowUps(includeCompleted: false).filter { $0.hasLocationTrigger }
        guard !pending.isEmpty else {
            return .success("No location-based follow-ups are pending.", metadata: ["count": "0"])
        }
        let lines = pending.map { item in
            "• \(item.text) — \(item.locationTrigger.map { $0.displayText ?? "" } ?? "")"
        }
        return .success(
            "Location-based follow-ups:\n" + lines.joined(separator: "\n"),
            metadata: ["count": String(pending.count), "items": lines.joined(separator: "\n")]
        )
    }

    // MARK: - Briefing preferences

    private func getBriefing() -> ToolOutput {
        let prefs = store.loadBriefingPreferences()
        let includes = includedSections(prefs)
        let content = """
        Scheduled briefings are \(prefs.enabled ? "on" : "off").
        Morning briefing: \(prefs.morningTimeText). Evening briefing: \(prefs.eveningTimeText).
        Includes: \(includes.isEmpty ? "follow-ups only" : includes.joined(separator: ", ")).
        """
        return .success(content, metadata: briefingMetadata(prefs))
    }

    private func setBriefing(_ arguments: [String: SendableValue]) -> ToolOutput {
        let current = store.loadBriefingPreferences()
        var updated = current
        if let enabled = arguments.optionalBool("enabled") {
            updated.enabled = enabled
        }
        if let hour = arguments.optionalInt("morning_hour") {
            guard (0...23).contains(hour) else {
                return .failure("Morning hour must be between 0 and 23.")
            }
            updated.morningHour = hour
        }
        if let minute = arguments.optionalInt("morning_minute") {
            guard (0...59).contains(minute) else {
                return .failure("Morning minute must be between 0 and 59.")
            }
            updated.morningMinute = minute
        }
        if let hour = arguments.optionalInt("evening_hour") {
            guard (0...23).contains(hour) else {
                return .failure("Evening hour must be between 0 and 23.")
            }
            updated.eveningHour = hour
        }
        if let minute = arguments.optionalInt("evening_minute") {
            guard (0...59).contains(minute) else {
                return .failure("Evening minute must be between 0 and 59.")
            }
            updated.eveningMinute = minute
        }
        if let rawMorning = arguments.optionalString("morning_time") {
            guard let parsed = Self.parseClock(rawMorning) else {
                return .failure("Use a 24-hour time like 08:00 for the morning briefing.")
            }
            updated.morningHour = parsed.hour
            updated.morningMinute = parsed.minute
        }
        if let rawEvening = arguments.optionalString("evening_time") {
            guard let parsed = Self.parseClock(rawEvening) else {
                return .failure("Use a 24-hour time like 20:00 for the evening briefing.")
            }
            updated.eveningHour = parsed.hour
            updated.eveningMinute = parsed.minute
        }
        if let value = arguments.optionalBool("include_weather") { updated.includeWeather = value }
        if let value = arguments.optionalBool("include_calendar") { updated.includeCalendar = value }
        if let value = arguments.optionalBool("include_tasks") { updated.includeTasks = value }
        if let value = arguments.optionalBool("include_inbox") { updated.includeInbox = value }

        guard updated != current else {
            let response = getBriefing()
            return .success(response.content, metadata: response.metadata)
        }
        store.saveBriefingPreferences(updated)
        let includes = includedSections(updated)
        let content = "Briefing settings saved. Briefings are \(updated.enabled ? "on" : "off") at \(updated.morningTimeText) and \(updated.eveningTimeText). Includes: \(includes.isEmpty ? "follow-ups only" : includes.joined(separator: ", "))."
        return .success(content, metadata: briefingMetadata(updated))
    }

    private func briefingMetadata(_ prefs: BriefingPreferences) -> [String: String] {
        [
            "enabled": prefs.enabled ? "true" : "false",
            "morningTime": prefs.morningTimeText,
            "eveningTime": prefs.eveningTimeText,
            "morningHour": String(prefs.morningHour),
            "morningMinute": String(prefs.morningMinute),
            "eveningHour": String(prefs.eveningHour),
            "eveningMinute": String(prefs.eveningMinute),
            "includeWeather": prefs.includeWeather ? "true" : "false",
            "includeCalendar": prefs.includeCalendar ? "true" : "false",
            "includeTasks": prefs.includeTasks ? "true" : "false",
            "includeInbox": prefs.includeInbox ? "true" : "false",
        ]
    }

    private func includedSections(_ prefs: BriefingPreferences) -> [String] {
        var sections: [String] = []
        if prefs.includeWeather { sections.append("weather") }
        if prefs.includeCalendar { sections.append("calendar") }
        if prefs.includeTasks { sections.append("tasks") }
        if prefs.includeInbox { sections.append("inbox") }
        return sections
    }

    // MARK: - Briefing composition

    private func composeBriefing(_ arguments: [String: SendableValue]) async -> ToolOutput {
        let current = now()
        let prefs = store.loadBriefingPreferences()
        let requested = (arguments.optionalString("period") ?? "auto").lowercased()
        let period: BriefingPeriod
        switch requested {
        case "morning":
            period = .morning
        case "evening":
            period = .evening
        case "auto":
            let hour = calendar.component(.hour, from: current)
            period = hour < 17 ? .morning : .evening
        default:
            return .failure("Unknown briefing period '\(requested)'. Use morning, evening, or auto.")
        }

        var lines: [String] = ["\(period.greeting). Here is your briefing for \(Self.formatDay(current, calendar: calendar))."]
        var sections: [String] = []
        var unavailable: [String] = []

        // Follow-ups due now or later today.
        let startOfToday = calendar.startOfDay(for: current)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? current.addingTimeInterval(86_400)
        let todayItems = store.listFollowUps(includeCompleted: false).filter { $0.dueDate < endOfToday }
        if todayItems.isEmpty {
            lines.append("Follow-ups: none due today.")
        } else {
            let summaries = todayItems.prefix(5).map { item -> String in
                let clock = Self.formatClock(item.dueDate, calendar: calendar)
                let overdue = item.dueDate < current ? " (overdue)" : ""
                return "\(item.text) at \(clock)\(overdue)"
            }
            lines.append("Follow-ups: " + summaries.joined(separator: "; ") + ".")
            sections.append("followups")
        }

        if prefs.includeWeather {
            var weatherArgs: [String: SendableValue] = [:]
            if let city = arguments.optionalString("city") {
                weatherArgs["city"] = .string(city)
            }
            if let output = await runTool("weather", arguments: weatherArgs) {
                lines.append("Weather: \(snippet(output.content, maxLength: 220))")
                sections.append("weather")
            } else {
                unavailable.append("weather")
            }
        }

        if prefs.includeCalendar {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            let end = calendar.date(byAdding: .day, value: 1, to: current) ?? current.addingTimeInterval(86_400)
            let calendarArgs: [String: SendableValue] = [
                "action": .string("list_events"),
                "start": .string(iso.string(from: current)),
                "end": .string(iso.string(from: end)),
            ]
            if let output = await runTool("calendar", arguments: calendarArgs) {
                lines.append("Calendar: \(snippet(output.content, maxLength: 300))")
                sections.append("calendar")
            } else {
                unavailable.append("calendar")
            }
        }

        if prefs.includeTasks {
            let taskArgs: [String: SendableValue] = ["action": .string("list_tasks")]
            if let output = await runTool("notes_tasks", arguments: taskArgs) {
                let cleaned = snippet(output.content, maxLength: 260)
                if !cleaned.lowercased().contains("empty") {
                    lines.append("Tasks: \(cleaned)")
                    sections.append("tasks")
                }
            } else {
                unavailable.append("tasks")
            }
            let timerArgs: [String: SendableValue] = ["action": .string("list")]
            if let output = await runTool("timer", arguments: timerArgs) {
                let cleaned = snippet(output.content, maxLength: 180)
                if !cleaned.lowercased().contains("no active timers") {
                    lines.append("Timers: \(cleaned)")
                    sections.append("timers")
                }
            }
        }

        if prefs.includeInbox {
            let inboxArgs: [String: SendableValue] = [
                "action": .string("summarize_email"),
                "limit": .number(3),
            ]
            if let output = await runTool("inbox", arguments: inboxArgs) {
                let cleaned = snippet(output.content, maxLength: 260)
                if !cleaned.lowercased().contains("no recent emails") {
                    lines.append("Inbox: \(cleaned)")
                    sections.append("inbox")
                }
            } else {
                unavailable.append("inbox")
            }
        }

        if sections.filter({ $0 != "followups" }).isEmpty && todayItems.isEmpty {
            lines.append("Nothing else needs your attention right now.")
        }

        return .success(
            lines.joined(separator: "\n"),
            metadata: [
                "period": period.rawValue,
                "date": ISO8601DateFormatter().string(from: current),
                "sections": sections.joined(separator: ","),
                "dueFollowUps": String(todayItems.count),
                "unavailable": unavailable.joined(separator: ","),
                "enabled": prefs.enabled ? "true" : "false",
            ]
        )
    }

    private func runTool(_ idOrName: String, arguments: [String: SendableValue]) async -> ToolOutput? {
        let key = idOrName.lowercased()
        guard let tool = tools.first(where: { $0.id.lowercased() == key || $0.name.lowercased() == key }) else {
            return nil
        }
        do {
            let output = try await tool.execute(arguments: arguments)
            return output.isError ? nil : output
        } catch {
            return nil
        }
    }

    private func snippet(_ raw: String, maxLength: Int) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "•", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: - Formatting

    private static func parseClock(_ raw: String) -> (hour: Int, minute: Int)? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return nil
        }
        return (hour, minute)
    }

    private static func formatDateTime(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func formatClock(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func formatDay(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE, MMMM d"
        return formatter.string(from: date)
    }
}
