import Foundation
import Testing
import SteveCore
@testable import SteveTools

@Suite("Computer use session and journal")
struct ComputerUseSessionJournalTests {
    @Test("Session starts, counts down, expires, and stops")
    func sessionLifecycle() {
        let session = ComputerUseSession()
        let start = Date(timeIntervalSince1970: 1_000_000)
        session.start(duration: 300, now: start)
        #expect(session.isActive(now: start))
        #expect(abs(session.remainingSeconds(now: start) - 300) < 0.01)
        #expect(session.isActive(now: start.addingTimeInterval(299)))
        #expect(abs(session.remainingSeconds(now: start.addingTimeInterval(299)) - 1) < 0.01)
        #expect(!session.isActive(now: start.addingTimeInterval(301)))
        #expect(session.remainingSeconds(now: start.addingTimeInterval(301)) == 0)
        #expect(session.expirationDate() == start.addingTimeInterval(300))

        session.start(duration: 60, now: start)
        #expect(session.isActive(now: start.addingTimeInterval(30)))
        session.stop()
        #expect(!session.isActive(now: start))
        #expect(session.expirationDate() == nil)
    }

    @Test("Session clamps duration to the one-hour maximum")
    func sessionClamp() {
        let session = ComputerUseSession()
        let start = Date(timeIntervalSince1970: 2_000_000)
        session.start(duration: 99_999, now: start)
        #expect(session.isActive(now: start.addingTimeInterval(3599)))
        #expect(!session.isActive(now: start.addingTimeInterval(3601)))
    }

    @Test("Journal keeps newest records and a bounded ring buffer")
    func journalRecords() {
        let journal = ComputerUseJournal(maxRecords: 2)
        let first = journal.record(action: "click", summary: "Clicked at (1, 2)", at: Date(timeIntervalSince1970: 10))
        journal.record(action: "type", summary: "Typed 5 characters", succeeded: false, at: Date(timeIntervalSince1970: 20))
        journal.record(action: "wait", summary: "Waited 0.5 seconds", at: Date(timeIntervalSince1970: 30))
        let recent = journal.recentRecords(limit: 10)
        #expect(recent.count == 2)
        #expect(recent.map(\.action) == ["wait", "type"])
        #expect(recent.last?.succeeded == false)
        #expect(first.id != recent.first?.id)
        #expect(journal.recentRecords(limit: 1).map(\.action) == ["wait"])
        #expect(journal.recentRecords(limit: 0).isEmpty)
        journal.clearRecords()
        #expect(journal.recentRecords().isEmpty)
    }

    @Test("Journal finds the nearest OCR line and matches normalized Persian text")
    func journalScreenContext() {
        let journal = ComputerUseJournal()
        let lines = [
            ComputerUseScreenLine(centerX: 100, centerY: 100, text: "File"),
            ComputerUseScreenLine(centerX: 300, centerY: 102, text: "Settings"),
            ComputerUseScreenLine(centerX: 500, centerY: 300, text: "تنظيمات برنامه"),
        ]
        journal.updateScreen(frontmostApp: "Safari", width: 1440, height: 900, lines: lines)
        let snapshot = journal.lastScreenSnapshot()
        #expect(snapshot?.frontmostApp == "Safari")
        #expect(snapshot?.width == 1440)
        #expect(snapshot?.height == 900)
        #expect(snapshot?.lines.count == 3)

        #expect(journal.nearestLine(toX: 310, y: 110, maxDistance: 50)?.text == "Settings")
        #expect(journal.nearestLine(toX: 900, y: 800, maxDistance: 50) == nil)
        #expect(journal.nearestLine(toX: 900, y: 800)?.text == "تنظيمات برنامه")

        // Arabic yeh/kaf and ZWNJ normalize to the Persian forms used in the query.
        #expect(journal.matchingLines("تنظیمات").map(\.text) == ["تنظيمات برنامه"])
        #expect(journal.matchingLines("settings").map(\.text) == ["Settings"])
        #expect(journal.matchingLines("").isEmpty)
    }

    @Test("Journal drops empty lines and caps stored OCR lines")
    func journalLineBound() {
        let journal = ComputerUseJournal(maxLines: 2)
        let lines = [
            ComputerUseScreenLine(centerX: 1, centerY: 1, text: "One"),
            ComputerUseScreenLine(centerX: 2, centerY: 2, text: "  "),
            ComputerUseScreenLine(centerX: 3, centerY: 3, text: "Two"),
            ComputerUseScreenLine(centerX: 4, centerY: 4, text: "Three"),
        ]
        journal.updateScreen(frontmostApp: "  ", width: 100, height: 100, lines: lines)
        let snapshot = journal.lastScreenSnapshot()
        #expect(snapshot?.frontmostApp == nil)
        #expect(snapshot?.lines.map(\.text) == ["One", "Two"])
    }
}

#if os(macOS)
@Suite("MacComputerUseTool safety additions")
struct MacComputerUseSafetyToolTests {
    @Test("Schema exposes history, describe_screen, and query")
    func schema() {
        let tool = MacComputerUseTool(journal: ComputerUseJournal())
        let actions = tool.parametersSchema.properties["action"]?.enumValues ?? []
        #expect(actions.contains("history"))
        #expect(actions.contains("describe_screen"))
        #expect(actions.contains("read_screen"))
        #expect(tool.parametersSchema.properties["query"] != nil)
        #expect(tool.parametersSchema.properties["limit"] != nil)
        #expect(tool.description.contains("describe_screen"))
    }

    @Test("Action history records actions without touching permissions or input")
    func historyRecordsActions() async throws {
        let journal = ComputerUseJournal()
        let tool = MacComputerUseTool(journal: journal)
        let waited = try await tool.execute(arguments: ["action": .string("wait"), "seconds": .number(0.1)])
        #expect(!waited.isError)
        let permissions = try await tool.execute(arguments: ["action": .string("check_permissions")])
        #expect(!permissions.isError)

        let history = try await tool.execute(arguments: ["action": .string("history"), "limit": .number(10)])
        #expect(!history.isError)
        #expect(history.content.contains("check_permissions"))
        #expect(history.content.contains("wait"))
        #expect(history.content.contains("Waited 0.1 seconds"))
        #expect(history.metadata["count"] == "2")
        #expect(history.content.contains("(ok)"))
    }

    @Test("Empty history explains there are no actions yet")
    func emptyHistory() async throws {
        let tool = MacComputerUseTool(journal: ComputerUseJournal())
        let history = try await tool.execute(arguments: ["action": .string("history")])
        #expect(!history.isError)
        #expect(history.content.contains("No Mac computer-use actions"))
        #expect(history.metadata["count"] == "0")
    }

    @Test("Unknown actions and missing arguments still fail safely and are logged")
    func invalidActionsStillFail() async throws {
        let journal = ComputerUseJournal()
        let tool = MacComputerUseTool(journal: journal)
        let unknown = try await tool.execute(arguments: ["action": .string("teleport")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("teleport"))
        #expect(journal.recentRecords(limit: 5).first?.succeeded == false)

        let badHistory = try await tool.execute(arguments: ["action": .string("history"), "limit": .number(999)])
        #expect(!badHistory.isError)
        #expect(badHistory.metadata["count"] == "1")
    }

    @Test("Describe screen uses the last snapshot and puts query matches first")
    func describeScreenFromSnapshot() async throws {
        let journal = ComputerUseJournal()
        let snapshotLines = [
            ComputerUseScreenLine(centerX: 100, centerY: 100, text: "File"),
            ComputerUseScreenLine(centerX: 300, centerY: 102, text: "Settings"),
            ComputerUseScreenLine(centerX: 500, centerY: 300, text: "تنظيمات برنامه"),
        ]
        journal.updateScreen(frontmostApp: "Safari", width: 1440, height: 900, lines: snapshotLines)
        let tool = MacComputerUseTool(journal: journal)

        let summary = try await tool.execute(arguments: ["action": .string("describe_screen")])
        #expect(!summary.isError)
        #expect(summary.content.contains("Screen summary"))
        #expect(summary.content.contains("Front app: Safari"))
        #expect(summary.content.contains("1440x900"))
        #expect(summary.content.contains("OCR lines: 3"))
        #expect(summary.content.contains("File"))
        #expect(summary.metadata["front_app"] == "Safari")
        #expect(summary.metadata["matches"] == "0")

        let filtered = try await tool.execute(arguments: [
            "action": .string("describe_screen"),
            "query": .string("تنظیمات"),
        ])
        #expect(!filtered.isError)
        #expect(filtered.content.contains("1 line matches"))
        #expect(filtered.metadata["matches"] == "1")
        let firstLineIndex = try #require(filtered.content.range(of: "تنظيمات برنامه")?.lowerBound)
        let otherLineIndex = try #require(filtered.content.range(of: "- [x=100, y=100] File")?.lowerBound)
        #expect(firstLineIndex < otherLineIndex)
    }

    @Test("Query ordering preserves reading order inside each group")
    func orderedLinesHelper() {
        let lines = [
            ScreenTextLine(centerX: 1, centerY: 1, text: "alpha"),
            ScreenTextLine(centerX: 2, centerY: 2, text: "beta"),
            ScreenTextLine(centerX: 3, centerY: 3, text: "alphabet"),
            ScreenTextLine(centerX: 4, centerY: 4, text: "gamma"),
        ]
        let ordered = MacComputerUseTool.orderedLines(lines, query: "ALPHA")
        #expect(ordered.map(\.text) == ["alpha", "alphabet", "beta", "gamma"])
        #expect(MacComputerUseTool.orderedLines(lines, query: "  ").map(\.text) == lines.map(\.text))
        #expect(MacComputerUseTool.orderedLines(lines, query: "missing").map(\.text) == lines.map(\.text))
    }
}
#endif
