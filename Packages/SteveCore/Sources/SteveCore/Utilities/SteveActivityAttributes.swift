#if os(iOS)
import Foundation
import ActivityKit

/// Attributes for the Dynamic Island / Lock Screen Live Activity that shows Steve's live status.
public struct SteveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var status: SteveActivityStatus
        public var statusText: String
        public var amplitude: Double
        public var primaryColor: RGBAColor
        public var accentColor: RGBAColor
        /// Optional short detail such as the last reply preview or a timer.
        public var detail: String?

        public init(
            status: SteveActivityStatus,
            statusText: String,
            amplitude: Double = 0,
            primaryColor: RGBAColor = .pixelWhite,
            accentColor: RGBAColor = .stevePurple,
            detail: String? = nil
        ) {
            self.status = status
            self.statusText = statusText
            self.amplitude = amplitude
            self.primaryColor = primaryColor
            self.accentColor = accentColor
            self.detail = detail
        }
    }

    public var sessionID: String
    public var createdAt: Date

    public init(sessionID: String = UUID().uuidString, createdAt: Date = Date()) {
        self.sessionID = sessionID
        self.createdAt = createdAt
    }
}
#endif
