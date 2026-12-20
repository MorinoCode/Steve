import Foundation
import SteveCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Catalog of common apps, their bundle identifiers, and URL schemes.
public enum AppLaunchCatalog {
    public struct Entry: Sendable, Equatable {
        public let bundleID: String
        public let schemes: [String]
        public let displayName: String
        public let aliases: [String]

        public init(bundleID: String, schemes: [String], displayName: String, aliases: [String] = []) {
            self.bundleID = bundleID
            self.schemes = schemes
            self.displayName = displayName
            self.aliases = aliases
        }
    }

    public static let entries: [Entry] = [
        Entry(bundleID: "com.apple.mail", schemes: ["message://", "mailto:"], displayName: "Mail", aliases: ["email", "apple mail"]),
        Entry(bundleID: "com.apple.Maps", schemes: ["maps://"], displayName: "Maps", aliases: ["apple maps"]),
        Entry(bundleID: "com.apple.MobileSMS", schemes: ["sms://"], displayName: "Messages", aliases: ["imessage", "text messages", "texts"]),
        Entry(bundleID: "com.apple.iCal", schemes: ["calshow://"], displayName: "Calendar", aliases: ["cal"]),
        Entry(bundleID: "com.apple.Notes", schemes: ["mobilenotes://"], displayName: "Notes", aliases: ["apple notes"]),
        Entry(bundleID: "com.apple.reminders", schemes: ["x-apple-reminderkit://"], displayName: "Reminders", aliases: ["reminders"]),
        Entry(bundleID: "com.apple.Music", schemes: ["music://"], displayName: "Music", aliases: ["apple music"]),
        Entry(bundleID: "com.apple.Safari", schemes: ["https://www.apple.com"], displayName: "Safari", aliases: ["browser", "web browser"]),
        Entry(bundleID: "com.google.Chrome", schemes: ["googlechrome://"], displayName: "Google Chrome", aliases: ["chrome", "google chrome", "google browser"]),
        Entry(bundleID: "com.apple.FaceTime", schemes: ["facetime://"], displayName: "FaceTime", aliases: ["video call"]),
        Entry(bundleID: "com.apple.shortcuts", schemes: ["shortcuts://"], displayName: "Shortcuts", aliases: ["shortcut"]),
        Entry(bundleID: "com.apple.weather", schemes: ["weather://"], displayName: "Weather", aliases: ["apple weather"]),
        Entry(bundleID: "com.apple.Photos", schemes: ["photos-redirect://"], displayName: "Photos", aliases: ["photo library"]),
        Entry(bundleID: "com.apple.AppStore", schemes: ["itms-apps://"], displayName: "App Store", aliases: ["app store", "appstore"]),
        Entry(bundleID: "com.apple.podcasts", schemes: ["podcasts://"], displayName: "Podcasts", aliases: ["apple podcasts"]),
        Entry(bundleID: "com.apple.finder", schemes: [], displayName: "Finder"),
        Entry(bundleID: "com.apple.systempreferences", schemes: ["x-apple.systempreferences:"], displayName: "System Settings", aliases: ["settings", "system preferences", "preferences"]),
    ]

    /// Finds a catalog entry by display name, alias, or bundle identifier.
    public static func match(_ query: String) -> Entry? {
        var normalized = query
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("the ") {
            normalized.removeFirst(4)
        }
        if normalized.hasSuffix(".app") {
            normalized.removeLast(4)
        }
        if normalized.hasSuffix(" app") {
            normalized.removeLast(4)
        }
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.first { entry in
            entry.displayName.lowercased() == normalized
                || entry.bundleID.lowercased() == normalized
                || entry.aliases.contains(normalized)
        }
    }

    /// True when the launcher can resolve this query to an app, bundle ID, or link.
    /// Used to route direct "open X" commands without asking the model.
    public static func isResolvable(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if directURL(from: trimmed) != nil || webURL(from: trimmed) != nil { return true }
        if match(trimmed) != nil { return true }
        #if os(macOS)
        if trimmed.contains("."), !trimmed.contains(" "),
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) != nil {
            return true
        }
        if DefaultURLSchemeOpener.findMacApplication(named: trimmed) != nil { return true }
        #endif
        return false
    }

    /// Returns a URL when the query already includes a scheme (for example `https://apple.com`).
    public static func directURL(from query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.contains("://") || lower.hasPrefix("mailto:") || lower.hasPrefix("sms:") || lower.hasPrefix("tel:") else {
            return nil
        }
        return URL(string: trimmed)
    }

    /// Returns an https URL for a plain domain like `example.com` or `www.example.com/tickets`.
    /// Existing schemes are returned as-is. Bundle identifiers and normal app names return `nil`.
    public static func webURL(from query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        if let direct = directURL(from: trimmed) {
            return direct
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("com.") || lower.hasPrefix("org.") || lower.hasPrefix("net.") {
            return nil
        }
        guard trimmed.contains("."), !trimmed.hasPrefix("."), !trimmed.hasSuffix(".") else { return nil }
        let hostPart = trimmed.split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? trimmed
        let host = hostPart.split(separator: ":").first.map(String.init) ?? hostPart
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
              }),
              let tld = labels.last,
              tld.count >= 2,
              tld.allSatisfy(\.isLetter) else {
            return nil
        }
        return URL(string: "https://" + trimmed)
    }
}

/// Default app/URL opener backed by system URL schemes (iOS) and `NSWorkspace` (macOS).
@MainActor
public struct DefaultURLSchemeOpener {
    public init() {}

    public func openApplication(named query: String) async -> ActionResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("Tell me which app to open.")
        }

        if let url = AppLaunchCatalog.directURL(from: trimmed) {
            return await open(url: url)
        }

        #if os(macOS)
        if let entry = AppLaunchCatalog.match(trimmed) {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) {
                return await launchMacApplication(at: appURL, displayName: entry.displayName)
            }
            if let scheme = entry.schemes.first, let url = URL(string: scheme) {
                return await open(url: url)
            }
            return .failure("I couldn't find the \(entry.displayName) app on this Mac.")
        }
        if trimmed.contains("."), !trimmed.contains(" "),
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) {
            return await launchMacApplication(at: appURL, displayName: trimmed)
        }
        if let url = AppLaunchCatalog.webURL(from: trimmed) {
            return await open(url: url, successMessage: "Opened the website in your browser.")
        }
        if let appURL = Self.findMacApplication(named: trimmed) {
            return await launchMacApplication(at: appURL, displayName: trimmed)
        }
        return .failure("I couldn't find an app called '\(trimmed)'.")
        #else
        if let entry = AppLaunchCatalog.match(trimmed) {
            if let url = entry.schemes.compactMap({ URL(string: $0) }).first(where: { UIApplication.shared.canOpenURL($0) }) {
                let opened = await UIApplication.shared.open(url)
                return opened ? .success("Opened \(entry.displayName).") : .failure("I couldn't open \(entry.displayName).")
            }
            return .failure("I couldn't find an app for \(entry.displayName) on this device.")
        }
        if let url = AppLaunchCatalog.webURL(from: trimmed) {
            return await open(url: url, successMessage: "Opened the website in your browser.")
        }
        return .failure("I couldn't find an app called '\(trimmed)'.")
        #endif
    }

    public func open(url: URL, successMessage: String? = nil) async -> ActionResult {
        #if os(iOS)
        guard UIApplication.shared.canOpenURL(url) else {
            return .failure("No app on this device can open that link.")
        }
        let opened = await UIApplication.shared.open(url)
        return opened ? .success(successMessage ?? "Opened the link.") : .failure("The link could not be opened.")
        #elseif os(macOS)
        let opened = NSWorkspace.shared.open(url)
        return opened ? .success(successMessage ?? "Opened the link.") : .failure("The link could not be opened.")
        #else
        return .failure("Opening links is not supported on this platform.")
        #endif
    }

    #if os(macOS)
    private func launchMacApplication(at url: URL, displayName: String) async -> ActionResult {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error {
                    continuation.resume(returning: .failure("I couldn't open \(displayName): \(error.localizedDescription)"))
                } else {
                    continuation.resume(returning: .success("Opened \(displayName)."))
                }
            }
        }
    }

    /// Common short names that differ from the installed `.app` file name.
    nonisolated static let macAppAliases: [String: String] = [
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "google chrome browser": "Google Chrome",
        "firefox": "Firefox",
        "mozilla firefox": "Firefox",
        "brave": "Brave Browser",
        "edge": "Microsoft Edge",
        "microsoft edge": "Microsoft Edge",
        "vscode": "Visual Studio Code",
        "vs code": "Visual Studio Code",
        "code": "Visual Studio Code",
        "whatsapp": "WhatsApp",
        "telegram": "Telegram",
        "spotify": "Spotify",
        "notion": "Notion",
        "slack": "Slack",
        "discord": "Discord",
        "zoom": "zoom.us",
        "cursor": "Cursor",
        "terminal": "Terminal",
        "calculator": "Calculator",
        "activity monitor": "Activity Monitor",
    ]

    /// Looks for `<name>.app` in the standard application folders. Handles common
    /// aliases (for example `Chrome` finds `Google Chrome.app`) and falls back to
    /// a shortest-name contains match.
    nonisolated static func findMacApplication(named name: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased()
        guard normalized.count >= 2 else { return nil }
        let candidate = macAppAliases[normalized] ?? trimmed
        let fileManager = FileManager.default
        let directories = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/Applications/Utilities",
            NSHomeDirectory() + "/Applications",
        ]
        for directory in directories {
            let direct = URL(fileURLWithPath: directory).appendingPathComponent("\(candidate).app")
            if fileManager.fileExists(atPath: direct.path) {
                return direct
            }
            let contents = (try? fileManager.contentsOfDirectory(atPath: directory)) ?? []
            let wanted = ["\(normalized).app", "\(candidate.lowercased()).app"]
            if let match = contents.first(where: { wanted.contains($0.lowercased()) }) {
                return URL(fileURLWithPath: directory).appendingPathComponent(match)
            }
        }
        // Fuzzy fallback: prefer the shortest installed app whose name contains
        // the requested name (for example "Chrome" matches "Google Chrome.app").
        var installed: [(name: String, directory: String)] = []
        for directory in directories {
            let contents = (try? fileManager.contentsOfDirectory(atPath: directory)) ?? []
            for item in contents where item.hasSuffix(".app") {
                installed.append((item, directory))
            }
        }
        let query = normalized
        let matches = installed.filter { app in
            let base = String(app.name.dropLast(4)).lowercased()
            guard base != query else { return true }
            return base.hasPrefix(query + " ") || base.hasSuffix(" " + query) || base.contains(query)
        }.sorted { lhs, rhs in
            if lhs.name.count != rhs.name.count { return lhs.name.count < rhs.name.count }
            return lhs.name < rhs.name
        }
        guard let best = matches.first else { return nil }
        return URL(fileURLWithPath: best.directory).appendingPathComponent(best.name)
    }
    #endif
}

/// Platform-agnostic action executor that composes email/SMS through URL schemes.
public struct URLSchemeActionExecutor: ActionExecutor {
    public init() {}

    @MainActor
    public func openApplication(named name: String) async -> ActionResult {
        await DefaultURLSchemeOpener().openApplication(named: name)
    }

    @MainActor
    public func openURL(_ url: URL) async -> ActionResult {
        await DefaultURLSchemeOpener().open(url: url)
    }

    @MainActor
    public func composeEmail(to recipients: [String], subject: String, body: String) async -> ActionResult {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = recipients.joined(separator: ",")
        var items: [URLQueryItem] = []
        if !subject.isEmpty {
            items.append(URLQueryItem(name: "subject", value: subject))
        }
        if !body.isEmpty {
            items.append(URLQueryItem(name: "body", value: body))
        }
        if !items.isEmpty {
            components.queryItems = items
        }
        guard let url = components.url else {
            return .failure("I couldn't build the email draft link.")
        }
        return await DefaultURLSchemeOpener().open(url: url, successMessage: "Opened an email draft for you to review.")
    }

    @MainActor
    public func composeMessage(to recipients: [String], body: String) async -> ActionResult {
        var string = "sms:" + recipients.joined(separator: ",")
        if !body.isEmpty {
            string += "&body=" + Self.percentEncode(body)
        }
        guard let url = URL(string: string) else {
            return .failure("I couldn't build the message draft link.")
        }
        return await DefaultURLSchemeOpener().open(url: url, successMessage: "Opened a message draft for you to review.")
    }

    static func percentEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}

/// Opens apps and URLs from natural language requests.
public struct AppLauncherTool: SteveTool {
    public let id = "app_launcher"
    public let name = "open_app"
    public let description = "Open an app (Safari, Mail, Maps, Notes, Calendar, Messages, Reminders, Music, Photos, FaceTime, Shortcuts, App Store, Podcasts, Weather, Finder, System Settings, or an installed Mac app), a URL such as https://example.com, or a plain domain like example.com in the browser on the user's iPhone, iPad, or Mac. Use this with a web_search result to open an official ticket or shopping page; the user approves the link and finishes payment themselves."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "app": .string("App name, bundle identifier (macOS), or a full URL such as https://apple.com.")
            ],
            required: ["app"]
        )
    }

    private let executor: (any ActionExecutor)?

    public init(executor: (any ActionExecutor)? = nil) {
        self.executor = executor
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let app = try arguments.requiredString("app")
        let result: ActionResult
        if let executor {
            result = await executor.openApplication(named: app)
        } else {
            result = await DefaultURLSchemeOpener().openApplication(named: app)
        }
        return result.success ? .success(result.message, metadata: ["action": "open"]) : .failure(result.message)
    }
}
