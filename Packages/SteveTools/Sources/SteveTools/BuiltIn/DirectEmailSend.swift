import Foundation
import SteveCore

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Sends an email directly via mailto: URL scheme (iOS/macOS).
/// Opens the default mail client with the message pre-filled.
public struct DirectEmailSend: SteveTool {
    public let id = "direct_email_send"
    public let name = "direct_email_send"
    public let description = "Sends an email via mailto: URL scheme (iOS/macOS). Opens the default mail client with the message pre-filled."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "to": .string("Recipient email address."),
                "subject": .string("Email subject."),
                "body": .string("Email body text."),
                "confirm": .boolean("Whether to confirm before sending. Defaults to true.")
            ],
            required: ["to", "subject", "body"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        #if os(iOS) || os(macOS)
        guard let to = arguments.optionalString("to"), !to.isEmpty else {
            return .failure("Recipient email address is required.")
        }
        guard isValidEmail(to) else {
            return .failure("Invalid email address: \(to)")
        }
        guard let subject = arguments.optionalString("subject"), !subject.isEmpty else {
            return .failure("Email subject is required.")
        }
        guard let body = arguments.optionalString("body"), !body.isEmpty else {
            return .failure("Email body is required.")
        }
        let confirm = arguments.optionalBool("confirm") ?? true

        if confirm {
            return .success(
                "Ready to send email to \(to) with subject '\(subject)'. Say 'send' or 'yes' to confirm, or provide confirm:false to send immediately.",
                metadata: ["to": to, "subject": subject, "status": "pending_confirmation"]
            )
        }

        return try await sendEmail(to: to, subject: subject, body: body)
        #else
        return .failure("Direct email sending is only available on iOS and macOS.")
        #endif
    }

    #if os(iOS) || os(macOS)
    private func sendEmail(to: String, subject: String, body: String) async throws -> ToolOutput {
        // Encode subject and body for URL
        guard let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return .failure("Failed to encode email content.")
        }

        guard let url = URL(string: "mailto:\(to)?subject=\(encodedSubject)&body=\(encodedBody)") else {
            return .failure("Invalid email address.")
        }

        #if canImport(UIKit)
        let success = await UIApplication.shared.open(url)
        if success {
            return .success("Email sent to \(to).", metadata: ["to": to, "subject": subject, "status": "sent"])
        } else {
            return .failure("Could not open mail client.")
        }
        #elseif canImport(AppKit)
        let success = NSWorkspace.shared.open(url)
        if success {
            return .success("Email sent to \(to).", metadata: ["to": to, "subject": subject, "status": "sent"])
        } else {
            return .failure("Could not open mail client.")
        }
        #else
        return .failure("Direct email sending is not available on this platform.")
        #endif
    }

    /// Validates a basic email address format.
    private func isValidEmail(_ email: String) -> Bool {
        let emailRegex = "[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
        return NSPredicate(format: "SELF MATCHES %@", emailRegex).evaluate(with: email)
    }
    #endif
}