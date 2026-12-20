import Foundation
import SteveCore

/// Sets, lists, and cancels timers and alarms. A fired timer or alarm posts
/// `.steveTimerFired`, which the app shows and speaks.
public struct TimerTool: SteveTool {
    public let id = "timer"
    public let name = "timer"
    public let description = "Set, list, and cancel timers and alarms for the user. Actions: set_timer (give duration like '5 minutes' or duration_seconds), set_alarm (give time like '7:30 am', '19:00', or an ISO date), list, cancel (optional kind timer or alarm, optional id). Use when the user asks to set a timer, set an alarm, see active timers or alarms, or cancel them."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["set_timer", "set_alarm", "list", "cancel"]
                ),
                "duration": .string("Timer duration, for example '5 minutes', '1 hour 30 minutes', or '45 seconds'."),
                "duration_seconds": .number("Timer duration in seconds. Use this instead of duration when you know the number of seconds."),
                "time": .string("Alarm time, for example '7:30 am', '19:00', or '2026-12-19 07:30'."),
                "label": .string("Optional short label for the timer or alarm."),
                "kind": .string("For cancel: timer, alarm, or omit to cancel all timers and alarms.", enumValues: ["timer", "alarm"]),
                "id": .string("For cancel: the id of one timer or alarm."),
            ],
            required: ["action"]
        )
    }

    private let center: TimerAlarmCenter

    public init(center: TimerAlarmCenter = .shared) {
        self.center = center
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "set_timer":
            return await setTimer(arguments)
        case "set_alarm":
            return await setAlarm(arguments)
        case "list":
            return await listItems()
        case "cancel":
            return await cancel(arguments)
        default:
            return .failure("Unknown timer action '\(action)'. Use set_timer, set_alarm, list, or cancel.")
        }
    }

    private func setTimer(_ arguments: [String: SendableValue]) async -> ToolOutput {
        var seconds: TimeInterval?
        if let raw = arguments.optionalString("duration") {
            guard let parsed = TimerDurationParser.parse(raw) else {
                return .failure("I couldn't understand the duration '\(raw)'. Use something like '5 minutes' or '1 hour 30 minutes'.")
            }
            seconds = parsed
        }
        if let numeric = arguments.optionalDouble("duration_seconds") {
            seconds = numeric
        } else if let raw = arguments.optionalString("duration_seconds"), let numeric = Double(raw) {
            seconds = numeric
        }
        guard let seconds else {
            return .failure("Tell me how long the timer should run, for example '5 minutes'.")
        }
        guard seconds >= 1 else {
            return .failure("Timer duration must be at least 1 second.")
        }
        guard seconds <= 604_800 else {
            return .failure("Timers can be at most 7 days long.")
        }
        let item = await center.setTimer(seconds: seconds, label: arguments.optionalString("label"))
        let total = Int(seconds.rounded())
        return .success("Timer set for \(TimerDurationParser.format(total)).", metadata: [
            "id": item.id,
            "kind": item.kind.rawValue,
            "seconds": String(total),
            "fireDate": ISO8601DateFormatter().string(from: item.fireDate),
        ])
    }

    private func setAlarm(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let raw = arguments.optionalString("time") ?? arguments.optionalString("at") else {
            return .failure("Tell me when the alarm should ring, for example '7:30 am'.")
        }
        guard let parsed = TimerClockParser.parse(raw) else {
            return .failure("I couldn't understand the time '\(raw)'. Use something like '7:30 am' or '19:00'.")
        }
        let current = Date()
        guard parsed >= current.addingTimeInterval(-60) else {
            return .failure("That alarm time is in the past.")
        }
        let fireDate = max(parsed, current.addingTimeInterval(1))
        let item = await center.setAlarm(at: fireDate, label: arguments.optionalString("label"))
        return .success("Alarm set for \(TimerClockFormatter.time(fireDate)).", metadata: [
            "id": item.id,
            "kind": item.kind.rawValue,
            "fireDate": ISO8601DateFormatter().string(from: item.fireDate),
        ])
    }

    private func listItems() async -> ToolOutput {
        let items = await center.list()
        guard !items.isEmpty else {
            return .success("No active timers or alarms.", metadata: ["count": "0", "items": ""])
        }
        let current = Date()
        var plainLines: [String] = []
        var contentLines: [String] = []
        for item in items {
            let detail: String
            switch item.kind {
            case .timer:
                let remaining = max(1, Int(item.fireDate.timeIntervalSince(current).rounded(.up)))
                detail = "\(TimerDurationParser.format(remaining)) left"
            case .alarm:
                detail = TimerClockFormatter.time(item.fireDate)
            }
            plainLines.append(detail)
            contentLines.append("• \(item.kind == .timer ? "Timer" : "Alarm") — \(detail)")
        }
        return .success(
            "Active timers and alarms:\n" + contentLines.joined(separator: "\n"),
            metadata: [
                "count": String(items.count),
                "items": plainLines.joined(separator: "\n"),
            ]
        )
    }

    private func cancel(_ arguments: [String: SendableValue]) async -> ToolOutput {
        var kind: SteveTimerKind?
        if let rawKind = arguments.optionalString("kind")?.lowercased() {
            switch rawKind {
            case "timer", "timers":
                kind = .timer
            case "alarm", "alarms":
                kind = .alarm
            case "all":
                kind = nil
            default:
                return .failure("Unknown kind '\(rawKind)'. Use timer or alarm.")
            }
        }
        let removed = await center.cancel(id: arguments.optionalString("id"), kind: kind)
        guard !removed.isEmpty else {
            return .success("There is no active timer or alarm to cancel.", metadata: ["count": "0"])
        }
        let allTimers = removed.allSatisfy { $0.kind == .timer }
        let allAlarms = removed.allSatisfy { $0.kind == .alarm }
        let noun: String
        if allTimers {
            noun = removed.count == 1 ? "timer" : "timers"
        } else if allAlarms {
            noun = removed.count == 1 ? "alarm" : "alarms"
        } else {
            noun = "timers and alarms"
        }
        return .success("Canceled \(removed.count) \(noun).", metadata: ["count": String(removed.count)])
    }
}
