import Foundation
import SteveCore

/// A timer counts down for a duration; an alarm rings at a clock time.
public enum SteveTimerKind: String, Codable, Sendable, CaseIterable {
    case timer
    case alarm
}

/// One active timer or alarm kept by `TimerAlarmCenter`.
public struct SteveTimerItem: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let kind: SteveTimerKind
    public let label: String?
    public let fireDate: Date
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: SteveTimerKind,
        label: String? = nil,
        fireDate: Date,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.fireDate = fireDate
        self.createdAt = createdAt
    }
}

/// Parses spoken or typed durations like "5 minutes", "1 hour 30 min",
/// "45s", "سه دقیقه" (with digits), or Finglish "5 daghiqe".
public enum TimerDurationParser {
    private static let unitPattern = #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|saat|ساعت|minutes?|mins?|daghiqe|daqiqe|daghiqeh|دقیقه|seconds?|secs?|saniye|saniyeh|ثانیه|h|m|s)(?![a-zA-Z\u0600-\u06FF])"#

    /// Strict parse: the whole string must be a duration (plus optional "and"/"و").
    public static func parse(_ raw: String) -> TimeInterval? {
        let normalized = normalize(raw)
        guard let data = matchData(in: normalized) else { return nil }
        var remainder = ""
        var cursor = normalized.startIndex
        for range in data.ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if cursor < range.lowerBound {
                remainder += normalized[cursor..<range.lowerBound]
            }
            cursor = range.upperBound
        }
        if cursor < normalized.endIndex {
            remainder += normalized[cursor...]
        }
        let tokens = remainder.lowercased()
            .replacingOccurrences(of: #"[,\s،.]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .split(separator: " ")
            .map(String.init)
        let allowed: Set<String> = ["", "and", "و"]
        for token in tokens where !allowed.contains(token) {
            return nil
        }
        return data.total
    }

    /// Finds and sums every duration phrase inside a longer sentence.
    public static func parseLoose(_ raw: String) -> TimeInterval? {
        let normalized = normalize(raw)
        return matchData(in: normalized)?.total
    }

    /// Human-readable English duration such as "1 hour 30 minutes" or "45 seconds".
    public static func format(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) \(hours == 1 ? "hour" : "hours")") }
        if minutes > 0 { parts.append("\(minutes) \(minutes == 1 ? "minute" : "minutes")") }
        if secs > 0 { parts.append("\(secs) \(secs == 1 ? "second" : "seconds")") }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }

    private static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = text
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: "دقیقه ای", with: "دقیقه")
            .replacingOccurrences(of: "ثانیه ای", with: "ثانیه")
            .replacingOccurrences(of: "ساعته", with: "ساعت")
        var digits = ""
        digits.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9:
                if let mapped = UnicodeScalar(scalar.value - 0x06F0 + 48) { digits.unicodeScalars.append(mapped) }
            case 0x0660...0x0669:
                if let mapped = UnicodeScalar(scalar.value - 0x0660 + 48) { digits.unicodeScalars.append(mapped) }
            case 0x066B:
                digits.append(".")
            default:
                digits.unicodeScalars.append(scalar)
            }
        }
        return digits
    }

    private static func matchData(in text: String) -> (total: TimeInterval, ranges: [Range<String.Index>])? {
        guard let regex = try? NSRegularExpression(pattern: unitPattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        guard !matches.isEmpty else { return nil }
        var total: TimeInterval = 0
        var ranges: [Range<String.Index>] = []
        for match in matches {
            guard match.numberOfRanges > 2,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let fullRange = Range(match.range, in: text),
                  let value = Double(text[valueRange]),
                  let multiplier = multiplier(for: String(text[unitRange]).lowercased()) else {
                return nil
            }
            total += value * multiplier
            ranges.append(fullRange)
        }
        return (total, ranges)
    }

    private static func multiplier(for unit: String) -> TimeInterval? {
        if unit.hasPrefix("h") || unit == "saat" || unit == "ساعت" { return 3600 }
        if unit.hasPrefix("دقیقه") || unit.hasPrefix("min") || unit.hasPrefix("daghi") || unit.hasPrefix("daqi") || unit == "m" {
            return 60
        }
        if unit.hasPrefix("ثانیه") || unit.hasPrefix("sec") || unit.hasPrefix("sani") || unit == "s" {
            return 1
        }
        return nil
    }
}

/// Formats clock times for timer and alarm messages in a stable English style.
public enum TimerClockFormatter {
    public static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }
}

/// Parses alarm times like "7:30 am", "19:00", "7", "tomorrow 6:30 am",
/// "ساعت ۷ صبح", or an ISO/date-time string. Clock-only inputs resolve to the
/// next matching time.
public enum TimerClockParser {
    public static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }
        var dayOffset = 0
        var rest = text
        for (prefix, offset) in [("tomorrow ", 1), ("tonight ", 0), ("today ", 0)] where rest.hasPrefix(prefix) {
            dayOffset = offset
            rest = String(rest.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        rest = stripFillers(rest)
        guard !rest.isEmpty else { return nil }
        if let absolute = parseAbsolute(rest, now: now, calendar: calendar) {
            return absolute
        }
        guard let clock = parseClock(rest) else { return nil }
        let startOfDay = calendar.startOfDay(for: now)
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: startOfDay),
              var date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day) else {
            return nil
        }
        if date <= now {
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            date = next
        }
        return date
    }

    private static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        text = text
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: "فردا", with: " tomorrow ")
            .replacingOccurrences(of: "امروز", with: " today ")
            .replacingOccurrences(of: "امشب", with: " tonight ")
            .replacingOccurrences(of: "بعدازظهر", with: " pm ")
            .replacingOccurrences(of: "بعد از ظهر", with: " pm ")
            .replacingOccurrences(of: "عصر", with: " pm ")
            .replacingOccurrences(of: "صبح", with: " am ")
            .replacingOccurrences(of: "شب", with: " pm ")
            .replacingOccurrences(of: "ساعت", with: " ")
            .replacingOccurrences(of: "،", with: " ")
        var digits = ""
        digits.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9:
                if let mapped = UnicodeScalar(scalar.value - 0x06F0 + 48) { digits.unicodeScalars.append(mapped) }
            case 0x0660...0x0669:
                if let mapped = UnicodeScalar(scalar.value - 0x0660 + 48) { digits.unicodeScalars.append(mapped) }
            default:
                digits.unicodeScalars.append(scalar)
            }
        }
        text = digits
            .replacingOccurrences(of: "a.m.", with: "am")
            .replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "a.m", with: "am")
            .replacingOccurrences(of: "p.m", with: "pm")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func stripFillers(_ text: String) -> String {
        var result = text
        let fillers = ["at", "for", "by", "around", "about", "to", "the", "on"]
        var changed = true
        var rounds = 0
        while changed, rounds < 6 {
            changed = false
            rounds += 1
            for filler in fillers where result.hasPrefix(filler + " ") {
                result = String(result.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
                break
            }
        }
        return result
    }

    private static func parseAbsolute(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) {
            return date
        }
        let formats = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return date
            }
        }
        return nil
    }

    private static func parseClock(_ text: String) -> (hour: Int, minute: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
              let hourRange = Range(match.range(at: 1), in: trimmed),
              let hourValue = Int(trimmed[hourRange]) else {
            return nil
        }
        var minute = 0
        if match.range(at: 2).location != NSNotFound, let minuteRange = Range(match.range(at: 2), in: trimmed) {
            minute = Int(trimmed[minuteRange]) ?? 0
        }
        guard minute >= 0, minute <= 59 else { return nil }
        var meridiem: String?
        if match.range(at: 3).location != NSNotFound, let meridiemRange = Range(match.range(at: 3), in: trimmed) {
            meridiem = String(trimmed[meridiemRange]).lowercased()
        }
        var hour = hourValue
        if let meridiem {
            guard (1...12).contains(hourValue) else { return nil }
            if meridiem == "pm" {
                hour = hourValue == 12 ? 12 : hourValue + 12
            } else {
                hour = hourValue == 12 ? 0 : hourValue
            }
        } else {
            guard (0...23).contains(hourValue) else { return nil }
        }
        return (hour, minute)
    }
}

/// Owns active timers and alarms. Items persist in UserDefaults, schedule a
/// background task until their fire date, and post `.steveTimerFired` on the
/// main actor when they ring.
public actor TimerAlarmCenter {
    public static let shared = TimerAlarmCenter(publishesWidgetSnapshot: true)

    private let defaults: UserDefaults
    private let storageKey: String
    private let now: @Sendable () -> Date
    private let publishesWidgetSnapshot: Bool
    private var items: [SteveTimerItem] = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var loaded = false

    public init(
        suiteName: String? = nil,
        storageKey: String = "steve.timers.v1",
        publishesWidgetSnapshot: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
        self.publishesWidgetSnapshot = publishesWidgetSnapshot
        self.now = now
    }

    public func setTimer(seconds: TimeInterval, label: String? = nil) -> SteveTimerItem {
        loadIfNeeded()
        let current = now()
        let item = SteveTimerItem(
            kind: .timer,
            label: label,
            fireDate: current.addingTimeInterval(seconds),
            createdAt: current
        )
        items.append(item)
        items.sort { $0.fireDate < $1.fireDate }
        persist()
        schedule(item)
        return item
    }

    public func setAlarm(at date: Date, label: String? = nil) -> SteveTimerItem {
        loadIfNeeded()
        let item = SteveTimerItem(kind: .alarm, label: label, fireDate: date, createdAt: now())
        items.append(item)
        items.sort { $0.fireDate < $1.fireDate }
        persist()
        schedule(item)
        return item
    }

    public func list() -> [SteveTimerItem] {
        loadIfNeeded()
        return items.sorted { $0.fireDate < $1.fireDate }
    }

    /// Cancels items matching the id and/or kind. With no filters, cancels all.
    @discardableResult
    public func cancel(id: String? = nil, kind: SteveTimerKind? = nil) -> [SteveTimerItem] {
        loadIfNeeded()
        var removed: [SteveTimerItem] = []
        var kept: [SteveTimerItem] = []
        for item in items {
            let matchesID = id.map { $0 == item.id } ?? true
            let matchesKind = kind.map { $0 == item.kind } ?? true
            if matchesID && matchesKind {
                removed.append(item)
                tasks[item.id]?.cancel()
                tasks[item.id] = nil
            } else {
                kept.append(item)
            }
        }
        if !removed.isEmpty {
            items = kept
            persist()
        }
        return removed
    }

    // MARK: - Private

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SteveTimerItem].self, from: data) else {
            return
        }
        let current = now()
        // Timers missed while Steve was closed are not replayed.
        items = decoded.filter { $0.fireDate > current }.sorted { $0.fireDate < $1.fireDate }
        if items.count != decoded.count {
            persist()
        }
        for item in items {
            schedule(item)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
        updateWidgetSnapshot()
    }

    private func updateWidgetSnapshot() {
        guard publishesWidgetSnapshot else { return }
        guard let next = items.sorted(by: { $0.fireDate < $1.fireDate }).first else {
            SteveSharedStorage.updateWidgetSnapshot(nextTimer: "No active timer")
            return
        }
        let minutes = max(1, Int((next.fireDate.timeIntervalSince(now()) / 60).rounded(.up)))
        let label = next.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prefix = next.kind == .alarm ? "Alarm" : "Timer"
        let detail: String
        if next.kind == .alarm {
            detail = "Alarm · \(TimerClockFormatter.time(next.fireDate))"
        } else {
            detail = "Timer · \(minutes) min left"
        }
        SteveSharedStorage.updateWidgetSnapshot(nextTimer: label.isEmpty ? detail : "\(prefix): \(label) · \(detail)")
    }

    private func schedule(_ item: SteveTimerItem) {
        tasks[item.id]?.cancel()
        let delay = max(0.05, item.fireDate.timeIntervalSince(now()))
        let nanoseconds = UInt64(delay * 1_000_000_000)
        tasks[item.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            await self?.fire(id: item.id)
        }
    }

    private func fire(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: index)
        tasks[id] = nil
        persist()
        let userInfo: [String: String] = [
            "id": item.id,
            "kind": item.kind.rawValue,
            "label": item.label ?? "",
        ]
        Task { @MainActor in
            NotificationCenter.default.post(name: .steveTimerFired, object: nil, userInfo: userInfo)
        }
    }
}
