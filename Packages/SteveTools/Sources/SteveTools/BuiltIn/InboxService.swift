import Foundation
import SteveCore
#if os(macOS)
import SQLite3
#endif

/// Where a message came from.
public enum InboxChannel: String, Codable, Hashable, Sendable {
    case email
    case messages
}

/// One recent email or message, without attachments.
public struct InboxMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var channel: InboxChannel
    public var sender: String
    public var subject: String?
    public var preview: String
    public var date: Date?
    public var conversation: String?

    public init(
        id: String,
        channel: InboxChannel,
        sender: String,
        subject: String? = nil,
        preview: String,
        date: Date? = nil,
        conversation: String? = nil
    ) {
        self.id = id
        self.channel = channel
        self.sender = sender
        self.subject = subject
        self.preview = preview
        self.date = date
        self.conversation = conversation
    }
}

public protocol InboxProviding: Sendable {
    func recentMessages(channel: InboxChannel, limit: Int, query: String?) async throws -> [InboxMessage]
}

/// Returns an honest error on platforms that cannot read Mail or Messages.
public struct UnavailableInboxProvider: InboxProviding {
    public init() {}

    public func recentMessages(channel: InboxChannel, limit: Int, query: String?) async throws -> [InboxMessage] {
        throw ToolExecutionError.notAvailable("Reading email and messages is available only on a Mac.")
    }
}

/// Short, local summaries of messages. Nothing leaves the device.
public enum InboxSummarizer {
    /// Removes quoted replies, headers, and extra whitespace.
    public static func clean(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var kept: [String] = []
        var totalCharacters = 0
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(">") { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("on ") && lower.contains(" wrote:") { break }
            if lower.hasPrefix("-----original message") || lower.hasPrefix("from: ") || lower.hasPrefix("sent: ") { break }
            if trimmed == "-- " || trimmed == "--" { break }
            if trimmed.isEmpty { continue }
            kept.append(trimmed)
            totalCharacters += trimmed.count
            if totalCharacters > 1500 { break }
        }
        return kept
            .joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns the first sentences of a message, capped to a short spoken length.
    public static func firstSentences(_ text: String, maxSentences: Int = 2, maxCharacters: Int = 220) -> String {
        let cleaned = clean(text)
        guard !cleaned.isEmpty else { return "" }
        let characters = Array(cleaned)
        var result = ""
        var sentences = 0
        for (index, character) in characters.enumerated() {
            result.append(character)
            if character == "." || character == "!" || character == "?" || character == "؟" || character == "…" {
                let nextIndex = index + 1
                let boundary = nextIndex >= characters.count || characters[nextIndex].isWhitespace
                if boundary {
                    sentences += 1
                    if sentences >= maxSentences { break }
                }
            }
            if result.count >= maxCharacters { break }
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.count > maxCharacters {
            let prefix = String(result.prefix(maxCharacters))
            if let space = prefix.lastIndex(of: " ") {
                return String(prefix[..<space]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            }
            return prefix + "…"
        }
        let ended = result.hasSuffix(".") || result.hasSuffix("!") || result.hasSuffix("?") || result.hasSuffix("؟") || result.hasSuffix("…")
        if result.count < cleaned.count, !ended {
            result += "…"
        }
        return result
    }

    public static func senderDisplay(_ message: InboxMessage) -> String {
        let sender = message.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        if sender.isEmpty {
            let conversation = message.conversation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !conversation.isEmpty { return conversation }
            return message.channel == .email ? "Unknown sender" : "Unknown contact"
        }
        if let angle = sender.firstIndex(of: "<") {
            let name = sender[..<angle].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return sender
    }

    public static func summarize(_ message: InboxMessage, maxCharacters: Int = 180) -> String {
        let body = clean(message.preview)
        let source = body.isEmpty ? (message.subject ?? "") : body
        return firstSentences(source, maxSentences: 2, maxCharacters: maxCharacters)
    }

    /// One line for a message list: sender, subject (email), and summary.
    public static func line(for message: InboxMessage) -> String {
        let sender = senderDisplay(message)
        let summary = summarize(message)
        let subject = message.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if message.channel == .email, !subject.isEmpty {
            if summary.isEmpty || summary == subject {
                return "\(sender) — \(subject)"
            }
            return "\(sender) — \(subject): \(summary)"
        }
        if summary.isEmpty { return sender }
        return "\(sender): \(summary)"
    }
}

/// Suggests a short reply locally. The tool never sends it.
public enum ReplySuggester {
    public static func suggest(for message: InboxMessage) -> String {
        let subject = message.subject ?? ""
        let cleaned = InboxSummarizer.clean(message.preview)
        let combined = (subject + " " + cleaned).lowercased()
        if containsAny(combined, ["invoice", "receipt", "payment", "bill"]) {
            return "Thanks, I received it. I'll take care of it."
        }
        if containsAny(combined, ["meeting", "call", "zoom", "schedule", "calendar", "available", "availability", "meet "]) {
            return "Thanks for reaching out. That time works for me."
        }
        if containsAny(combined, ["urgent", "asap", "as soon as possible"]) {
            return "Thanks for the heads-up. I'm on it."
        }
        if containsAny(combined, ["congrat", "happy birthday", "well done"]) {
            return "Thank you so much!"
        }
        if containsAny(combined, ["thank"]) {
            return "You're welcome!"
        }
        if combined.contains("?") || combined.contains("؟") {
            return "Thanks for asking. Yes, that works for me."
        }
        return "Thanks for the message. I'll get back to you soon."
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }
}

#if os(macOS)
/// Reads recent Mail and Messages on a Mac. Mail uses Apple Events (Automation
/// permission); Messages reads `~/Library/Messages/chat.db` read-only (needs
/// Full Disk Access). It never sends messages or changes mailboxes.
public struct AppleScriptInboxProvider: InboxProviding {
    public init() {}

    public func recentMessages(channel: InboxChannel, limit: Int, query: String?) async throws -> [InboxMessage] {
        let clamped = min(max(limit, 1), 10)
        switch channel {
        case .email:
            return try await readMail(limit: clamped)
        case .messages:
            return try readMessages(limit: clamped)
        }
    }

    // MARK: - Mail

    private func readMail(limit: Int) async throws -> [InboxMessage] {
        let script = """
        with timeout of 20 seconds
            tell application "Mail"
                set sep to (ASCII character 31)
                set rowSep to (ASCII character 30)
                set output to ""
                set allMessages to messages of inbox
                set total to count of allMessages
                if total > \(limit) then set total to \(limit)
                repeat with i from 1 to total
                    set m to item i of allMessages
                    set msgID to ""
                    set msgSender to ""
                    set msgSubject to ""
                    set msgDate to ""
                    set msgBody to ""
                    try
                        set msgID to ((id of m) as text)
                    end try
                    try
                        set msgSender to ((sender of m) as text)
                    end try
                    try
                        set msgSubject to ((subject of m) as text)
                    end try
                    try
                        set msgDate to ((date received of m) as text)
                    end try
                    try
                        set msgBody to ((content of m) as text)
                    end try
                    set output to output & msgID & sep & msgSender & sep & msgSubject & sep & msgDate & sep & msgBody & rowSep
                end repeat
                return output
            end tell
        end timeout
        """
        let raw = try await Self.executeAppleScript(script)
        return Self.parseMailOutput(raw, limit: limit)
    }

    /// Parses the delimiter-separated text produced by the Mail AppleScript.
    static func parseMailOutput(_ raw: String, limit: Int) -> [InboxMessage] {
        var messages: [InboxMessage] = []
        for row in raw.components(separatedBy: "\u{1E}") {
            if row.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let fields = row.components(separatedBy: "\u{1F}")
            guard fields.count >= 5 else { continue }
            let id = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let sender = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let subject = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let date = Self.parseMailDate(fields[3])
            let body = fields[4]
            messages.append(InboxMessage(
                id: "mail-\(id.isEmpty ? UUID().uuidString : id)",
                channel: .email,
                sender: sender,
                subject: subject.isEmpty ? nil : subject,
                preview: body,
                date: date,
                conversation: nil
            ))
            if messages.count >= limit { break }
        }
        return messages
    }

    static func parseMailDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formats = [
            "EEEE, MMMM d, yyyy 'at' h:mm:ss a",
            "EEE, MMM d, yyyy 'at' h:mm a",
            "EEEE, d MMMM yyyy 'at' HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss Z",
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    @MainActor
    private static func executeAppleScript(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else {
            throw ToolExecutionError.executionFailed("I couldn't prepare the Mail request.")
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? 0
            let message = errorInfo["NSAppleScriptErrorMessage"] as? String ?? "Mail didn't answer."
            if code == -1743 || code == -1744 || code == -10004
                || message.localizedCaseInsensitiveContains("not authorized")
                || message.localizedCaseInsensitiveContains("not allowed") {
                throw ToolExecutionError.permissionDenied("Steve isn't allowed to read Mail. Turn on Automation for Steve in System Settings > Privacy & Security > Automation, then try again.")
            }
            if code == -1728 || code == -600 {
                throw ToolExecutionError.notAvailable("Mail isn't available. Open Mail once and make sure an account is set up.")
            }
            throw ToolExecutionError.executionFailed("Mail said: \(message)")
        }
        return descriptor.stringValue ?? ""
    }

    // MARK: - Messages

    private func readMessages(limit: Int) throws -> [InboxMessage] {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Messages/chat.db")
        guard FileManager.default.fileExists(atPath: path) else {
            throw ToolExecutionError.notAvailable("Messages has no local chat database on this Mac.")
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let database = handle else {
            if let handle { sqlite3_close(handle) }
            throw ToolExecutionError.permissionDenied("Steve can't open Messages. Turn on Full Disk Access for Steve in System Settings > Privacy & Security > Full Disk Access, then try again.")
        }
        defer { sqlite3_close(database) }

        let sql = """
        SELECT m.ROWID, COALESCE(m.text, ''), m.date, COALESCE(h.id, ''), COALESCE(c.display_name, c.chat_identifier, '')
        FROM message m
        LEFT JOIN handle h ON m.handle_id = h.ROWID
        LEFT JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
        LEFT JOIN chat c ON c.ROWID = cmj.chat_id
        WHERE m.is_from_me = 0 AND m.text IS NOT NULL AND m.text != ''
        GROUP BY m.ROWID
        ORDER BY m.date DESC
        LIMIT ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let prepared = statement else {
            let message = String(cString: sqlite3_errmsg(database))
            if message.localizedCaseInsensitiveContains("authorization denied")
                || message.localizedCaseInsensitiveContains("not authorized")
                || message.localizedCaseInsensitiveContains("unable to open") {
                throw ToolExecutionError.permissionDenied("Steve can't read Messages. Turn on Full Disk Access for Steve in System Settings > Privacy & Security > Full Disk Access, then try again.")
            }
            throw ToolExecutionError.executionFailed("I couldn't read Messages: \(message)")
        }
        defer { sqlite3_finalize(prepared) }
        sqlite3_bind_int(prepared, 1, Int32(limit))

        var results: [InboxMessage] = []
        while true {
            let step = sqlite3_step(prepared)
            if step == SQLITE_ROW {
                let rowID = sqlite3_column_int64(prepared, 0)
                let text = Self.columnText(prepared, 1)
                let dateValue = sqlite3_column_double(prepared, 2)
                let handleValue = Self.columnText(prepared, 3)
                let chatValue = Self.columnText(prepared, 4)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let sender = !chatValue.isEmpty ? chatValue : (!handleValue.isEmpty ? handleValue : "Messages")
                results.append(InboxMessage(
                    id: "msg-\(rowID)",
                    channel: .messages,
                    sender: sender,
                    subject: nil,
                    preview: text,
                    date: Self.appleDate(dateValue),
                    conversation: chatValue.isEmpty ? nil : chatValue
                ))
                if results.count >= limit { break }
            } else if step == SQLITE_DONE {
                break
            } else {
                let message = String(cString: sqlite3_errmsg(database))
                if message.localizedCaseInsensitiveContains("authorization denied")
                    || message.localizedCaseInsensitiveContains("not authorized") {
                    throw ToolExecutionError.permissionDenied("Steve can't read Messages. Turn on Full Disk Access for Steve in System Settings > Privacy & Security > Full Disk Access, then try again.")
                }
                throw ToolExecutionError.executionFailed("I couldn't read Messages: \(message)")
            }
        }
        return results
    }

    private static func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        let count = Int(sqlite3_column_bytes(statement, index))
        let buffer = UnsafeBufferPointer(start: pointer, count: count)
        return String(decoding: buffer, as: UTF8.self)
    }

    static func appleDate(_ raw: Double) -> Date? {
        guard raw > 0 else { return nil }
        let seconds = raw > 1_000_000_000_000 ? raw / 1_000_000_000 : raw
        return Date(timeIntervalSinceReferenceDate: seconds)
    }
}
#endif
