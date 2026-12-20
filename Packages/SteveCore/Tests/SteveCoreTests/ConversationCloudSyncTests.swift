import Foundation
import Testing
@testable import SteveCore

@Suite("Full conversation sync merge and tombstones")
struct ConversationCloudSyncTests {
    private func snapshot(
        _ id: UUID = UUID(),
        title: String = "Chat",
        at timestamp: TimeInterval,
        body: String = "hello"
    ) -> ConversationSnapshot {
        ConversationSnapshot(
            id: id,
            title: title,
            createdAt: Date(timeIntervalSince1970: 1_000),
            updatedAt: Date(timeIntervalSince1970: timestamp),
            messagesData: Data(body.utf8)
        )
    }

    @Test("Remote conversations are added locally and local new ones upload once")
    func mergeAddsAndUploads() {
        let remoteID = UUID()
        let localID = UUID()
        let remote = ConversationSyncRecord(
            id: remoteID,
            title: "From Mac",
            createdAt: Date(timeIntervalSince1970: 900),
            updatedAt: Date(timeIntervalSince1970: 2_000),
            messagesData: Data("mac messages".utf8),
            isDeleted: false
        )
        let local = snapshot(localID, title: "From iPhone", at: 2_100, body: "phone messages")
        let plan = ConversationSyncMerger.merge(
            localAlive: [local],
            localTombstones: [],
            remote: [remote]
        )
        #expect(plan.alive.count == 2)
        #expect(plan.localUpserts.map(\.id) == [remoteID])
        #expect(plan.localDeletions.isEmpty)
        #expect(plan.remoteUploads.map(\.id) == [localID])
        #expect(plan.remoteUploads.first?.messagesData == local.messagesData)

        // After the local conversation was uploaded, a second merge uploads nothing.
        let second = ConversationSyncMerger.merge(
            localAlive: [local, snapshot(remoteID, title: "From Mac", at: 2_000, body: "mac messages")],
            localTombstones: [],
            remote: [remote, local.record]
        )
        #expect(second.localUpserts.isEmpty)
        #expect(second.localDeletions.isEmpty)
        #expect(second.remoteUploads.isEmpty)
    }

    @Test("Newest transcript wins and local-only edits are uploaded")
    func newestWins() {
        let id = UUID()
        let localOld = snapshot(id, title: "Old", at: 100, body: "old")
        let remoteNew = ConversationSyncRecord(
            id: id,
            title: "Remote New",
            createdAt: Date(timeIntervalSince1970: 1_000),
            updatedAt: Date(timeIntervalSince1970: 300),
            messagesData: Data("remote new".utf8),
            isDeleted: false
        )
        let remoteWins = ConversationSyncMerger.merge(
            localAlive: [localOld],
            localTombstones: [],
            remote: [remoteNew]
        )
        #expect(remoteWins.alive.first?.title == "Remote New")
        #expect(remoteWins.localUpserts.map(\.id) == [id])
        #expect(remoteWins.remoteUploads.isEmpty)

        let localNew = snapshot(id, title: "Local New", at: 400, body: "local new")
        let localWins = ConversationSyncMerger.merge(
            localAlive: [localNew],
            localTombstones: [],
            remote: [remoteNew]
        )
        #expect(localWins.alive.first?.title == "Local New")
        #expect(localWins.localUpserts.isEmpty)
        #expect(localWins.remoteUploads.map(\.id) == [id])
        #expect(localWins.remoteUploads.first?.updatedAt == Date(timeIntervalSince1970: 400))
    }

    @Test("Deletions propagate both ways and win timestamp ties")
    func tombstones() {
        let localDeleteID = UUID()
        let remoteDeleteID = UUID()
        let tieID = UUID()
        let localAlive = [
            snapshot(localDeleteID, title: "Delete locally", at: 100),
            snapshot(remoteDeleteID, title: "Delete remotely", at: 100),
            snapshot(tieID, title: "Tie", at: 500),
        ]
        let localTombstones = [ConversationTombstone(id: localDeleteID, deletedAt: Date(timeIntervalSince1970: 200))]
        let remote = [
            ConversationSyncRecord(
                id: localDeleteID,
                title: "Delete locally",
                createdAt: Date(timeIntervalSince1970: 1_000),
                updatedAt: Date(timeIntervalSince1970: 100),
                messagesData: Data("old".utf8),
                isDeleted: false
            ),
            ConversationSyncRecord(
                id: remoteDeleteID,
                title: "",
                createdAt: Date(timeIntervalSince1970: 300),
                updatedAt: Date(timeIntervalSince1970: 300),
                messagesData: Data(),
                isDeleted: true
            ),
            ConversationSyncRecord(
                id: tieID,
                title: "",
                createdAt: Date(timeIntervalSince1970: 500),
                updatedAt: Date(timeIntervalSince1970: 500),
                messagesData: Data(),
                isDeleted: true
            ),
        ]
        let plan = ConversationSyncMerger.merge(
            localAlive: localAlive,
            localTombstones: localTombstones,
            remote: remote
        )
        #expect(plan.alive.isEmpty)
        #expect(Set(plan.localDeletions) == Set([localDeleteID, remoteDeleteID, tieID]))
        #expect(Set(plan.tombstones.map(\.id)) == Set([localDeleteID, remoteDeleteID, tieID]))
        // Only the local tombstone that the remote store does not have yet uploads.
        #expect(plan.remoteUploads.map(\.id) == [localDeleteID])
        #expect(plan.remoteUploads.first?.isDeleted == true)
        #expect(plan.remoteUploads.first?.messagesData.isEmpty == true)

        // A remote tombstone older than a local edit must not delete the newer local chat.
        let revivedID = UUID()
        let revived = ConversationSyncMerger.merge(
            localAlive: [snapshot(revivedID, title: "Still here", at: 900)],
            localTombstones: [],
            remote: [ConversationSyncRecord(
                id: revivedID,
                title: "",
                createdAt: Date(timeIntervalSince1970: 100),
                updatedAt: Date(timeIntervalSince1970: 200),
                messagesData: Data(),
                isDeleted: true
            )]
        )
        #expect(revived.alive.map(\.id) == [revivedID])
        #expect(revived.localDeletions.isEmpty)
        #expect(revived.remoteUploads.map(\.id) == [revivedID])
        #expect(revived.tombstones.isEmpty)
    }

    @Test("Tombstone store persists in an isolated suite and replaces merged state")
    func tombstoneStore() {
        let suite = "steve.core.tests.tombstones.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ConversationTombstoneStore(suiteName: suite)
        #expect(store.load().isEmpty)
        let id = UUID()
        let at = Date(timeIntervalSince1970: 42)
        store.record(id: id, at: at)
        store.record(id: id, at: at.addingTimeInterval(5))
        #expect(store.load().count == 1)
        #expect(store.load().first?.deletedAt == at.addingTimeInterval(5))

        let restarted = ConversationTombstoneStore(suiteName: suite)
        #expect(restarted.load().map(\.id) == [id])

        let otherID = UUID()
        restarted.replace(with: [
            ConversationTombstone(id: id, deletedAt: at),
            ConversationTombstone(id: otherID, deletedAt: at),
        ])
        #expect(restarted.load().count == 2)
        restarted.remove(ids: [id])
        #expect(restarted.load().map(\.id) == [otherID])
        restarted.clear()
        #expect(restarted.load().isEmpty)
        #expect(defaults.data(forKey: ConversationTombstoneStore.defaultStorageKey) == nil)
    }

    @Test("In-memory remote store round-trips records and can fail on purpose")
    func remoteStore() async throws {
        let store = InMemoryConversationRemoteStore()
        let id = UUID()
        let record = ConversationSyncRecord(
            id: id,
            title: "Trip",
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20),
            messagesData: Data("transcript".utf8),
            isDeleted: false
        )
        try await store.save([record])
        #expect(store.count == 1)
        #expect(try await store.fetchAll() == [record])
        store.failNextSaveForTesting()
        await #expect(throws: ConversationSyncError.self) {
            try await store.save([record])
        }
        store.failNextFetchForTesting()
        await #expect(throws: ConversationSyncError.self) {
            _ = try await store.fetchAll()
        }
    }
}
