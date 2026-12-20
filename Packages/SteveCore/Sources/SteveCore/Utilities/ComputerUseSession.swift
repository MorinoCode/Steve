import Foundation

public extension Notification.Name {
    /// Posted when the time-limited Mac computer-use session starts or stops.
    static let steveComputerUseSessionChanged = Notification.Name("com.steve.assistant.computerUseSessionChanged")
}

/// A short, explicit window in which changing Mac computer-use actions
/// (click, typing, keys, scrolling) run without a separate approval prompt for
/// every step. The window expires on its own and is scoped only to
/// `computer_use`; every other side-effect tool still asks for approval.
public final class ComputerUseSession: @unchecked Sendable, Equatable {
    public static let shared = ComputerUseSession()
    public static let defaultDuration: TimeInterval = 300
    public static let maximumDuration: TimeInterval = 3600

    private let lock = NSLock()
    private var expiresAt: Date?

    public init() {}

    /// Starts a session for `duration` seconds from `now`. Durations are
    /// clamped to `1...maximumDuration`. Starting again replaces the old end
    /// time. The session is never longer than one hour.
    public func start(duration: TimeInterval = ComputerUseSession.defaultDuration, now: Date = Date()) {
        let clamped = min(max(duration, 1), Self.maximumDuration)
        let end = now.addingTimeInterval(clamped)
        lock.lock()
        expiresAt = end
        lock.unlock()
        NotificationCenter.default.post(
            name: .steveComputerUseSessionChanged,
            object: self,
            userInfo: ["active": true, "expiresAt": end]
        )
    }

    /// Ends the session immediately.
    public func stop() {
        lock.lock()
        let wasActive = expiresAt.map { $0 > Date() } ?? false
        expiresAt = nil
        lock.unlock()
        if wasActive {
            NotificationCenter.default.post(
                name: .steveComputerUseSessionChanged,
                object: self,
                userInfo: ["active": false]
            )
        }
    }

    /// True while the session has not expired.
    public func isActive(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let expiresAt else { return false }
        return expiresAt > now
    }

    /// Seconds left before the session expires, or `0` when inactive.
    public func remainingSeconds(now: Date = Date()) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard let expiresAt else { return 0 }
        return max(0, expiresAt.timeIntervalSince(now))
    }

    /// The scheduled end time, or `nil` when no session was started.
    public func expirationDate() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return expiresAt
    }

    public static func == (lhs: ComputerUseSession, rhs: ComputerUseSession) -> Bool {
        lhs === rhs
    }
}

/// One visible OCR line from the last screen read, in main-display points with
/// the origin at the top-left.
public struct ComputerUseScreenLine: Codable, Hashable, Sendable {
    public var centerX: Int
    public var centerY: Int
    public var text: String

    public init(centerX: Int, centerY: Int, text: String) {
        self.centerX = centerX
        self.centerY = centerY
        self.text = text
    }
}

/// Last known screen context captured by `computer_use`'s `read_screen`.
public struct ComputerUseScreenSnapshot: Codable, Hashable, Sendable {
    public var frontmostApp: String?
    public var width: Int
    public var height: Int
    public var lines: [ComputerUseScreenLine]
    public var updatedAt: Date

    public init(
        frontmostApp: String?,
        width: Int,
        height: Int,
        lines: [ComputerUseScreenLine],
        updatedAt: Date = Date()
    ) {
        self.frontmostApp = frontmostApp
        self.width = width
        self.height = height
        self.lines = lines
        self.updatedAt = updatedAt
    }
}

/// Audit record for one Mac computer-use action.
public struct ComputerUseRecord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let action: String
    public let summary: String
    public let succeeded: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        action: String,
        summary: String,
        succeeded: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action
        self.summary = summary
        self.succeeded = succeeded
    }
}

/// Thread-safe audit log and last-screen cache shared by the Mac computer-use
/// tool and the approval policy. It never reads the screen itself.
public final class ComputerUseJournal: @unchecked Sendable {
    public static let shared = ComputerUseJournal()

    private let lock = NSLock()
    private let maxRecords: Int
    private let maxLines: Int
    private var records: [ComputerUseRecord] = []
    private var snapshot: ComputerUseScreenSnapshot?

    public init(maxRecords: Int = 50, maxLines: Int = 300) {
        self.maxRecords = max(1, maxRecords)
        self.maxLines = max(1, maxLines)
    }

    // MARK: - Audit log

    /// Appends one action to the ring buffer and returns the stored record.
    @discardableResult
    public func record(
        action: String,
        summary: String,
        succeeded: Bool = true,
        at timestamp: Date = Date()
    ) -> ComputerUseRecord {
        let cleanAction = action.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = ComputerUseRecord(
            timestamp: timestamp,
            action: cleanAction.isEmpty ? "unknown" : String(cleanAction.prefix(40)),
            summary: String(cleanSummary.prefix(500)),
            succeeded: succeeded
        )
        lock.lock()
        records.append(item)
        if records.count > maxRecords {
            records.removeFirst(records.count - maxRecords)
        }
        lock.unlock()
        return item
    }

    /// Most recent records first.
    public func recentRecords(limit: Int = 20) -> [ComputerUseRecord] {
        guard limit > 0 else { return [] }
        lock.lock()
        defer { lock.unlock() }
        return Array(records.suffix(limit).reversed())
    }

    public func clearRecords() {
        lock.lock()
        records.removeAll()
        lock.unlock()
    }

    // MARK: - Last known screen

    /// Stores the screen metadata and OCR lines from a successful screen read.
    public func updateScreen(
        frontmostApp: String?,
        width: Int,
        height: Int,
        lines: [ComputerUseScreenLine],
        at timestamp: Date = Date()
    ) {
        var app = frontmostApp?.trimmingCharacters(in: .whitespacesAndNewlines)
        if app?.isEmpty == true { app = nil }
        let cleanLines = lines
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .prefix(maxLines)
        let newSnapshot = ComputerUseScreenSnapshot(
            frontmostApp: app,
            width: max(0, width),
            height: max(0, height),
            lines: Array(cleanLines),
            updatedAt: timestamp
        )
        lock.lock()
        snapshot = newSnapshot
        lock.unlock()
    }

    public func lastScreenSnapshot() -> ComputerUseScreenSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    /// Closest OCR line to a point in main-display points. Returns `nil` when
    /// no screen snapshot exists, the snapshot has no lines, or the closest
    /// line is farther than `maxDistance` (when given).
    public func nearestLine(
        toX x: Int,
        y: Int,
        maxDistance: Double? = nil
    ) -> ComputerUseScreenLine? {
        lock.lock()
        let lines = snapshot?.lines ?? []
        lock.unlock()
        var best: (line: ComputerUseScreenLine, distance: Double)?
        for line in lines {
            let dx = Double(line.centerX - x)
            let dy = Double(line.centerY - y)
            let distance = (dx * dx + dy * dy).squareRoot()
            if let current = best {
                if distance < current.distance {
                    best = (line, distance)
                }
            } else {
                best = (line, distance)
            }
        }
        guard let best else { return nil }
        if let maxDistance, best.distance > maxDistance { return nil }
        return best.line
    }

    /// OCR lines whose text contains the query (case-insensitive, Persian
    /// characters normalized). Empty query returns no lines.
    public func matchingLines(_ query: String, limit: Int = 20) -> [ComputerUseScreenLine] {
        let needle = Self.normalize(query)
        guard !needle.isEmpty, limit > 0 else { return [] }
        lock.lock()
        let lines = snapshot?.lines ?? []
        lock.unlock()
        return Array(lines.filter { Self.normalize($0.text).contains(needle) }.prefix(limit))
    }

    /// Normalizes Persian characters, ZWNJ, and letter case for simple text matching.
    public static func normalize(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
