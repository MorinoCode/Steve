import Foundation
import SteveCore

/// Prepares email and text message drafts in the system compose UI.
/// It never sends messages by itself.
public struct MessagingTool: SteveTool {
    public let id = "messaging"
    public let name = "compose_message"
    public let description = "Prepare an email or text message draft for the user to review and send. It never sends messages; it opens a native compose window."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "channel": .string("Message channel.", enumValues: ["email", "sms"]),
                "to": .string("Recipient email address or phone number. Optional for a blank draft."),
                "subject": .string("Email subject (email only)."),
                "body": .string("Message body text."),
            ],
            required: ["channel"]
        )
    }

    private let executor: any ActionExecutor

    public init(executor: (any ActionExecutor)? = nil) {
        self.executor = executor ?? URLSchemeActionExecutor()
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let channelRaw = try arguments.requiredString("channel").lowercased()
        let recipients = (arguments.optionalString("to") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let subject = arguments.optionalString("subject") ?? ""
        let body = arguments.optionalString("body") ?? ""

        let result: ActionResult
        switch channelRaw {
        case "email", "mail":
            result = await executor.composeEmail(to: recipients, subject: subject, body: body)
        case "sms", "text", "imessage", "message":
            result = await executor.composeMessage(to: recipients, body: body)
        default:
            return .failure("Unsupported messaging channel '\(channelRaw)'. Use 'email' or 'sms'.")
        }

        return result.success
            ? .success(result.message, metadata: ["channel": channelRaw])
            : .failure(result.message)
    }
}
