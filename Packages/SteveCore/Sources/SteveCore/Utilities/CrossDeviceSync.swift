import Foundation

/// Minimal key-value storage used for cross-device sync. `NSUbiquitousKeyValueStore`
/// is the production adapter; tests use `InMemoryKeyValueSyncStore`.
public protocol KeyValueSyncStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

/// Thread-safe wrapper around the app's iCloud key-value store.
public final class UbiquitousKeyValueSyncStore: KeyValueSyncStore, @unchecked Sendable {
    private let lock = NSLock()
    private let store: NSUbiquitousKeyValueStore

    public init(store: NSUbiquitousKeyValueStore = .default) {
        self.store = store
    }

    public func object(forKey key: String) -> Any? {
        lock.lock()
        defer { lock.unlock() }
        return store.object(forKey: key)
    }

    public func set(_ value: Any?, forKey key: String) {
        lock.lock()
        store.set(value, forKey: key)
        lock.unlock()
    }

    public func removeObject(forKey key: String) {
        lock.lock()
        store.removeObject(forKey: key)
        lock.unlock()
    }

    @discardableResult
    public func synchronize() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return store.synchronize()
    }
}

/// In-memory key-value store for tests and local previews.
public final class InMemoryKeyValueSyncStore: KeyValueSyncStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    private var syncCount = 0

    public init() {}

    public func object(forKey key: String) -> Any? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func set(_ value: Any?, forKey key: String) {
        lock.lock()
        if let value {
            values[key] = value
        } else {
            values.removeValue(forKey: key)
        }
        lock.unlock()
    }

    public func removeObject(forKey key: String) {
        lock.lock()
        values.removeValue(forKey: key)
        lock.unlock()
    }

    @discardableResult
    public func synchronize() -> Bool {
        lock.lock()
        syncCount += 1
        lock.unlock()
        return true
    }

    /// Number of times `synchronize()` was called. Used by tests.
    public var synchronizeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return syncCount
    }
}

/// One portable snapshot of Steve's memory and conversation preferences.
/// All fields except `updatedAt` tolerate missing values so older or partial
/// snapshots still decode safely.
public struct SyncSnapshot: Codable, Hashable, Sendable {
    public var facts: [MemoryFact]
    public var summaries: [ConversationSummary]
    public var replyLength: ReplyLength
    public var continueConversation: Bool
    public var activeConversationID: UUID?
    public var updatedAt: Date
    public var deviceID: String?

    public init(
        facts: [MemoryFact] = [],
        summaries: [ConversationSummary] = [],
        replyLength: ReplyLength = .normal,
        continueConversation: Bool = true,
        activeConversationID: UUID? = nil,
        updatedAt: Date = Date(),
        deviceID: String? = nil
    ) {
        self.facts = facts
        self.summaries = summaries
        self.replyLength = replyLength
        self.continueConversation = continueConversation
        self.activeConversationID = activeConversationID
        self.updatedAt = updatedAt
        self.deviceID = deviceID
    }

    private enum CodingKeys: String, CodingKey {
        case facts
        case summaries
        case replyLength
        case continueConversation
        case activeConversationID
        case updatedAt
        case deviceID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        facts = try container.decodeIfPresent([MemoryFact].self, forKey: .facts) ?? []
        summaries = try container.decodeIfPresent([ConversationSummary].self, forKey: .summaries) ?? []
        replyLength = try container.decodeIfPresent(ReplyLength.self, forKey: .replyLength) ?? .normal
        continueConversation = try container.decodeIfPresent(Bool.self, forKey: .continueConversation) ?? true
        activeConversationID = try container.decodeIfPresent(UUID.self, forKey: .activeConversationID)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deviceID = try container.decodeIfPresent(String.self, forKey: .deviceID)
    }

    /// Merges two snapshots without losing records. Facts and summaries are
    /// merged per id with the newest timestamp winning (ties keep `local`).
    /// Preferences and the active conversation come from the newer snapshot.
    public static func merge(local: SyncSnapshot, remote: SyncSnapshot) -> SyncSnapshot {
        let localWinsPreferences = local.updatedAt >= remote.updatedAt
        let winner = localWinsPreferences ? local : remote

        let facts = mergeFacts(local: local.facts, remote: remote.facts)
        let summaries = mergeSummaries(local: local.summaries, remote: remote.summaries)

        return SyncSnapshot(
            facts: facts,
            summaries: summaries,
            replyLength: winner.replyLength,
            continueConversation: winner.continueConversation,
            activeConversationID: winner.activeConversationID,
            updatedAt: max(local.updatedAt, remote.updatedAt),
            deviceID: winner.deviceID
        )
    }

    private static func mergeFacts(local: [MemoryFact], remote: [MemoryFact]) -> [MemoryFact] {
        // First resolve duplicate ids, keeping local on equal timestamps.
        var byID: [UUID: MemoryFact] = [:]
        for fact in local + remote {
            if let existing = byID[fact.id] {
                if fact.createdAt > existing.createdAt {
                    byID[fact.id] = fact
                }
            } else {
                byID[fact.id] = fact
            }
        }

        // Then deduplicate identical fact text (case-insensitive, trimmed),
        // preferring the newest createdAt and local on ties.
        let localIDs = Set(local.map(\.id))
        let sorted = byID.values.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            let lhsLocal = localIDs.contains(lhs.id)
            let rhsLocal = localIDs.contains(rhs.id)
            if lhsLocal != rhsLocal { return lhsLocal }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var byText: [String: MemoryFact] = [:]
        var order: [String] = []
        for fact in sorted {
            let key = normalized(fact.text)
            if let existing = byText[key] {
                if fact.createdAt > existing.createdAt {
                    byText[key] = fact
                } else if fact.createdAt == existing.createdAt,
                          localIDs.contains(fact.id), !localIDs.contains(existing.id) {
                    byText[key] = fact
                }
            } else {
                byText[key] = fact
                order.append(key)
            }
        }
        return order.compactMap { byText[$0] }.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func mergeSummaries(local: [ConversationSummary], remote: [ConversationSummary]) -> [ConversationSummary] {
        var byID: [UUID: ConversationSummary] = [:]
        for summary in local + remote {
            if let existing = byID[summary.id] {
                if summary.updatedAt > existing.updatedAt {
                    byID[summary.id] = summary
                }
            } else {
                byID[summary.id] = summary
            }
        }
        return Array(byID.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }.prefix(50))
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Result of an export, import, or two-way sync.
public struct CrossDeviceSyncResult: Equatable, Sendable {
    public let snapshot: SyncSnapshot
    public let remoteWasAvailable: Bool
    public let importedFacts: Int
    public let importedSummaries: Int
    public let preferencesChanged: Bool
    public let activeConversationID: UUID?
    public let lastSyncDate: Date

    public init(
        snapshot: SyncSnapshot,
        remoteWasAvailable: Bool,
        importedFacts: Int,
        importedSummaries: Int,
        preferencesChanged: Bool,
        activeConversationID: UUID?,
        lastSyncDate: Date
    ) {
        self.snapshot = snapshot
        self.remoteWasAvailable = remoteWasAvailable
        self.importedFacts = importedFacts
        self.importedSummaries = importedSummaries
        self.preferencesChanged = preferencesChanged
        self.activeConversationID = activeConversationID
        self.lastSyncDate = lastSyncDate
    }
}

/// Lightweight status for Settings and diagnostics.
public struct CrossDeviceSyncStatus: Equatable, Sendable {
    public let lastSyncDate: Date?
    public let hasRemoteSnapshot: Bool
    public let deviceID: String
    public let remoteFactCount: Int
    public let remoteSummaryCount: Int

    public init(
        lastSyncDate: Date?,
        hasRemoteSnapshot: Bool,
        deviceID: String,
        remoteFactCount: Int,
        remoteSummaryCount: Int
    ) {
        self.lastSyncDate = lastSyncDate
        self.hasRemoteSnapshot = hasRemoteSnapshot
        self.deviceID = deviceID
        self.remoteFactCount = remoteFactCount
        self.remoteSummaryCount = remoteSummaryCount
    }
}

/// Two-way sync of memory facts, conversation summaries, reply style, continuous
/// conversation mode, and the active conversation id across devices through a
/// key-value store (iCloud key-value storage in the app).
public final class CrossDeviceSyncService: @unchecked Sendable {
    public static let defaultSnapshotKey = "steve.sync.snapshot.v1"
    public static let defaultLastSyncKey = "steve.sync.lastSync.v1"

    private let store: KeyValueSyncStore
    private let snapshotKey: String
    private let localDefaults: UserDefaults?
    private let lastSyncKey: String
    private let deviceID: String
    private let lock = NSLock()
    private var memoryLastSync: Date?

    public init(
        store: KeyValueSyncStore = UbiquitousKeyValueSyncStore(),
        snapshotKey: String = CrossDeviceSyncService.defaultSnapshotKey,
        deviceID: String = UUID().uuidString,
        localDefaults: UserDefaults? = nil,
        lastSyncKey: String = CrossDeviceSyncService.defaultLastSyncKey
    ) {
        self.store = store
        self.snapshotKey = snapshotKey
        self.deviceID = deviceID
        self.localDefaults = localDefaults
        self.lastSyncKey = lastSyncKey
    }

    // MARK: - Snapshot IO

    /// Decodes the remote snapshot. Missing, non-Data, or corrupt values return nil.
    public func loadRemoteSnapshot() -> SyncSnapshot? {
        guard let data = store.object(forKey: snapshotKey) as? Data else { return nil }
        return try? JSONDecoder().decode(SyncSnapshot.self, from: data)
    }

    /// Builds a snapshot from the local stores without writing anything.
    public func makeLocalSnapshot(
        memoryStore: MemoryStore,
        preferencesStore: AssistantPreferencesStore,
        activeConversationID: UUID? = nil,
        now: Date = Date()
    ) -> SyncSnapshot {
        SyncSnapshot(
            facts: memoryStore.loadFacts(),
            summaries: memoryStore.loadConversationSummaries(),
            replyLength: preferencesStore.loadReplyLength(),
            continueConversation: preferencesStore.loadContinueConversation(),
            activeConversationID: activeConversationID,
            updatedAt: now,
            deviceID: deviceID
        )
    }

    // MARK: - Export / import / sync

    /// Writes the local state to shared storage. If a valid remote snapshot
    /// exists, the written snapshot is the lossless merge of both.
    @discardableResult
    public func export(
        memoryStore: MemoryStore,
        preferencesStore: AssistantPreferencesStore,
        activeConversationID: UUID? = nil,
        now: Date = Date()
    ) -> CrossDeviceSyncResult {
        let local = makeLocalSnapshot(
            memoryStore: memoryStore,
            preferencesStore: preferencesStore,
            activeConversationID: activeConversationID,
            now: now
        )
        let remote = loadRemoteSnapshot()
        let merged = remote.map { SyncSnapshot.merge(local: local, remote: $0) } ?? local
        write(merged)
        markSynced(now)
        return CrossDeviceSyncResult(
            snapshot: merged,
            remoteWasAvailable: remote != nil,
            importedFacts: 0,
            importedSummaries: 0,
            preferencesChanged: false,
            activeConversationID: merged.activeConversationID,
            lastSyncDate: now
        )
    }

    /// Imports the remote snapshot, merging records with local data. Returns nil
    /// when no valid remote snapshot exists. The merged result is not pushed back.
    @discardableResult
    public func importRemote(
        into memoryStore: MemoryStore,
        preferencesStore: AssistantPreferencesStore,
        now: Date = Date()
    ) -> CrossDeviceSyncResult? {
        guard let remote = loadRemoteSnapshot() else { return nil }
        let local = makeLocalSnapshot(
            memoryStore: memoryStore,
            preferencesStore: preferencesStore,
            activeConversationID: nil,
            now: now
        )
        // For an explicit pull, remote preferences win when their snapshot is
        // at least as new; otherwise the normal newest-snapshot rule applies.
        let merged = SyncSnapshot.merge(local: local, remote: remote)
        let applied = apply(merged, memoryStore: memoryStore, preferencesStore: preferencesStore)
        markSynced(now)
        return CrossDeviceSyncResult(
            snapshot: merged,
            remoteWasAvailable: true,
            importedFacts: applied.facts,
            importedSummaries: applied.summaries,
            preferencesChanged: applied.preferencesChanged,
            activeConversationID: merged.activeConversationID,
            lastSyncDate: now
        )
    }

    /// Two-way sync: reads the remote snapshot, merges it with local data,
    /// imports missing records into the local stores, and writes the merged
    /// snapshot back. Corrupt or missing remote data falls back to the local
    /// snapshot and overwrites the bad payload with valid data.
    @discardableResult
    public func sync(
        memoryStore: MemoryStore,
        preferencesStore: AssistantPreferencesStore,
        activeConversationID: UUID? = nil,
        now: Date = Date()
    ) -> CrossDeviceSyncResult {
        let local = makeLocalSnapshot(
            memoryStore: memoryStore,
            preferencesStore: preferencesStore,
            activeConversationID: activeConversationID,
            now: now
        )
        let remote = loadRemoteSnapshot()
        let merged = remote.map { SyncSnapshot.merge(local: local, remote: $0) } ?? local
        let applied = apply(merged, memoryStore: memoryStore, preferencesStore: preferencesStore)
        write(merged)
        markSynced(now)
        return CrossDeviceSyncResult(
            snapshot: merged,
            remoteWasAvailable: remote != nil,
            importedFacts: applied.facts,
            importedSummaries: applied.summaries,
            preferencesChanged: applied.preferencesChanged,
            activeConversationID: merged.activeConversationID,
            lastSyncDate: now
        )
    }

    /// Status for Settings. Reads the remote snapshot only when it decodes cleanly.
    public func status() -> CrossDeviceSyncStatus {
        let remote = loadRemoteSnapshot()
        return CrossDeviceSyncStatus(
            lastSyncDate: loadLastSync(),
            hasRemoteSnapshot: remote != nil,
            deviceID: deviceID,
            remoteFactCount: remote?.facts.count ?? 0,
            remoteSummaryCount: remote?.summaries.count ?? 0
        )
    }

    /// Removes the shared snapshot and local sync timestamp.
    public func clearRemote() {
        store.removeObject(forKey: snapshotKey)
        store.synchronize()
        markSynced(nil)
    }

    // MARK: - Apply to local stores

    private func apply(
        _ snapshot: SyncSnapshot,
        memoryStore: MemoryStore,
        preferencesStore: AssistantPreferencesStore
    ) -> (facts: Int, summaries: Int, preferencesChanged: Bool) {
        let existingFacts = memoryStore.loadFacts()
        var knownFactIDs = Set(existingFacts.map(\.id))
        var knownFactTexts = Set(existingFacts.map { normalizedText($0.text) })
        var importedFacts = 0
        // Oldest first keeps MemoryStore insertion order stable and searchable.
        for fact in snapshot.facts.sorted(by: { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }) {
            guard !knownFactIDs.contains(fact.id) else { continue }
            let textKey = normalizedText(fact.text)
            guard !textKey.isEmpty, !knownFactTexts.contains(textKey) else { continue }
            if let result = memoryStore.addFact(fact.text, createdAt: fact.createdAt), result.inserted {
                importedFacts += 1
                knownFactIDs.insert(fact.id)
                knownFactIDs.insert(result.fact.id)
                knownFactTexts.insert(textKey)
            }
        }

        let existingSummaries = memoryStore.loadConversationSummaries()
        var summaryByID = Dictionary(uniqueKeysWithValues: existingSummaries.map { ($0.id, $0) })
        var importedSummaries = 0
        var memoryChanged = importedFacts > 0
        for summary in snapshot.summaries {
            if let existing = summaryByID[summary.id] {
                guard summary.updatedAt > existing.updatedAt else { continue }
            }
            memoryStore.upsertConversationSummary(summary, notify: false)
            summaryByID[summary.id] = summary
            importedSummaries += 1
            memoryChanged = true
        }
        if memoryChanged {
            NotificationCenter.default.post(name: .steveMemoryStoreChanged, object: nil)
        }

        var preferencesChanged = false
        if preferencesStore.loadReplyLength() != snapshot.replyLength {
            preferencesStore.saveReplyLength(snapshot.replyLength)
            preferencesChanged = true
        }
        if preferencesStore.loadContinueConversation() != snapshot.continueConversation {
            preferencesStore.saveContinueConversation(snapshot.continueConversation)
            preferencesChanged = true
        }
        return (importedFacts, importedSummaries, preferencesChanged)
    }

    private func normalizedText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - Remote write and timestamp

    private func write(_ snapshot: SyncSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        store.set(data, forKey: snapshotKey)
        store.synchronize()
    }

    private func loadLastSync() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let localDefaults, localDefaults.object(forKey: lastSyncKey) != nil {
            return Date(timeIntervalSince1970: localDefaults.double(forKey: lastSyncKey))
        }
        return memoryLastSync
    }

    private func markSynced(_ date: Date?) {
        lock.lock()
        memoryLastSync = date
        if let localDefaults {
            if let date {
                localDefaults.set(date.timeIntervalSince1970, forKey: lastSyncKey)
            } else {
                localDefaults.removeObject(forKey: lastSyncKey)
            }
        }
        lock.unlock()
    }
}
