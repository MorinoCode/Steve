import Foundation
import SteveCore

#if canImport(UIKit)
import UIKit
#endif

/// Initiates a phone call via tel: URL scheme (iOS only).
/// Requires LSApplicationQueriesSchemes entry for 'tel' in Info.plist.
public struct DirectPhoneCall: SteveTool {
    public let id = "direct_phone_call"
    public let name = "direct_phone_call"
    public let description = "Initiates a phone call via tel: URL scheme (iOS only). Use when the user asks Steve to call a phone number."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "phone_number": .string("Phone number to call, e.g. '+1234567890' or '021-1234567'."),
                "confirm": .boolean("Whether to confirm before dialing. Defaults to true.")
            ],
            required: ["phone_number"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        #if os(iOS)
        guard let phoneNumber = arguments.optionalString("phone_number"), !phoneNumber.isEmpty else {
            return .failure("Phone number is required.")
        }
        let confirm = arguments.optionalBool("confirm") ?? true

        if confirm {
            return .success(
                "Ready to call \(phoneNumber). Say 'call' or 'yes' to confirm, or provide confirm:false to dial immediately.",
                metadata: ["phone_number": phoneNumber, "status": "pending_confirmation"]
            )
        }

        return try await dialPhoneNumber(phoneNumber: phoneNumber)
        #else
        return .failure("Direct phone call is only available on iOS.")
        #endif
    }

    #if os(iOS)
    private func dialPhoneNumber(phoneNumber: String) async throws -> ToolOutput {
        // Clean the phone number: keep only digits, +, spaces, -, (, )
        let cleaned = phoneNumber.filter { $0.isNumber || $0 == "+" || $0 == " " || $0 == "-" || $0 == "(" || $0 == ")" }
        guard !cleaned.isEmpty else {
            return .failure("Invalid phone number.")
        }

        // Validate that the cleaned number contains at least one digit
        guard cleaned.contains(where: { $0.isNumber }) else {
            return .failure("Invalid phone number: no digits found.")
        }

        guard let url = URL(string: "tel:\(cleaned)") else {
            return .failure("Invalid phone number format.")
        }

        // Use UIApplication.shared.open to dial
        #if canImport(UIKit)
        let success = await UIApplication.shared.open(url)
        if success {
            return .success("Calling \(phoneNumber)...", metadata: ["phone_number": cleaned, "status": "dialing"])
        } else {
            return .failure("Could not initiate phone call.")
        }
        #else
        return .failure("Phone call is not available on this platform.")
        #endif
    }
    #endif
}