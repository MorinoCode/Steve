import Foundation
import SteveCore

/// Local, deterministic rules for when a model-requested tool call must be
/// approved by the user first. The model cannot grant itself approval.
///
/// Steve asks before actions that create or change something:
/// - creating a calendar event or reminder
/// - opening a message or email draft
/// - opening a raw link from a model request
///
/// Read-only tools (weather, transit, web search, calendar lists) and opening
/// a known app name do not ask.
public struct ToolApprovalPolicy: Sendable, Equatable {
    public var asksBeforeActions: Bool
    /// Optional time-limited session that lets `computer_use` changing actions
    /// run without a separate prompt for every step. Other tools still ask.
    public var computerUseSession: ComputerUseSession?
    /// Optional last-known screen context used to make computer-use approval
    /// prompts clearer. It is read-only and never captures the screen itself.
    public var computerUseJournal: ComputerUseJournal?

    public init(
        asksBeforeActions: Bool = true,
        computerUseSession: ComputerUseSession? = nil,
        computerUseJournal: ComputerUseJournal? = .shared
    ) {
        self.asksBeforeActions = asksBeforeActions
        self.computerUseSession = computerUseSession
        self.computerUseJournal = computerUseJournal
    }

    public static let standard = ToolApprovalPolicy(asksBeforeActions: true)
    public static let disabled = ToolApprovalPolicy(asksBeforeActions: false)

    public static func == (lhs: ToolApprovalPolicy, rhs: ToolApprovalPolicy) -> Bool {
        lhs.asksBeforeActions == rhs.asksBeforeActions
            && lhs.computerUseSession === rhs.computerUseSession
            && lhs.computerUseJournal === rhs.computerUseJournal
    }

    /// Returns the approval request for a call, or `nil` when the call can run directly.
    public func approvalRequest(for call: ToolCall) -> ToolApprovalRequest? {
        guard asksBeforeActions else { return nil }
        let arguments = call.arguments
        switch call.name.lowercased() {
        case "calendar":
            return calendarRequest(call: call, arguments: arguments)
        case "compose_message", "messaging":
            return messageRequest(call: call, arguments: arguments)
        case "open_app", "app_launcher":
            return linkRequest(call: call, arguments: arguments)
        case "computer_use":
            return computerUseRequest(call: call, arguments: arguments)
        default:
            return nil
        }
    }

    // MARK: - Mac computer use

    /// Read-only actions (`read_screen`, `check_permissions`, `wait`,
    /// `describe_screen`, `history`) run without approval. Clicking, typing,
    /// key presses, and scrolling ask first unless a computer-use session is
    /// active. The session is scoped only to this tool.
    private func computerUseRequest(call: ToolCall, arguments: [String: SendableValue]) -> ToolApprovalRequest? {
        let action = arguments.optionalString("action")?.lowercased() ?? ""
        let changingActions: Set<String> = ["click", "double_click", "type", "key", "scroll"]
        if changingActions.contains(action), computerUseSession?.isActive() == true {
            return nil
        }
        switch action {
        case "click", "double_click":
            let x = arguments.optionalInt("x") ?? Int(arguments.optionalDouble("x") ?? 0)
            let y = arguments.optionalInt("y") ?? Int(arguments.optionalDouble("y") ?? 0)
            var details: [ToolApprovalRequest.Field] = [
                .init(label: "Position", value: "x=\(x), y=\(y)"),
                .init(label: "Target", value: "The app in front on your Mac"),
            ]
            appendScreenContext(to: &details, x: x, y: y)
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: action == "double_click" ? "Double-click on screen" : "Click on screen",
                details: details,
                confirmLabel: action == "double_click" ? "Allow Double-click" : "Allow Click"
            )
        case "type":
            let text = arguments.optionalString("text") ?? ""
            var details: [ToolApprovalRequest.Field] = [
                .init(label: "Text", value: text.count > 300 ? String(text.prefix(300)) + "…" : text),
                .init(label: "Target", value: "The focused field in the front app"),
            ]
            appendScreenContext(to: &details, x: nil, y: nil)
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: "Type text on your Mac",
                details: details,
                confirmLabel: "Allow Typing"
            )
        case "key":
            var details: [ToolApprovalRequest.Field] = [
                .init(label: "Key", value: arguments.optionalString("key") ?? "(missing)"),
            ]
            appendScreenContext(to: &details, x: nil, y: nil)
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: "Press a key on your Mac",
                details: details,
                confirmLabel: "Allow Key Press"
            )
        case "scroll":
            let amount = Int(arguments.optionalDouble("amount") ?? 400)
            var details: [ToolApprovalRequest.Field] = [
                .init(label: "Amount", value: amount >= 0 ? "\(amount) px up" : "\(-amount) px down"),
            ]
            let x = arguments.optionalDouble("x").map { Int($0.rounded()) }
            let y = arguments.optionalDouble("y").map { Int($0.rounded()) }
            appendScreenContext(to: &details, x: x, y: y)
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: "Scroll on your Mac",
                details: details,
                confirmLabel: "Allow Scroll"
            )
        default:
            return nil
        }
    }

    /// Adds the last known front app and nearest OCR line to an approval prompt
    /// when the journal has a screen snapshot. Labels stay unique.
    private func appendScreenContext(
        to details: inout [ToolApprovalRequest.Field],
        x: Int?,
        y: Int?
    ) {
        guard let journal = computerUseJournal else { return }
        if let snapshot = journal.lastScreenSnapshot(),
           let app = snapshot.frontmostApp?.trimmingCharacters(in: .whitespacesAndNewlines),
           !app.isEmpty,
           app.lowercased() != "unknown",
           !details.contains(where: { $0.label == "Active app" }) {
            details.append(.init(label: "Active app", value: app))
        }
        if let x, let y,
           let line = journal.nearestLine(toX: x, y: y, maxDistance: 160),
           !details.contains(where: { $0.label == "Screen target" }) {
            let text = line.text.count > 90 ? String(line.text.prefix(90)) + "…" : line.text
            details.append(.init(
                label: "Screen target",
                value: "\"\(text)\" at x=\(line.centerX), y=\(line.centerY)"
            ))
        }
    }

    // MARK: - Calendar

    private func calendarRequest(call: ToolCall, arguments: [String: SendableValue]) -> ToolApprovalRequest? {
        let action = arguments.optionalString("action")?.lowercased() ?? ""
        switch action {
        case "create_event":
            var details = [ToolApprovalRequest.Field]()
            details.append(.init(label: "Title", value: arguments.optionalString("title") ?? "Untitled event"))
            if let start = arguments.optionalString("start") {
                details.append(.init(label: "Starts", value: start))
            }
            if let end = arguments.optionalString("end") {
                details.append(.init(label: "Ends", value: end))
            }
            if let location = arguments.optionalString("location") {
                details.append(.init(label: "Location", value: location))
            }
            if let notes = arguments.optionalString("notes") {
                details.append(.init(label: "Notes", value: notes))
            }
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: "Create calendar event",
                details: details,
                confirmLabel: "Create Event"
            )
        case "create_reminder":
            var details = [ToolApprovalRequest.Field]()
            details.append(.init(label: "Title", value: arguments.optionalString("title") ?? "Untitled reminder"))
            if let due = arguments.optionalString("start") ?? arguments.optionalString("end") {
                details.append(.init(label: "Due", value: due))
            }
            if let notes = arguments.optionalString("notes") {
                details.append(.init(label: "Notes", value: notes))
            }
            return ToolApprovalRequest(
                id: call.id,
                toolName: call.name,
                title: "Create reminder",
                details: details,
                confirmLabel: "Create Reminder"
            )
        default:
            return nil
        }
    }

    // MARK: - Messaging

    private func messageRequest(call: ToolCall, arguments: [String: SendableValue]) -> ToolApprovalRequest? {
        let channel = arguments.optionalString("channel")?.lowercased() ?? ""
        let isEmail = channel == "email" || channel == "mail"
        var details = [ToolApprovalRequest.Field]()
        details.append(.init(label: "To", value: arguments.optionalString("to") ?? "No recipient"))
        if isEmail, let subject = arguments.optionalString("subject") {
            details.append(.init(label: "Subject", value: subject))
        }
        details.append(.init(label: "Message", value: arguments.optionalString("body") ?? "(empty)"))
        return ToolApprovalRequest(
            id: call.id,
            toolName: call.name,
            title: isEmail ? "Open email draft" : "Open message draft",
            details: details,
            confirmLabel: "Open Draft"
        )
    }

    // MARK: - Links

    private func linkRequest(call: ToolCall, arguments: [String: SendableValue]) -> ToolApprovalRequest? {
        guard let target = arguments.optionalString("app"), Self.isLinkTarget(target) else { return nil }
        return ToolApprovalRequest(
            id: call.id,
            toolName: call.name,
            title: "Open link",
            details: [.init(label: "Link", value: target)],
            confirmLabel: "Open Link"
        )
    }

    /// True for URLs with a scheme and for plain domains like `example.com` that
    /// the app launcher turns into https links. App names and bundle IDs are false.
    static func isLinkTarget(_ target: String) -> Bool {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("://")
            || lower.hasPrefix("mailto:")
            || lower.hasPrefix("sms:")
            || lower.hasPrefix("tel:")
            || lower.hasPrefix("facetime:")
            || lower.hasPrefix("maps:") {
            return true
        }
        guard !trimmed.contains(where: \.isWhitespace) else { return false }
        if lower.hasPrefix("com.") || lower.hasPrefix("org.") || lower.hasPrefix("net.") {
            return false
        }
        let hostPart = lower.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? lower
        let host = hostPart.split(separator: ":").first.map(String.init) ?? hostPart
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
              }),
              let tld = labels.last,
              tld.count >= 2,
              tld.allSatisfy(\.isLetter) else {
            return false
        }
        return true
    }
}
