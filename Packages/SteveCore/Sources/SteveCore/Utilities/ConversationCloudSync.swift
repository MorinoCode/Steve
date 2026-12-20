import Foundation
#if canImport(CloudKit)
import CloudKit
#endif

/// One saved conversation transcript in a form that can be compared and synced
/// across devices. `id` stays the same on every device.
public struct ConversationSnapshot: Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messagesData: Data

    public init(
        id: UUID,
        title: String,
        createdAt: Date,
        updatedAt: Date,
        messagesData: Data
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messagesData = messagesData
    }

    public var record: ConversationSyncRecord {
        ConversationSyncRecord(
            id: id,
            title: title,
            createdAt: createdAt,
            updatedAt: updatedAt,
            messagesData: messagesData,
            isDeleted: false
        )
    }
}

/// Marks a conversation that the user deleted. Tombstones are synced so other
/// devices remove the transcript instead of bringing it back.
public struct ConversationTombstone: Codable, Hashable, Sendable {
    public var id: UUID
    public var deletedAt: Date

    public init(id: UUID, deletedAt: Date = Date()) {
        self.id = id
        self.deletedAt = deletedAt
    }
}

/// One record in the remote conversation store: either a full transcript or a
/// deletion marker.
public struct ConversationSyncRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var messagesData: Data
    public var isDeleted: Bool

    public init(
        id: UUID,
        title: String,
        createdAt: Date,
        updatedAt: Date,
        messagesData: Data,
        isDeleted: Bool
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messagesData = messagesData
        self.isDeleted = isDeleted
    }

    public var snapshot: ConversationSnapshot? {
        guard !isDeleted else { return nil }
        return ConversationSnapshot(
            id: id,
            title: title,
            createdAt: createdAt,
            updatedAt: updatedAt,
            messagesData: messagesData
        )
    }

    public var tombstone: ConversationTombstone? {
        guard isDeleted else { return nil }
        return ConversationTombstone(id: id, deletedAt: updatedAt)
    }
}

/// Result of merging local conversations, local tombstones, and remote records.
/// Every list is sorted so the result is deterministic and easy to test.
public struct ConversationSyncPlan: Equatable, Sendable {
    /// Newest winning state for every live conversation.
    public var alive: [ConversationSnapshot]
    /// Winning deletion markers.
    public var tombstones: [ConversationTombstone]
    /// Conversations that should be inserted or updated in the local store.
    public var localUpserts: [ConversationSnapshot]
    /// Local conversation ids that should be removed from the local store.
    public var localDeletions: [UUID]
    /// Records that should be written to the remote store.
    public var remoteUploads: [ConversationSyncRecord]

    public init(
        alive: [ConversationSnapshot] = [],
        tombstones: [ConversationTombstone] = [],
        localUpserts: [ConversationSnapshot] = [],
        localDeletions: [UUID] = [],
        remoteUploads: [ConversationSyncRecord] = []
    ) {
        self.alive = alive
        self.tombstones = tombstones
        self.localUpserts = localUpserts
        self.localDeletions = localDeletions
        self.remoteUploads = remoteUploads
    }
}

/// Pure merge logic for full conversation sync. Newest change wins; on equal
/// timestamps a deletion wins so a deleted transcript is not resurrected.
public enum ConversationSyncMerger {
    private struct Candidate {
        var timestamp: Date
        var isDeleted: Bool
        var fromLocal: Bool
        var snapshot: ConversationSnapshot?
    }

    public static func merge(
        localAlive: [ConversationSnapshot],
        localTombstones: [ConversationTombstone],
        remote: [ConversationSyncRecord]
    ) -> ConversationSyncPlan {
        let localByID = Dictionary(localAlive.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            first.updatedAt >= second.updatedAt ? first : second
        })
        let localTombstoneByID = Dictionary(localTombstones.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            first.deletedAt >= second.deletedAt ? first : second
        })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            first.updatedAt >= second.updatedAt ? first : second
        })

        var ids = Set<UUID>()
        ids.formUnion(localByID.keys)
        ids.formUnion(localTombstoneByID.keys)
        ids.formUnion(remoteByID.keys)

        var alive: [ConversationSnapshot] = []
        var tombstones: [ConversationTombstone] = []
        var localUpserts: [ConversationSnapshot] = []
        var localDeletions: [UUID] = []
        var remoteUploads: [ConversationSyncRecord] = []

        for id in ids {
            var candidates: [Candidate] = []
            if let local = localByID[id] {
                candidates.append(Candidate(
                    timestamp: local.updatedAt,
                    isDeleted: false,
                    fromLocal: true,
                    snapshot: local
                ))
            }
            if let tombstone = localTombstoneByID[id] {
                candidates.append(Candidate(
                    timestamp: tombstone.deletedAt,
                    isDeleted: true,
                    fromLocal: true,
                    snapshot: nil
                ))
            }
            if let record = remoteByID[id] {
                candidates.append(Candidate(
                    timestamp: record.updatedAt,
                    isDeleted: record.isDeleted,
                    fromLocal: false,
                    snapshot: record.snapshot
                ))
            }
            guard let winner = bestCandidate(candidates) else { continue }
            let remoteRecord = remoteByID[id]

            if winner.isDeleted {
                let deletedAt = max(localTombstoneByID[id]?.deletedAt ?? .distantPast, winner.timestamp)
                let tombstone = ConversationTombstone(id: id, deletedAt: deletedAt)
                tombstones.append(tombstone)
                if localByID[id] != nil {
                    localDeletions.append(id)
                }
                let remoteIsCurrent = remoteRecord?.isDeleted == true
                    && (remoteRecord?.updatedAt ?? .distantPast) >= deletedAt
                if !remoteIsCurrent {
                    remoteUploads.append(ConversationSyncRecord(
                        id: id,
                        title: "",
                        createdAt: tombstone.deletedAt,
                        updatedAt: tombstone.deletedAt,
                        messagesData: Data(),
                        isDeleted: true
                    ))
                }
            } else if let snapshot = winner.snapshot {
                alive.append(snapshot)
                if let local = localByID[id] {
                    if snapshot.updatedAt > local.updatedAt {
                        localUpserts.append(snapshot)
                    }
                } else {
                    localUpserts.append(snapshot)
                }
                let remoteIsCurrent = remoteRecord?.isDeleted == false
                    && remoteRecord?.updatedAt == snapshot.updatedAt
                    && remoteRecord?.messagesData == snapshot.messagesData
                    && remoteRecord?.title == snapshot.title
                if !remoteIsCurrent {
                    remoteUploads.append(snapshot.record)
                }
            }
        }

        alive.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        tombstones.sort { lhs, rhs in
            if lhs.deletedAt != rhs.deletedAt { return lhs.deletedAt > rhs.deletedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        localUpserts.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        localDeletions.sort { $0.uuidString < $1.uuidString }
        remoteUploads.sort { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        return ConversationSyncPlan(
            alive: alive,
            tombstones: tombstones,
            localUpserts: localUpserts,
            localDeletions: localDeletions,
            remoteUploads: remoteUploads
        )
    }

    private static func bestCandidate(_ candidates: [Candidate]) -> Candidate? {
        candidates.reduce(into: nil as Candidate?) { best, candidate in
            guard let current = best else {
                best = candidate
                return
            }
            if candidate.timestamp != current.timestamp {
                if candidate.timestamp > current.timestamp { best = candidate }
                return
            }
            // Equal timestamps: deletion wins; otherwise local wins on ties.
            if candidate.isDeleted != current.isDeleted {
                if candidate.isDeleted { best = candidate }
                return
            }
            if candidate.fromLocal && !current.fromLocal {
                best = candidate
            }
        }
    }
}

/// Remote storage for conversation transcripts. Tests use an in-memory store;
/// the app uses `CloudKitConversationRemoteStore`.
public protocol ConversationRemoteStore: Sendable {
    func fetchAll() async throws -> [ConversationSyncRecord]
    func save(_ records: [ConversationSyncRecord]) async throws
}

/// In-memory remote store for tests and previews.
public final class InMemoryConversationRemoteStore: ConversationRemoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [UUID: ConversationSyncRecord] = [:]
    private var failNextSave = false
    private var failNextFetch = false

    public init() {}

    public func fetchAll() async throws -> [ConversationSyncRecord] {
        let (shouldFail, snapshot) = lock.withLock {
            let shouldFail = failNextFetch
            failNextFetch = false
            return (shouldFail, Array(records.values))
        }
        if shouldFail {
            throw ConversationSyncError.unavailable
        }
        return snapshot
    }

    public func save(_ newRecords: [ConversationSyncRecord]) async throws {
        let shouldFail = lock.withLock {
            let shouldFail = failNextSave
            failNextSave = false
            if !shouldFail {
                for record in newRecords {
                    records[record.id] = record
                }
            }
            return shouldFail
        }
        if shouldFail {
            throw ConversationSyncError.unavailable
        }
    }

    public func failNextFetchForTesting() {
        lock.withLock { failNextFetch = true }
    }

    public func failNextSaveForTesting() {
        lock.withLock { failNextSave = true }
    }

    public func record(id: UUID) -> ConversationSyncRecord? {
        lock.withLock { records[id] }
    }

    public var count: Int {
        lock.withLock { records.count }
    }
}

public enum ConversationSyncError: Error, LocalizedError, Sendable {
    case unavailable
    case invalidRecord(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "iCloud is not available right now."
        case .invalidRecord(let reason):
            return "A synced conversation record is invalid: \(reason)"
        }
    }
}

/// Stores deleted conversation ids locally until they sync and stay in the
/// remote store as tombstones.
public final class ConversationTombstoneStore: @unchecked Sendable {
    public static let defaultStorageKey = "steve.sync.conversationTombstones.v1"

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String
    private var memory: [ConversationTombstone] = []

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        storageKey: String = ConversationTombstoneStore.defaultStorageKey
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
    }

    public func load() -> [ConversationTombstone] {
        lock.lock()
        defer { lock.unlock() }
        return readLocked()
    }

    public func record(id: UUID, at date: Date = Date()) {
        lock.lock()
        var items = readLocked()
        items.removeAll { $0.id == id }
        items.append(ConversationTombstone(id: id, deletedAt: date))
        writeLocked(items)
        lock.unlock()
    }

    public func replace(with tombstones: [ConversationTombstone]) {
        lock.lock()
        writeLocked(tombstones)
        lock.unlock()
    }

    public func remove(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let removed = Set(ids)
        lock.lock()
        writeLocked(readLocked().filter { !removed.contains($0.id) })
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        writeLocked([])
        lock.unlock()
    }

    private func readLocked() -> [ConversationTombstone] {
        guard let defaults else { return memory }
        guard let data = defaults.data(forKey: storageKey),
              let items = try? JSONDecoder().decode([ConversationTombstone].self, from: data) else {
            return []
        }
        return items
    }

    private func writeLocked(_ items: [ConversationTombstone]) {
        guard let defaults else {
            memory = items
            return
        }
        if items.isEmpty {
            defaults.removeObject(forKey: storageKey)
        } else if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

#if canImport(CloudKit)
/// CloudKit private-database store for full conversation transcripts. Each
/// conversation is one `SteveConversation` record with the encoded transcript
/// in a `CKAsset`, so long chats stay under CloudKit field limits.
public final class CloudKitConversationRemoteStore: ConversationRemoteStore, @unchecked Sendable {
    public static let containerIdentifier = "iCloud.com.steve.assistant"
    public static let recordType = "SteveConversation"

    private let database: CKDatabase

    public init(
        containerIdentifier: String = CloudKitConversationRemoteStore.containerIdentifier,
        database: CKDatabase? = nil
    ) {
        self.database = database ?? CKContainer(identifier: containerIdentifier).privateCloudDatabase
    }

    public func fetchAll() async throws -> [ConversationSyncRecord] {
        let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(value: true))
        var results: [ConversationSyncRecord] = []
        var cursor: CKQueryOperation.Cursor?
        var isFirstPage = true
        repeat {
            let page: (
                matchResults: [(CKRecord.ID, Result<CKRecord, any Error>)],
                queryCursor: CKQueryOperation.Cursor?
            )
            if isFirstPage {
                page = try await database.records(
                    matching: query,
                    inZoneWith: nil,
                    desiredKeys: nil,
                    resultsLimit: 200
                )
                isFirstPage = false
            } else if let next = cursor {
                page = try await database.records(continuingMatchFrom: next, resultsLimit: 200)
            } else {
                break
            }
            for (_, match) in page.matchResults {
                if case .success(let record) = match, let decoded = Self.decode(record) {
                    results.append(decoded)
                }
            }
            cursor = page.queryCursor
        } while cursor != nil
        return results
    }

    public func save(_ records: [ConversationSyncRecord]) async throws {
        guard !records.isEmpty else { return }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SteveConversationSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var filesToRemove: [URL] = []
        defer {
            for url in filesToRemove {
                try? FileManager.default.removeItem(at: url)
            }
        }
        var cloudRecords: [CKRecord] = []
        for record in records {
            let cloudRecord = CKRecord(
                recordType: Self.recordType,
                recordID: CKRecord.ID(recordName: record.id.uuidString)
            )
            cloudRecord["conversationID"] = record.id.uuidString as CKRecordValue
            cloudRecord["title"] = record.title as CKRecordValue
            cloudRecord["createdAt"] = record.createdAt as CKRecordValue
            cloudRecord["updatedAt"] = record.updatedAt as CKRecordValue
            cloudRecord["isDeleted"] = (record.isDeleted ? 1 : 0) as CKRecordValue
            if !record.isDeleted, !record.messagesData.isEmpty {
                let fileURL = directory.appendingPathComponent("\(record.id.uuidString)-\(UUID().uuidString).bin")
                do {
                    try record.messagesData.write(to: fileURL, options: .atomic)
                    filesToRemove.append(fileURL)
                    cloudRecord["payload"] = CKAsset(fileURL: fileURL)
                } catch {
                    continue
                }
            }
            cloudRecords.append(cloudRecord)
        }
        guard !cloudRecords.isEmpty else { return }
        let result = try await database.modifyRecords(
            saving: cloudRecords,
            deleting: [],
            savePolicy: .allKeys,
            atomically: false
        )
        for (_, saveResult) in result.saveResults {
            if case .failure(let error) = saveResult {
                throw error
            }
        }
    }

    static func decode(_ record: CKRecord) -> ConversationSyncRecord? {
        let idString = (record["conversationID"] as? String) ?? record.recordID.recordName
        guard let id = UUID(uuidString: idString) else { return nil }
        let title = (record["title"] as? String) ?? ""
        let createdAt = (record["createdAt"] as? Date) ?? .distantPast
        let updatedAt = (record["updatedAt"] as? Date) ?? .distantPast
        let deletedFlag = (record["isDeleted"] as? Int64) ?? Int64((record["isDeleted"] as? Int) ?? 0)
        let isDeleted = deletedFlag != 0
        var payload = Data()
        if !isDeleted, let asset = record["payload"] as? CKAsset, let fileURL = asset.fileURL {
            payload = (try? Data(contentsOf: fileURL)) ?? Data()
        }
        return ConversationSyncRecord(
            id: id,
            title: title,
            createdAt: createdAt,
            updatedAt: updatedAt,
            messagesData: payload,
            isDeleted: isDeleted
        )
    }
}
#endif
