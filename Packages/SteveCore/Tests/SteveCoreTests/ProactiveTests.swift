import Foundation
import Testing
@testable import SteveCore

@Suite("Proactive follow-ups and briefings")
struct ProactiveTests {
    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let calendar = utcCalendar()
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    @Test("Follow-up store adds, sorts, completes, notifies, deletes, and clears")
    func followUpStore() throws {
        let store = ProactiveStore(inMemory: true)
        let now = utcDate(2026, 12, 18, 9, 0)
        let later = now.addingTimeInterval(7200)
        let sooner = now.addingTimeInterval(1800)

        let first = try #require(store.addFollowUp(text: "  Send report  ", dueDate: later, source: "chat", createdAt: now))
        #expect(first.text == "Send report")
        #expect(first.source == "chat")
        #expect(!first.isCompleted)
        let second = try #require(store.addFollowUp(text: "Call Ali", dueDate: sooner, createdAt: now))
        #expect(store.addFollowUp(text: "   ", dueDate: now) == nil)
        #expect(store.addFollowUp(text: String(repeating: "x", count: 501), dueDate: now) == nil)

        #expect(store.listFollowUps().map(\.id) == [second.id, first.id])
        #expect(store.findFollowUps(matching: "report").map(\.id) == [first.id])
        #expect(store.findFollowUps(matching: "ali").map(\.id) == [second.id])
        #expect(store.followUp(id: first.id)?.text == "Send report")

        #expect(store.dueFollowUps(at: now).isEmpty)
        #expect(store.dueFollowUps(at: sooner).map(\.id) == [second.id])
        #expect(store.dueFollowUps(at: later).map(\.id) == [second.id, first.id])

        let notified = try #require(store.markNotified(id: second.id, at: sooner))
        #expect(notified.notifiedAt == sooner)
        #expect(store.dueFollowUps(at: later).map(\.id) == [first.id])
        #expect(store.dueFollowUps(at: later, includeAlreadyNotified: true).map(\.id) == [second.id, first.id])

        let completed = try #require(store.completeFollowUp(id: first.id, at: later))
        #expect(completed.completedAt == later)
        #expect(store.completeFollowUp(id: first.id, at: later.addingTimeInterval(10))?.completedAt == later)
        #expect(store.dueFollowUps(at: later).isEmpty)
        #expect(store.listFollowUps().map(\.id) == [second.id])
        #expect(store.listFollowUps(includeCompleted: true).map(\.id) == [second.id, first.id])

        #expect(store.clearCompletedFollowUps() == 1)
        #expect(store.listFollowUps(includeCompleted: true).map(\.id) == [second.id])
        #expect(store.deleteFollowUp(id: second.id)?.text == "Call Ali")
        #expect(store.deleteFollowUp(id: second.id) == nil)
        #expect(store.listFollowUps(includeCompleted: true).isEmpty)
    }

    @Test("Proactive store persists follow-ups and briefing preferences in an isolated suite")
    func persistentStore() throws {
        let suite = "steve.core.tests.proactive.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = ProactiveStore(suiteName: suite)
        #expect(first.loadBriefingPreferences() == .default)
        first.saveBriefingPreferences(
            BriefingPreferences(
                enabled: true,
                morningHour: 7,
                morningMinute: 15,
                eveningHour: 21,
                eveningMinute: 30,
                includeWeather: false,
                includeCalendar: true,
                includeTasks: true,
                includeInbox: true
            )
        )
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let added = try #require(first.addFollowUp(text: "Buy milk", dueDate: due))

        let second = ProactiveStore(suiteName: suite)
        let prefs = second.loadBriefingPreferences()
        #expect(prefs.morningHour == 7)
        #expect(prefs.morningMinute == 15)
        #expect(prefs.eveningHour == 21)
        #expect(prefs.eveningMinute == 30)
        #expect(!prefs.includeWeather)
        #expect(prefs.includeInbox)
        #expect(prefs.morningTimeText == "07:15")
        #expect(prefs.eveningTimeText == "21:30")
        #expect(second.listFollowUps().map(\.id) == [added.id])
    }

    @Test("Briefing preferences clamp invalid clock values")
    func preferenceSanitizing() {
        let prefs = BriefingPreferences(
            morningHour: 30,
            morningMinute: -5,
            eveningHour: -2,
            eveningMinute: 99
        )
        #expect(prefs.morningHour == 23)
        #expect(prefs.morningMinute == 0)
        #expect(prefs.eveningHour == 0)
        #expect(prefs.eveningMinute == 59)
        #expect(prefs.sanitized() == prefs)
        #expect(BriefingPreferences.default.morningTimeText == "08:00")
        #expect(BriefingPreferences.default.eveningTimeText == "20:00")
    }

    @Test("Planner returns briefings only inside the window and once per day")
    func briefingWindows() {
        let calendar = utcCalendar()
        let prefs = BriefingPreferences(enabled: true, morningHour: 8, morningMinute: 0, eveningHour: 20, eveningMinute: 0)

        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 7, 59), preferences: prefs, calendar: calendar) == nil)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 8, 0), preferences: prefs, calendar: calendar) == .morning)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 11, 59), preferences: prefs, calendar: calendar) == .morning)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 12, 0), preferences: prefs, calendar: calendar) == nil)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 20, 30), preferences: prefs, calendar: calendar) == .evening)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 23, 59), preferences: prefs, calendar: calendar) == .evening)
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 0, 1), preferences: prefs, calendar: calendar) == nil)

        let delivered = utcDate(2026, 12, 18, 8, 10)
        #expect(ProactivePlanner.briefingPeriod(
            at: utcDate(2026, 12, 18, 8, 30),
            preferences: prefs,
            lastDelivered: delivered,
            calendar: calendar
        ) == nil)
        #expect(ProactivePlanner.briefingPeriod(
            at: utcDate(2026, 12, 19, 8, 30),
            preferences: prefs,
            lastDelivered: delivered,
            calendar: calendar
        ) == .morning)

        var disabled = prefs
        disabled.enabled = false
        #expect(ProactivePlanner.briefingPeriod(at: utcDate(2026, 12, 18, 8, 30), preferences: disabled, calendar: calendar) == nil)
        #expect(ProactivePlanner.nextBriefing(after: utcDate(2026, 12, 18, 8, 30), preferences: disabled, calendar: calendar) == nil)
    }

    @Test("Planner combines due follow-ups and next briefing time")
    func plannerPlanAndNext() throws {
        let calendar = utcCalendar()
        let prefs = BriefingPreferences(enabled: true, morningHour: 8, morningMinute: 0, eveningHour: 20, eveningMinute: 0)
        let now = utcDate(2026, 12, 18, 8, 15)
        let dueItem = FollowUpItem(text: "Send invoice", dueDate: utcDate(2026, 12, 18, 8, 0))
        let laterItem = FollowUpItem(text: "Plan trip", dueDate: utcDate(2026, 12, 18, 18, 0))
        let notifiedItem = FollowUpItem(text: "Old item", dueDate: utcDate(2026, 12, 18, 7, 0), notifiedAt: utcDate(2026, 12, 18, 7, 5))
        let completedItem = FollowUpItem(
            text: "Done item",
            dueDate: utcDate(2026, 12, 18, 7, 30),
            completedAt: utcDate(2026, 12, 18, 7, 45)
        )

        let plan = ProactivePlanner.plan(
            items: [dueItem, laterItem, notifiedItem, completedItem],
            preferences: prefs,
            at: now,
            calendar: calendar
        )
        #expect(plan.dueFollowUps.map(\.text) == ["Send invoice"])
        #expect(plan.briefingPeriod == .morning)
        #expect(!plan.isEmpty)

        let emptyPlan = ProactivePlanner.plan(
            items: [],
            preferences: prefs,
            at: utcDate(2026, 12, 18, 15, 0),
            calendar: calendar
        )
        #expect(emptyPlan.isEmpty)

        let nextMorning = try #require(ProactivePlanner.nextBriefing(after: now, preferences: prefs, calendar: calendar))
        #expect(nextMorning.period == .evening)
        #expect(nextMorning.date == utcDate(2026, 12, 18, 20, 0))

        let nextDay = try #require(ProactivePlanner.nextBriefing(after: utcDate(2026, 12, 18, 21, 0), preferences: prefs, calendar: calendar))
        #expect(nextDay.period == .morning)
        #expect(nextDay.date == utcDate(2026, 12, 19, 8, 0))
    }

    @Test("Follow-up date parser accepts absolute, relative, and day phrases")
    func dateParsing() throws {
        let calendar = utcCalendar()
        let now = utcDate(2026, 12, 18, 9, 0)

        #expect(ProactiveDateParser.parse("2026-12-19 09:30", now: now, calendar: calendar) == utcDate(2026, 12, 19, 9, 30))
        #expect(ProactiveDateParser.parse("2026-12-20", now: now, calendar: calendar) == utcDate(2026, 12, 20, 0, 0))
        let iso = ISO8601DateFormatter().string(from: utcDate(2026, 12, 21, 14, 0))
        #expect(ProactiveDateParser.parse(iso, now: now, calendar: calendar) == utcDate(2026, 12, 21, 14, 0))

        #expect(ProactiveDateParser.parse("in 2 hours", now: now, calendar: calendar) == now.addingTimeInterval(7200))
        #expect(ProactiveDateParser.parse("in 30 minutes", now: now, calendar: calendar) == now.addingTimeInterval(1800))
        #expect(ProactiveDateParser.parse("45 mins", now: now, calendar: calendar) == now.addingTimeInterval(2700))
        #expect(ProactiveDateParser.parse("in 2 days", now: now, calendar: calendar) == now.addingTimeInterval(2 * 86_400))

        #expect(ProactiveDateParser.parse("tomorrow 9 am", now: now, calendar: calendar) == utcDate(2026, 12, 19, 9, 0))
        #expect(ProactiveDateParser.parse("tomorrow at 8:15 pm", now: now, calendar: calendar) == utcDate(2026, 12, 19, 20, 15))
        #expect(ProactiveDateParser.parse("tomorrow", now: now, calendar: calendar) == utcDate(2026, 12, 19, 9, 0))
        #expect(ProactiveDateParser.parse("today 18:30", now: now, calendar: calendar) == utcDate(2026, 12, 18, 18, 30))

        #expect(ProactiveDateParser.parse("", now: now, calendar: calendar) == nil)
        #expect(ProactiveDateParser.parse("someday soon", now: now, calendar: calendar) == nil)
        #expect(ProactiveDateParser.parse("tomorrow at 99:99", now: now, calendar: calendar) == nil)
    }
}
