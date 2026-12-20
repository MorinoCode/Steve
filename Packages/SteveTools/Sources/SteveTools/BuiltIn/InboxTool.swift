import Foundation
import SteveCore

/// Reads recent email or messages on a Mac, summarizes them, and suggests a
/// reply without sending anything.
public struct InboxTool: SteveTool {
    public let id = "inbox"
    public let name = "inbox"
    public let description = "Read and summarize the user's recent email or messages on this Mac, and suggest a short reply without sending it. Actions: summarize_email, summarize_messages, suggest_reply (channel: email or messages; optional query to filter by sender, subject, or text; optional limit). Use when the user asks to check, read, or summarize email or messages, or asks what to reply."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["summarize_email", "summarize_messages", "suggest_reply"]
                ),
                "channel": .string("For suggest_reply: email or messages.", enumValues: ["email", "messages"]),
                "query": .string("Optional words to match in the sender, subject, or message text."),
                "limit": .integer("How many recent messages to read (1 to 8). Defaults to 5."),
            ],
            required: ["action"]
        )
    }

    private let provider: any InboxProviding

    public init(provider: (any InboxProviding)? = nil) {
        if let provider {
            self.provider = provider
        } else {
            #if os(macOS)
            self.provider = AppleScriptInboxProvider()
            #else
            self.provider = UnavailableInboxProvider()
            #endif
        }
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "summarize_email":
            return await summarize(channel: .email, arguments: arguments)
        case "summarize_messages":
            return await summarize(channel: .messages, arguments: arguments)
        case "suggest_reply":
            return await suggestReply(arguments: arguments)
        default:
            return .failure("Unknown inbox action '\(action)'. Use summarize_email, summarize_messages, or suggest_reply.")
        }
    }

    // MARK: - Summaries

    private func summarize(channel: InboxChannel, arguments: [String: SendableValue]) async -> ToolOutput {
        let noun = channel == .email ? "emails" : "messages"
        let limit = Self.limit(from: arguments)
        let query = arguments.optionalString("query")?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var messages = try await provider.recentMessages(channel: channel, limit: limit, query: query)
            messages = Self.filter(messages, query: query)
            messages = Array(messages.prefix(limit))
            guard !messages.isEmpty else {
                let empty: String
                if let query, !query.isEmpty {
                    empty = "I didn't find any recent \(noun) matching '\(query)'."
                } else {
                    empty = "No recent \(noun) found."
                }
                return .success(empty, metadata: ["channel": channel.rawValue, "count": "0", "items": ""])
            }
            let lines = messages.map { InboxSummarizer.line(for: $0) }
            let heading = channel == .email ? "Recent emails (\(messages.count)):" : "Recent messages (\(messages.count)):"
            let content = heading + "\n" + lines.map { "• \($0)" }.joined(separator: "\n")
            return .success(content, metadata: [
                "channel": channel.rawValue,
                "count": String(messages.count),
                "items": lines.joined(separator: "\n"),
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't read your \(noun): \(error.localizedDescription)")
        }
    }

    // MARK: - Suggested replies

    private func suggestReply(arguments: [String: SendableValue]) async -> ToolOutput {
        guard let rawChannel = arguments.optionalString("channel")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawChannel.isEmpty else {
            return .failure("Tell me whether to reply to email or messages.")
        }
        let channel: InboxChannel
        switch rawChannel {
        case "email", "emails", "mail", "inbox":
            channel = .email
        case "messages", "message", "text", "texts", "imessage", "sms":
            channel = .messages
        default:
            return .failure("Unsupported inbox channel '\(rawChannel)'. Use email or messages.")
        }
        let query = arguments.optionalString("query")?.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var messages = try await provider.recentMessages(channel: channel, limit: 5, query: query)
            messages = Self.filter(messages, query: query)
            guard let message = messages.first else {
                let empty = channel == .email
                    ? "I didn't find a recent email to reply to."
                    : "I didn't find a recent message to reply to."
                return .success(empty, metadata: ["channel": channel.rawValue, "reply": "", "items": ""])
            }
            let sender = InboxSummarizer.senderDisplay(message)
            let summary = InboxSummarizer.summarize(message)
            let reply = ReplySuggester.suggest(for: message)
            let noun = channel == .email ? "email" : "message"
            var subjectPart = ""
            if channel == .email, let subject = message.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
                subjectPart = " — \"\(subject)\""
            }
            let content = "Latest \(noun) from \(sender)\(subjectPart): \(summary)\nSuggested reply: \(reply)"
            return .success(content, metadata: [
                "channel": channel.rawValue,
                "sender": sender,
                "subject": message.subject ?? "",
                "summary": summary,
                "reply": reply,
                "items": "\(sender): \(summary)",
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't read your \(channel == .email ? "emails" : "messages"): \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    private static func limit(from arguments: [String: SendableValue]) -> Int {
        let requested: Int
        if let value = arguments.optionalInt("limit") {
            requested = value
        } else if let value = arguments.optionalDouble("limit") {
            requested = Int(value)
        } else {
            requested = 5
        }
        return min(max(requested, 1), 8)
    }

    private static func filter(_ messages: [InboxMessage], query: String?) -> [InboxMessage] {
        guard let query, !query.isEmpty else { return messages }
        let needle = query.lowercased()
        return messages.filter { message in
            message.sender.lowercased().contains(needle)
                || (message.subject ?? "").lowercased().contains(needle)
                || message.preview.lowercased().contains(needle)
                || (message.conversation ?? "").lowercased().contains(needle)
        }
    }
}
