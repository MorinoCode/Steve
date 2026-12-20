import Foundation
import OSLog

/// Log categories used across Steve. Subsystem is always `com.steve.assistant`.
public enum SteveLogCategory: String, Hashable, Sendable {
    case core
    case ai
    case voice
    case tools
    case avatar
    case ui
    case persistence
    case extensions
}

public enum SteveLog {
    public static let subsystem = "com.steve.assistant"

    public static func logger(_ category: SteveLogCategory) -> Logger {
        Logger(subsystem: subsystem, category: category.rawValue)
    }
}
