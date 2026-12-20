import Foundation
import Testing
import SteveCore
@testable import SteveTools

// MARK: - Test doubles

private struct StubWeatherService: WeatherProviding {
    var report: WeatherReport
    var shouldFail = false
    func currentWeather(at coordinate: GeoCoordinate) async throws -> WeatherReport {
        if shouldFail { throw ToolExecutionError.executionFailed("WeatherKit unavailable") }
        return report
    }
}

private struct StubGeocoder: GeocodingProviding {
    var coordinate = GeoCoordinate(latitude: 37.3346, longitude: -122.0090)
    func coordinate(for placeName: String) async throws -> GeoCoordinate { coordinate }
}

private struct FailingGeocoder: GeocodingProviding {
    func coordinate(for placeName: String) async throws -> GeoCoordinate {
        throw ToolExecutionError.invalidArgument("I couldn't find a place called '\(placeName)'.")
    }
}

private struct StubLocationProvider: LocationProviding {
    var coordinate = GeoCoordinate(latitude: 35.6892, longitude: 51.3890)
    func currentLocation() async throws -> GeoCoordinate { coordinate }
}

private struct FailingLocationProvider: LocationProviding {
    func currentLocation() async throws -> GeoCoordinate {
        throw ToolExecutionError.permissionDenied("Location access is off.")
    }
}

private struct StubTransitPlugin: TransitProviderPlugin {
    let id = "stub-plugin"
    let displayName = "Stub Transit"
    var plan: TransitPlan?
    func transitPlan(from origin: String, to destination: String) async throws -> TransitPlan? { plan }
}

private struct StubTransitRouter: TransitRouting {
    var plan: TransitPlan?
    var shouldFail = false
    func plan(from origin: String, to destination: String) async throws -> TransitPlan {
        if shouldFail { throw ToolExecutionError.notAvailable("No transit route.") }
        return plan ?? TransitPlan(origin: origin, destination: destination, summary: "Line 1", travelTimeMinutes: 12)
    }
}

private struct StubSearchProvider: WebSearchProvider {
    var name: String { "Stub Search" }
    var results: [SearchResultItem] = []
    var shouldFail = false
    func search(query: String, maxResults: Int) async throws -> [SearchResultItem] {
        if shouldFail { throw ToolExecutionError.executionFailed("search down") }
        return Array(results.prefix(maxResults))
    }
}

@MainActor
private final class RecordingExecutor: ActionExecutor {
    var openedApps: [String] = []
    var emails: [(to: [String], subject: String, body: String)] = []
    var messages: [(to: [String], body: String)] = []
    var result: ActionResult = .success("Done.")

    func openApplication(named name: String) async -> ActionResult {
        openedApps.append(name)
        return result
    }

    func openURL(_ url: URL) async -> ActionResult { .success("Opened URL.") }

    func composeEmail(to recipients: [String], subject: String, body: String) async -> ActionResult {
        emails.append((recipients, subject, body))
        return result
    }

    func composeMessage(to recipients: [String], body: String) async -> ActionResult {
        messages.append((recipients, body))
        return result
    }
}

private actor StubCalendarProvider: CalendarProviding {
    var eventsList: [CalendarEventSummary]
    var remindersList: [ReminderSummary]
    private(set) var createdEvents: [String] = []
    private(set) var createdReminders: [String] = []

    init(events: [CalendarEventSummary] = [], reminders: [ReminderSummary] = []) {
        self.eventsList = events
        self.remindersList = reminders
    }

    func events(from start: Date, to end: Date) async throws -> [CalendarEventSummary] {
        eventsList
    }

    func createEvent(title: String, start: Date, end: Date, notes: String?, location: String?) async throws -> CalendarEventSummary {
        createdEvents.append(title)
        return CalendarEventSummary(id: "event-1", title: title, startDate: start, endDate: end, location: location, notes: notes)
    }

    func reminders(dueFrom start: Date?, to end: Date?) async throws -> [ReminderSummary] {
        remindersList
    }

    func createReminder(title: String, due: Date?, notes: String?) async throws -> ReminderSummary {
        createdReminders.append(title)
        return ReminderSummary(id: "reminder-1", title: title, dueDate: due, notes: notes)
    }
}

private struct EchoTool: SteveTool {
    let id = "echo"
    let name = "echo"
    let description = "Echoes text back."
    var parametersSchema: ToolJSONSchema {
        .object(properties: ["text": .string("Text to echo")], required: ["text"])
    }

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let text = try arguments.requiredString("text")
        return .success("echo: \(text)")
    }
}

private struct ThrowingTool: SteveTool {
    let id = "boom"
    let name = "boom"
    let description = "Always throws."
    var parametersSchema: ToolJSONSchema { .object() }

    func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        throw ToolExecutionError.executionFailed("boom happened")
    }
}

// MARK: - Registry

@Suite("ToolRegistry")
struct ToolRegistryTests {
    @Test("Default registry exposes all built-in tools")
    func defaultTools() async {
        let registry = ToolRegistry(tools: BuiltInTools.makeAll())
        let ids = Set(await registry.allTools().map(\.id))
        #if os(macOS)
        let expected: Set<String> = ["weather", "transit_metro", "app_launcher", "system_settings", "media_control", "messaging", "calendar", "timer", "notes_tasks", "memory", "conversation_prefs", "translate", "unit_conversion", "live_info", "inbox", "web_search", "vision", "proactive", "language_coach", "games", "move_steve", "steve_action", "steve_look", "computer_use"]
        #else
        let expected: Set<String> = ["weather", "transit_metro", "app_launcher", "system_settings", "media_control", "messaging", "calendar", "timer", "notes_tasks", "memory", "conversation_prefs", "translate", "unit_conversion", "live_info", "homekit", "web_search", "vision", "proactive", "language_coach", "games"]
        #endif
        #expect(ids == expected)
        let descriptors = await registry.descriptors()
        #expect(descriptors.count == expected.count)
        #expect(descriptors.allSatisfy { !$0.parameters.jsonString.isEmpty })
    }

    #if os(macOS)
    @Test("Move Steve tool posts the requested corner and rejects unknown positions")
    func moveSteveTool() async throws {
        #expect(SteveCompanionPosition.parse("top_right") == .topRight)
        #expect(SteveCompanionPosition.parse("Top Right Corner") == .topRight)
        #expect(SteveCompanionPosition.parse("upper left") == .topLeft)
        #expect(SteveCompanionPosition.parse("bottom-left") == .bottomLeft)
        #expect(SteveCompanionPosition.parse("middle") == .center)
        #expect(SteveCompanionPosition.parse("corner") == .bottomRight)
        #expect(SteveCompanionPosition.parse("moon") == nil)

        let tool = CompanionMoveTool()
        let ok = try await tool.execute(arguments: ["position": .string("top-left")])
        #expect(!ok.isError)
        #expect(ok.metadata["position"] == "top_left")
        #expect(ok.content == "Moved Steve to the top left corner.")

        let defaulted = try await tool.execute(arguments: [:])
        #expect(!defaulted.isError)
        #expect(defaulted.metadata["position"] == "bottom_right")

        let bad = try await tool.execute(arguments: ["position": .string("moon")])
        #expect(bad.isError)
    }

    @Test("Companion action and look tools validate and normalize commands")
    func companionActionAndLookTools() async throws {
        #expect(SteveCompanionAction.parse("come-here") == .comeHere)
        #expect(SteveCompanionAction.parse("turn around") == .spin)
        #expect(SteveCompanionAction.parse("sit down") == .sit)
        #expect(SteveCompanionAction.parse("go to the window") == .goToWindow)
        #expect(SteveCompanionAction.parse("moonwalk") == nil)
        #expect(SteveCompanionAppearanceChange.parse("glasses-off") == .glassesOff)
        #expect(SteveCompanionAppearanceChange.parse("blue shirt") == .blueShirt)
        #expect(SteveCompanionAppearanceChange.parse("hat") == nil)

        let actionTool = CompanionActionTool()
        let jump = try await actionTool.execute(arguments: ["action": .string("jump")])
        #expect(!jump.isError)
        #expect(jump.metadata["action"] == "jump")
        #expect(jump.content == "Jumped.")
        let badAction = try await actionTool.execute(arguments: ["action": .string("fly to mars")])
        #expect(badAction.isError)
        let missingAction = try await actionTool.execute(arguments: [:])
        #expect(missingAction.isError)

        let lookTool = CompanionLookTool()
        let glasses = try await lookTool.execute(arguments: ["change": .string("glasses off")])
        #expect(!glasses.isError)
        #expect(glasses.metadata["change"] == "glasses_off")
        #expect(glasses.content == "Took off the glasses.")
        let badLook = try await lookTool.execute(arguments: ["change": .string("hat")])
        #expect(badLook.isError)
    }
    #endif

    @Test("Registry executes tools by function name and reports errors safely")
    func executeTools() async {
        let registry = ToolRegistry(tools: [EchoTool(), ThrowingTool()])

        let ok = await registry.execute(ToolCall(name: "echo", arguments: ["text": .string("hello")]))
        #expect(ok.output.isError == false)
        #expect(ok.output.content == "echo: hello")
        #expect(ok.toolID == "echo")
        #expect(ok.duration >= 0)

        let unknown = await registry.execute(ToolCall(name: "missing", arguments: [:]))
        #expect(unknown.output.isError)

        let thrown = await registry.execute(ToolCall(name: "boom", arguments: [:]))
        #expect(thrown.output.isError)
        #expect(thrown.output.content.contains("boom happened"))

        let missingArg = await registry.execute(ToolCall(name: "echo", arguments: [:]))
        #expect(missingArg.output.isError)
        #expect(missingArg.output.content.contains("text"))
    }

    @Test("Disabled tools are hidden and cannot execute")
    func disableTools() async {
        let registry = ToolRegistry(tools: [EchoTool()])
        await registry.setEnabled(false, for: "echo")
        #expect(await registry.isEnabled("echo") == false)
        #expect(await registry.descriptors().isEmpty)
        #expect(await registry.disabledToolIDs() == ["echo"])

        let result = await registry.execute(toolID: "echo", arguments: ["text": .string("x")])
        #expect(result.output.isError)
        #expect(result.output.content.contains("turned off"))

        await registry.setEnabled(true, for: "echo")
        let enabled = await registry.execute(toolID: "echo", arguments: ["text": .string("x")])
        #expect(!enabled.output.isError)
    }

    @Test("Unregister removes the tool")
    func unregister() async {
        let registry = ToolRegistry(tools: [EchoTool()])
        await registry.unregister(id: "echo")
        #expect(await registry.allTools().isEmpty)
        let result = await registry.execute(ToolCall(name: "echo", arguments: ["text": .string("x")]))
        #expect(result.output.isError)
    }
}

// MARK: - Weather

@Suite("WeatherTool")
struct WeatherToolTests {
    @Test("Returns live weather when the service succeeds")
    func liveWeather() async throws {
        let report = WeatherReport(
            city: "placeholder",
            temperatureC: 21.4,
            apparentC: 20.2,
            condition: "Partly Cloudy",
            humidityPercent: 55,
            windKph: 9,
            highC: 24,
            lowC: 16
        )
        let tool = WeatherTool(
            weatherService: StubWeatherService(report: report),
            locationProvider: StubLocationProvider(),
            geocoder: StubGeocoder(),
            fallbackService: StubWeatherService(report: report)
        )
        let output = try await tool.execute(arguments: ["city": .string("Cupertino")])
        #expect(!output.isError)
        #expect(output.content.contains("Weather in Cupertino"))
        #expect(output.content.contains("21°C"))
        #expect(output.metadata["isFallback"] == "false")
        #expect(output.metadata["source"] == "weatherkit")
    }

    @Test("Falls back to labeled simulated data when WeatherKit fails")
    func fallbackWeather() async throws {
        let report = WeatherReport(
            city: "x",
            temperatureC: 18,
            apparentC: 17,
            condition: "Clear",
            humidityPercent: 40,
            windKph: 5
        )
        let tool = WeatherTool(
            weatherService: StubWeatherService(report: report, shouldFail: true),
            locationProvider: StubLocationProvider(),
            geocoder: StubGeocoder(),
            fallbackService: SimulatedWeatherService()
        )
        let output = try await tool.execute(arguments: ["city": .string("Tehran")])
        #expect(!output.isError)
        #expect(output.metadata["isFallback"] == "true")
        #expect(output.content.contains("Simulated data"))
        #expect(output.content.contains("Tehran"))
    }

    @Test("Uses the current location when no city is given")
    func currentLocation() async throws {
        let report = WeatherReport(
            city: "x",
            temperatureC: 30,
            apparentC: 31,
            condition: "Sunny",
            humidityPercent: 20,
            windKph: 3
        )
        let tool = WeatherTool(
            weatherService: StubWeatherService(report: report),
            locationProvider: StubLocationProvider(),
            geocoder: FailingGeocoder(),
            fallbackService: SimulatedWeatherService()
        )
        let output = try await tool.execute(arguments: [:])
        #expect(!output.isError)
        #expect(output.content.contains("your location"))
    }

    @Test("Asks for a city when location is unavailable")
    func missingLocation() async throws {
        let report = WeatherReport(
            city: "x",
            temperatureC: 30,
            apparentC: 31,
            condition: "Sunny",
            humidityPercent: 20,
            windKph: 3
        )
        let tool = WeatherTool(
            weatherService: StubWeatherService(report: report),
            locationProvider: FailingLocationProvider(),
            geocoder: StubGeocoder(),
            fallbackService: SimulatedWeatherService()
        )
        let output = try await tool.execute(arguments: [:])
        #expect(output.isError)
        #expect(output.content.contains("city name or location access"))
    }

    @Test("Unknown city returns a helpful error")
    func unknownCity() async throws {
        let report = WeatherReport(
            city: "x",
            temperatureC: 30,
            apparentC: 31,
            condition: "Sunny",
            humidityPercent: 20,
            windKph: 3
        )
        let tool = WeatherTool(
            weatherService: StubWeatherService(report: report),
            locationProvider: StubLocationProvider(),
            geocoder: FailingGeocoder(),
            fallbackService: SimulatedWeatherService()
        )
        let output = try await tool.execute(arguments: ["city": .string("Atlantis")])
        #expect(output.isError)
        #expect(output.content.contains("Atlantis"))
    }

    @Test("Condition names are humanized")
    func humanizeCondition() {
        #expect(WeatherKitWeatherService.humanize("partlyCloudy") == "Partly Cloudy")
        #expect(WeatherKitWeatherService.humanize("clear") == "Clear")
    }
}

// MARK: - Transit

@Suite("TransitMetroTool")
struct TransitMetroToolTests {
    private let departure = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Provider plugins run before the Apple Maps router")
    func pluginPriority() async throws {
        let pluginPlan = TransitPlan(
            origin: "A",
            destination: "B",
            summary: "Plugin line",
            departureTime: departure,
            travelTimeMinutes: 7,
            steps: ["Board line 2"],
            lines: ["Line 2"],
            source: "City Transit API"
        )
        let tool = TransitMetroTool(
            router: StubTransitRouter(plan: nil, shouldFail: true),
            plugins: [StubTransitPlugin(plan: pluginPlan)]
        )
        let output = try await tool.execute(arguments: ["origin": .string("A"), "destination": .string("B")])
        #expect(!output.isError)
        #expect(output.content.contains("Plugin line"))
        #expect(output.content.contains("Line 2"))
        #expect(output.metadata["plugin"] == "stub-plugin")
    }

    @Test("Falls back to the router when plugins defer")
    func routerFallback() async throws {
        let routerPlan = TransitPlan(
            origin: "Central",
            destination: "Airport",
            summary: "Airport Express",
            departureTime: departure,
            arrivalTime: departure.addingTimeInterval(1500),
            travelTimeMinutes: 25,
            steps: ["Take the express train"],
            lines: [],
            source: "Apple Maps Transit"
        )
        let tool = TransitMetroTool(
            router: StubTransitRouter(plan: routerPlan),
            plugins: [StubTransitPlugin(plan: nil)]
        )
        let output = try await tool.execute(arguments: ["origin": .string("Central"), "destination": .string("Airport")])
        #expect(!output.isError)
        #expect(output.content.contains("Airport Express"))
        #expect(output.content.contains("25 minutes"))
        #expect(output.metadata["source"] == "Apple Maps Transit")
    }

    @Test("Router failures become friendly errors")
    func routerFailure() async throws {
        let tool = TransitMetroTool(router: StubTransitRouter(plan: nil, shouldFail: true), plugins: [])
        let output = try await tool.execute(arguments: ["origin": .string("A"), "destination": .string("B")])
        #expect(output.isError)
        #expect(output.content.contains("No transit route"))
    }

    @Test("Missing arguments are rejected")
    func missingArguments() async throws {
        let tool = TransitMetroTool(router: StubTransitRouter(), plugins: [])
        await #expect(throws: ToolExecutionError.missingArgument("destination")) {
            _ = try await tool.execute(arguments: ["origin": .string("A")])
        }
    }
}

// MARK: - Messaging & App Launcher

@Suite("Messaging and App Launcher")
struct MessagingAndLauncherTests {
    @MainActor
    @Test("Email drafts are composed through the injected executor")
    func composeEmail() async throws {
        let executor = RecordingExecutor()
        let tool = MessagingTool(executor: executor)
        let output = try await tool.execute(arguments: [
            "channel": .string("email"),
            "to": .string("alex@example.com, sam@example.com"),
            "subject": .string("Hello"),
            "body": .string("Draft body"),
        ])
        #expect(!output.isError)
        #expect(executor.emails.count == 1)
        #expect(executor.emails.first?.to == ["alex@example.com", "sam@example.com"])
        #expect(executor.emails.first?.subject == "Hello")
        #expect(executor.emails.first?.body == "Draft body")
        #expect(output.metadata["channel"] == "email")
    }

    @MainActor
    @Test("SMS drafts are composed and executor failures surface")
    func composeMessage() async throws {
        let executor = RecordingExecutor()
        let tool = MessagingTool(executor: executor)
        let output = try await tool.execute(arguments: [
            "channel": .string("sms"),
            "to": .string("+15551234"),
            "body": .string("On my way"),
        ])
        #expect(!output.isError)
        #expect(executor.messages.count == 1)
        #expect(executor.messages.first?.body == "On my way")

        executor.result = .failure("No compose window.")
        let failed = try await tool.execute(arguments: ["channel": .string("sms")])
        #expect(failed.isError)
        #expect(failed.content.contains("No compose window"))
    }

    @Test("Unsupported channels are rejected")
    func invalidChannel() async throws {
        let tool = MessagingTool(executor: URLSchemeActionExecutor())
        let output = try await tool.execute(arguments: ["channel": .string("fax")])
        #expect(output.isError)
        #expect(output.content.contains("fax"))
    }

    @Test("App catalog matches names, bundle IDs, and direct URLs")
    func catalog() {
        #expect(AppLaunchCatalog.match("Mail")?.bundleID == "com.apple.mail")
        #expect(AppLaunchCatalog.match("notes")?.displayName == "Notes")
        #expect(AppLaunchCatalog.match("com.apple.Maps")?.displayName == "Maps")
        #expect(AppLaunchCatalog.match("the Safari app")?.displayName == "Safari")
        #expect(AppLaunchCatalog.match("browser")?.displayName == "Safari")
        #expect(AppLaunchCatalog.match("settings")?.displayName == "System Settings")
        #expect(AppLaunchCatalog.match("Photos")?.bundleID == "com.apple.Photos")
        #expect(AppLaunchCatalog.match("Chrome")?.displayName == "Google Chrome")
        #expect(AppLaunchCatalog.match("google chrome")?.bundleID == "com.google.Chrome")
        #expect(AppLaunchCatalog.isResolvable("Google Chrome"))
        #expect(AppLaunchCatalog.isResolvable("Chrome"))
        #expect(AppLaunchCatalog.isResolvable("https://example.com"))
        #expect(!AppLaunchCatalog.isResolvable("not a real app 12345"))
        #expect(AppLaunchCatalog.match("Unknown App") == nil)
        #expect(AppLaunchCatalog.directURL(from: "https://apple.com")?.host == "apple.com")
        #expect(AppLaunchCatalog.directURL(from: "Mail") == nil)
        #expect(AppLaunchCatalog.webURL(from: "example.com")?.absoluteString == "https://example.com")
        #expect(AppLaunchCatalog.webURL(from: "www.example.com/tickets?q=1")?.absoluteString == "https://www.example.com/tickets?q=1")
        #expect(AppLaunchCatalog.webURL(from: "https://apple.com")?.absoluteString == "https://apple.com")
        #expect(AppLaunchCatalog.webURL(from: "com.apple.Safari") == nil)
        #expect(AppLaunchCatalog.webURL(from: "Unknown App") == nil)
        #expect(AppLaunchCatalog.webURL(from: "not a url.com") == nil)
    }

    @MainActor
    @Test("App launcher forwards requests to the executor")
    func appLauncher() async throws {
        let executor = RecordingExecutor()
        let tool = AppLauncherTool(executor: executor)
        let output = try await tool.execute(arguments: ["app": .string("Maps")])
        #expect(!output.isError)
        #expect(executor.openedApps == ["Maps"])

        let website = try await tool.execute(arguments: ["app": .string("tickets.example.com")])
        #expect(!website.isError)
        #expect(executor.openedApps == ["Maps", "tickets.example.com"])

        executor.result = .failure("App not installed.")
        let failed = try await tool.execute(arguments: ["app": .string("Maps")])
        #expect(failed.isError)
    }

    @Test("Percent encoding escapes reserved characters")
    func percentEncode() {
        let encoded = URLSchemeActionExecutor.percentEncode("Hi there & bye?")
        #expect(!encoded.contains(" "))
        #expect(!encoded.contains("&"))
        #expect(!encoded.contains("?"))
    }
}

// MARK: - Calendar

@Suite("CalendarTool")
struct CalendarToolTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Parses ISO and friendly date formats")
    func dateParsing() throws {
        #expect(try CalendarTool.parseDate(nil) == nil)
        #expect(try CalendarTool.parseDate("   ") == nil)

        let iso = try #require(try CalendarTool.parseDate("2026-12-16T14:30:00"))
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: iso)
        #expect(components.year == 2026)
        #expect(components.day == 16)
        #expect(components.hour == 14)

        let friendly = try #require(try CalendarTool.parseDate("2026-12-16 09:15"))
        #expect(Calendar.current.component(.hour, from: friendly) == 9)

        #expect(throws: ToolExecutionError.self) {
            _ = try CalendarTool.parseDate("next tuesday-ish")
        }
    }

    @Test("Lists upcoming events")
    func listEvents() async throws {
        let provider = StubCalendarProvider(events: [
            CalendarEventSummary(id: "1", title: "Design review", startDate: start, endDate: start.addingTimeInterval(3600), location: "Studio"),
            CalendarEventSummary(id: "2", title: "Lunch", startDate: start.addingTimeInterval(7200), endDate: start.addingTimeInterval(9000)),
        ])
        let tool = CalendarTool(provider: provider, now: { start })
        let output = try await tool.execute(arguments: ["action": .string("list_events")])
        #expect(!output.isError)
        #expect(output.content.contains("Design review"))
        #expect(output.content.contains("(Studio)"))
        #expect(output.metadata["count"] == "2")
    }

    @Test("Creates events and requires a valid start time")
    func createEvent() async throws {
        let provider = StubCalendarProvider()
        let tool = CalendarTool(provider: provider, now: { start })

        let missing = try await tool.execute(arguments: ["action": .string("create_event"), "title": .string("Standup")])
        #expect(missing.isError)
        #expect(missing.content.contains("start"))

        let output = try await tool.execute(arguments: [
            "action": .string("create_event"),
            "title": .string("Standup"),
            "start": .string("2026-12-16 09:30"),
            "location": .string("Room 1"),
        ])
        #expect(!output.isError)
        #expect(output.content.contains("Standup"))
        #expect(await provider.createdEvents == ["Standup"])
    }

    @Test("Lists and creates reminders")
    func reminders() async throws {
        let provider = StubCalendarProvider(reminders: [
            ReminderSummary(id: "r1", title: "Buy milk", dueDate: start, notes: nil, isCompleted: false)
        ])
        let tool = CalendarTool(provider: provider, now: { start })

        let listed = try await tool.execute(arguments: ["action": .string("list_reminders")])
        #expect(!listed.isError)
        #expect(listed.content.contains("Buy milk"))

        let created = try await tool.execute(arguments: [
            "action": .string("create_reminder"),
            "title": .string("Call Alex"),
            "start": .string("2026-12-16 18:00"),
        ])
        #expect(!created.isError)
        #expect(created.content.contains("Call Alex"))
        #expect(await provider.createdReminders == ["Call Alex"])
    }

    @Test("Unknown actions and missing titles are handled")
    func invalidActions() async throws {
        let tool = CalendarTool(provider: StubCalendarProvider(), now: { start })
        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)

        let noTitle = try await tool.execute(arguments: ["action": .string("create_event"), "start": .string("2026-12-16 09:00")])
        #expect(noTitle.isError)
        #expect(noTitle.content.contains("title"))
    }
}

// MARK: - Web Search

@Suite("WebSearchTool")
struct WebSearchToolTests {
    @Test("Formats results and clamps max_results")
    func searchResults() async throws {
        let provider = StubSearchProvider(results: [
            SearchResultItem(title: "Swift", url: "https://swift.org", snippet: "The Swift language"),
            SearchResultItem(title: "Apple", url: "https://apple.com", snippet: "Apple site"),
            SearchResultItem(title: "Third", url: "https://example.com", snippet: "Third result"),
        ])
        let tool = WebSearchTool(provider: provider)
        let output = try await tool.execute(arguments: ["query": .string("swift"), "max_results": .number(99)])
        #expect(!output.isError)
        #expect(output.metadata["count"] == "3")
        #expect(output.content.contains("The Swift language"))
        #expect(output.content.contains("https://apple.com"))

        let limited = try await tool.execute(arguments: ["query": .string("swift"), "max_results": .number(1)])
        #expect(limited.metadata["count"] == "1")
    }

    @Test("Empty results and failures are explained")
    func emptyAndFailure() async throws {
        let emptyTool = WebSearchTool(provider: StubSearchProvider(results: []))
        let empty = try await emptyTool.execute(arguments: ["query": .string("nothing")])
        #expect(!empty.isError)
        #expect(empty.content.contains("No web results"))

        let failingTool = WebSearchTool(provider: StubSearchProvider(results: [], shouldFail: true))
        let failed = try await failingTool.execute(arguments: ["query": .string("nothing")])
        #expect(failed.isError)
        #expect(failed.content.contains("search down"))
    }

    @Test("Search results include a short spoken summary")
    func spokenSummary() async throws {
        let longSnippet = String(repeating: "word ", count: 80) + "end."
        let provider = StubSearchProvider(results: [
            SearchResultItem(title: "Swift", url: "https://swift.org", snippet: longSnippet),
        ])
        let tool = WebSearchTool(provider: provider)
        let output = try await tool.execute(arguments: ["query": .string("swift")])
        #expect(output.metadata["title"] == "Swift")
        let summary = try #require(output.metadata["summary"])
        #expect(!summary.isEmpty)
        #expect(summary.count <= 241)
        #expect(summary.hasSuffix("…"))
    }

    @Test("Missing query is rejected")
    func missingQuery() async throws {
        let tool = WebSearchTool(provider: StubSearchProvider())
        await #expect(throws: ToolExecutionError.missingArgument("query")) {
            _ = try await tool.execute(arguments: [:])
        }
    }
}

#if os(macOS)
@Suite("MacComputerUseTool")
struct MacComputerUseToolTests {
    @Test("Key combos parse modifiers and named keys")
    func keyParsing() {
        let cmdL = MacKeyCombo.parse("cmd+l")
        #expect(cmdL?.keyCode == 37)
        #expect(cmdL?.command == true)
        #expect(cmdL?.shift == false)

        let shifted = MacKeyCombo.parse("CMD + Shift + G")
        #expect(shifted?.keyCode == 5)
        #expect(shifted?.command == true)
        #expect(shifted?.shift == true)

        #expect(MacKeyCombo.parse("return")?.keyCode == 36)
        #expect(MacKeyCombo.parse("tab")?.keyCode == 48)
        #expect(MacKeyCombo.parse("escape")?.keyCode == 53)
        #expect(MacKeyCombo.parse("not-a-key") == nil)
        #expect(MacKeyCombo.parse("cmd+return+tab") == nil)
    }

    @Test("Unknown actions and missing arguments fail without touching the system")
    func invalidActions() async throws {
        let tool = MacComputerUseTool()
        let unknown = try await tool.execute(arguments: ["action": .string("teleport")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("teleport"))

        let missingClick = try await tool.execute(arguments: ["action": .string("click")])
        #expect(missingClick.isError)
        #expect(missingClick.content.contains("x and y"))

        let missingKey = try await tool.execute(arguments: ["action": .string("key")])
        #expect(missingKey.isError)
    }

    @Test("Permission status reports both Mac permissions")
    func permissionStatus() async throws {
        let tool = MacComputerUseTool()
        let output = try await tool.execute(arguments: ["action": .string("check_permissions")])
        #expect(!output.isError)
        #expect(output.content.contains("Screen Recording:"))
        #expect(output.content.contains("Accessibility"))
        #expect(output.metadata["screen_recording"] != nil)
        #expect(output.metadata["control_access"] != nil)
        #expect(MacComputerUsePermissions.screenRecordingSettingsURL != nil)
        #expect(MacComputerUsePermissions.accessibilitySettingsURL != nil)
    }
}
#endif

// MARK: - System settings and media control

@Suite("SystemSettingsTool and MediaControlTool")
struct SystemAndMediaToolTests {
    @Test("Settings panes match names and expose macOS URLs")
    func settingsPanes() {
        #expect(SystemSettingsDestination.match("wifi settings") == .wifi)
        #expect(SystemSettingsDestination.match("Wi-Fi") == .wifi)
        #expect(SystemSettingsDestination.match("bluetooth") == .bluetooth)
        #expect(SystemSettingsDestination.match("display settings") == .display)
        #expect(SystemSettingsDestination.match("sound") == .sound)
        #expect(SystemSettingsDestination.match("notifications") == .notifications)
        #expect(SystemSettingsDestination.match("keyboard preferences") == .keyboard)
        #expect(SystemSettingsDestination.match("accessibility control") == .accessibilityControl)
        #expect(SystemSettingsDestination.match("screen recording") == .screenRecording)
        #expect(SystemSettingsDestination.match("software update") == .softwareUpdate)
        #expect(SystemSettingsDestination.match("privacy and security") == .privacy)
        #expect(SystemSettingsDestination.match("steve") == .app)
        #expect(SystemSettingsDestination.match("unknown gizmo") == nil)
        #expect(SystemSettingsDestination.wifi.macSettingsURL?.absoluteString.contains("wifi-settings") == true)
        #expect(SystemSettingsDestination.privacy.macSettingsURL?.absoluteString.contains("Privacy") == true)
        #expect(SystemSettingsDestination.allCases.allSatisfy { $0.macSettingsURL != nil && !$0.title.isEmpty })
    }

    @Test("Settings tool validates pane arguments")
    func settingsTool() async throws {
        let tool = SystemSettingsTool()
        let unknown = try await tool.execute(arguments: ["pane": .string("warp drive")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("settings pane"))
        do {
            _ = try await tool.execute(arguments: [:])
            Issue.record("Expected missing pane to throw")
        } catch {
            #expect((error as? ToolExecutionError) != nil)
        }
    }

    @Test("Media control validates actions and describes results")
    func mediaControl() async throws {
        let tool = MediaControlTool()
        let unknown = try await tool.execute(arguments: ["action": .string("rewind")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("rewind"))
        #expect(MediaControlAction.next.confirmation.contains("next track"))
        #expect(MediaControlAction.toggle.confirmation.contains("playback"))
        #expect(MediaControlAction.allCases.count == 6)
    }
}

// MARK: - Timers and alarms

private func makeTestDefaults() throws -> (defaults: UserDefaults, suite: String) {
    let suite = "steve.tools.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (defaults, suite)
}

private final class NotificationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String: String]?

    func record(_ userInfo: [AnyHashable: Any]?) {
        lock.lock()
        defer { lock.unlock() }
        var mapped: [String: String] = [:]
        for (key, raw) in userInfo ?? [:] {
            if let key = key as? String, let text = raw as? String {
                mapped[key] = text
            }
        }
        value = mapped
    }

    func latest() -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@Suite("TimerTool")
struct TimerToolTests {
    private func testDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    @Test("Parses durations and alarm clock times")
    func parsing() {
        #expect(TimerDurationParser.parse("5 minutes") == 300)
        #expect(TimerDurationParser.parse("1 hour 30 minutes") == 5400)
        #expect(TimerDurationParser.parse("45s") == 45)
        #expect(TimerDurationParser.parse("2 hours and 15 mins") == 8100)
        #expect(TimerDurationParser.parse("۵ دقیقه") == 300)
        #expect(TimerDurationParser.parse("5 daghiqe") == 300)
        #expect(TimerDurationParser.parse("buy milk") == nil)
        #expect(TimerDurationParser.format(5400) == "1 hour 30 minutes")
        #expect(TimerDurationParser.format(45) == "45 seconds")

        let now = testDate(2026, 12, 17, 10, 0)
        let nextMorning = TimerClockParser.parse("7:30 am", now: now)
        #expect(nextMorning.map { Calendar.current.component(.hour, from: $0) } == 7)
        #expect(nextMorning.map { Calendar.current.component(.minute, from: $0) } == 30)
        #expect(nextMorning.map { Calendar.current.isDate($0, inSameDayAs: testDate(2026, 12, 18, 12, 0)) } == true)
        let tonight = TimerClockParser.parse("7 pm", now: now)
        #expect(tonight.map { Calendar.current.component(.hour, from: $0) } == 19)
        #expect(tonight.map { Calendar.current.isDate($0, inSameDayAs: testDate(2026, 12, 17, 12, 0)) } == true)
        let persian = TimerClockParser.parse("ساعت ۷ صبح", now: now)
        #expect(persian.map { Calendar.current.component(.hour, from: $0) } == 7)
        #expect(persian.map { Calendar.current.isDate($0, inSameDayAs: testDate(2026, 12, 18, 12, 0)) } == true)
        let tomorrow = TimerClockParser.parse("tomorrow 6:30 am", now: now)
        #expect(tomorrow.map { Calendar.current.component(.hour, from: $0) } == 6)
        #expect(TimerClockParser.parse("not a time", now: now) == nil)
    }

    @Test("Sets, lists, and cancels timers and alarms")
    func setListCancel() async throws {
        let (defaults, suite) = try makeTestDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = TimerAlarmCenter(suiteName: suite, storageKey: "timers")
        let tool = TimerTool(center: center)

        let set = try await tool.execute(arguments: ["action": .string("set_timer"), "duration": .string("5 minutes")])
        #expect(!set.isError)
        #expect(set.metadata["seconds"] == "300")
        #expect(set.content == "Timer set for 5 minutes.")

        let listed = try await tool.execute(arguments: ["action": .string("list")])
        #expect(listed.content.contains("Timer"))
        #expect(listed.metadata["count"] == "1")

        let badDuration = try await tool.execute(arguments: ["action": .string("set_timer"), "duration": .string("soon")])
        #expect(badDuration.isError)
        let missingDuration = try await tool.execute(arguments: ["action": .string("set_timer")])
        #expect(missingDuration.isError)
        let tooLong = try await tool.execute(arguments: ["action": .string("set_timer"), "duration_seconds": .number(700_000)])
        #expect(tooLong.isError)

        let alarm = try await tool.execute(arguments: ["action": .string("set_alarm"), "time": .string("7:30 am")])
        #expect(!alarm.isError)
        #expect(alarm.metadata["kind"] == "alarm")
        #expect(alarm.content.hasPrefix("Alarm set for"))

        let past = try await tool.execute(arguments: ["action": .string("set_alarm"), "time": .string("2001-01-01 07:30")])
        #expect(past.isError)

        let canceledTimer = try await tool.execute(arguments: ["action": .string("cancel"), "kind": .string("timer")])
        #expect(canceledTimer.content == "Canceled 1 timer.")
        #expect(canceledTimer.metadata["count"] == "1")
        let canceledAlarm = try await tool.execute(arguments: ["action": .string("cancel"), "kind": .string("alarm")])
        #expect(canceledAlarm.content == "Canceled 1 alarm.")
        let nothing = try await tool.execute(arguments: ["action": .string("cancel")])
        #expect(nothing.metadata["count"] == "0")

        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
    }

    @Test("Fired timers post the timer notification")
    func firesNotification() async throws {
        let (defaults, suite) = try makeTestDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = TimerAlarmCenter(suiteName: suite, storageKey: "timers")
        let fired = NotificationBox()
        let token = NotificationCenter.default.addObserver(forName: .steveTimerFired, object: nil, queue: nil) { note in
            fired.record(note.userInfo)
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let item = await center.setTimer(seconds: 0.2, label: "Tea")
        #expect(await center.list().count == 1)
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(await center.list().isEmpty)
        let info = try #require(fired.latest())
        #expect(info["kind"] == "timer")
        #expect(info["label"] == "Tea")
        #expect(info["id"] == item.id)
    }
}

// MARK: - Notes and tasks

@Suite("NotesTasksTool")
struct NotesTasksToolTests {
    @Test("Adds, lists, completes, and deletes notes and tasks")
    func notesAndTasks() async throws {
        let (defaults, suite) = try makeTestDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NotesTaskStore(suiteName: suite, notesKey: "notes", tasksKey: "tasks")
        let tool = NotesTasksTool(store: store)

        let addNote = try await tool.execute(arguments: ["action": .string("add_note"), "text": .string("Buy milk")])
        #expect(!addNote.isError)
        #expect(addNote.content == "Saved note 'Buy milk'.")
        let addSecond = try await tool.execute(arguments: ["action": .string("add_note"), "text": .string("Call the bank")])
        #expect(!addSecond.isError)
        let listedNotes = try await tool.execute(arguments: ["action": .string("list_notes")])
        #expect(listedNotes.content.contains("Buy milk"))
        #expect(listedNotes.metadata["count"] == "2")
        let ambiguousNote = try await tool.execute(arguments: ["action": .string("delete_note"), "text": .string("b")])
        #expect(ambiguousNote.isError)
        let deletedNote = try await tool.execute(arguments: ["action": .string("delete_note"), "text": .string("Buy milk")])
        #expect(deletedNote.content == "Deleted note 'Buy milk'.")
        let missingNote = try await tool.execute(arguments: ["action": .string("delete_note"), "text": .string("nothing")])
        #expect(missingNote.isError)

        let addTask = try await tool.execute(arguments: ["action": .string("add_task"), "text": .string("Pay rent")])
        #expect(addTask.content == "Added task 'Pay rent'.")
        _ = try await tool.execute(arguments: ["action": .string("add_task"), "text": .string("Buy milk")])
        let listedTasks = try await tool.execute(arguments: ["action": .string("list_tasks")])
        #expect(listedTasks.content.contains("[ ] Pay rent"))
        #expect(listedTasks.metadata["count"] == "2")
        let done = try await tool.execute(arguments: ["action": .string("complete_task"), "text": .string("Pay rent")])
        #expect(done.content == "Marked task 'Pay rent' as done.")
        let listedAfterDone = try await tool.execute(arguments: ["action": .string("list_tasks")])
        #expect(listedAfterDone.content.contains("[x] Pay rent"))
        let doneAgain = try await tool.execute(arguments: ["action": .string("complete_task"), "text": .string("Pay rent")])
        #expect(doneAgain.content == "Task 'Pay rent' is already done.")
        let deletedTask = try await tool.execute(arguments: ["action": .string("delete_task"), "text": .string("Buy milk")])
        #expect(deletedTask.content == "Deleted task 'Buy milk'.")
        let missingTask = try await tool.execute(arguments: ["action": .string("complete_task"), "text": .string("missing")])
        #expect(missingTask.isError)

        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
        let long = try await tool.execute(arguments: ["action": .string("add_note"), "text": .string(String(repeating: "x", count: 501))])
        #expect(long.isError)
    }
}

// MARK: - Translation and unit conversion

@Suite("TranslationTool and UnitConversionTool")
struct TranslationAndConversionTests {
    @Test("Translates common phrases both ways and rejects unknown text")
    func translate() async throws {
        let tool = TranslationTool()
        let hello = try await tool.execute(arguments: ["text": .string("Hello"), "to": .string("persian")])
        #expect(!hello.isError)
        #expect(hello.metadata["translation"] == "سلام")
        #expect(hello.content.contains("سلام"))
        let morning = try await tool.execute(arguments: ["text": .string("good morning!"), "to": .string("farsi")])
        #expect(morning.metadata["translation"] == "صبح بخیر")
        let english = try await tool.execute(arguments: ["text": .string("سلام"), "to": .string("english")])
        #expect(english.metadata["translation"] == "hello")
        let water = try await tool.execute(arguments: ["text": .string("آب"), "to": .string("english")])
        #expect(water.metadata["translation"] == "water")
        let same = try await tool.execute(arguments: ["text": .string("hello"), "to": .string("english")])
        #expect(same.isError)
        let unknown = try await tool.execute(arguments: ["text": .string("quantum chromodynamics"), "to": .string("persian")])
        #expect(unknown.isError)
        let badTarget = try await tool.execute(arguments: ["text": .string("hello"), "to": .string("klingon")])
        #expect(badTarget.isError)
        #expect(OfflineTranslator.detectLanguage("سلام") == .persian)
        #expect(OfflineTranslator.detectLanguage("hello") == .english)
    }

    @Test("Converts units across categories and formats results")
    func convert() async throws {
        let tool = UnitConversionTool()
        let km = try await tool.execute(arguments: ["value": .number(10), "from": .string("km"), "to": .string("miles")])
        #expect(!km.isError)
        #expect(km.metadata["result"] == "6.214")
        #expect(km.content == "10 kilometers is 6.214 miles.")
        let temp = try await tool.execute(arguments: ["value": .number(100), "from": .string("celsius"), "to": .string("fahrenheit")])
        #expect(temp.metadata["result"] == "212")
        let freeze = try await tool.execute(arguments: ["value": .number(32), "from": .string("F"), "to": .string("C")])
        #expect(freeze.metadata["result"] == "0")
        let kg = try await tool.execute(arguments: ["value": .number(1), "from": .string("kg"), "to": .string("pounds")])
        #expect(kg.metadata["result"] == "2.205")
        let persian = try await tool.execute(arguments: ["value": .number(10), "from": .string("کیلومتر"), "to": .string("مایل")])
        #expect(!persian.isError)
        #expect(persian.metadata["fromName"] == "kilometers")
        #expect(persian.metadata["result"] == "6.214")
        let cross = try await tool.execute(arguments: ["value": .number(10), "from": .string("km"), "to": .string("kg")])
        #expect(cross.isError)
        #expect(cross.content.contains("different things"))
        let unknown = try await tool.execute(arguments: ["value": .number(1), "from": .string("parsec"), "to": .string("km")])
        #expect(unknown.isError)
        #expect(ConversionUnit.parse("پونده")?.id == "lb")
        #expect(ConversionUnit.parse("°C")?.id == "c")
        #expect(ConversionUnit.parse("mph")?.category == .speed)
    }
}

// MARK: - Live info

private struct StubRainProvider: RainForecastProviding {
    var forecast: RainForecast
    var shouldFail = false
    func rainForecast(location: String?, window: RainWindow, now: Date) async throws -> RainForecast {
        if shouldFail { throw ToolExecutionError.executionFailed("rain service down") }
        var result = forecast
        if let location, !location.isEmpty { result.location = location }
        result.window = window
        return result
    }
}

private struct StubTrafficRouter: TrafficRouting {
    var report: TrafficReport
    func drivingRoute(from origin: String?, to destination: String, now: Date) async throws -> TrafficReport {
        report
    }
}

private struct StubExchangeProvider: ExchangeRateProviding {
    var rate: Double
    var shouldFail = false
    func exchangeRate(from base: String, to quote: String) async throws -> ExchangeRateQuote {
        if shouldFail { throw ToolExecutionError.executionFailed("exchange service down") }
        return ExchangeRateQuote(base: base, quote: quote, rate: rate, source: "Stub FX")
    }
}

private struct StubStockProvider: StockQuoteProviding {
    var quote: StockQuote
    var shouldFail = false
    func quote(for symbol: String) async throws -> StockQuote {
        if shouldFail { throw ToolExecutionError.notAvailable("No quote for \(symbol).") }
        var result = quote
        if result.symbol != symbol { result.symbol = symbol }
        return result
    }
}

@Suite("LiveInfoTool and providers")
struct LiveInfoTests {
    private func makeTool() -> LiveInfoTool {
        LiveInfoTool(
            rainProvider: StubRainProvider(forecast: RainForecast(
                location: "Tehran",
                window: .next24Hours,
                chancePercent: 83,
                totalMm: 6.5,
                peakHour: "19:00",
                hasAlert: true,
                summary: "Rain alert for Tehran: up to 83% chance in the next 24 hours, about 6.5 mm expected. Highest chance around 19:00 local time."
            )),
            trafficRouter: StubTrafficRouter(report: TrafficReport(
                origin: "Tehran",
                destination: "Karaj",
                travelMinutes: 42,
                distanceKm: 35,
                level: "moderate",
                summary: "Driving from Tehran to Karaj takes about 42 minutes (35 km) with current traffic. Traffic looks moderate."
            )),
            exchangeProvider: StubExchangeProvider(rate: 0.93337),
            stockProvider: StubStockProvider(quote: StockQuote(
                symbol: "AAPL",
                name: "Apple Inc.",
                price: 337.58,
                previousClose: 328.73,
                changePercent: 2.69,
                currency: "USD",
                source: "Stub Stocks"
            )),
            now: { Date(timeIntervalSince1970: 1_797_600_000) }
        )
    }

    @Test("Rain, traffic, currency, and stock actions return summaries and metadata")
    func actions() async throws {
        let tool = makeTool()
        let rain = try await tool.execute(arguments: ["action": .string("rain"), "location": .string("Tehran"), "when": .string("tomorrow")])
        #expect(!rain.isError)
        #expect(rain.content.contains("Rain alert for Tehran"))
        #expect(rain.metadata["location"] == "Tehran")
        #expect(rain.metadata["chance"] == "83")
        #expect(rain.metadata["mm"] == "6.5")
        #expect(rain.metadata["hasAlert"] == "true")
        #expect(rain.metadata["peakHour"] == "19:00")
        #expect(rain.metadata["window"] == "tomorrow")
        let badWhen = try await tool.execute(arguments: ["action": .string("rain"), "when": .string("someday")])
        #expect(badWhen.isError)

        let traffic = try await tool.execute(arguments: ["action": .string("traffic"), "origin": .string("Tehran"), "destination": .string("Karaj")])
        #expect(!traffic.isError)
        #expect(traffic.content.contains("42 minutes"))
        #expect(traffic.metadata["minutes"] == "42")
        #expect(traffic.metadata["distanceKm"] == "35.0")
        #expect(traffic.metadata["level"] == "moderate")
        let trafficNoDest = try await tool.execute(arguments: ["action": .string("traffic")])
        #expect(trafficNoDest.isError)

        let currency = try await tool.execute(arguments: ["action": .string("exchange_rate"), "from": .string("dollar"), "to": .string("euro"), "amount": .number(100)])
        #expect(!currency.isError)
        #expect(currency.metadata["from"] == "USD")
        #expect(currency.metadata["to"] == "EUR")
        #expect(currency.content == "100 USD is about 93.34 EUR. 1 USD = 0.9334 EUR. Source: Stub FX.")
        let rateOnly = try await tool.execute(arguments: ["action": .string("exchange_rate"), "from": .string("USD"), "to": .string("EUR")])
        #expect(rateOnly.content.hasPrefix("1 USD (US dollar) is about 0.9334 EUR (euro)."))
        let badCurrency = try await tool.execute(arguments: ["action": .string("exchange_rate"), "from": .string("bogus"), "to": .string("EUR")])
        #expect(badCurrency.isError)

        let stock = try await tool.execute(arguments: ["action": .string("stock_price"), "symbol": .string("apple")])
        #expect(!stock.isError)
        #expect(stock.metadata["symbol"] == "AAPL")
        #expect(stock.content == "Apple Inc. (AAPL) is 337.58 USD, up 2.69% from the previous close. Source: Stub Stocks.")
        let badStock = try await tool.execute(arguments: ["action": .string("stock_price"), "symbol": .string("???")])
        #expect(badStock.isError)
        let missingStock = try await tool.execute(arguments: ["action": .string("stock_price")])
        #expect(missingStock.isError)

        let failingRain = LiveInfoTool(rainProvider: StubRainProvider(forecast: RainForecast(location: "x", window: .today, chancePercent: 0, totalMm: 0, hasAlert: false, summary: "x"), shouldFail: true))
        let rainError = try await failingRain.execute(arguments: ["action": .string("rain")])
        #expect(rainError.isError)
        #expect(rainError.content.contains("rain service down"))
        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)
    }

    @Test("Open-Meteo, exchange rate, and Yahoo responses parse into live data")
    func providerParsing() throws {
        let rainJSON = """
        {"hourly":{"time":["2026-12-18T19:00","2026-12-18T20:00","2026-12-18T21:00"],"precipitation_probability":[83,75,20],"precipitation":[2.4,1.1,0.0]},"daily":{"time":["2026-12-18","2026-12-19"],"precipitation_probability_max":[88,3],"precipitation_sum":[6.5,0.0]}}
        """
        let rainData = Data(rainJSON.utf8)
        let next = try OpenMeteoRainProvider.parse(data: rainData, location: "Tehran", window: .next24Hours, now: Date())
        #expect(next.chancePercent == 83)
        #expect(next.totalMm == 3.5)
        #expect(next.peakHour == "19:00")
        #expect(next.hasAlert)
        #expect(next.summary.contains("Rain alert for Tehran"))
        #expect(next.summary.contains("about 3.5 mm"))
        let tomorrow = try OpenMeteoRainProvider.parse(data: rainData, location: "Tehran", window: .tomorrow, now: Date())
        #expect(tomorrow.chancePercent == 3)
        #expect(!tomorrow.hasAlert)
        #expect(tomorrow.summary.contains("No rain alert"))
        let today = try OpenMeteoRainProvider.parse(data: rainData, location: "Tehran", window: .today, now: Date())
        #expect(today.chancePercent == 88)
        #expect(today.totalMm == 6.5)
        #expect(today.hasAlert)
        #expect(RainWindow(rawText: "tomorrow") == .tomorrow)
        #expect(RainWindow(rawText: "tonight") == .today)
        #expect(RainWindow(rawText: "later") == nil)

        let fxJSON = #"{"result":"success","base_code":"USD","rates":{"EUR":0.93337},"time_last_update_unix":1797638545}"#
        let fx = try OpenExchangeRateProvider.parse(data: Data(fxJSON.utf8), base: "USD", quote: "EUR")
        #expect(fx.base == "USD")
        #expect(fx.quote == "EUR")
        #expect(abs(fx.rate - 0.93337) < 0.000001)
        #expect(fx.updatedAt != nil)
        var threw = false
        do {
            _ = try OpenExchangeRateProvider.parse(data: Data(fxJSON.utf8), base: "USD", quote: "GBP")
        } catch {
            threw = true
        }
        #expect(threw)

        let stockJSON = """
        {"chart":{"result":[{"meta":{"symbol":"AAPL","currency":"USD","regularMarketPrice":337.58,"chartPreviousClose":328.73,"regularMarketTime":1797611036,"shortName":"Apple Inc."}}]}}
        """
        let quote = try YahooStockQuoteProvider.parse(data: Data(stockJSON.utf8), symbol: "AAPL")
        #expect(quote.symbol == "AAPL")
        #expect(quote.name == "Apple Inc.")
        #expect(quote.price == 337.58)
        #expect(quote.previousClose == 328.73)
        #expect(abs((quote.changePercent ?? 0) - 2.6919) < 0.01)
        #expect(quote.currency == "USD")
        #expect(quote.source == "Yahoo Finance")
        var stockThrew = false
        do {
            _ = try YahooStockQuoteProvider.parse(data: Data("{}".utf8), symbol: "NOPE")
        } catch {
            stockThrew = true
        }
        #expect(stockThrew)

        #expect(CurrencyCatalog.code(for: "dollar") == "USD")
        #expect(CurrencyCatalog.code(for: "دلار") == "USD")
        #expect(CurrencyCatalog.code(for: "یورو") == "EUR")
        #expect(CurrencyCatalog.code(for: "تتر") == nil)
        #expect(StockSymbolCatalog.resolve("apple") == "AAPL")
        #expect(StockSymbolCatalog.resolve("اپل") == "AAPL")
        #expect(StockSymbolCatalog.resolve("tsla") == "TSLA")
        #expect(StockSymbolCatalog.resolve("Tesla, Inc.") == nil)
        #expect(LiveInfoTool.formatCurrency(1906104.247) == "1,906,104")
        #expect(LiveInfoTool.formatCurrency(0.93337) == "0.9334")
    }
}

// MARK: - Inbox

private struct StubInboxProvider: InboxProviding {
    var emails: [InboxMessage] = []
    var messages: [InboxMessage] = []
    var shouldFail = false
    func recentMessages(channel: InboxChannel, limit: Int, query: String?) async throws -> [InboxMessage] {
        if shouldFail { throw ToolExecutionError.permissionDenied("Steve isn't allowed to read Mail.") }
        let pool = channel == .email ? emails : messages
        return Array(pool.prefix(limit))
    }
}

@Suite("InboxTool and summaries")
struct InboxTests {
    private let alice = InboxMessage(
        id: "mail-1",
        channel: .email,
        sender: "Alice Smith <alice@example.com>",
        subject: "Lunch tomorrow",
        preview: "Hi Steve,\nCan we meet at noon tomorrow?\n> quoted old text\nOn Fri, Dec 18, 2026 at 10:00 AM Bob wrote:\n> old thread\n-- \nAlice",
        date: Date(timeIntervalSince1970: 1_797_600_000)
    )
    private let invoice = InboxMessage(
        id: "mail-2",
        channel: .email,
        sender: "Bank <alerts@bank.com>",
        subject: "Your invoice",
        preview: "Your invoice is ready. Please pay it by Friday.",
        date: nil
    )
    private let text = InboxMessage(
        id: "msg-1",
        channel: .messages,
        sender: "Alex",
        preview: "Thanks for the update! Are you free tonight?",
        date: nil,
        conversation: "Alex"
    )

    @Test("Summarizes recent email and messages and filters by query")
    func summaries() async throws {
        let provider = StubInboxProvider(emails: [alice, invoice], messages: [text])
        let tool = InboxTool(provider: provider)
        let email = try await tool.execute(arguments: ["action": .string("summarize_email")])
        #expect(!email.isError)
        #expect(email.metadata["count"] == "2")
        #expect(email.content.contains("Recent emails (2):"))
        #expect(email.content.contains("Alice Smith — Lunch tomorrow:"))
        #expect(email.content.contains("Can we meet at noon tomorrow?"))
        #expect(!email.content.contains("quoted old text"))
        #expect(email.content.contains("Bank — Your invoice: Your invoice is ready."))

        let filtered = try await tool.execute(arguments: ["action": .string("summarize_email"), "query": .string("alice")])
        #expect(filtered.metadata["count"] == "1")
        #expect(filtered.content.contains("Alice Smith"))
        #expect(!filtered.content.contains("Bank"))
        let none = try await tool.execute(arguments: ["action": .string("summarize_email"), "query": .string("nobody")])
        #expect(none.metadata["count"] == "0")
        #expect(none.content.contains("didn't find any recent emails"))

        let messages = try await tool.execute(arguments: ["action": .string("summarize_messages")])
        #expect(messages.content.contains("Recent messages (1):"))
        #expect(messages.content.contains("Alex: Thanks for the update!"))
        #expect(messages.metadata["items"]?.contains("Alex:") == true)
        let limit = try await tool.execute(arguments: ["action": .string("summarize_email"), "limit": .number(1)])
        #expect(limit.metadata["count"] == "1")

        let empty = try await InboxTool(provider: StubInboxProvider()).execute(arguments: ["action": .string("summarize_messages")])
        #expect(empty.metadata["count"] == "0")
        #expect(empty.content == "No recent messages found.")
    }

    @Test("Suggests a local reply without sending and handles errors")
    func suggestedReplies() async throws {
        let provider = StubInboxProvider(emails: [alice, invoice], messages: [text])
        let tool = InboxTool(provider: provider)
        let email = try await tool.execute(arguments: ["action": .string("suggest_reply"), "channel": .string("email"), "query": .string("Alice")])
        #expect(!email.isError)
        #expect(email.metadata["sender"] == "Alice Smith")
        #expect(email.metadata["reply"] == "Thanks for reaching out. That time works for me.")
        #expect(email.content.contains("Latest email from Alice Smith — \"Lunch tomorrow\":"))
        #expect(email.content.contains("Suggested reply: Thanks for reaching out. That time works for me."))
        let bank = try await tool.execute(arguments: ["action": .string("suggest_reply"), "channel": .string("email"), "query": .string("invoice")])
        #expect(bank.metadata["reply"] == "Thanks, I received it. I'll take care of it.")
        let message = try await tool.execute(arguments: ["action": .string("suggest_reply"), "channel": .string("messages")])
        #expect(message.metadata["reply"] == "You're welcome!")
        let missingChannel = try await tool.execute(arguments: ["action": .string("suggest_reply")])
        #expect(missingChannel.isError)
        let badChannel = try await tool.execute(arguments: ["action": .string("suggest_reply"), "channel": .string("fax")])
        #expect(badChannel.isError)
        let failing = InboxTool(provider: StubInboxProvider(shouldFail: true))
        let failure = try await failing.execute(arguments: ["action": .string("summarize_email")])
        #expect(failure.isError)
        #expect(failure.content.contains("isn't allowed to read Mail"))
        let unknown = try await tool.execute(arguments: ["action": .string("explode")])
        #expect(unknown.isError)

        #expect(ReplySuggester.suggest(for: InboxMessage(id: "x", channel: .messages, sender: "A", preview: "This is urgent, please reply ASAP.")) == "Thanks for the heads-up. I'm on it.")
        #expect(ReplySuggester.suggest(for: InboxMessage(id: "x", channel: .messages, sender: "A", preview: "Can you send the report?")) == "Thanks for asking. Yes, that works for me.")
        #expect(ReplySuggester.suggest(for: InboxMessage(id: "x", channel: .messages, sender: "A", preview: "See you soon.")) == "Thanks for the message. I'll get back to you soon.")
        #expect(InboxSummarizer.firstSentences("First sentence. Second sentence. Third sentence.", maxSentences: 2) == "First sentence. Second sentence.")
    }

    #if os(macOS)
    @Test("Mail AppleScript output and Messages dates parse")
    func appleScriptParsing() {
        let raw = "42\u{1F}Alice <alice@example.com>\u{1F}Lunch tomorrow\u{1F}Friday, December 18, 2026 at 10:00:00 AM\u{1F}Hi Steve, can we meet at noon?\u{1E}43\u{1F}Bob\u{1F}Invoice\u{1F}Thursday, December 17, 2026 at 9:30:00 AM\u{1F}Please pay.\u{1E}"
        let parsed = AppleScriptInboxProvider.parseMailOutput(raw, limit: 5)
        #expect(parsed.count == 2)
        #expect(parsed[0].id == "mail-42")
        #expect(parsed[0].channel == .email)
        #expect(parsed[0].sender == "Alice <alice@example.com>")
        #expect(parsed[0].subject == "Lunch tomorrow")
        #expect(parsed[0].date != nil)
        #expect(parsed[0].preview.contains("can we meet at noon"))
        #expect(parsed[1].subject == "Invoice")
        let limited = AppleScriptInboxProvider.parseMailOutput(raw, limit: 1)
        #expect(limited.count == 1)
        #expect(AppleScriptInboxProvider.parseMailDate("Friday, December 18, 2026 at 10:00:00 AM") != nil)
        #expect(AppleScriptInboxProvider.parseMailDate("not a date") == nil)
        let nsDate = AppleScriptInboxProvider.appleDate(788_000_000_000_000_000)
        let secondsDate = AppleScriptInboxProvider.appleDate(788_000_000)
        #expect(nsDate != nil && secondsDate != nil)
        if let nsDate, let secondsDate {
            #expect(abs(nsDate.timeIntervalSince(secondsDate)) < 0.001)
        }
        #expect(AppleScriptInboxProvider.appleDate(0) == nil)
    }
    #endif
}

// MARK: - HomeKit

private actor StubHomeController: HomeControlling {
    var devices: [HomeDevice]
    var scenes: [HomeScene]
    var ranSceneIDs: [String] = []
    var shouldFail = false
    var failError: ToolExecutionError = .permissionDenied("Home access is off.")

    init(devices: [HomeDevice]? = nil, scenes: [HomeScene]? = nil) {
        self.devices = devices ?? [
            HomeDevice(id: "light-1", name: "Living Room Light", room: "Living Room", kind: .light, isOn: true, brightnessPercent: 80),
            HomeDevice(id: "light-2", name: "Bedroom Lamp", room: "Bedroom", kind: .light, isOn: false, brightnessPercent: 20),
            HomeDevice(id: "thermo-1", name: "Hall Thermostat", room: "Hall", kind: .thermostat, targetTemperatureC: 21, currentTemperatureC: 19.5),
        ]
        self.scenes = scenes ?? [
            HomeScene(id: "scene-1", name: "Movie Night"),
            HomeScene(id: "scene-2", name: "Good Morning"),
        ]
    }

    func setFailure(_ error: ToolExecutionError) {
        shouldFail = true
        failError = error
    }

    func listDevices(kind: HomeDeviceKind?) async throws -> [HomeDevice] {
        if shouldFail { throw failError }
        guard let kind else { return devices }
        return devices.filter { $0.kind == kind }
    }

    func listScenes() async throws -> [HomeScene] {
        if shouldFail { throw failError }
        return scenes
    }

    func setPower(deviceID: String, on: Bool) async throws -> HomeDevice {
        if shouldFail { throw failError }
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else {
            throw ToolExecutionError.invalidArgument("Missing device \(deviceID).")
        }
        if devices[index].kind == .light { devices[index].isOn = on }
        return devices[index]
    }

    func setBrightness(deviceID: String, percent: Int) async throws -> HomeDevice {
        if shouldFail { throw failError }
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else {
            throw ToolExecutionError.invalidArgument("Missing device \(deviceID).")
        }
        devices[index].brightnessPercent = percent
        return devices[index]
    }

    func setTemperature(deviceID: String, celsius: Double) async throws -> HomeDevice {
        if shouldFail { throw failError }
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else {
            throw ToolExecutionError.invalidArgument("Missing device \(deviceID).")
        }
        devices[index].targetTemperatureC = celsius
        return devices[index]
    }

    func runScene(id: String) async throws {
        if shouldFail { throw failError }
        ranSceneIDs.append(id)
    }

    func snapshot() -> (devices: [HomeDevice], ranSceneIDs: [String]) {
        (devices, ranSceneIDs)
    }
}

@Suite("HomeKit tool")
struct HomeKitTests {
    private func tool(_ controller: StubHomeController) -> HomeKitTool {
        HomeKitTool(controller: controller)
    }

    @Test("Lists lights, thermostats, and scenes")
    func listing() async throws {
        let stub = StubHomeController()
        let kit = tool(stub)
        let output = try await kit.execute(arguments: ["action": .string("list_devices")])
        #expect(!output.isError)
        #expect(output.content.hasPrefix("Home devices:\n"))
        #expect(output.content.contains("Living Room Light (Living Room) — on, 80%"))
        #expect(output.content.contains("Bedroom Lamp (Bedroom) — off, 20%"))
        #expect(output.content.contains("Hall Thermostat (Hall) — now 19.5°C, target 21°C"))
        #expect(output.metadata["count"] == "3")
        #expect(output.metadata["items"]?.split(separator: "\n").count == 3)

        let lights = try await kit.execute(arguments: ["action": .string("list_devices"), "kind": .string("light")])
        #expect(lights.content.hasPrefix("Lights:\n"))
        #expect(lights.content.contains("Living Room Light"))
        #expect(!lights.content.contains("Hall Thermostat"))
        #expect(lights.metadata["count"] == "2")

        let thermostats = try await kit.execute(arguments: ["action": .string("list_devices"), "kind": .string("thermostat")])
        #expect(thermostats.content.hasPrefix("Thermostats:\n"))
        #expect(thermostats.metadata["count"] == "1")
        #expect(thermostats.content.contains("Hall Thermostat"))

        let badKind = try await kit.execute(arguments: ["action": .string("list_devices"), "kind": .string("fan")])
        #expect(badKind.isError)
        #expect(badKind.content.contains("Unknown device kind"))

        let scenes = try await kit.execute(arguments: ["action": .string("list_scenes")])
        #expect(scenes.content == "Home scenes:\n• Movie Night\n• Good Morning")
        #expect(scenes.metadata["items"] == "Movie Night\nGood Morning")
        #expect(scenes.metadata["count"] == "2")

        let empty = StubHomeController(devices: [], scenes: [])
        let emptyDevices = try await tool(empty).execute(arguments: ["action": .string("list_devices")])
        #expect(!emptyDevices.isError)
        #expect(emptyDevices.metadata["count"] == "0")
        let emptyScenes = try await tool(empty).execute(arguments: ["action": .string("list_scenes")])
        #expect(emptyScenes.content == "No scenes found in the Home app.")
    }

    @Test("Turns lights on and off by name, room, and all")
    func power() async throws {
        let stub = StubHomeController()
        let kit = tool(stub)
        let off = try await kit.execute(arguments: ["action": .string("set_power"), "device": .string("living room light"), "on": .bool(false)])
        #expect(!off.isError)
        #expect(off.content == "Turned off Living Room Light (Living Room).")
        #expect(off.metadata["device"] == "Living Room Light")
        #expect(off.metadata["on"] == "false")
        #expect(off.metadata["room"] == "Living Room")

        let byRoom = try await kit.execute(arguments: ["action": .string("set_power"), "device": .string("bedroom"), "on": .bool(true)])
        #expect(byRoom.content == "Turned on Bedroom Lamp (Bedroom).")
        let afterSingle = await stub.snapshot()
        #expect(afterSingle.devices.first { $0.id == "light-1" }?.isOn == false)
        #expect(afterSingle.devices.first { $0.id == "light-2" }?.isOn == true)

        let all = try await kit.execute(arguments: ["action": .string("set_power"), "device": .string("all"), "kind": .string("light"), "on": .bool(false)])
        #expect(all.content == "Turned off 2 lights.")
        #expect(all.metadata["count"] == "2")
        #expect(all.metadata["on"] == "false")
        let afterAll = await stub.snapshot()
        #expect(afterAll.devices.filter { $0.kind == .light }.allSatisfy { $0.isOn == false })

        let missingOn = try await kit.execute(arguments: ["action": .string("set_power"), "device": .string("living room")])
        #expect(missingOn.isError)
        #expect(missingOn.content.contains("on or off"))

        let unknown = try await kit.execute(arguments: ["action": .string("set_power"), "device": .string("garage"), "on": .bool(true)])
        #expect(unknown.isError)
        #expect(unknown.content.contains("couldn't find a device called 'garage'"))
        #expect(unknown.content.contains("Living Room Light"))
    }

    @Test("Reports ambiguous device names")
    func ambiguity() async throws {
        let stub = StubHomeController(devices: [
            HomeDevice(id: "d1", name: "Desk Lamp", room: "Office", kind: .light, isOn: true, brightnessPercent: 50),
            HomeDevice(id: "d2", name: "Desk Light", room: "Bedroom", kind: .light, isOn: false, brightnessPercent: 50),
        ])
        let output = try await tool(stub).execute(arguments: ["action": .string("set_power"), "device": .string("desk"), "on": .bool(false)])
        #expect(output.isError)
        #expect(output.content.contains("More than one device matches 'desk'"))
        #expect(output.content.contains("Desk Lamp (Office)"))
    }

    @Test("Sets brightness and validates the range")
    func brightness() async throws {
        let stub = StubHomeController()
        let kit = tool(stub)
        let set = try await kit.execute(arguments: ["action": .string("set_brightness"), "device": .string("living room"), "percent": .number(45)])
        #expect(!set.isError)
        #expect(set.content == "Set Living Room Light (Living Room) to 45% brightness.")
        #expect(set.metadata["device"] == "Living Room Light")
        #expect(set.metadata["percent"] == "45")
        let snapshot = await stub.snapshot()
        #expect(snapshot.devices.first { $0.id == "light-1" }?.brightnessPercent == 45)

        let all = try await kit.execute(arguments: ["action": .string("set_brightness"), "device": .string("all"), "percent": .number(30)])
        #expect(all.content == "Set 2 lights to 30% brightness.")
        #expect(all.metadata["count"] == "2")

        let tooHigh = try await kit.execute(arguments: ["action": .string("set_brightness"), "device": .string("living room"), "percent": .number(120)])
        #expect(tooHigh.isError)
        #expect(tooHigh.content.contains("between 0 and 100"))

        let missing = try await kit.execute(arguments: ["action": .string("set_brightness"), "device": .string("living room")])
        #expect(missing.isError)
        #expect(missing.content.contains("brightness percentage"))

        let thermostat = try await kit.execute(arguments: ["action": .string("set_brightness"), "device": .string("hall thermostat"), "percent": .number(40), "kind": .string("thermostat")])
        #expect(thermostat.isError)
        #expect(thermostat.content.contains("only works on lights"))
    }

    @Test("Sets thermostat temperature in Celsius and Fahrenheit")
    func temperature() async throws {
        let stub = StubHomeController()
        let kit = tool(stub)
        let celsius = try await kit.execute(arguments: ["action": .string("set_temperature"), "device": .string("hall thermostat"), "temperature": .number(22)])
        #expect(!celsius.isError)
        #expect(celsius.content == "Set Hall Thermostat (Hall) to 22°C.")
        #expect(celsius.metadata["device"] == "Hall Thermostat")
        #expect(celsius.metadata["celsius"] == "22.0")

        let fahrenheit = try await kit.execute(arguments: ["action": .string("set_temperature"), "device": .string("all"), "temperature": .number(72), "unit": .string("fahrenheit")])
        #expect(!fahrenheit.isError)
        #expect(fahrenheit.content == "Set Hall Thermostat (Hall) to 22.2°C.")
        let snapshot = await stub.snapshot()
        let target = snapshot.devices.first { $0.id == "thermo-1" }?.targetTemperatureC ?? 0
        #expect(abs(target - 22.222) < 0.01)

        let tooHot = try await kit.execute(arguments: ["action": .string("set_temperature"), "device": .string("hall"), "temperature": .number(100)])
        #expect(tooHot.isError)
        #expect(tooHot.content.contains("between 5°C and 40°C"))

        let badUnit = try await kit.execute(arguments: ["action": .string("set_temperature"), "device": .string("hall"), "temperature": .number(22), "unit": .string("kelvin")])
        #expect(badUnit.isError)
        #expect(badUnit.content.contains("celsius or fahrenheit"))

        let wrongKind = try await kit.execute(arguments: ["action": .string("set_temperature"), "device": .string("hall"), "temperature": .number(22), "kind": .string("light")])
        #expect(wrongKind.isError)
        #expect(wrongKind.content.contains("only works on thermostats"))

        let twoStub = StubHomeController(devices: [
            HomeDevice(id: "t1", name: "Upstairs Thermostat", room: "Upstairs", kind: .thermostat, targetTemperatureC: 20, currentTemperatureC: 19),
            HomeDevice(id: "t2", name: "Downstairs Thermostat", room: "Downstairs", kind: .thermostat, targetTemperatureC: 20, currentTemperatureC: 19),
        ])
        let both = try await tool(twoStub).execute(arguments: ["action": .string("set_temperature"), "device": .string("all"), "temperature": .number(23)])
        #expect(both.content == "Set 2 thermostats to 23°C.")
        #expect(both.metadata["count"] == "2")
    }

    @Test("Runs scenes by name with exact matches preferred")
    func scenes() async throws {
        let stub = StubHomeController()
        let kit = tool(stub)
        let run = try await kit.execute(arguments: ["action": .string("run_scene"), "scene": .string("movie night")])
        #expect(!run.isError)
        #expect(run.content == "Ran scene 'Movie Night'.")
        #expect(run.metadata["scene"] == "Movie Night")
        let snapshot = await stub.snapshot()
        #expect(snapshot.ranSceneIDs == ["scene-1"])

        let fuzzy = try await kit.execute(arguments: ["action": .string("run_scene"), "scene": .string("good")])
        #expect(fuzzy.content == "Ran scene 'Good Morning'.")

        let unknown = try await kit.execute(arguments: ["action": .string("run_scene"), "scene": .string("party")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("couldn't find a scene called 'party'"))
        #expect(unknown.content.contains("Movie Night"))

        let missing = try await kit.execute(arguments: ["action": .string("run_scene")])
        #expect(missing.isError)
        #expect(missing.content.contains("which scene"))

        let ambiguousStub = StubHomeController(scenes: [
            HomeScene(id: "s1", name: "Movie Night"),
            HomeScene(id: "s2", name: "Movie Night Upstairs"),
        ])
        let ambiguous = try await tool(ambiguousStub).execute(arguments: ["action": .string("run_scene"), "scene": .string("movie")])
        #expect(ambiguous.isError)
        #expect(ambiguous.content.contains("More than one scene matches 'movie'"))
        let exact = try await tool(ambiguousStub).execute(arguments: ["action": .string("run_scene"), "scene": .string("movie night")])
        #expect(exact.content == "Ran scene 'Movie Night'.")
    }

    @Test("Surfaces permission errors and rejects unknown actions")
    func errors() async throws {
        let stub = StubHomeController()
        await stub.setFailure(.permissionDenied("Home access is off."))
        let kit = tool(stub)
        let denied = try await kit.execute(arguments: ["action": .string("list_devices")])
        #expect(denied.isError)
        #expect(denied.content.contains("Home access is off."))
        let sceneDenied = try await kit.execute(arguments: ["action": .string("run_scene"), "scene": .string("Movie Night")])
        #expect(sceneDenied.isError)
        let unknown = try await kit.execute(arguments: ["action": .string("party_mode")])
        #expect(unknown.isError)
        #expect(unknown.content.contains("Unknown home action"))
        do {
            _ = try await kit.execute(arguments: [:])
            Issue.record("Expected missing action error")
        } catch {
            #expect(error.localizedDescription.contains("action"))
        }
        #if !canImport(HomeKit)
        let fallback = try await HomeKitTool().execute(arguments: ["action": .string("list_devices")])
        #expect(fallback.isError)
        #expect(fallback.content.contains("only available on iPhone and iPad"))
        #endif
    }
}

// MARK: - Built-in tool registration

@Suite("Built-in tool list")
struct BuiltInToolsTests {
    @Test("Registers homekit where HomeKit exists and inbox on macOS")
    func registration() {
        let ids = BuiltInTools.identifiers
        #expect(ids.contains("live_info"))
        #expect(ids.contains("timer"))
        #expect(ids.contains("notes_tasks"))
        #expect(ids.contains("memory"))
        #expect(ids.contains("conversation_prefs"))
        #expect(ids.contains("translate"))
        #expect(ids.contains("unit_conversion"))
        let tools = BuiltInTools.makeAll()
        #expect(tools.contains { $0.id == "live_info" })
        #expect(tools.contains { $0.id == "memory" })
        #expect(tools.contains { $0.id == "conversation_prefs" })
        #if canImport(HomeKit)
        #expect(ids.contains("homekit"))
        #expect(tools.contains { $0.id == "homekit" })
        #else
        #expect(!ids.contains("homekit"))
        #expect(!tools.contains { $0.id == "homekit" })
        #endif
        #if os(macOS)
        #expect(ids.contains("inbox"))
        #expect(tools.contains { $0.id == "inbox" })
        #else
        #expect(!ids.contains("inbox"))
        #expect(!tools.contains { $0.id == "inbox" })
        #endif
    }
}
