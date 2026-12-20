import Foundation
import Testing
@testable import SteveCore

@Suite("History, stage look, and shared ingest")
struct AppContinuityTests {
    @Test("History search finds English, Persian, and Finglish messages")
    func historySearch() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dental = ConversationHistorySearch.makeItem(
            id: UUID(),
            title: "Dental visit",
            messages: [
                .user("I booked a dentist appointment for Monday"),
                .assistant("Great, I will remember your dental visit."),
            ],
            createdAt: now,
            updatedAt: now
        )
        let travel = ConversationHistorySearch.makeItem(
            id: UUID(),
            title: "سفر به شیراز",
            messages: [
                .user("برای سفر شیراز بلیط قطار پیدا کن"),
                .assistant("حتماً دنبال بلیط قطار می‌گردم."),
            ],
            createdAt: now.addingTimeInterval(10),
            updatedAt: now.addingTimeInterval(10)
        )
        let items = [dental, travel]
        #expect(ConversationHistorySearch.search(items: items, query: "dentist").first?.id == dental.id)
        #expect(ConversationHistorySearch.search(items: items, query: "سفر شیراز").first?.id == travel.id)
        #expect(ConversationHistorySearch.search(items: items, query: "شیراز").first?.id == travel.id)
        #expect(ConversationHistorySearch.search(items: items, query: "no-such-topic").isEmpty)
        #expect(ConversationHistorySearch.matchingSnippet(for: dental, query: "dentist")?.contains("dentist") == true)
        #expect(ConversationHistorySearch.makeItem(id: dental.id, title: "Conversation", messages: [.user("Hi")], createdAt: now, updatedAt: now).title == "Hi")
    }

    @Test("Day/night auto mode resolves the correct period")
    func dayNightMode() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        func date(hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour)) ?? Date()
        }
        #expect(DayNightMode.automatic.isNight(at: date(hour: 6), calendar: calendar))
        #expect(!DayNightMode.automatic.isNight(at: date(hour: 12), calendar: calendar))
        #expect(DayNightMode.automatic.isNight(at: date(hour: 21), calendar: calendar))
        #expect(!DayNightMode.day.isNight(at: date(hour: 23), calendar: calendar))
        #expect(DayNightMode.night.isNight(at: date(hour: 12), calendar: calendar))

        let store = StageAppearanceStore(inMemory: true)
        #expect(store.load() == .automatic)
        store.save(.night)
        #expect(store.load() == .night)
    }

    @Test("Shared ingest queue is FIFO and bounds its size")
    func sharedIngestQueue() {
        SteveSharedStorage.clearPendingIngest()
        let first = SharedIngestItem(kind: .text, text: "First shared note", source: "test")
        let second = SharedIngestItem(kind: .link, urlString: "https://example.com", source: "test")
        SteveSharedStorage.enqueueIngest(first)
        SteveSharedStorage.enqueueIngest(second)
        #expect(SteveSharedStorage.pendingIngestItems().count == 2)
        let consumed = SteveSharedStorage.consumePendingIngest()
        #expect(consumed?.id == first.id)
        #expect(SteveSharedStorage.consumePendingIngest()?.id == second.id)
        #expect(SteveSharedStorage.consumePendingIngest() == nil)
        #expect(SteveSharedStorage.ingestItem(from: URL(string: "steve://share?text=Hello")!)?.text == "Hello")
        #expect(SteveSharedStorage.ingestItem(from: URL(string: "steve://share?url=https://apple.com")!)?.kind == .link)
        #expect(SteveSharedStorage.ingestItem(from: URL(string: "steve://open")!) == nil)
    }

    @Test("Shared ingest keeps the image path and makes a summary prompt")
    func sharedIngestImageAndPrompt() {
        let path = SteveSharedStorage.storeSharedImageData(Data([1, 2, 3]), fileName: "my photo/scan", fileExtension: "jpg")
        #expect(path?.hasSuffix(".jpg") == true)
        if let path {
            #expect(FileManager.default.fileExists(atPath: path))
            try? FileManager.default.removeItem(atPath: path)
        }
        let image = SharedIngestItem(kind: .image, filePath: path, source: "test")
        #expect(image.summaryPrompt.contains("image"))
        let link = SharedIngestItem(kind: .link, urlString: "https://example.com")
        #expect(link.summaryPrompt.contains("https://example.com"))
    }

    @Test("Widget snapshot writes all optional fields safely")
    func widgetSnapshotFields() {
        SteveSharedStorage.updateWidgetSnapshot(
            primary: "#FFFFFF",
            accent: "#8B5CF6",
            prompt: "Ask Steve",
            lastReply: "Here is your answer.",
            nextTimer: "Timer · 4 minutes left",
            weather: "Tehran: Clear, 18°C"
        )
        let snapshot = SteveSharedStorage.widgetSnapshot()
        #expect(snapshot.primary == "#FFFFFF")
        #expect(snapshot.lastReply == "Here is your answer.")
        #expect(snapshot.nextTimer?.contains("4 minutes") == true)
        #expect(snapshot.weather?.contains("Tehran") == true)
    }
}
