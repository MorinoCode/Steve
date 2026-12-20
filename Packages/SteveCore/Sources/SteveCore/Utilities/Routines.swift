import Foundation

/// One step of a routine. `command` is the natural-language direct command that
/// runs the step, while `toolName` and `arguments` can hold a resolved tool call
/// when a routine was saved from deterministic parsing.
public struct RoutineStep: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var label: String
    public var command: String
    public var toolName: String?
    public var arguments: [String: SendableValue]?

    public init(
        id: UUID = UUID(),
        label: String? = nil,
        command: String,
        toolName: String? = nil,
        arguments: [String: SendableValue]? = nil
    ) {
        self.id = id
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        self.command = trimmedCommand
        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = trimmedLabel.isEmpty ? String(trimmedCommand.prefix(60)) : trimmedLabel
        self.toolName = toolName
        self.arguments = arguments
    }
}

/// A named sequence of commands that can run one after another with the normal
/// approval and cancellation rules.
public struct Routine: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var steps: [RoutineStep]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        steps: [RoutineStep],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.steps = steps
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public extension Notification.Name {
    /// Posted when routines change in `RoutineStore`.
    static let steveRoutineStoreChanged = Notification.Name("com.steve.assistant.routineStoreChanged")
}

/// Stores user-defined routines on this device. Thread-safe and injectable for
/// tests (`inMemory`, an isolated suite, or a custom storage key).
public final class RoutineStore: @unchecked Sendable {
    public static let shared = RoutineStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String
    private let maxRoutines: Int
    private var memoryRoutines: [Routine] = []

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        storageKey: String = "steve.routines.v1",
        maxRoutines: Int = 50
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
        self.maxRoutines = max(1, maxRoutines)
    }

    /// All routines, newest change first.
    public func loadRoutines() -> [Routine] {
        lock.lock()
        defer { lock.unlock() }
        return readLocked().sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.createdAt > rhs.createdAt
        }
    }

    public func routine(id: UUID) -> Routine? {
        lock.lock()
        defer { lock.unlock() }
        return readLocked().first { $0.id == id }
    }

    /// Case-insensitive lookup by name. Returns the most recently updated match.
    public func routine(named rawName: String) -> Routine? {
        let needle = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return readLocked()
            .filter { $0.name.caseInsensitiveCompare(needle) == .orderedSame }
            .sorted { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.createdAt > rhs.createdAt
            }
            .first
    }

    /// Inserts or replaces a routine by id. Empty names and routines without a
    /// non-empty step are rejected. Returns the stored routine, or `nil`.
    @discardableResult
    public func save(_ routine: Routine, notify: Bool = true) -> Routine? {
        let name = routine.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let steps = routine.steps.compactMap { step -> RoutineStep? in
            let command = step.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { return nil }
            let label = step.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return RoutineStep(
                id: step.id,
                label: label.isEmpty ? String(command.prefix(60)) : label,
                command: command,
                toolName: step.toolName,
                arguments: step.arguments
            )
        }
        guard !steps.isEmpty else { return nil }
        let sanitized = Routine(
            id: routine.id,
            name: name,
            steps: steps,
            createdAt: routine.createdAt,
            updatedAt: routine.updatedAt
        )

        lock.lock()
        var routines = readLocked()
        if let index = routines.firstIndex(where: { $0.id == sanitized.id }) {
            routines[index] = sanitized
        } else {
            routines.append(sanitized)
        }
        routines.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.createdAt > rhs.createdAt
        }
        if routines.count > maxRoutines {
            routines = Array(routines.prefix(maxRoutines))
        }
        let stored = routines.contains { $0.id == sanitized.id }
        writeLocked(routines)
        lock.unlock()

        if notify {
            NotificationCenter.default.post(name: .steveRoutineStoreChanged, object: nil)
        }
        return stored ? sanitized : nil
    }

    /// Creates a new routine with the current timestamp.
    @discardableResult
    public func create(
        name: String,
        steps: [RoutineStep],
        now: Date = Date(),
        notify: Bool = true
    ) -> Routine? {
        let routine = Routine(
            name: name,
            steps: steps,
            createdAt: now,
            updatedAt: now
        )
        return save(routine, notify: notify)
    }

    /// Replaces the name and steps of an existing routine, preserving its id
    /// and creation date.
    @discardableResult
    public func update(
        id: UUID,
        name: String,
        steps: [RoutineStep],
        now: Date = Date(),
        notify: Bool = true
    ) -> Routine? {
        lock.lock()
        let existing = readLocked().first { $0.id == id }
        lock.unlock()
        guard let existing else { return nil }
        let updated = Routine(
            id: existing.id,
            name: name,
            steps: steps,
            createdAt: existing.createdAt,
            updatedAt: now
        )
        return save(updated, notify: notify)
    }

    @discardableResult
    public func delete(id: UUID, notify: Bool = true) -> Routine? {
        lock.lock()
        var routines = readLocked()
        guard let index = routines.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let removed = routines.remove(at: index)
        writeLocked(routines)
        lock.unlock()
        if notify {
            NotificationCenter.default.post(name: .steveRoutineStoreChanged, object: nil)
        }
        return removed
    }

    /// Deletes the most recently updated routine with this name (case-insensitive).
    @discardableResult
    public func delete(named rawName: String, notify: Bool = true) -> Routine? {
        guard let match = routine(named: rawName) else { return nil }
        return delete(id: match.id, notify: notify)
    }

    @discardableResult
    public func clear(notify: Bool = true) -> Int {
        lock.lock()
        let routines = readLocked()
        guard !routines.isEmpty else {
            lock.unlock()
            return 0
        }
        writeLocked([])
        lock.unlock()
        if notify {
            NotificationCenter.default.post(name: .steveRoutineStoreChanged, object: nil)
        }
        return routines.count
    }

    // MARK: - Private storage

    private func readLocked() -> [Routine] {
        guard let defaults else { return memoryRoutines }
        guard let data = defaults.data(forKey: storageKey),
              let routines = try? JSONDecoder().decode([Routine].self, from: data) else {
            return []
        }
        return routines
    }

    private func writeLocked(_ routines: [Routine]) {
        guard let defaults else {
            memoryRoutines = routines
            return
        }
        if let data = try? JSONEncoder().encode(routines) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

/// Splits a spoken or typed routine definition into individual command strings.
///
/// Separators include commas, semicolons, `then`, `and then`, `و بعد`, `بعد`,
/// `سپس`, and common Finglish equivalents. Separators inside quotes, dates,
/// times, and grouped numbers are kept as part of the command.
public enum RoutineSplitter {
    /// Splits a definition into trimmed, non-empty commands, keeping at most
    /// `maxSteps` steps.
    public static func split(_ definition: String, maxSteps: Int = 10) -> [String] {
        guard maxSteps > 0 else { return [] }
        let trimmed = definition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let (protectedText, segments) = protectSensitiveSpans(in: trimmed)
        let separatorPattern = #"\s*(?:[;,،؛]|(?<![\p{L}\p{N}])(?:and\s+then|after\s+that|then|va\s+bad|bad\s+az\s+oon|sepas|bad)(?![\p{L}\p{N}])|و\s+بعد|(?<![\p{L}\p{N}])بعد(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])سپس(?![\p{L}\p{N}]))\s*"#

        guard let regex = try? NSRegularExpression(pattern: separatorPattern, options: [.caseInsensitive]) else {
            return Array([restore(protectedText, segments: segments)].prefix(maxSteps))
        }

        let nsRange = NSRange(protectedText.startIndex..<protectedText.endIndex, in: protectedText)
        let matches = regex.matches(in: protectedText, options: [], range: nsRange)
        var pieces: [String] = []
        var cursor = protectedText.startIndex
        for match in matches {
            guard let range = Range(match.range, in: protectedText) else { continue }
            if cursor < range.lowerBound {
                pieces.append(String(protectedText[cursor..<range.lowerBound]))
            }
            cursor = range.upperBound
        }
        if cursor < protectedText.endIndex {
            pieces.append(String(protectedText[cursor...]))
        }

        var steps: [String] = []
        for piece in pieces {
            let restored = restore(piece, segments: segments)
            if let cleaned = cleanStep(restored), !cleaned.isEmpty {
                steps.append(cleaned)
            }
            if steps.count >= maxSteps { break }
        }
        return steps
    }

    // MARK: - Protected spans

    private struct ProtectedSpan {
        let range: NSRange
        let original: String
    }

    private static let protectedPatterns: [String] = [
        // Quoted strings: double, single, Persian guillemets, curly quotes.
        #"\"[^\"]*\"|'[^']*'|«[^»]*»|“[^”]*”"#,
        // English month + day + optional comma and year, for example "January 5, 2026".
        #"\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+\d{1,2}(?:st|nd|rd|th)?(?:\s*,\s*\d{2,4})?"#,
        // ISO-like and numeric dates.
        #"\b\d{4}[-/]\d{1,2}[-/]\d{1,2}\b"#,
        #"\b\d{1,2}[/-]\d{1,2}(?:[/-]\d{2,4})?\b"#,
        // Clock times such as 7:30, 19:45:10, 7:30 pm.
        #"\b\d{1,2}:\d{2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?\b"#,
        // Grouped numbers such as 1,000 or ۱۲,۵۰۰.
        #"\b[0-9۰۱۲۳۴۵۶۷۸۹]{1,3}(?:,[0-9۰۱۲۳۴۵۶۷۸۹]{3})+\b"#,
    ]

    private static func protectSensitiveSpans(in text: String) -> (String, [String]) {
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var ranges: [NSRange] = []
        for pattern in protectedPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: text, options: [], range: fullRange) where match.range.length > 0 {
                ranges.append(match.range)
            }
        }
        guard !ranges.isEmpty else { return (text, []) }

        ranges.sort { lhs, rhs in
            if lhs.location != rhs.location { return lhs.location < rhs.location }
            return lhs.length > rhs.length
        }
        var merged: [NSRange] = []
        for range in ranges {
            if let last = merged.last, range.location <= last.location + last.length {
                let end = max(last.location + last.length, range.location + range.length)
                merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                merged.append(range)
            }
        }

        var protected = text as NSString
        var segments = [String](repeating: "", count: merged.count)
        for (index, range) in merged.enumerated().reversed() {
            segments[index] = protected.substring(with: range)
            protected = protected.replacingCharacters(in: range, with: placeholder(index)) as NSString
        }
        return (protected as String, segments)
    }

    private static func placeholder(_ index: Int) -> String {
        "__keep\(index)__"
    }

    private static func restore(_ text: String, segments: [String]) -> String {
        guard !segments.isEmpty else { return text }
        var result = text
        for (index, segment) in segments.enumerated() {
            result = result.replacingOccurrences(of: placeholder(index), with: segment)
        }
        return result
    }

    // MARK: - Step cleanup

    private static func cleanStep(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Drop trailing separator punctuation left by repeated separators.
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n,;،؛"))
        guard !text.isEmpty else { return nil }

        // Drop a leading conjunction after comma splitting, for example
        // "open Safari, and play music" → "play music".
        let fillers = ["and then ", "and ", "then ", "و ", "va "]
        var changed = true
        var rounds = 0
        while changed, rounds < 3 {
            changed = false
            rounds += 1
            let lower = text.lowercased()
            for filler in fillers where lower.hasPrefix(filler) {
                let remainder = String(text.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                if !remainder.isEmpty {
                    text = remainder
                    changed = true
                    break
                }
            }
        }

        text = stripWrappingQuotes(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text
    }

    private static func stripWrappingQuotes(_ raw: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("«", "»"), ("“", "”")]
        guard let first = raw.first, let last = raw.last, raw.count >= 2 else { return raw }
        for pair in pairs where first == pair.0 && last == pair.1 {
            return String(raw.dropFirst().dropLast())
        }
        return raw
    }
}
