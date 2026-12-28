#if os(macOS)
import Foundation
import EventKit
import SteveCore

/// Detects new calendar events and drafts reply messages for them.
/// The user reviews and approves each draft before it's sent.
public struct CalendarAutoReplyTool: SteveTool {
    public let id = "calendar_auto_reply"
    public let name = "calendar_auto_reply"
    public let description = "Detects new calendar events and drafts reply messages. Actions: scan_events (check for new events since last scan), list_pending (show pending drafts), approve_reply (approve a draft by id), deny_reply (deny a draft by id). Approved drafts are shown to the user before sending."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The calendar auto-reply action to run.",
                    enumValues: ["scan_events", "list_pending", "approve_reply", "deny_reply"]
                ),
                "hours": .integer("How many hours back to scan for new events (default 24)."),
                "id": .string("Reply id for approve_reply or deny_reply.")
            ],
            required: ["action"]
        )
    }

    private let store: AutoReplyStore
    private let provider: any CalendarProviding

    public init(store: AutoReplyStore = .shared, provider: any CalendarProviding = EventKitCalendarProvider()) {
        self.store = store
        self.provider = provider
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "scan_events":
            return try await scanEvents(arguments)
        case "list_pending":
            return listPending()
        case "approve_reply":
            return approveReply(arguments)
        case "deny_reply":
            return denyReply(arguments)
        default:
            return .failure("Unknown calendar auto-reply action '\(action)'. Use scan_events, list_pending, approve_reply, or deny_reply.")
        }
    }

    private func scanEvents(_ arguments: [String: SendableValue]) async throws -> ToolOutput {
        let hours = arguments.optionalInt("hours") ?? 24
        let now = Date()
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let end = now.addingTimeInterval(Double(hours) * 3600)

        do {
            let events = try await provider.events(from: start, to: end)
            guard !events.isEmpty else {
                return .success("No calendar events found in the last \(hours) hour\(hours == 1 ? "" : "s').", metadata: ["count": "0"])
            }

            // Filter out events we already have drafts for.
            let existingTitles = Set(store.allReplies.map { $0.eventTitle })
            let newEvents = events.filter { !existingTitles.contains($0.title) }

            var drafted: [String] = []
            for event in newEvents {
                let draftedReply = draftReply(for: event)
                store.addReply(
                    eventTitle: event.title,
                    eventStart: event.startDate,
                    eventEnd: event.endDate,
                    eventLocation: event.location,
                    eventNotes: event.notes,
                    draftedReply: draftedReply
                )
                drafted.append("• “\(event.title)” at \(format(event.startDate)) — drafted reply: \(draftedReply)")
            }

            if drafted.isEmpty {
                return .success("No new calendar events since last scan.", metadata: ["count": "0"])
            }

            return .success(
                "Scanned \(events.count) event(s), drafted \(drafted.count) new reply(s).\n\n\(drafted.joined(separator: "\n"))\n\nReview pending drafts with list_pending and approve or deny each one.",
                metadata: ["count": String(drafted.count), "totalScanned": String(events.count)]
            )
        } catch {
            return .failure("Could not scan calendar events: \(error.localizedDescription)")
        }
    }

    private func listPending() -> ToolOutput {
        let pending = store.pendingReplies
        guard !pending.isEmpty else {
            return .success("No pending calendar auto-replies. Run scan_events to draft replies for new events.", metadata: ["count": "0"])
        }
        var lines: [String] = ["Pending calendar auto-replies:"]
        for (index, reply) in pending.enumerated() {
            lines.append("\(index + 1). “\(reply.eventTitle)” at \(format(reply.eventStart))")
            lines.append("   Draft: \(reply.draftedReply)")
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: ["count": String(pending.count)]
        )
    }

    private func approveReply(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawID = arguments.optionalString("id"),
              let id = UUID(uuidString: rawID) else {
            return .failure("approve_reply needs a valid reply id.")
        }
        guard store.approveReply(id: id) != nil else {
            return .failure("Pending reply '\(rawID)' not found.")
        }
        return .success("Calendar auto-reply approved.", metadata: ["id": rawID])
    }

    private func denyReply(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawID = arguments.optionalString("id"),
              let id = UUID(uuidString: rawID) else {
            return .failure("deny_reply needs a valid reply id.")
        }
        guard store.denyReply(id: id) != nil else {
            return .failure("Pending reply '\(rawID)' not found.")
        }
        return .success("Calendar auto-reply denied.", metadata: ["id": rawID])
    }

    // MARK: - Helpers

    private func draftReply(for event: CalendarEventSummary) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        var parts: [String] = []
        parts.append("Thanks for the invite!")
        parts.append("I’ve noted “\(event.title)” on \(formatter.string(from: event.startDate)).")
        if let location = event.location, !location.isEmpty {
            parts.append("Location: \(location).")
        }
        if let notes = event.notes, !notes.isEmpty {
            parts.append("Notes: \(notes).")
        }
        parts.append("I’ll let you know if I can make it.")

        return parts.joined(separator: " ")
    }

    private func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
#endif