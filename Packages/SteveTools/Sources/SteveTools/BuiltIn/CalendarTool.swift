import Foundation
import EventKit
import SteveCore

public struct CalendarEventSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var location: String?
    public var notes: String?
    public var calendarName: String?

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        location: String? = nil,
        notes: String? = nil,
        calendarName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.location = location
        self.notes = notes
        self.calendarName = calendarName
    }
}

public struct ReminderSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var dueDate: Date?
    public var notes: String?
    public var isCompleted: Bool

    public init(id: String, title: String, dueDate: Date? = nil, notes: String? = nil, isCompleted: Bool = false) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.notes = notes
        self.isCompleted = isCompleted
    }
}

public protocol CalendarProviding: Sendable {
    func events(from start: Date, to end: Date) async throws -> [CalendarEventSummary]
    func createEvent(title: String, start: Date, end: Date, notes: String?, location: String?) async throws -> CalendarEventSummary
    func reminders(dueFrom start: Date?, to end: Date?) async throws -> [ReminderSummary]
    func createReminder(title: String, due: Date?, notes: String?) async throws -> ReminderSummary
}

/// EventKit-backed calendar and reminders provider. Access is requested only when used.
public actor EventKitCalendarProvider: CalendarProviding {
    private let store = EKEventStore()

    public init() {}

    // MARK: - Events

    private func ensureEventAccess() async throws -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess { return true }
        if status == .notDetermined {
            return try await store.requestFullAccessToEvents()
        }
        return false
    }

    public func events(from start: Date, to end: Date) async throws -> [CalendarEventSummary] {
        guard try await ensureEventAccess() else {
            throw ToolExecutionError.permissionDenied("Calendar access is off. Allow it in Settings, or in System Settings > Privacy & Security > Calendars.")
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(15)
            .map { event in
                CalendarEventSummary(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: event.title ?? "Untitled event",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    location: event.location,
                    notes: event.notes,
                    calendarName: event.calendar?.title
                )
            }
        return Array(events)
    }

    public func createEvent(title: String, start: Date, end: Date, notes: String?, location: String?) async throws -> CalendarEventSummary {
        guard try await ensureEventAccess() else {
            throw ToolExecutionError.permissionDenied("Calendar access is off. Allow it in Settings.")
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = max(end, start.addingTimeInterval(60))
        event.notes = notes
        event.location = location
        event.calendar = store.defaultCalendarForNewEvents
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ToolExecutionError.executionFailed("Couldn't save the event: \(error.localizedDescription)")
        }
        return CalendarEventSummary(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: title,
            startDate: start,
            endDate: end,
            location: location,
            notes: notes,
            calendarName: event.calendar?.title
        )
    }

    // MARK: - Reminders

    private func ensureReminderAccess() async throws -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if status == .fullAccess { return true }
        if status == .notDetermined {
            return try await store.requestFullAccessToReminders()
        }
        return false
    }

    public func reminders(dueFrom start: Date?, to end: Date?) async throws -> [ReminderSummary] {
        guard try await ensureReminderAccess() else {
            throw ToolExecutionError.permissionDenied("Reminders access is off. Allow it in Settings.")
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil)
        let summaries: [ReminderSummary] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let mapped = (reminders ?? []).prefix(15).map { reminder -> ReminderSummary in
                    let due = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                    return ReminderSummary(
                        id: reminder.calendarItemIdentifier,
                        title: reminder.title ?? "Untitled reminder",
                        dueDate: due,
                        notes: reminder.notes,
                        isCompleted: reminder.isCompleted
                    )
                }
                continuation.resume(returning: Array(mapped))
            }
        }
        return summaries.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    public func createReminder(title: String, due: Date?, notes: String?) async throws -> ReminderSummary {
        guard try await ensureReminderAccess() else {
            throw ToolExecutionError.permissionDenied("Reminders access is off. Allow it in Settings.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.calendar = store.defaultCalendarForNewReminders()
        if let due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: due
            )
            reminder.alarms = [EKAlarm(absoluteDate: due)]
        }
        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ToolExecutionError.executionFailed("Couldn't save the reminder: \(error.localizedDescription)")
        }
        return ReminderSummary(
            id: reminder.calendarItemIdentifier,
            title: title,
            dueDate: due,
            notes: notes,
            isCompleted: false
        )
    }
}

/// Lists and creates calendar events and reminders through EventKit.
public struct CalendarTool: SteveTool {
    public let id = "calendar"
    public let name = "calendar"
    public let description = "List or create calendar events and reminders for the user."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["list_events", "create_event", "list_reminders", "create_reminder"]
                ),
                "title": .string("Event or reminder title."),
                "start": .string("Start date and time in ISO 8601 (for example 2026-12-16T14:00:00) or 'YYYY-MM-DD HH:mm'. Defaults to now for list_events."),
                "end": .string("End date and time for events, or the end of the listing window."),
                "notes": .string("Optional notes."),
                "location": .string("Optional location for events."),
            ],
            required: ["action"]
        )
    }

    private let provider: any CalendarProviding
    private let now: @Sendable () -> Date

    public init(
        provider: any CalendarProviding = EventKitCalendarProvider(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.provider = provider
        self.now = now
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        let reference = now()

        switch action {
        case "list_events":
            return await listEvents(arguments: arguments, reference: reference)
        case "create_event":
            return await createEvent(arguments: arguments, reference: reference)
        case "list_reminders":
            return await listReminders(arguments: arguments, reference: reference)
        case "create_reminder":
            return await createReminder(arguments: arguments, reference: reference)
        default:
            return .failure("Unknown calendar action '\(action)'. Use list_events, create_event, list_reminders, or create_reminder.")
        }
    }

    private func listEvents(arguments: [String: SendableValue], reference: Date) async -> ToolOutput {
        do {
            let start = try Self.parseDate(arguments.optionalString("start")) ?? reference
            let end = try Self.parseDate(arguments.optionalString("end"))
                ?? Calendar.current.date(byAdding: .day, value: 7, to: start)
                ?? start.addingTimeInterval(7 * 86_400)
            let events = try await provider.events(from: start, to: end)
            guard !events.isEmpty else {
                return .success("No events between \(Self.format(start)) and \(Self.format(end)).")
            }
            let lines = events.map { event in
                var line = "• \(Self.format(event.startDate)) — \(event.title)"
                if let location = event.location, !location.isEmpty {
                    line += " (\(location))"
                }
                return line
            }
            return .success("Upcoming events:\n" + lines.joined(separator: "\n"), metadata: ["count": String(events.count)])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't read the calendar: \(error.localizedDescription)")
        }
    }

    private func createEvent(arguments: [String: SendableValue], reference: Date) async -> ToolOutput {
        do {
            let title = try arguments.requiredString("title")
            guard let start = try Self.parseDate(arguments.optionalString("start")) else {
                return .failure("Tell me when the event should start, for example '2026-12-16 14:00'.")
            }
            let end = try Self.parseDate(arguments.optionalString("end"))
                ?? Calendar.current.date(byAdding: .hour, value: 1, to: start)
                ?? start.addingTimeInterval(3600)
            let event = try await provider.createEvent(
                title: title,
                start: start,
                end: end,
                notes: arguments.optionalString("notes"),
                location: arguments.optionalString("location")
            )
            return .success("Created '\(event.title)' on \(Self.format(event.startDate)).", metadata: ["eventID": event.id])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't create the event: \(error.localizedDescription)")
        }
    }

    private func listReminders(arguments: [String: SendableValue], reference: Date) async -> ToolOutput {
        do {
            let start = try Self.parseDate(arguments.optionalString("start"))
            let end = try Self.parseDate(arguments.optionalString("end"))
                ?? Calendar.current.date(byAdding: .day, value: 30, to: reference)
            let reminders = try await provider.reminders(dueFrom: start, to: end)
            guard !reminders.isEmpty else {
                return .success("You have no open reminders in that window.")
            }
            let lines = reminders.map { reminder -> String in
                var line = "• \(reminder.title)"
                if let due = reminder.dueDate {
                    line += " — due \(Self.format(due))"
                }
                return line
            }
            return .success("Open reminders:\n" + lines.joined(separator: "\n"), metadata: ["count": String(reminders.count)])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't read reminders: \(error.localizedDescription)")
        }
    }

    private func createReminder(arguments: [String: SendableValue], reference: Date) async -> ToolOutput {
        do {
            let title = try arguments.requiredString("title")
            let due = try Self.parseDate(arguments.optionalString("start"))
                ?? Self.parseDate(arguments.optionalString("end"))
            let reminder = try await provider.createReminder(title: title, due: due, notes: arguments.optionalString("notes"))
            if let dueDate = reminder.dueDate {
                return .success("Created reminder '\(reminder.title)' due \(Self.format(dueDate)).", metadata: ["reminderID": reminder.id])
            }
            return .success("Created reminder '\(reminder.title)'.", metadata: ["reminderID": reminder.id])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't create the reminder: \(error.localizedDescription)")
        }
    }

    // MARK: - Date parsing

    /// Parses ISO 8601 timestamps and common `yyyy-MM-dd HH:mm` formats.
    /// Returns `nil` for `nil` or blank input; throws for unparseable text.
    public static func parseDate(_ text: String?) throws -> Date? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: raw) {
            return date
        }
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let date = isoFormatter.date(from: raw) {
            return date
        }
        let formats = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd h:mm a", "yyyy-MM-dd", "MM/dd/yyyy HH:mm"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        throw ToolExecutionError.invalidArgument("I couldn't understand the date '\(raw)'. Use ISO 8601, like 2026-12-16 14:00.")
    }

    static func format(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
