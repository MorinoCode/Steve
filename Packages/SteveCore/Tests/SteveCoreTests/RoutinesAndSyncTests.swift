import Foundation
import Testing
@testable import SteveCore

@Suite("Routines and cross-device sync")
struct RoutinesAndSyncTests {
    // MARK: - RoutineSplitter

    @Test("Routine splitter splits English, Persian, and Finglish separators")
    func splitterLanguages() {
        #expect(
            RoutineSplitter.split("open Safari, play music; open Notes then list my tasks")
                == ["open Safari", "play music", "open Notes", "list my tasks"]
        )
        #expect(
            RoutineSplitter.split("open Safari and then play music")
                == ["open Safari", "play music"]
        )
        #expect(
            RoutineSplitter.split("ساعت ۷ صبح آلارم بذار، بعد تقویمم رو بگو و بعد ایمیل‌هام رو خلاصه کن")
                == ["ساعت ۷ صبح آلارم بذار", "تقویمم رو بگو", "ایمیل‌هام رو خلاصه کن"]
        )
        #expect(
            RoutineSplitter.split("قفل صفحه را باز کن؛ سپس موسیقی پخش کن، بعد یادداشت بساز")
                == ["قفل صفحه را باز کن", "موسیقی پخش کن", "یادداشت بساز"]
        )
        #expect(
            RoutineSplitter.split("open calendar, sepas weather ro begu; va bad notes ro baz kon, bad timer 5 daghiqe bezar")
                == ["open calendar", "weather ro begu", "notes ro baz kon", "timer 5 daghiqe bezar"]
        )
        #expect(RoutineSplitter.split("open Safari, and play music") == ["open Safari", "play music"])
        #expect(RoutineSplitter.split("then open Safari") == ["open Safari"])
        #expect(RoutineSplitter.split("   ") == [])
        #expect(RoutineSplitter.split("open Safari then play music", maxSteps: 1) == ["open Safari"])
        #expect(RoutineSplitter.split("open Safari", maxSteps: 0).isEmpty)
    }

    @Test("Routine splitter keeps quoted text, dates, times, and grouped numbers together")
    func splitterProtectsSensitiveSpans() {
        #expect(
            RoutineSplitter.split("open \"Notes, Calendar\" then set a timer for 7:30, play music")
                == ["open \"Notes, Calendar\"", "set a timer for 7:30", "play music"]
        )
        #expect(
            RoutineSplitter.split("create event on January 5, 2026 then open Notes")
                == ["create event on January 5, 2026", "open Notes"]
        )
        #expect(
            RoutineSplitter.split("schedule meeting on 2026-01-05, open calendar")
                == ["schedule meeting on 2026-01-05", "open calendar"]
        )
        #expect(
            RoutineSplitter.split("convert 1,000 dollars, then translate hello to Persian")
                == ["convert 1,000 dollars", "translate hello to Persian"]
        )
        #expect(
            RoutineSplitter.split("\"open Safari\", \"play music\", call Mom")
                == ["open Safari", "play music", "call Mom"]
        )
        // Persian comma inside the protected date-like text is kept.
        #expect(
            RoutineSplitter.split("open Notes, then check 1,500 toman")
                == ["open Notes", "check 1,500 toman"]
        )
        // A word containing a separator word is not split.
        #expect(RoutineSplitter.split("authenticate the user then open Notes") == ["authenticate the user", "open Notes"])
        #expect(RoutineSplitter.split("بعدی رو باز کن") == ["بعدی رو باز کن"])
    }

    // MARK: - RoutineStore

    @Test("RoutineStore creates, updates, lists, finds, and deletes routines")
    func routineStoreCRUD() throws {
        let store = RoutineStore(inMemory: true)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let steps = [
            RoutineStep(label: "Open Safari", command: "open Safari"),
            RoutineStep(command: "play music"),
        ]
        let created = try #require(store.create(name: "  Morning  ", steps: steps, now: t0, notify: false))
        #expect(created.name == "Morning")
        #expect(created.steps.count == 2)
        #expect(created.steps[1].label == "play music")
        #expect(store.create(name: "   ", steps: steps, notify: false) == nil)
        #expect(store.create(name: "Empty", steps: [RoutineStep(command: "   ")], notify: false) == nil)
        #expect(store.routine(named: "morning")?.id == created.id)
        #expect(store.routine(named: "  MORNING ")?.id == created.id)
        #expect(store.routine(named: "Evening") == nil)
        #expect(store.routine(id: created.id)?.name == "Morning")

        let updated = try #require(store.update(
            id: created.id,
            name: "Morning Routine",
            steps: [RoutineStep(command: "open Notes")],
            now: t0.addingTimeInterval(60),
            notify: false
        ))
        #expect(updated.createdAt == t0)
        #expect(updated.updatedAt == t0.addingTimeInterval(60))
        #expect(store.loadRoutines().count == 1)
        #expect(store.loadRoutines().first?.name == "Morning Routine")
        #expect(store.update(id: UUID(), name: "Missing", steps: steps, notify: false) == nil)

        let second = try #require(store.create(name: "Evening", steps: [RoutineStep(command: "list tasks")], now: t0.addingTimeInterval(120), notify: false))
        #expect(store.loadRoutines().map(\.name) == ["Evening", "Morning Routine"])
        #expect(store.delete(named: "evening", notify: false)?.id == second.id)
        #expect(store.delete(id: second.id) == nil)
        #expect(store.loadRoutines().map(\.name) == ["Morning Routine"])
        #expect(store.clear(notify: false) == 1)
        #expect(store.loadRoutines().isEmpty)
        #expect(store.clear(notify: false) == 0)
    }

    @Test("RoutineStore persists in an isolated suite and enforces its limit")
    func routineStorePersistenceAndLimit() throws {
        let suite = "steve.core.tests.routines.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = RoutineStore(suiteName: suite, maxRoutines: 2)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = try #require(first.create(name: "A", steps: [RoutineStep(command: "open Safari")], now: t0, notify: false))
        let b = try #require(first.create(name: "B", steps: [RoutineStep(command: "open Notes")], now: t0.addingTimeInterval(1), notify: false))
        let c = try #require(first.create(name: "C", steps: [RoutineStep(command: "open Mail")], now: t0.addingTimeInterval(2), notify: false))
        #expect(first.loadRoutines().map(\.name) == ["C", "B"])
        #expect(first.routine(id: a.id) == nil)
        #expect(first.routine(id: b.id)?.name == "B")
        #expect(first.routine(id: c.id)?.name == "C")

        let second = RoutineStore(suiteName: suite, maxRoutines: 2)
        #expect(second.loadRoutines().map(\.name) == ["C", "B"])
        #expect(second.routine(named: "b")?.steps.first?.command == "open Notes")
    }

    @Test("RoutineStore posts a change notification when requested")
    func routineStoreNotification() async throws {
        let store = RoutineStore(inMemory: true)
        let expectation = NotificationExpectation(name: .steveRoutineStoreChanged)
        let token = NotificationCenter.default.addObserver(forName: .steveRoutineStoreChanged, object: nil, queue: nil) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        _ = store.create(name: "Silent", steps: [RoutineStep(command: "open Safari")], notify: false)
        await expectation.assertNotFulfilled()
        _ = store.create(name: "Loud", steps: [RoutineStep(command: "open Notes")])
        await expectation.wait()
        await expectation.assertFulfilledOnce()
    }

    // MARK: - Cross-device sync

    private func fact(_ text: String, id: UUID = UUID(), at time: TimeInterval) -> MemoryFact {
        MemoryFact(id: id, text: text, createdAt: Date(timeIntervalSince1970: time))
    }

    private func summary(_ id: UUID, title: String, at time: TimeInterval) -> ConversationSummary {
        ConversationSummary(
            id: id,
            title: title,
            summary: "Summary \(title)",
            highlights: [title],
            messageCount: 2,
            createdAt: Date(timeIntervalSince1970: time),
            updatedAt: Date(timeIntervalSince1970: time)
        )
    }

    @Test("SyncSnapshot merge keeps newest records and preferences")
    func snapshotMerge() throws {
        let sharedFactID = UUID()
        let sharedSummaryID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_000)
        let newDate = Date(timeIntervalSince1970: 2_000)
        let local = SyncSnapshot(
            facts: [
                fact("The user likes tea.", id: sharedFactID, at: 1_500),
                fact("The user lives in Tehran.", at: 1_200),
            ],
            summaries: [summary(sharedSummaryID, title: "Old trip", at: 1_500)],
            replyLength: .short,
            continueConversation: false,
            activeConversationID: UUID(),
            updatedAt: oldDate,
            deviceID: "local"
        )
        let remote = SyncSnapshot(
            facts: [
                fact("The user likes green tea.", id: sharedFactID, at: 1_400),
                fact("The user likes coffee.", at: 1_300),
                fact("The user lives in Tehran.", at: 1_200),
            ],
            summaries: [
                summary(sharedSummaryID, title: "New trip", at: 1_900),
                summary(UUID(), title: "Work", at: 1_100),
            ],
            replyLength: .detailed,
            continueConversation: true,
            activeConversationID: nil,
            updatedAt: newDate,
            deviceID: "remote"
        )

        let merged = SyncSnapshot.merge(local: local, remote: remote)
        #expect(merged.updatedAt == newDate)
        #expect(merged.deviceID == "remote")
        // Remote snapshot is newer, so its preferences and active conversation win.
        #expect(merged.replyLength == .detailed)
        #expect(merged.continueConversation)
        #expect(merged.activeConversationID == nil)
        // Facts are deduped by id and by text with newest createdAt winning.
        #expect(merged.facts.count == 3)
        #expect(merged.facts.first { $0.id == sharedFactID }?.text == "The user likes tea.")
        #expect(merged.facts.contains { $0.text == "The user likes coffee." })
        #expect(merged.facts.filter { $0.text == "The user lives in Tehran." }.count == 1)
        // Summaries keep the newest version by id and are sorted newest first.
        #expect(merged.summaries.count == 2)
        #expect(merged.summaries.first?.id == sharedSummaryID)
        #expect(merged.summaries.first?.title == "New trip")
        #expect(merged.summaries.last?.title == "Work")

        // Equal timestamps keep local preferences and records.
        let sameTime = SyncSnapshot(
            facts: [fact("The user likes tea.", id: sharedFactID, at: 1_500)],
            summaries: [],
            replyLength: .normal,
            continueConversation: false,
            activeConversationID: UUID(),
            updatedAt: newDate,
            deviceID: "local-new"
        )
        let tie = SyncSnapshot.merge(local: sameTime, remote: remote)
        #expect(tie.deviceID == "local-new")
        #expect(tie.replyLength == .normal)
        #expect(!tie.continueConversation)
        #expect(tie.activeConversationID == sameTime.activeConversationID)
    }

    @Test("SyncSnapshot tolerates missing optional fields and rejects invalid JSON")
    func snapshotDecoding() throws {
        let minimal = #"{"updatedAt": 1000}"#
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(SyncSnapshot.self, from: Data(minimal.utf8))
        #expect(decoded.facts.isEmpty)
        #expect(decoded.summaries.isEmpty)
        #expect(decoded.replyLength == .normal)
        #expect(decoded.continueConversation)
        #expect(decoded.activeConversationID == nil)
        #expect(decoded.deviceID == nil)
        #expect(throws: DecodingError.self) {
            _ = try decoder.decode(SyncSnapshot.self, from: Data("not json".utf8))
        }
    }

    @Test("CrossDeviceSyncService syncs facts, summaries, prefs, and active conversation")
    func crossDeviceSyncRoundTrip() throws {
        let cloud = InMemoryKeyValueSyncStore()
        let phone = CrossDeviceSyncService(store: cloud, deviceID: "phone")
        let mac = CrossDeviceSyncService(store: cloud, deviceID: "mac")
        let phoneMemory = MemoryStore(inMemory: true)
        let phonePrefs = AssistantPreferencesStore(inMemory: true)
        let macMemory = MemoryStore(inMemory: true)
        let macPrefs = AssistantPreferencesStore(inMemory: true)

        let sharedSummaryID = UUID()
        let conversationID = UUID()
        phoneMemory.addFact("The user likes tea.", createdAt: Date(timeIntervalSince1970: 100))
        phoneMemory.upsertConversationSummary(summary(sharedSummaryID, title: "Trip", at: 100), notify: false)
        phonePrefs.saveReplyLength(.short)
        phonePrefs.saveContinueConversation(false)

        let phoneResult = phone.sync(
            memoryStore: phoneMemory,
            preferencesStore: phonePrefs,
            activeConversationID: conversationID,
            now: Date(timeIntervalSince1970: 500)
        )
        #expect(!phoneResult.remoteWasAvailable)
        #expect(phoneResult.activeConversationID == conversationID)
        #expect(cloud.synchronizeCount >= 1)

        let macResult = mac.sync(
            memoryStore: macMemory,
            preferencesStore: macPrefs,
            activeConversationID: nil,
            now: Date(timeIntervalSince1970: 400)
        )
        // Remote is newer, so Mac adopts the phone's preferences and active chat.
        #expect(macResult.remoteWasAvailable)
        #expect(macResult.importedFacts == 1)
        #expect(macResult.importedSummaries == 1)
        #expect(macResult.preferencesChanged)
        #expect(macResult.activeConversationID == conversationID)
        #expect(macPrefs.loadReplyLength() == .short)
        #expect(!macPrefs.loadContinueConversation())
        #expect(macMemory.loadFacts().map(\.text) == ["The user likes tea."])
        #expect(macMemory.loadConversationSummaries().first?.title == "Trip")

        // Mac adds a fact and a newer summary, then syncs back.
        macMemory.addFact("The user lives in Tehran.", createdAt: Date(timeIntervalSince1970: 200))
        macMemory.upsertConversationSummary(summary(sharedSummaryID, title: "Trip updated", at: 600), notify: false)
        macPrefs.saveReplyLength(.detailed)
        let macPush = mac.sync(
            memoryStore: macMemory,
            preferencesStore: macPrefs,
            activeConversationID: nil,
            now: Date(timeIntervalSince1970: 700)
        )
        #expect(macPush.importedSummaries == 0)
        #expect(macPush.snapshot.facts.count == 2)

        let phonePull = phone.sync(
            memoryStore: phoneMemory,
            preferencesStore: phonePrefs,
            activeConversationID: conversationID,
            now: Date(timeIntervalSince1970: 600)
        )
        // Remote snapshot (700) is newer than local (600), so Mac preferences win.
        #expect(phonePull.remoteWasAvailable)
        #expect(phonePull.importedFacts == 1)
        #expect(phonePrefs.loadReplyLength() == .detailed)
        #expect(phonePull.activeConversationID == nil)
        #expect(phoneMemory.loadFacts().count == 2)
        #expect(phoneMemory.loadConversationSummaries().first?.title == "Trip updated")
        #expect(phonePull.snapshot.facts.filter { $0.text == "The user likes tea." }.count == 1)

        // A second sync is idempotent: no duplicate facts or summaries.
        let again = phone.sync(
            memoryStore: phoneMemory,
            preferencesStore: phonePrefs,
            activeConversationID: nil,
            now: Date(timeIntervalSince1970: 800)
        )
        #expect(again.importedFacts == 0)
        #expect(again.importedSummaries == 0)
        #expect(phoneMemory.loadFacts().count == 2)
        #expect(phoneMemory.loadConversationSummaries().count == 1)
    }

    @Test("Export and import handle snapshots independently and corrupt data safely")
    func exportImportAndCorruption() throws {
        let cloud = InMemoryKeyValueSyncStore()
        let service = CrossDeviceSyncService(store: cloud, deviceID: "mac")
        let memory = MemoryStore(inMemory: true)
        let prefs = AssistantPreferencesStore(inMemory: true)
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(service.importRemote(into: memory, preferencesStore: prefs) == nil)
        #expect(service.loadRemoteSnapshot() == nil)
        let emptyStatus = service.status()
        #expect(!emptyStatus.hasRemoteSnapshot)
        #expect(emptyStatus.remoteFactCount == 0)
        #expect(emptyStatus.lastSyncDate == nil)

        memory.addFact("The user likes green tea.", createdAt: Date(timeIntervalSince1970: 900))
        let exported = service.export(memoryStore: memory, preferencesStore: prefs, activeConversationID: nil, now: now)
        #expect(!exported.remoteWasAvailable)
        #expect(exported.lastSyncDate == now)
        #expect(service.status().hasRemoteSnapshot)
        #expect(service.status().lastSyncDate == now)
        #expect(exported.snapshot.facts.count == 1)

        // Import into a fresh device.
        let other = CrossDeviceSyncService(store: cloud, deviceID: "phone")
        let otherMemory = MemoryStore(inMemory: true)
        let otherPrefs = AssistantPreferencesStore(inMemory: true)
        let imported = try #require(other.importRemote(into: otherMemory, preferencesStore: otherPrefs, now: now.addingTimeInterval(10)))
        #expect(imported.remoteWasAvailable)
        #expect(imported.importedFacts == 1)
        #expect(otherMemory.loadFacts().map(\.text) == ["The user likes green tea."])
        // Import merges with local state and keeps the stored snapshot unchanged.
        let importedAgain = try #require(other.importRemote(into: otherMemory, preferencesStore: otherPrefs, now: now.addingTimeInterval(20)))
        #expect(importedAgain.importedFacts == 0)

        // Corrupt payload: load returns nil, status falls back, sync repairs it.
        cloud.set(Data("corrupt".utf8), forKey: CrossDeviceSyncService.defaultSnapshotKey)
        #expect(service.loadRemoteSnapshot() == nil)
        #expect(!service.status().hasRemoteSnapshot)
        let repaired = service.sync(memoryStore: memory, preferencesStore: prefs, now: now.addingTimeInterval(30))
        #expect(!repaired.remoteWasAvailable)
        #expect(service.loadRemoteSnapshot() != nil)
        #expect(service.loadRemoteSnapshot()?.facts.count == 1)

        service.clearRemote()
        #expect(service.loadRemoteSnapshot() == nil)
        #expect(service.status().lastSyncDate == nil)
    }

    @Test("Sync service persists last sync date in injected defaults and isolates devices")
    func syncPersistenceAndDeviceStatus() throws {
        let suite = "steve.core.tests.sync.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let cloud = InMemoryKeyValueSyncStore()
        let service = CrossDeviceSyncService(
            store: cloud,
            snapshotKey: "custom.snapshot",
            deviceID: "device-a",
            localDefaults: defaults,
            lastSyncKey: "custom.lastSync"
        )
        let memory = MemoryStore(inMemory: true)
        let prefs = AssistantPreferencesStore(inMemory: true)
        let now = Date(timeIntervalSince1970: 12_345)
        _ = service.sync(memoryStore: memory, preferencesStore: prefs, now: now)
        let status = service.status()
        #expect(status.deviceID == "device-a")
        #expect(status.lastSyncDate == now)
        #expect(cloud.object(forKey: "custom.snapshot") is Data)
        #expect(cloud.object(forKey: CrossDeviceSyncService.defaultSnapshotKey) == nil)

        let restarted = CrossDeviceSyncService(
            store: cloud,
            snapshotKey: "custom.snapshot",
            deviceID: "device-a",
            localDefaults: defaults,
            lastSyncKey: "custom.lastSync"
        )
        #expect(restarted.status().lastSyncDate == now)
    }
}

/// Small thread-safe notification helper for Swift Testing async tests.
private final class NotificationExpectation: @unchecked Sendable {
    private let name: Notification.Name
    private let lock = NSLock()
    private var count = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(name: Notification.Name) {
        self.name = name
    }

    func fulfill() {
        lock.lock()
        count += 1
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        if currentCount() > 0 { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if registerWaiter(continuation) {
                continuation.resume()
            }
        }
    }

    func assertNotFulfilled() async {
        try? await Task.sleep(for: .milliseconds(60))
        #expect(currentCount() == 0)
    }

    func assertFulfilledOnce() async {
        try? await Task.sleep(for: .milliseconds(60))
        #expect(currentCount() == 1)
    }

    private func currentCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// Returns true when the notification already fired before registering.
    private func registerWaiter(_ continuation: CheckedContinuation<Void, Never>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if count > 0 { return true }
        waiters.append(continuation)
        return false
    }
}
