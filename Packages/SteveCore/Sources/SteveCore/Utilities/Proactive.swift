import Foundation

/// One commitment or reminder that Steve should follow up on later.
public struct FollowUpItem: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var text: String
    public var dueDate: Date
    public var createdAt: Date
    public var completedAt: Date?
    public var notifiedAt: Date?
    public var source: String
    /// Optional location-based trigger: when the user arrives at or leaves this city,
    /// Steve delivers the follow-up. Stored as a city name for privacy (no coordinates).
    public var locationTrigger: LocationTrigger?

    /// How often this follow-up repeats after completion. `.none` means it runs once.
    public var recurrence: Recurrence

    public init(
        id: UUID = UUID(),
        text: String,
        dueDate: Date,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        notifiedAt: Date? = nil,
        source: String = "user",
        locationTrigger: LocationTrigger? = nil,
        recurrence: Recurrence = .none
    ) {
        self.id = id
        self.text = text
        self.dueDate = dueDate
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.notifiedAt = notifiedAt
        self.source = source
        self.locationTrigger = locationTrigger
        self.recurrence = recurrence
    }

    public var isCompleted: Bool { completedAt != nil }

    public var isDue: Bool {
        completedAt == nil && dueDate <= Date()
    }

    /// True when this follow-up has a location trigger and should be checked
    /// against the user's current location.
    public var hasLocationTrigger: Bool { locationTrigger != nil }

    /// The next due date after completing this occurrence, or nil when not
    /// recurring or already completed.
    public func nextDueDate(after completedAt: Date) -> Date? {
        guard !isCompleted, recurrence != .none else { return nil }
        let calendar = Calendar.current
        switch recurrence {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: completedAt)
        case .weekly:
            return calendar.date(byAdding: .weekOfYear, value: 1, to: completedAt)
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: completedAt)
        case .none:
            return nil
        }
    }
}

/// How often a follow-up repeats after being completed.
public enum Recurrence: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case none
    case daily
    case weekly
    case monthly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "Once"
        case .daily: return "Every day"
        case .weekly: return "Every week"
        case .monthly: return "Every month"
        }
    }
}

/// A location-based trigger for a follow-up.
public struct LocationTrigger: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var city: String
    public var event: LocationEvent
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        city: String,
        event: LocationEvent,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.city = city
        self.event = event
        self.createdAt = createdAt
    }

    public var displayText: String {
        let verb = event == .arrive ? "when you arrive in" : "when you leave"
        return "\(verb) \(city)"
    }
}

/// The kind of location event that triggers a follow-up.
public enum LocationEvent: String, Codable, Sendable, CaseIterable {
    case arrive
    case leave

    public var title: String {
        switch self {
        case .arrive: return "Arrive"
        case .leave: return "Leave"
        }
    }
}

/// User choices for the morning and evening spoken briefing.
public struct BriefingPreferences: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var morningHour: Int
    public var morningMinute: Int
    public var eveningHour: Int
    public var eveningMinute: Int
    public var includeWeather: Bool
    public var includeCalendar: Bool
    public var includeTasks: Bool
    public var includeInbox: Bool

    public init(
        enabled: Bool = true,
        morningHour: Int = 8,
        morningMinute: Int = 0,
        eveningHour: Int = 20,
        eveningMinute: Int = 0,
        includeWeather: Bool = true,
        includeCalendar: Bool = true,
        includeTasks: Bool = true,
        includeInbox: Bool = false
    ) {
        self.enabled = enabled
        self.morningHour = Self.clampHour(morningHour)
        self.morningMinute = Self.clampMinute(morningMinute)
        self.eveningHour = Self.clampHour(eveningHour)
        self.eveningMinute = Self.clampMinute(eveningMinute)
        self.includeWeather = includeWeather
        self.includeCalendar = includeCalendar
        self.includeTasks = includeTasks
        self.includeInbox = includeInbox
    }

    public static let `default` = BriefingPreferences()

    /// Returns a copy with hours and minutes clamped to valid clock values.
    public func sanitized() -> BriefingPreferences {
        BriefingPreferences(
            enabled: enabled,
            morningHour: morningHour,
            morningMinute: morningMinute,
            eveningHour: eveningHour,
            eveningMinute: eveningMinute,
            includeWeather: includeWeather,
            includeCalendar: includeCalendar,
            includeTasks: includeTasks,
            includeInbox: includeInbox
        )
    }

    public var morningTimeText: String {
        String(format: "%02d:%02d", Self.clampHour(morningHour), Self.clampMinute(morningMinute))
    }

    public var eveningTimeText: String {
        String(format: "%02d:%02d", Self.clampHour(eveningHour), Self.clampMinute(eveningMinute))
    }

    private static func clampHour(_ value: Int) -> Int {
        min(max(value, 0), 23)
    }

    private static func clampMinute(_ value: Int) -> Int {
        min(max(value, 0), 59)
    }
}

/// Thread-safe local storage for follow-ups and briefing preferences.
/// Supports an in-memory mode for tests and isolated `UserDefaults` suites.
public final class ProactiveStore: @unchecked Sendable {
    public static let shared = ProactiveStore()

    public static let followUpsKey = "steve.followUps.v1"
    public static let briefingPreferencesKey = "steve.briefingPreferences.v1"

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let followUpsStorageKey: String
    private let preferencesStorageKey: String
    private var memoryFollowUps: [FollowUpItem] = []
    private var memoryPreferences: BriefingPreferences = .default
    private let maxFollowUps = 200

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        followUpsKey: String = ProactiveStore.followUpsKey,
        preferencesKey: String = ProactiveStore.briefingPreferencesKey
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.followUpsStorageKey = followUpsKey
        self.preferencesStorageKey = preferencesKey
    }

    // MARK: - Follow-ups

    /// Saves a new follow-up. Returns `nil` for empty or overly long text.
    @discardableResult
    public func addFollowUp(
        text raw: String,
        dueDate: Date,
        source: String = "user",
        createdAt: Date = Date(),
        locationTrigger: LocationTrigger? = nil
    ) -> FollowUpItem? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 500 else { return nil }
        let item = FollowUpItem(
            text: text,
            dueDate: dueDate,
            createdAt: createdAt,
            source: source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "user" : source,
            locationTrigger: locationTrigger
        )
        lock.lock()
        var items = readFollowUpsLocked()
        items.append(item)
        trimLocked(&items)
        writeFollowUpsLocked(items)
        lock.unlock()
        postChanged()
        return item
    }

    /// Lists open follow-ups first by due date, then completed items newest first.
    public func listFollowUps(includeCompleted: Bool = false) -> [FollowUpItem] {
        lock.lock()
        defer { lock.unlock() }
        let items = readFollowUpsLocked()
        let open = items
            .filter { !$0.isCompleted }
            .sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                return lhs.createdAt < rhs.createdAt
            }
        guard includeCompleted else { return open }
        let completed = items
            .filter(\.isCompleted)
            .sorted { lhs, rhs in
                let left = lhs.completedAt ?? lhs.dueDate
                let right = rhs.completedAt ?? rhs.dueDate
                if left != right { return left > right }
                return lhs.createdAt > rhs.createdAt
            }
        return open + completed
    }

    public func followUp(id: UUID) -> FollowUpItem? {
        lock.lock()
        defer { lock.unlock() }
        return readFollowUpsLocked().first { $0.id == id }
    }

    /// Finds follow-ups whose text contains the query (case-insensitive).
    public func findFollowUps(matching query: String, includeCompleted: Bool = true) -> [FollowUpItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return listFollowUps(includeCompleted: includeCompleted).filter { item in
            item.text.lowercased().contains(needle) || item.id.uuidString.lowercased() == needle
        }
    }

    /// Open follow-ups whose due date has passed, oldest due first.
    /// Already-notified items are skipped unless requested.
    public func dueFollowUps(at now: Date = Date(), includeAlreadyNotified: Bool = false) -> [FollowUpItem] {
        lock.lock()
        defer { lock.unlock() }
        return readFollowUpsLocked()
            .filter { item in
                guard !item.isCompleted, item.dueDate <= now else { return false }
                return includeAlreadyNotified || item.notifiedAt == nil
            }
            .sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                return lhs.createdAt < rhs.createdAt
            }
    }

    @discardableResult
    public func completeFollowUp(id: UUID, at date: Date = Date()) -> FollowUpItem? {
        lock.lock()
        var items = readFollowUpsLocked()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        var completed = items[index]
        if completed.completedAt == nil {
            completed.completedAt = date
        }
        items[index] = completed

        // Auto-reschedule recurring follow-ups: create the next occurrence
        // with the same text and recurrence, due after completion.
        var nextItem: FollowUpItem?
        if completed.recurrence != .none,
           let nextDue = completed.nextDueDate(after: date) {
            let next = FollowUpItem(
                text: completed.text,
                dueDate: nextDue,
                source: completed.source,
                locationTrigger: completed.locationTrigger,
                recurrence: completed.recurrence
            )
            items.append(next)
            nextItem = next
        }

        writeFollowUpsLocked(items)
        lock.unlock()
        postChanged()
        return nextItem ?? completed
    }

    @discardableResult
    public func markNotified(id: UUID, at date: Date = Date()) -> FollowUpItem? {
        mutateFollowUp(id: id) { item in
            item.notifiedAt = date
        }
    }

    @discardableResult
    public func deleteFollowUp(id: UUID) -> FollowUpItem? {
        lock.lock()
        var items = readFollowUpsLocked()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        let removed = items.remove(at: index)
        writeFollowUpsLocked(items)
        lock.unlock()
        postChanged()
        return removed
    }

    /// Deletes completed follow-ups and returns how many were removed.
    @discardableResult
    public func clearCompletedFollowUps() -> Int {
        lock.lock()
        let items = readFollowUpsLocked()
        let kept = items.filter { !$0.isCompleted }
        let removed = items.count - kept.count
        if removed > 0 {
            writeFollowUpsLocked(kept)
        }
        lock.unlock()
        if removed > 0 { postChanged() }
        return removed
    }

    // MARK: - Briefing preferences

    public func loadBriefingPreferences() -> BriefingPreferences {
        lock.lock()
        defer { lock.unlock() }
        let prefs: BriefingPreferences
        if let defaults {
            guard let data = defaults.data(forKey: preferencesStorageKey),
                  let decoded = try? JSONDecoder().decode(BriefingPreferences.self, from: data) else {
                return .default
            }
            prefs = decoded
        } else {
            prefs = memoryPreferences
        }
        return prefs.sanitized()
    }

    public func saveBriefingPreferences(_ preferences: BriefingPreferences) {
        let clean = preferences.sanitized()
        lock.lock()
        if let defaults {
            if let data = try? JSONEncoder().encode(clean) {
                defaults.set(data, forKey: preferencesStorageKey)
            }
        } else {
            memoryPreferences = clean
        }
        lock.unlock()
        postChanged()
    }

    // MARK: - Private

    private func mutateFollowUp(id: UUID, change: (inout FollowUpItem) -> Void) -> FollowUpItem? {
        lock.lock()
        var items = readFollowUpsLocked()
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return nil
        }
        change(&items[index])
        let updated = items[index]
        writeFollowUpsLocked(items)
        lock.unlock()
        postChanged()
        return updated
    }

    private func trimLocked(_ items: inout [FollowUpItem]) {
        guard items.count > maxFollowUps else { return }
        // Prefer dropping the oldest completed items first, then oldest overall.
        let completedIDs = Set(
            items.filter(\.isCompleted)
                .sorted { lhs, rhs in
                    let left = lhs.completedAt ?? lhs.createdAt
                    let right = rhs.completedAt ?? rhs.createdAt
                    return left < right
                }
                .prefix(items.count - maxFollowUps)
                .map(\.id)
        )
        items = items.filter { !completedIDs.contains($0.id) }
        if items.count > maxFollowUps {
            items.sort { $0.createdAt < $1.createdAt }
            items = Array(items.suffix(maxFollowUps))
        }
    }

    private func readFollowUpsLocked() -> [FollowUpItem] {
        guard let defaults else { return memoryFollowUps }
        guard let data = defaults.data(forKey: followUpsStorageKey),
              let items = try? JSONDecoder().decode([FollowUpItem].self, from: data) else {
            return []
        }
        return items
    }

    private func writeFollowUpsLocked(_ items: [FollowUpItem]) {
        guard let defaults else {
            memoryFollowUps = items
            return
        }
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: followUpsStorageKey)
        }
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveProactiveChanged, object: nil)
    }
}

/// The part of a day that a briefing covers.
public enum BriefingPeriod: String, Codable, CaseIterable, Hashable, Sendable {
    case morning
    case evening

    public var title: String {
        switch self {
        case .morning: return "Morning"
        case .evening: return "Evening"
        }
    }

    public var greeting: String {
        switch self {
        case .morning: return "Good morning"
        case .evening: return "Good evening"
        }
    }
}

/// What should be delivered now: due follow-ups and an optional scheduled briefing.
public struct ProactivePlan: Equatable, Sendable {
    public var dueFollowUps: [FollowUpItem]
    public var briefingPeriod: BriefingPeriod?

    public init(dueFollowUps: [FollowUpItem] = [], briefingPeriod: BriefingPeriod? = nil) {
        self.dueFollowUps = dueFollowUps
        self.briefingPeriod = briefingPeriod
    }

    public var isEmpty: Bool {
        dueFollowUps.isEmpty && briefingPeriod == nil
    }
}

/// Pure time-window rules for follow-ups and scheduled briefings.
public enum ProactivePlanner {
    /// How long after the scheduled time a briefing is still considered due.
    public static let briefingWindow: TimeInterval = 4 * 60 * 60

    public static func dueFollowUps(
        from items: [FollowUpItem],
        at date: Date = Date()
    ) -> [FollowUpItem] {
        items
            .filter { !$0.isCompleted && $0.dueDate <= date && $0.notifiedAt == nil }
            .sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                return lhs.createdAt < rhs.createdAt
            }
    }

    /// The scheduled briefing date on the same local day as `date`.
    public static func scheduledDate(
        for period: BriefingPeriod,
        on date: Date,
        preferences: BriefingPreferences,
        calendar: Calendar = .current
    ) -> Date? {
        let hour = period == .morning ? preferences.morningHour : preferences.eveningHour
        let minute = period == .morning ? preferences.morningMinute : preferences.eveningMinute
        return calendar.date(
            bySettingHour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            second: 0,
            of: date
        )
    }

    /// Returns the briefing period due at `date`, if any. A period is due from
    /// its scheduled time until `briefingWindow` later, unless a briefing for
    /// that period was already delivered at or after the scheduled time.
    public static func briefingPeriod(
        at date: Date,
        preferences: BriefingPreferences,
        lastDelivered: Date? = nil,
        calendar: Calendar = .current
    ) -> BriefingPeriod? {
        guard preferences.enabled else { return nil }
        var candidates: [(period: BriefingPeriod, scheduled: Date)] = []
        for period in BriefingPeriod.allCases {
            guard let scheduled = scheduledDate(for: period, on: date, preferences: preferences, calendar: calendar) else {
                continue
            }
            let elapsed = date.timeIntervalSince(scheduled)
            guard elapsed >= 0, elapsed < briefingWindow else { continue }
            if let lastDelivered, lastDelivered >= scheduled { continue }
            candidates.append((period, scheduled))
        }
        return candidates.max { $0.scheduled < $1.scheduled }?.period
    }

    /// Returns the next scheduled briefing strictly after `date`.
    public static func nextBriefing(
        after date: Date,
        preferences: BriefingPreferences,
        calendar: Calendar = .current
    ) -> (period: BriefingPeriod, date: Date)? {
        guard preferences.enabled else { return nil }
        var options: [(period: BriefingPeriod, date: Date)] = []
        for dayOffset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: date) else { continue }
            for period in BriefingPeriod.allCases {
                guard let scheduled = scheduledDate(for: period, on: day, preferences: preferences, calendar: calendar) else {
                    continue
                }
                if scheduled > date {
                    options.append((period, scheduled))
                }
            }
        }
        return options.min { $0.date < $1.date }
    }

    /// Combines due follow-ups and the current briefing window into one plan.
    public static func plan(
        items: [FollowUpItem],
        preferences: BriefingPreferences,
        at date: Date = Date(),
        lastMorningBriefing: Date? = nil,
        lastEveningBriefing: Date? = nil,
        calendar: Calendar = .current
    ) -> ProactivePlan {
        let due = dueFollowUps(from: items, at: date)
        guard preferences.enabled else {
            return ProactivePlan(dueFollowUps: due, briefingPeriod: nil)
        }
        var duePeriods: [(period: BriefingPeriod, scheduled: Date)] = []
        for period in BriefingPeriod.allCases {
            let delivered = period == .morning ? lastMorningBriefing : lastEveningBriefing
            guard let scheduled = scheduledDate(for: period, on: date, preferences: preferences, calendar: calendar) else {
                continue
            }
            let elapsed = date.timeIntervalSince(scheduled)
            guard elapsed >= 0, elapsed < briefingWindow else { continue }
            if let delivered, delivered >= scheduled { continue }
            duePeriods.append((period, scheduled))
        }
        let period = duePeriods.max { $0.scheduled < $1.scheduled }?.period
        return ProactivePlan(dueFollowUps: due, briefingPeriod: period)
    }
}

/// Lightweight due-date parser for follow-ups and reminders. Accepts ISO 8601,
/// "YYYY-MM-DD HH:mm", "YYYY-MM-DD", relative values like "in 2 hours" or
/// "in 30 minutes", and "today"/"tomorrow" with an optional clock time.
public enum ProactiveDateParser {
    public static func parse(
        _ raw: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }

        if let absolute = parseAbsolute(text, calendar: calendar) {
            return absolute
        }

        if let relative = relativeDate(text, now: now) {
            return relative
        }

        let lower = text.lowercased()
        var dayOffset: Int?
        var remainder = lower
        for (prefix, offset) in [("tomorrow", 1), ("tomorrow,", 1), ("today", 0), ("today,", 0), ("tonight", 0), ("tonight,", 0)] {
            if remainder == prefix {
                dayOffset = offset
                remainder = ""
                break
            }
            if remainder.hasPrefix(prefix + " ") {
                dayOffset = offset
                remainder = String(remainder.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if let dayOffset {
            if remainder.isEmpty {
                let start = calendar.startOfDay(for: now)
                let base = calendar.date(byAdding: .day, value: dayOffset, to: start) ?? start
                if dayOffset == 0 {
                    return now.addingTimeInterval(3600)
                }
                return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: base) ?? base
            }
            guard let clock = parseClock(remainder) else { return nil }
            let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day)
        }

        if let clock = parseClock(lower) {
            let start = calendar.startOfDay(for: now)
            guard var date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: start) else {
                return nil
            }
            if date <= now {
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            }
            return date
        }
        return nil
    }

    // MARK: - Private

    private static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func parseAbsolute(_ text: String, calendar: Calendar) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private static func relativeDate(_ text: String, now: Date) -> Date? {
        let lower = text.lowercased()
        let patterns = [
            #"^(?:in\s+)?(\d+(?:\.\d+)?)\s*(minutes?|mins?|m)$"#,
            #"^(?:in\s+)?(\d+(?:\.\d+)?)\s*(hours?|hrs?|h)$"#,
            #"^(?:in\s+)?(\d+(?:\.\d+)?)\s*(days?|d)$"#,
            #"^(?:in\s+)?(\d+(?:\.\d+)?)\s*(weeks?|w)$"#,
        ]
        let multipliers: [TimeInterval] = [60, 3600, 86_400, 604_800]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
                  let valueRange = Range(match.range(at: 1), in: lower),
                  let value = Double(lower[valueRange]) else {
                continue
            }
            return now.addingTimeInterval(value * multipliers[index])
        }
        return nil
    }

    private static func parseClock(_ text: String) -> (hour: Int, minute: Int)? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["at ", "by ", "around "] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        let pattern = #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)),
              let hourRange = Range(match.range(at: 1), in: value),
              var hour = Int(value[hourRange]) else {
            return nil
        }
        var minute = 0
        if match.range(at: 2).location != NSNotFound, let minuteRange = Range(match.range(at: 2), in: value) {
            minute = Int(value[minuteRange]) ?? 0
        }
        guard (0...59).contains(minute) else { return nil }
        var meridiem: String?
        if match.range(at: 3).location != NSNotFound, let meridiemRange = Range(match.range(at: 3), in: value) {
            meridiem = String(value[meridiemRange]).lowercased()
        }
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "pm" {
                hour = hour == 12 ? 12 : hour + 12
            } else {
                hour = hour == 12 ? 0 : hour
            }
        } else {
            guard (0...23).contains(hour) else { return nil }
        }
        return (hour, minute)
    }
}

public extension Notification.Name {
    /// Posted when follow-ups or briefing preferences change in `ProactiveStore`.
    static let steveProactiveChanged = Notification.Name("com.steve.assistant.proactiveChanged")
}
