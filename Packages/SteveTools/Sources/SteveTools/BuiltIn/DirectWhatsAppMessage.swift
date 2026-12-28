import Foundation
import SteveCore

#if canImport(UIKit)
import UIKit
#endif

/// Sends a WhatsApp message via whatsapp:// URL scheme (iOS only).
/// Requires LSApplicationQueriesSchemes entry for 'whatsapp' in Info.plist.
public struct DirectWhatsAppMessage: SteveTool {
    public let id = "direct_whatsapp_message"
    public let name = "direct_whatsapp_message"
    public let description = "Sends a WhatsApp message via whatsapp:// URL scheme (iOS only). Use when the user asks Steve to send a WhatsApp message to a phone number."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "phone_number": .string("Phone number with country code, e.g. '+1234567890' or '+989123456789'."),
                "message": .string("Message text to send."),
                "confirm": .boolean("Whether to confirm before sending. Defaults to true.")
            ],
            required: ["phone_number", "message"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        #if os(iOS)
        guard let phoneNumber = arguments.optionalString("phone_number"), !phoneNumber.isEmpty else {
            return .failure("Phone number is required.")
        }
        guard let message = arguments.optionalString("message"), !message.isEmpty else {
            return .failure("Message text is required.")
        }
        let confirm = arguments.optionalBool("confirm") ?? true

        if confirm {
            return .success(
                "Ready to send WhatsApp message to \(phoneNumber). Say 'send' or 'yes' to confirm, or provide confirm:false to send immediately.",
                metadata: ["phone_number": phoneNumber, "status": "pending_confirmation"]
            )
        }

        return try await sendWhatsAppMessage(phoneNumber: phoneNumber, message: message)
        #else
        return .failure("WhatsApp messaging is only available on iOS.")
        #endif
    }

    #if os(iOS)
    private func sendWhatsAppMessage(phoneNumber: String, message: String) async throws -> ToolOutput {
        // Clean phone number: keep only digits and +
        let cleaned = phoneNumber.filter { $0.isNumber || $0 == "+" }
        guard !cleaned.isEmpty else {
            return .failure("Invalid phone number.")
        }

        // Validate that the cleaned number contains at least one digit
        guard cleaned.contains(where: { $0.isNumber }) else {
            return .failure("Invalid phone number: no digits found.")
        }

        // Encode message for URL
        guard let encodedMessage = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return .failure("Failed to encode message.")
        }

        guard let url = URL(string: "whatsapp://send?phone=\(cleaned)&text=\(encodedMessage)") else {
            return .failure("Invalid WhatsApp URL.")
        }

        #if canImport(UIKit)
        let success = await UIApplication.shared.open(url)
        if success {
            return .success("WhatsApp message sent to \(phoneNumber).", metadata: ["phone_number": cleaned, "status": "sent"])
        } else {
            return .failure("Could not open WhatsApp. Make sure WhatsApp is installed.")
        }
        #else
        return .failure("WhatsApp messaging is not available on this platform.")
        #endif
    }
    #endif
}