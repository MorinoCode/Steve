import Foundation
import SwiftData

/// Local-only usage analytics computed from saved conversations. Nothing leaves
/// the device.
public struct UsageStats: Sendable, Hashable {
    public var totalConversations: Int
    public var totalMessages: Int
    public var conversationsLast7Days: Int
    public var averageMessagesPerConversation: Double
    public var languageSplit: [String: Int]   // e.g. ["english": 42, "persian": 17]
    public var topTools: [String: Int]        // e.g. ["web_search": 5, "timer": 3]
    public var lastActivity: Date?

    public init(
        totalConversations: Int = 0,
        totalMessages: Int = 0,
        conversationsLast7Days: Int = 0,
        averageMessagesPerConversation: Double = 0,
        languageSplit: [String: Int] = [:],
        topTools: [String: Int] = [:],
        lastActivity: Date? = nil
    ) {
        self.totalConversations = totalConversations
        self.totalMessages = totalMessages
        self.conversationsLast7Days = conversationsLast7Days
        self.averageMessagesPerConversation = averageMessagesPerConversation
        self.languageSplit = languageSplit
        self.topTools = topTools
        self.lastActivity = lastActivity
    }
}

/// Computes local-only usage statistics from SwiftData conversation sessions.
public final class UsageStatsStore: @unchecked Sendable {
    public static let shared = UsageStatsStore()

    private let modelContainer: ModelContainer?

    public init(modelContainer: ModelContainer? = nil) {
        self.modelContainer = modelContainer
    }

    /// Computes usage stats from all saved conversations.
    public func computeStats() -> UsageStats {
        guard let context = modelContainer?.mainContext else {
            return UsageStats()
        }
        let descriptor = FetchDescriptor<ConversationSession>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let sessions = (try? context.fetch(descriptor)) ?? []

        var totalMessages = 0
        var languageCounts: [String: Int] = [:]
        var toolCounts: [String: Int] = [:]
        var lastActivity: Date? = nil
        var conversationsLast7Days = 0
        let sevenDaysAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()

        for session in sessions {
            let messages = session.loadMessages()
            totalMessages += messages.count

            if session.updatedAt > sevenDaysAgo {
                conversationsLast7Days += 1
            }
            if lastActivity == nil || session.updatedAt > lastActivity! {
                lastActivity = session.updatedAt
            }

            for message in messages {
                // Detect language from message content.
                let lang = LanguageDetector.detect(message.content)
                languageCounts[lang.rawValue, default: 0] += 1

                // Count tool calls.
                for toolCall in message.toolCalls {
                    toolCounts[toolCall.name, default: 0] += 1
                }
            }
        }

        let avg = totalConversations > 0 ? Double(totalMessages) / Double(totalConversations) : 0

        return UsageStats(
            totalConversations: sessions.count,
            totalMessages: totalMessages,
            conversationsLast7Days: conversationsLast7Days,
            averageMessagesPerConversation: avg,
            languageSplit: languageCounts,
            topTools: toolCounts,
            lastActivity: lastActivity
        )
    }
}
