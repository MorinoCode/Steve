import Foundation
import Testing
import SteveCore
@testable import SteveTools

@Suite("Proactive tool")
struct ProactiveToolTests {
    private struct StubTool: SteveTool {
        let id: String
        let name: String
        let output: ToolOutput
        let shouldThrow: Bool

        init(id: String, output: ToolOutput, shouldThrow: Bool = false) {
            self.id = id
            self.name = id
            self.output = output
            self.shouldThrow = shouldThrow
        }

        var description: String { "Stub \(id)" }
        var parametersSchema: ToolJSONSchema { .object() }

        func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
            if shouldThrow {
                throw ToolExecutionError.executionFailed("boom")
            }
            return output
        }
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return utcCalendar().date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    @Test("Follow-ups can be added, listed, completed, deleted, and rejected when invalid")
    func followUpLifecycle() async throws {
        let store = ProactiveStore(inMemory: true)
        let now = utcDate(2026, 12, 18, 9, 0)
        let calendar = utcCalendar()
        let tool = ProactiveTool(store: store, now: { now }, calendar: calendar)

        let missing = try await tool.execute(arguments: ["action": .string("add_followup"), "text": .string("Call Ali")])
        #expect(missing.isError)
        let badDue = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Call Ali"),
            "due": .string("someday"),
        ])
        #expect(badDue.isError)
        let badSeconds = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Call Ali"),
            "due_seconds": .number(0),
        ])
        #expect(badSeconds.isError)

        let added = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Send report"),
            "due": .string("tomorrow 9:30 am"),
            "source": .string("meeting"),
        ])
        #expect(!added.isError)
        #expect(added.metadata["text"] == "Send report")
        #expect(added.metadata["dueDate"] == "2026-12-19T09:30:00Z")
        #expect(added.metadata["source"] == "meeting")
        let firstID = try #require(added.metadata["id"])

        let relative = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Stretch"),
            "due_seconds": .number(1800),
        ])
        #expect(!relative.isError)
        #expect(relative.metadata["dueDate"] == "2026-12-18T09:30:00Z")

        let list = try await tool.execute(arguments: ["action": .string("list_followups")])
        #expect(!list.isError)
        #expect(list.metadata["count"] == "2")
        #expect(list.metadata["open"] == "2")
        #expect(list.content.contains("Follow-ups:"))
        #expect(list.content.contains("Send report"))

        let completed = try await tool.execute(arguments: [
            "action": .string("complete_followup"),
            "query": .string("Send report"),
        ])
        #expect(!completed.isError)
        #expect(completed.content == "Marked follow-up done: 'Send report'.")
        #expect(completed.metadata["id"] == firstID)

        let completedAgain = try await tool.execute(arguments: [
            "action": .string("complete_followup"),
            "id": .string(firstID),
        ])
        #expect(!completedAgain.isError)
        #expect(completedAgain.metadata["alreadyCompleted"] == "true")

        let secondAdded = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Send invoice"),
            "due": .string("2026-12-18 18:00"),
        ])
        #expect(!secondAdded.isError)
        let thirdAdded = try await tool.execute(arguments: [
            "action": .string("add_followup"),
            "text": .string("Send budget"),
            "due": .string("2026-12-18 19:00"),
        ])
        #expect(!thirdAdded.isError)
        let ambiguous = try await tool.execute(arguments: [
            "action": .string("complete_followup"),
            "query": .string("Send"),
        ])
        #expect(ambiguous.isError)
        #expect(ambiguous.content.contains("More than one follow-up"))

        let completedList = try await tool.execute(arguments: [
            "action": .string("list_followups"),
            "include_completed": .bool(true),
        ])
        #expect(completedList.metadata["count"] == "4")
        #expect(completedList.content.contains("done"))

        let badID = try await tool.execute(arguments: [
            "action": .string("delete_followup"),
            "id": .string("not-a-uuid"),
        ])
        #expect(badID.isError)

        let deleted = try await tool.execute(arguments: [
            "action": .string("delete_followup"),
            "query": .string("invoice"),
        ])
        #expect(!deleted.isError)
        #expect(deleted.content == "Deleted follow-up: 'Send invoice'.")

        let missingDelete = try await tool.execute(arguments: [
            "action": .string("delete_followup"),
            "query": .string("invoice"),
        ])
        #expect(missingDelete.isError)

        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
    }

    @Test("Morning briefing composes tool output and follow-ups with graceful fallback")
    func briefingComposition() async throws {
        let store = ProactiveStore(inMemory: true)
        let now = utcDate(2026, 12, 18, 8, 30)
        let calendar = utcCalendar()
        store.addFollowUp(text: "Send report", dueDate: utcDate(2026, 12, 18, 9, 0), createdAt: now)

        let weather = StubTool(id: "weather", output: .success("Weather in Tehran: Clear, 21°C, feels like 20°C."))
        let calendarTool = StubTool(
            id: "calendar",
            output: .success("Upcoming events:\n• 10:00 — Standup\n• 14:00 — Design review")
        )
        let notes = StubTool(id: "notes_tasks", output: .success("Your tasks:\n• [ ] Finish report\n• [x] Buy milk"))
        let timer = StubTool(id: "timer", output: .success("No active timers or alarms."))
        let inbox = StubTool(id: "inbox", output: .success("Recent emails (1):\n• Ali — Project update"))

        let tool = ProactiveTool(
            store: store,
            tools: [weather, calendarTool, notes, timer, inbox],
            now: { now },
            calendar: calendar
        )
        let briefing = try await tool.execute(arguments: ["action": .string("briefing"), "period": .string("morning")])
        #expect(!briefing.isError)
        #expect(briefing.content.contains("Good morning"))
        #expect(briefing.content.contains("Friday, December 18"))
        #expect(briefing.content.contains("Send report at 09:00"))
        #expect(briefing.content.contains("Weather: Weather in Tehran: Clear, 21°C"))
        #expect(briefing.content.contains("Calendar: Upcoming events: 10:00 — Standup"))
        #expect(briefing.content.contains("Tasks: Your tasks:"))
        #expect(briefing.content.contains("Finish report"))
        #expect(!briefing.content.contains("No active timers"))
        #expect(!briefing.content.contains("Recent emails"))
        #expect(briefing.metadata["period"] == "morning")
        #expect(briefing.metadata["sections"] == "followups,weather,calendar,tasks")
        #expect(briefing.metadata["unavailable"] == "")
        #expect(briefing.metadata["dueFollowUps"] == "1")

        let autoEvening = try await tool.execute(arguments: [
            "action": .string("briefing"),
            "period": .string("auto"),
            "city": .string("Shiraz"),
        ])
        #expect(autoEvening.metadata["period"] == "morning")
        #expect(!autoEvening.isError)

        let badPeriod = try await tool.execute(arguments: [
            "action": .string("briefing"),
            "period": .string("midnight"),
        ])
        #expect(badPeriod.isError)
    }

    @Test("Briefing skips failed and missing tools and respects include flags")
    func briefingDegradesGracefully() async throws {
        let store = ProactiveStore(inMemory: true)
        let now = utcDate(2026, 12, 18, 21, 0)
        let calendar = utcCalendar()
        store.saveBriefingPreferences(
            BriefingPreferences(
                enabled: true,
                includeWeather: true,
                includeCalendar: true,
                includeTasks: true,
                includeInbox: true
            )
        )
        let throwing = StubTool(id: "weather", output: .success("unused"), shouldThrow: true)
        let failing = StubTool(id: "calendar", output: .failure("Calendar permission is off."))
        let emptyTasks = StubTool(id: "notes_tasks", output: .success("Your task list is empty."))

        let tool = ProactiveTool(
            store: store,
            tools: [throwing, failing, emptyTasks],
            now: { now },
            calendar: calendar
        )
        let briefing = try await tool.execute(arguments: ["action": .string("briefing")])
        #expect(!briefing.isError)
        #expect(briefing.content.contains("Good evening"))
        #expect(briefing.content.contains("Follow-ups: none due today."))
        #expect(briefing.content.contains("Nothing else needs your attention right now."))
        #expect(!briefing.content.contains("unused"))
        #expect(briefing.metadata["period"] == "evening")
        #expect(briefing.metadata["unavailable"] == "weather,calendar,inbox")
        #expect(briefing.metadata["sections"] == "")

        store.saveBriefingPreferences(
            BriefingPreferences(
                enabled: true,
                morningHour: 6,
                morningMinute: 45,
                eveningHour: 22,
                eveningMinute: 15,
                includeWeather: false,
                includeCalendar: false,
                includeTasks: false,
                includeInbox: true
            )
        )
        let withOnlyInbox = ProactiveTool(store: store, tools: [failing], now: { now }, calendar: calendar)
        let onlyInbox = try await withOnlyInbox.execute(arguments: ["action": .string("briefing"), "period": .string("evening")])
        #expect(onlyInbox.metadata["unavailable"] == "inbox")
        #expect(!onlyInbox.content.contains("Weather:"))
        #expect(!onlyInbox.content.contains("Calendar:"))
    }

    @Test("Briefing settings read and update hours and inclusion flags")
    func briefingSettings() async throws {
        let store = ProactiveStore(inMemory: true)
        let now = utcDate(2026, 12, 18, 8, 0)
        let tool = ProactiveTool(store: store, now: { now }, calendar: utcCalendar())

        let initial = try await tool.execute(arguments: ["action": .string("get_briefing")])
        #expect(!initial.isError)
        #expect(initial.metadata["enabled"] == "true")
        #expect(initial.metadata["morningTime"] == "08:00")
        #expect(initial.metadata["eveningTime"] == "20:00")
        #expect(initial.metadata["includeWeather"] == "true")
        #expect(initial.metadata["includeInbox"] == "false")
        #expect(initial.content.contains("Scheduled briefings are on."))

        let invalidHour = try await tool.execute(arguments: [
            "action": .string("set_briefing"),
            "morning_hour": .number(25),
        ])
        #expect(invalidHour.isError)
        let invalidTime = try await tool.execute(arguments: [
            "action": .string("set_briefing"),
            "evening_time": .string("25:99"),
        ])
        #expect(invalidTime.isError)

        let updated = try await tool.execute(arguments: [
            "action": .string("set_briefing"),
            "enabled": .bool(true),
            "morning_hour": .number(7),
            "morning_minute": .number(15),
            "evening_time": .string("21:30"),
            "include_weather": .bool(false),
            "include_inbox": .bool(true),
        ])
        #expect(!updated.isError)
        #expect(updated.metadata["morningTime"] == "07:15")
        #expect(updated.metadata["eveningTime"] == "21:30")
        #expect(updated.metadata["includeWeather"] == "false")
        #expect(updated.metadata["includeInbox"] == "true")
        #expect(updated.content.contains("Briefing settings saved."))

        let prefs = store.loadBriefingPreferences()
        #expect(prefs.morningHour == 7)
        #expect(prefs.morningMinute == 15)
        #expect(prefs.eveningHour == 21)
        #expect(prefs.eveningMinute == 30)
        #expect(!prefs.includeWeather)
        #expect(prefs.includeInbox)
        #expect(prefs.includeCalendar)
        #expect(prefs.includeTasks)

        let off = try await tool.execute(arguments: [
            "action": .string("set_briefing"),
            "enabled": .bool(false),
        ])
        #expect(!off.isError)
        #expect(off.metadata["enabled"] == "false")
        #expect(off.content.contains("Briefings are off"))
    }
}

@Suite("Language coach tool")
struct LanguageCoachToolTests {
    @Test("Correction rules fix common learner errors with explanations")
    func correctionRules() {
        let age = EnglishCoachCorrections.review("i have 20 years old")
        #expect(age.corrected == "I am 20 years old.")
        #expect(age.changed)
        #expect(age.corrections.contains { $0.explanation.contains("age") })
        #expect(age.corrections.contains { $0.explanation.contains("“I”") })

        let thirdPerson = EnglishCoachCorrections.review("he go to school every day")
        #expect(thirdPerson.corrected == "He goes to school every day.")
        #expect(thirdPerson.corrections.contains { $0.explanation.contains("he, she, or it") })

        let irregular = EnglishCoachCorrections.review("I didn't went to the party")
        #expect(irregular.corrected == "I didn't go to the party.")
        #expect(irregular.corrections.contains { $0.explanation.contains("base verb") })

        let article = EnglishCoachCorrections.review("a apple")
        #expect(article.corrected == "An apple.")
        let consonant = EnglishCoachCorrections.review("an book")
        #expect(consonant.corrected == "A book.")
        let vowelException = EnglishCoachCorrections.review("a university")
        #expect(vowelException.corrected == "A university.")
        let silentH = EnglishCoachCorrections.review("a hour")
        #expect(silentH.corrected == "An hour.")

        let agree = EnglishCoachCorrections.review("I am not agree")
        #expect(agree.corrected == "I do not agree.")
        let comparative = EnglishCoachCorrections.review("this is more better")
        #expect(comparative.corrected == "This is better.")
        let discuss = EnglishCoachCorrections.review("we discuss about the plan")
        #expect(discuss.corrected == "We discuss the plan.")
        let plural = EnglishCoachCorrections.review("I need informations and advices")
        #expect(plural.corrected == "I need information and advice.")
        let very = EnglishCoachCorrections.review("I very like tea")
        #expect(very.corrected == "I really like tea.")
        let spacing = EnglishCoachCorrections.review("Hello ,  world !")
        #expect(spacing.corrected == "Hello, world!")

        let clean = EnglishCoachCorrections.review("I like green tea.")
        #expect(!clean.changed)
        #expect(clean.corrected == "I like green tea.")
        #expect(clean.corrections.isEmpty)
        #expect(EnglishCoachCorrections.review("   ").corrections.isEmpty)
    }

    @Test("Language coach starts practice, checks text, tips, and reports progress")
    func coachFlow() async throws {
        let store = LanguageCoachStore(inMemory: true)
        let tool = LanguageCoachTool(store: store)

        let start = try await tool.execute(arguments: [
            "action": .string("start"),
            "level": .string("intermediate"),
        ])
        #expect(!start.isError)
        #expect(start.metadata["level"] == "intermediate")
        #expect(start.metadata["sessionsStarted"] == "1")
        #expect(start.metadata["prompt"]?.isEmpty == false)
        #expect(start.content.contains("intermediate"))

        let wrongLevel = try await tool.execute(arguments: [
            "action": .string("start"),
            "level": .string("expert"),
        ])
        #expect(!wrongLevel.isError)
        #expect(wrongLevel.metadata["level"] == "beginner")
        #expect(wrongLevel.metadata["sessionsStarted"] == "2")

        let check = try await tool.execute(arguments: [
            "action": .string("check"),
            "text": .string("he have a apple"),
        ])
        #expect(!check.isError)
        #expect(check.metadata["changed"] == "true")
        #expect(check.metadata["corrected"] == "He has an apple.")
        #expect(check.content.contains("A more natural version: “He has an apple.”"))
        #expect(check.content.contains("Notes:"))
        #expect(check.metadata["checks"] == "1")
        #expect(check.metadata["cleanChecks"] == "0")
        let issues = Int(check.metadata["issues"] ?? "0") ?? 0
        #expect(issues >= 2)

        let clean = try await tool.execute(arguments: [
            "action": .string("check"),
            "text": .string("This is a book."),
        ])
        #expect(!clean.isError)
        #expect(clean.metadata["changed"] == "false")
        #expect(clean.metadata["cleanChecks"] == "1")
        #expect(clean.content.contains("That sounds natural"))
        #expect(clean.content.contains("No corrections needed"))

        let missing = try await tool.execute(arguments: ["action": .string("check")])
        #expect(missing.isError)
        let tooLong = try await tool.execute(arguments: [
            "action": .string("check"),
            "text": .string(String(repeating: "x", count: 4001)),
        ])
        #expect(tooLong.isError)

        let tip = try await tool.execute(arguments: ["action": .string("tip")])
        #expect(!tip.isError)
        #expect(tip.content.contains("English tip:"))
        #expect(tip.metadata["count"] == "6")

        let progress = try await tool.execute(arguments: ["action": .string("progress")])
        #expect(!progress.isError)
        #expect(progress.metadata["sessionsStarted"] == "2")
        #expect(progress.metadata["checks"] == "2")
        #expect(progress.metadata["cleanChecks"] == "1")
        #expect(progress.metadata["level"] == "beginner")
        #expect(progress.metadata["cleanRate"] == "50")
        #expect(progress.content.contains("English practice progress:"))

        let unknown = try await tool.execute(arguments: ["action": .string("dance")])
        #expect(unknown.isError)
    }

    @Test("Language coach progress persists in an isolated suite")
    func coachPersistence() async throws {
        let suite = "steve.tools.tests.coach.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = LanguageCoachTool(store: LanguageCoachStore(suiteName: suite))
        _ = try await first.execute(arguments: ["action": .string("start"), "level": .string("advanced")])
        _ = try await first.execute(arguments: ["action": .string("check"), "text": .string("I like tea.")])

        let second = LanguageCoachTool(store: LanguageCoachStore(suiteName: suite))
        let progress = try await second.execute(arguments: ["action": .string("progress")])
        #expect(progress.metadata["sessionsStarted"] == "1")
        #expect(progress.metadata["checks"] == "1")
        #expect(progress.metadata["level"] == "advanced")
    }
}

@Suite("Games tool")
struct GamesToolTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeTool(store: GamesStore) -> GamesTool {
        let fixed = fixedDate
        return GamesTool(
            store: store,
            randomIndex: { _ in 0 },
            now: { fixed }
        )
    }

    @Test("Rock-paper-scissors handles win, draw, loss, and invalid choices")
    func rockPaperScissors() async throws {
        let store = GamesStore(inMemory: true)
        let tool = makeTool(store: store)

        let win = try await tool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("paper"),
        ])
        #expect(!win.isError)
        #expect(win.metadata["your_choice"] == "paper")
        #expect(win.metadata["my_choice"] == "rock")
        #expect(win.metadata["outcome"] == "win")
        #expect(win.metadata["score"] == "1")
        #expect(win.content.contains("You win!"))

        let draw = try await tool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("rock"),
        ])
        #expect(draw.metadata["outcome"] == "draw")
        #expect(draw.metadata["draws"] == "1")
        #expect(draw.metadata["score"] == "1")

        let loss = try await tool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("scissors"),
        ])
        #expect(loss.metadata["outcome"] == "loss")
        #expect(loss.metadata["losses"] == "1")
        #expect(loss.metadata["score"] == "1")

        let alias = try await tool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("P"),
        ])
        #expect(alias.metadata["your_choice"] == "paper")
        #expect(alias.metadata["wins"] == "2")

        let missing = try await tool.execute(arguments: ["action": .string("rock_paper_scissors")])
        #expect(missing.isError)
        let invalid = try await tool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("lizard"),
        ])
        #expect(invalid.isError)
    }

    @Test("Word guess starts, handles letters and duplicates, wins, and loses")
    func wordGuess() async throws {
        let store = GamesStore(inMemory: true)
        let tool = makeTool(store: store)

        let idle = try await tool.execute(arguments: ["action": .string("word_guess_status")])
        #expect(idle.metadata["state"] == "idle")

        let start = try await tool.execute(arguments: ["action": .string("word_guess_start")])
        #expect(!start.isError)
        #expect(start.metadata["state"] == "in_progress")
        #expect(start.metadata["masked"] == "_ _ _ _ _")
        #expect(start.metadata["letters"] == "5")
        #expect(start.metadata["attemptsLeft"] == "6")
        #expect(start.content.contains("Word guess started"))

        let right = try await tool.execute(arguments: [
            "action": .string("word_guess"),
            "guess": .string("a"),
        ])
        #expect(right.metadata["masked"] == "a _ _ _ _")
        #expect(right.metadata["attemptsLeft"] == "6")
        #expect(right.metadata["state"] == "in_progress")

        let wrong = try await tool.execute(arguments: [
            "action": .string("word_guess_guess"),
            "guess": .string("z"),
        ])
        #expect(wrong.metadata["attemptsLeft"] == "5")
        #expect(wrong.metadata["wrongLetters"] == "z")
        #expect(wrong.content.contains("Wrong letters: z"))

        let duplicate = try await tool.execute(arguments: [
            "action": .string("word_guess"),
            "guess": .string("a"),
        ])
        #expect(duplicate.metadata["duplicate"] == "true")
        #expect(duplicate.metadata["attemptsLeft"] == "5")

        let status = try await tool.execute(arguments: ["action": .string("word_guess")])
        #expect(status.metadata["state"] == "in_progress")
        #expect(status.metadata["masked"] == "a _ _ _ _")

        let badGuess = try await tool.execute(arguments: [
            "action": .string("word_guess_guess"),
            "guess": .string("12"),
        ])
        #expect(badGuess.isError)

        let won = try await tool.execute(arguments: [
            "action": .string("word_guess"),
            "guess": .string("apple"),
        ])
        #expect(won.metadata["state"] == "won")
        #expect(won.metadata["outcome"] == "win")
        #expect(won.metadata["word"] == "apple")
        #expect(won.metadata["score"] == "1")
        #expect(won.content.contains("Correct!"))
        #expect(store.load().activeWord == nil)

        let noGame = try await tool.execute(arguments: [
            "action": .string("word_guess_guess"),
            "guess": .string("a"),
        ])
        #expect(noGame.isError)

        // Lose a second round with six wrong letters.
        _ = try await tool.execute(arguments: ["action": .string("word_guess_start")])
        for letter in ["z", "y", "x", "w", "v"] {
            let step = try await tool.execute(arguments: [
                "action": .string("word_guess_guess"),
                "guess": .string(letter),
            ])
            #expect(step.metadata["state"] == "in_progress")
        }
        let lost = try await tool.execute(arguments: [
            "action": .string("word_guess_guess"),
            "guess": .string("u"),
        ])
        #expect(lost.metadata["state"] == "lost")
        #expect(lost.metadata["outcome"] == "loss")
        #expect(lost.metadata["word"] == "apple")
        #expect(lost.metadata["attemptsLeft"] == "0")
        #expect(lost.content.contains("Out of guesses"))
        #expect(store.load().activeWord == nil)
        #expect(store.load().wordWins == 1)
        #expect(store.load().wordLosses == 1)
    }

    @Test("Trivia asks questions, accepts number/letter/text answers, and advances")
    func triviaFlow() async throws {
        let store = GamesStore(inMemory: true)
        let tool = makeTool(store: store)

        let listed = try await tool.execute(arguments: ["action": .string("trivia_list")])
        #expect(!listed.isError)
        #expect(listed.metadata["count"] == "10")
        #expect(listed.content.contains("Trivia has 10"))

        let first = try await tool.execute(arguments: ["action": .string("trivia")])
        #expect(!first.isError)
        #expect(first.metadata["question_id"] == "red-planet")
        #expect(first.content.contains("Which planet is known as the Red Planet?"))
        #expect(first.content.contains("1. Mars"))
        #expect(first.metadata["choices_count"] == "4")

        let same = try await tool.execute(arguments: ["action": .string("trivia")])
        #expect(same.metadata["question_id"] == "red-planet")

        let correct = try await tool.execute(arguments: [
            "action": .string("trivia"),
            "answer": .string("mars"),
        ])
        #expect(correct.metadata["correct"] == "true")
        #expect(correct.metadata["answer"] == "Mars")
        #expect(correct.metadata["score"] == "1")
        #expect(correct.metadata["triviaAsked"] == "1")
        #expect(correct.metadata["triviaCorrect"] == "1")
        #expect(correct.content.contains("Correct! The answer is Mars."))

        let noQuestion = try await tool.execute(arguments: [
            "action": .string("trivia_answer"),
            "answer": .string("1"),
        ])
        #expect(noQuestion.isError)

        let second = try await tool.execute(arguments: ["action": .string("trivia")])
        #expect(second.metadata["question_id"] == "continents")
        let wrong = try await tool.execute(arguments: [
            "action": .string("trivia_answer"),
            "answer": .string("1"),
        ])
        #expect(wrong.metadata["correct"] == "false")
        #expect(wrong.metadata["answer"] == "Seven")
        #expect(wrong.metadata["score"] == "1")
        #expect(wrong.metadata["triviaCorrect"] == "1")
        #expect(wrong.metadata["triviaAsked"] == "2")

        let third = try await tool.execute(arguments: [
            "action": .string("trivia"),
            "next": .bool(true),
        ])
        #expect(third.metadata["question_id"] == "tokyo")
        let letterAnswer = try await tool.execute(arguments: [
            "action": .string("trivia"),
            "answer": .string("C"),
        ])
        #expect(letterAnswer.metadata["correct"] == "true")
        #expect(letterAnswer.metadata["score"] == "2")
        #expect(letterAnswer.metadata["triviaCorrect"] == "2")

        let next = try await tool.execute(arguments: ["action": .string("trivia_next")])
        #expect(next.metadata["question_id"] == "mandarin")
        let numberAnswer = try await tool.execute(arguments: [
            "action": .string("trivia"),
            "answer": .number(2),
        ])
        #expect(numberAnswer.metadata["correct"] == "true")

        let score = try await tool.execute(arguments: ["action": .string("score")])
        #expect(!score.isError)
        #expect(score.metadata["score"] == "3")
        #expect(score.metadata["triviaCorrect"] == "3")
        #expect(score.metadata["triviaAsked"] == "4")
        #expect(score.content.contains("Trivia: 3 correct out of 4."))

        let unknown = try await tool.execute(arguments: ["action": .string("chess")])
        #expect(unknown.isError)
    }

    @Test("Games state persists in an isolated suite and can be reset")
    func gamesPersistence() async throws {
        let suite = "steve.tools.tests.games.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create test defaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let firstStore = GamesStore(suiteName: suite)
        let firstTool = GamesTool(store: firstStore, randomIndex: { _ in 0 })
        _ = try await firstTool.execute(arguments: [
            "action": .string("rock_paper_scissors"),
            "choice": .string("paper"),
        ])

        let secondStore = GamesStore(suiteName: suite)
        let secondTool = GamesTool(store: secondStore, randomIndex: { _ in 0 })
        let score = try await secondTool.execute(arguments: ["action": .string("status")])
        #expect(score.metadata["score"] == "1")
        #expect(score.metadata["wins"] == "1")
        #expect(score.content.contains("Game score: 1"))

        secondStore.reset()
        let resetScore = try await secondTool.execute(arguments: ["action": .string("status")])
        #expect(resetScore.metadata["score"] == "0")
    }
}
