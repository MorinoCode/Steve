import Foundation
import SteveCore
import SteveTools

/// Media actions recognized by direct voice commands.
public enum DirectMediaIntent: String, Equatable, Sendable {
    case play
    case pause
    case toggle
    case next
    case previous
    case stop
}

/// A command that Steve can run directly through a built-in tool, without
/// asking the language model. This keeps common actions reliable and fast even
/// with a small on-device model.
public enum DirectIntent: Equatable, Sendable {
    case openApp(String)
    case openWebsite(String)
    case webSearch(String)
    case media(DirectMediaIntent)
    case openSettings(pane: String)
    case createEvent(title: String, start: Date, end: Date?, notes: String?, location: String?)
    case createReminder(title: String, start: Date?, notes: String?)
    case moveCompanion(SteveCompanionPosition)
    case companionAction(SteveCompanionAction)
    case companionLook(SteveCompanionAppearanceChange)
    case createNote(String)
    case listNotes
    case deleteNote(String)
    case addTask(String)
    case listTasks
    case completeTask(String)
    case deleteTask(String)
    case setTimer(seconds: Int, label: String?)
    case setAlarm(time: Date, label: String?)
    case listTimers
    case cancelTimers(kind: String?)
    case translate(text: String, to: String)
    case convertUnits(value: Double, from: String, to: String)
    case summarizeInbox(channel: String, query: String?, limit: Int?)
    case suggestReply(channel: String, query: String?)
    case rainAlert(location: String?, when: String?)
    case traffic(origin: String?, destination: String)
    case currencyRate(amount: Double?, from: String, to: String)
    case stockPrice(symbol: String)
    case listHomeDevices(kind: String?)
    case listHomeScenes
    case setHomePower(device: String, kind: String?, on: Bool)
    case setHomeBrightness(device: String, percent: Int)
    case setHomeTemperature(device: String, celsius: Double)
    case runHomeScene(name: String)
    case rememberFact(String)
    case recallMemory(query: String?)
    case summarizeConversations
    case forgetFact(String)
    case setReplyLength(ReplyLength)
    case setContinuousConversation(enabled: Bool)
    case morningBriefing(period: String?)
    case addFollowUp(text: String, due: String?)
    case listFollowUps
    case completeFollowUp(query: String)
    case deleteFollowUp(query: String)
    case startEnglishPractice(level: String?)
    case checkEnglish(text: String)
    case englishTip
    case englishProgress
    case rockPaperScissors(choice: String)
    case startWordGuess
    case guessWord(String)
    case playTrivia
    case answerTrivia(String)
    case gameScore
    case healthStepCount
    case createRoutine(name: String, steps: [String])
    case runRoutine(name: String)
    case listRoutines
    case deleteRoutine(name: String)
}

extension DirectCommandParser {
    /// Parses a direct device command in English, Persian, or Finglish.
    /// Returns `nil` for questions, explanations, and general requests.
    public static func parse(_ text: String, now: Date = Date()) -> DirectIntent? {
        let normalized = intentNormalizePersian(text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if let intent = routineIntent(normalized) { return intent }
        if let intent = proactiveIntent(normalized, now: now) { return intent }
        if let intent = coachIntent(normalized) { return intent }
        if let intent = gamesIntent(normalized) { return intent }
        if let intent = settingsIntent(normalized) { return intent }
        if let intent = mediaIntent(normalized) { return intent }
        if let intent = timerListOrCancelIntent(normalized) { return intent }
        if let intent = alarmIntent(normalized, now: now) { return intent }
        if let intent = timerIntent(normalized) { return intent }
        if let intent = reminderIntent(normalized, now: now) { return intent }
        if let intent = eventIntent(normalized, now: now) { return intent }
        if let intent = companionMoveIntent(normalized) { return intent }
        if let intent = companionActionIntent(normalized) { return intent }
        if let intent = companionLookIntent(normalized) { return intent }
        if let intent = notesTasksIntent(normalized) { return intent }
        if let intent = memoryIntent(normalized) { return intent }
        if let intent = replyLengthIntent(normalized) { return intent }
        if let intent = continuousConversationIntent(normalized) { return intent }
        if let intent = homeListIntent(normalized) { return intent }
        if let intent = homeSceneIntent(normalized) { return intent }
        if let intent = homeBrightnessIntent(normalized) { return intent }
        if let intent = homeTemperatureIntent(normalized) { return intent }
        if let intent = homePowerIntent(normalized) { return intent }
        if let intent = translationIntent(normalized) { return intent }
        if let intent = unitConversionIntent(normalized) { return intent }
        if let intent = inboxIntent(normalized) { return intent }
        if let intent = rainAlertIntent(normalized) { return intent }
        if let intent = trafficIntent(normalized) { return intent }
        if let intent = currencyIntent(normalized) { return intent }
        if let intent = stockPriceIntent(normalized) { return intent }
        if let intent = healthIntent(normalized) { return intent }
        if let query = searchQuery(normalized) { return .webSearch(query) }
        if intentLooksLikeQuestion(normalized) { return nil }
        if let intent = openIntent(normalized) { return intent }
        return nil
    }

    // MARK: - Open app / website

    private static func openIntent(_ text: String) -> DirectIntent? {
        let sitePatterns = [
            #"^(?:open|go to|visit|browse to|show me)\s+(?:the\s+)?(?:website|site|web page|webpage)\s+(.+)$"#,
            #"^(?:go to|visit)\s+(.+)$"#,
        ]
        for pattern in sitePatterns {
            if let raw = intentFirstMatch(pattern: pattern, in: text) {
                let target = intentCleanTarget(raw)
                let stripped = stripSiteWord(target)
                if looksLikeWebTarget(stripped) {
                    return .openWebsite(stripped)
                }
            }
        }
        guard let target = openAppTarget(from: text) else { return nil }
        let stripped = stripSiteWord(target)
        if looksLikeWebTarget(stripped) {
            return .openWebsite(stripped)
        }
        return .openApp(target)
    }

    private static func stripSiteWord(_ target: String) -> String {
        var value = target
        let lower = value.lowercased()
        for prefix in ["website ", "site ", "web page ", "webpage ", "سایت ", "وبسایت ", "وب سایت "] where lower.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return intentCleanTarget(value)
    }

    static func looksLikeWebTarget(_ target: String) -> Bool {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return false }
        return AppLaunchCatalog.directURL(from: trimmed) != nil || AppLaunchCatalog.webURL(from: trimmed) != nil
    }

    // MARK: - Settings

    private static func settingsIntent(_ text: String) -> DirectIntent? {
        let patterns = [
            #"^(?:open|show|go to|bring up)?\s*(.+?)\s+(?:settings|preferences)(?:\s+pane)?\s*$"#,
            #"^(?:open|show|go to)\s+(?:the\s+)?settings\s+(?:for|to|of)\s+(.+)$"#,
            #"^تنظیمات\s+(.+?)(?:\s+رو|\s+را)?\s+(?:باز\s*کن|باز\s*کنید)$"#,
            #"^(.+?)\s+settings\s+(?:ro|ra|o)\s+(?:baz|open)\s+kon\b"#,
            #"^(?:baz|open)\s+kon\s+(.+?)\s+settings\b"#,
        ]
        for pattern in patterns {
            guard let raw = intentFirstMatch(pattern: pattern, in: text) else { continue }
            let pane = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pane.isEmpty else { continue }
            if pane.lowercased() == "open" || pane.lowercased() == "show" || pane.lowercased() == "go to" { continue }
            if let destination = resolveSettingsPane(pane) {
                return .openSettings(pane: destination.rawValue)
            }
        }
        return nil
    }

    private static func resolveSettingsPane(_ raw: String) -> SystemSettingsDestination? {
        let normalized = intentNormalizePersian(raw)
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"[^a-z0-9\s\u{0600}-\u{06FF}]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { return nil }
        let mapped = paneAliases[normalized] ?? normalized
        guard let destination = SystemSettingsDestination.match(mapped) else { return nil }
        // "open settings" alone stays an app-open command handled elsewhere.
        if destination == .general && normalized == "system" { return destination }
        return destination
    }

    private static let paneAliases: [String: String] = [
        "وای فای": "wifi",
        "وایفای": "wifi",
        "وای فای ": "wifi",
        "wi fi": "wifi",
        "wifi": "wifi",
        "اینترنت": "network",
        "بلوتوث": "bluetooth",
        "بلوتوس": "bluetooth",
        "bluetooth": "bluetooth",
        "صدا": "sound",
        "صوت": "sound",
        "sound": "sound",
        "نمایشگر": "display",
        "تصویر": "display",
        "display": "display",
        "روشنایی": "display",
        "اعلان": "notifications",
        "اعلان ها": "notifications",
        "notifications": "notifications",
        "کیبورد": "keyboard",
        "keyboard": "keyboard",
        "ماوس": "mouse",
        "mouse": "mouse",
        "باتری": "battery",
        "battery": "battery",
        "حریم خصوصی": "privacy",
        "privacy": "privacy",
        "دسترسی پذیری": "accessibility",
        "accessibility": "accessibility",
        "ظاهر": "appearance",
        "appearance": "appearance",
        "شبکه": "network",
        "network": "network",
        "تمرکز": "focus",
        "focus": "focus",
        "تاریخ و ساعت": "date and time",
        "والپیپر": "wallpaper",
        "wallpaper": "wallpaper",
        "به روز رسانی": "software update",
        "آپدیت": "software update",
    ]

    // MARK: - Media

    private static func mediaIntent(_ text: String) -> DirectIntent? {
        let cleaned = intentStripFillers(intentCleanTarget(text))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .lowercased()
        guard !cleaned.isEmpty else { return nil }
        return mediaPhrases[cleaned].map { .media($0) }
    }

    private static let mediaPhrases: [String: DirectMediaIntent] = [
        "play": .play,
        "play music": .play,
        "play the music": .play,
        "play some music": .play,
        "play song": .play,
        "play a song": .play,
        "resume": .play,
        "resume music": .play,
        "resume the music": .play,
        "continue music": .play,
        "music play": .play,
        "موسیقی رو پخش کن": .play,
        "اهنگ رو پخش کن": .play,
        "آهنگ رو پخش کن": .play,
        "موسیقی پخش کن": .play,
        "پخش کن": .play,
        "musighi ro play kon": .play,
        "ahang ro play kon": .play,
        "music ro play kon": .play,
        "pause": .pause,
        "pause music": .pause,
        "pause the music": .pause,
        "pause song": .pause,
        "pause the song": .pause,
        "pause playback": .pause,
        "music pause": .pause,
        "موسیقی رو نگه دار": .pause,
        "موسیقی رو قطع کن": .pause,
        "موسیقی رو متوقف کن": .pause,
        "اهنگ رو نگه دار": .pause,
        "آهنگ رو قطع کن": .pause,
        "موسیقی رو بس کن": .pause,
        "musighi ro pause kon": .pause,
        "ahang ro pause kon": .pause,
        "music ro pause kon": .pause,
        "pause kon": .pause,
        "toggle music": .toggle,
        "toggle playback": .toggle,
        "next": .next,
        "next track": .next,
        "next song": .next,
        "next music": .next,
        "skip": .next,
        "skip track": .next,
        "skip song": .next,
        "skip this song": .next,
        "skip to next track": .next,
        "next song ro play kon": .next,
        "اهنگ بعدی": .next,
        "آهنگ بعدی": .next,
        "next kon": .next,
        "previous": .previous,
        "previous track": .previous,
        "previous song": .previous,
        "last track": .previous,
        "last song": .previous,
        "go back a song": .previous,
        "back a track": .previous,
        "previous song ro play kon": .previous,
        "اهنگ قبلی": .previous,
        "آهنگ قبلی": .previous,
        "stop music": .stop,
        "stop the music": .stop,
        "stop playback": .stop,
        "stop song": .stop,
    ]

    // MARK: - Reminders and events

    private static func reminderIntent(_ text: String, now: Date) -> DirectIntent? {
        if let groups = intentFirstMatchGroups(
            pattern: #"^(?:remind me|remind)\s+in\s+(.+?)\s+(?:to|about)\s+(.+)$"#,
            in: text
        ), groups.count == 2, let seconds = TimerDurationParser.parseLoose(groups[0]), seconds > 0 {
            let title = stripLeadingArticle(intentCleanTarget(groups[1]))
            if !title.isEmpty, title.count <= 120, title.split(separator: " ").count <= 18 {
                return .createReminder(title: title, start: now.addingTimeInterval(seconds), notes: nil)
            }
        }
        let patterns = [
            #"^(?:remind me|remind)\s+(?:to\s+|about\s+)?(.+)$"#,
            #"^(?:set|create|add|make|new)\s+(?:a\s+|an\s+)?reminder\s+(?:to\s+|about\s+|for\s+)?(.+)$"#,
            #"^remember to\s+(.+)$"#,
            #"^(?:یادم بنداز|یادم بینداز|یادآوری کن|به من یادآوری کن)\s+(.+)$"#,
            #"^یادآوری\s+(.+)$"#,
        ]
        var rest: String?
        for pattern in patterns {
            if let raw = intentFirstMatch(pattern: pattern, in: text) {
                rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        guard let rest, !rest.isEmpty else { return nil }
        let lowerRest = rest.lowercased()
        let questionPrefixes = ["what ", "when ", "where ", "who ", "why ", "how ", "if ", "whether ", "چی ", "چرا ", "چطور "]
        if questionPrefixes.contains(where: { lowerRest.hasPrefix($0) }) || rest.hasSuffix("?") || rest.hasSuffix("؟") {
            return nil
        }
        let split = splitTitleAndDate(rest, now: now)
        var title = intentCleanTarget(split.title)
        title = stripLeadingArticle(title)
        guard !title.isEmpty, title.count <= 120, title.split(separator: " ").count <= 18 else { return nil }
        return .createReminder(title: title, start: split.date, notes: nil)
    }

    private static func eventIntent(_ text: String, now: Date) -> DirectIntent? {
        let patterns = [
            #"^(?:create|schedule|add|make|set up|book|new)\s+(?:a\s+|an\s+|new\s+)?(?:calendar\s+)?event\s+(?:called\s+|titled\s+|named\s+|for\s+)?(.+)$"#,
            #"^(?:schedule|book)\s+(.+)$"#,
        ]
        var rest: String?
        for pattern in patterns {
            if let raw = intentFirstMatch(pattern: pattern, in: text) {
                rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        guard let rest, !rest.isEmpty else { return nil }
        let split = splitTitleAndDate(rest, now: now)
        guard let start = split.date else { return nil }
        var title = intentCleanTarget(split.title)
        title = stripLeadingArticle(title)
        title = title.replacingOccurrences(of: #"(?i)\s+(?:on|in)\s+my\s+calendar$"#, with: "", options: .regularExpression)
        title = title.replacingOccurrences(of: #"(?i)\s+(?:today|tomorrow|tonight)$"#, with: "", options: .regularExpression)
        title = intentCleanTarget(title)
        guard !title.isEmpty, title.count <= 120, title.split(separator: " ").count <= 18 else { return nil }
        return .createEvent(title: title, start: start, end: nil, notes: nil, location: nil)
    }

    private static func stripLeadingArticle(_ text: String) -> String {
        let lower = text.lowercased()
        for article in ["a ", "an ", "the "] where lower.hasPrefix(article) {
            return String(text.dropFirst(article.count)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// Finds the earliest word boundary where the remaining suffix is a date or
    /// time expression. "Standup tomorrow at 9:30" → title "Standup", date tomorrow 9:30.
    private static func splitTitleAndDate(_ raw: String, now: Date) -> (title: String, date: Date?) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = text.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count > 1 else { return (text, nil) }
        var searchStart = text.startIndex
        var starts: [String.Index] = []
        for token in tokens.dropFirst() {
            if let range = text.range(of: String(token), range: searchStart..<text.endIndex) {
                starts.append(range.lowerBound)
                searchStart = range.upperBound
            }
        }
        for start in starts {
            let suffix = String(text[start...]).trimmingCharacters(in: .whitespaces)
            guard !suffix.isEmpty else { continue }
            if let date = DirectDateTimeParser.parse(suffix, now: now) {
                var title = String(text[..<start]).trimmingCharacters(in: .whitespaces)
                title = title.replacingOccurrences(of: #"(?i)[\s,]+(?:at|on|for|by|in)$"#, with: "", options: .regularExpression)
                title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                return (title, date)
            }
        }
        return (text, nil)
    }

    // MARK: - Companion movement

    /// Recognizes "move to the corner", "go to the top left corner",
    /// "you should move to the center", and Persian/Finglish equivalents.
    private static func companionMoveIntent(_ text: String) -> DirectIntent? {
        let normalized = intentNormalizePersian(text)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !intentLooksLikeQuestion(normalized) else { return nil }
        let command = stripCompanionLeadIns(normalized)
        guard !command.isEmpty else { return nil }

        let englishVerb = command.range(
            of: #"^(?:move|go|walk|slide|jump|hop|run|fly|come|get|send|bring|head|sit|stand)\b"#,
            options: .regularExpression
        ) != nil
        let persianVerb = normalized.range(
            of: #"(?:^|\s)(?:برو|بشین|بایست|حرکت کن|بپر|جابه جا شو|boro|bere|harakat kon|bepar)(?:\s|$)"#,
            options: .regularExpression
        ) != nil
        guard englishVerb || persianVerb else { return nil }

        let wantsCenter = command.contains("center")
            || command.contains("centre")
            || command.contains("middle")
            || normalized.contains("وسط")
            || normalized.contains("مرکز")
        if wantsCenter {
            return .moveCompanion(.center)
        }

        let vertical: String?
        if command.range(of: #"\b(top|upper)\b|بالا"#, options: .regularExpression) != nil {
            vertical = "top"
        } else if command.range(of: #"\b(bottom|lower)\b|پایین"#, options: .regularExpression) != nil {
            vertical = "bottom"
        } else {
            vertical = nil
        }
        let horizontal: String?
        if command.range(of: #"\bleft\b|چپ"#, options: .regularExpression) != nil {
            horizontal = "left"
        } else if command.range(of: #"\bright\b|راست"#, options: .regularExpression) != nil {
            horizontal = "right"
        } else {
            horizontal = nil
        }

        let mentionsCorner = command.contains("corner")
            || command.contains("گوشه")
            || command.contains("gooshe")
            || command.contains("gushe")
        let hasCornerPair = vertical != nil && horizontal != nil
        guard mentionsCorner || hasCornerPair else { return nil }
        let hasDirection = vertical != nil || horizontal != nil
        let genericCorner = command.range(
            of: #"corner\s*(?:of\s+(?:the\s+)?(?:screen|desktop|display))?\s*(?:please|pls|now)?\s*$"#,
            options: .regularExpression
        ) != nil
        guard hasDirection || genericCorner || persianVerb else { return nil }

        switch (vertical ?? "bottom", horizontal ?? "right") {
        case ("top", "left"):
            return .moveCompanion(.topLeft)
        case ("top", "right"):
            return .moveCompanion(.topRight)
        case ("bottom", "left"):
            return .moveCompanion(.bottomLeft)
        default:
            return .moveCompanion(.bottomRight)
        }
    }

    /// Removes polite lead-ins like "you should", "Steve,", or "please" so
    /// conversational commands reach the movement verb.
    private static func stripCompanionLeadIns(_ text: String) -> String {
        var result = text
        let leadIns = [
            "hey steve", "hi steve", "ok steve", "okay steve", "steve", "hey", "ok", "okay",
            "you should", "you must", "you need to", "you have to", "you can", "you gotta",
            "i want you to", "i need you to", "i'd like you to", "id like you to",
            "please", "pls", "plz", "can you", "could you", "would you", "will you",
            "can u", "could u", "just", "now", "go ahead and",
            "لطفا", "لطفاً", "استیو", "باید", "میشه", "میتونی", "برام",
            "lotfan", "mishe", "mitooni", "baram",
        ]
        let trailing = ["please", "pls", "plz", "now", "لطفا", "لطفاً", "برام", "lotfan"]
        let punctuation = CharacterSet(charactersIn: " ,.!?؟:;،")
        var changed = true
        var rounds = 0
        while changed, rounds < 8 {
            changed = false
            rounds += 1
            let trimmed = result.trimmingCharacters(in: punctuation)
            let lower = trimmed.lowercased()
            for lead in leadIns {
                if lower == lead { return "" }
                if lower.hasPrefix(lead + " ") || lower.hasPrefix(lead + ",") || lower.hasPrefix(lead + "،") {
                    result = String(trimmed.dropFirst(lead.count)).trimmingCharacters(in: punctuation)
                    changed = true
                    break
                }
            }
            if changed { continue }
            for tail in trailing where lower.hasSuffix(" " + tail) {
                result = String(trimmed.dropLast(tail.count)).trimmingCharacters(in: punctuation)
                changed = true
                break
            }
        }
        return result.trimmingCharacters(in: punctuation)
    }

    // MARK: - Companion actions and look

    private static func companionNormalized(_ text: String) -> String {
        intentNormalizePersian(text)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func companionMatchesAny(_ command: String, _ patterns: [String]) -> Bool {
        let range = NSRange(command.startIndex..<command.endIndex, in: command)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            if regex.firstMatch(in: command, options: [], range: range) != nil { return true }
        }
        return false
    }

    /// Recognizes actions like “jump”, “turn around”, “dance”, “sit down”,
    /// “stand up”, “hide”, “come here”, “go to the window”, “bigger”, and
    /// “smaller”, in English, Persian, and Finglish.
    private static func companionActionIntent(_ text: String) -> DirectIntent? {
        let normalized = companionNormalized(text)
        guard !normalized.isEmpty, !intentLooksLikeQuestion(normalized) else { return nil }
        let command = stripCompanionLeadIns(normalized)
        guard !command.isEmpty else { return nil }

        if companionMatchesAny(command, [
            #"^(?:jump|hop)(?:\s+up)?$"#,
            #"^بپر$"#,
            #"^jump\s*kon$"#,
            #"^bepar$"#,
        ]) { return .companionAction(.jump) }
        if companionMatchesAny(command, [
            #"^spin(?:\s+around)?$"#,
            #"^turn\s+around$"#,
            #"^بچرخ(?:\s+دور\s+خودت)?$"#,
            #"^(?:dore\s+khodat\s+)?becharkh$"#,
        ]) { return .companionAction(.spin) }
        if companionMatchesAny(command, [
            #"^dance(?:\s+for\s+me)?$"#,
            #"^dance\s*kon$"#,
            #"^برقص$"#,
            #"^beraghs$"#,
        ]) { return .companionAction(.dance) }
        if companionMatchesAny(command, [
            #"^sit(?:\s+down)?$"#,
            #"^sit\s*kon$"#,
            #"^بشین$"#,
            #"^beshin$"#,
        ]) { return .companionAction(.sit) }
        if companionMatchesAny(command, [
            #"^stand(?:\s+up)?$"#,
            #"^get\s+up$"#,
            #"^(?:بایست|پاشو)$"#,
            #"^(?:vaisa|pasho|boland\s*sho)$"#,
        ]) { return .companionAction(.stand) }
        if companionMatchesAny(command, [
            #"^hide$"#,
            #"^go\s+away$"#,
            #"^disappear$"#,
            #"^(?:مخفی|غیب|ناپدید)\s*شو$"#,
            #"^(?:ghayeb|napadid|makhfi)\s*sho$"#,
        ]) { return .companionAction(.hide) }
        if companionMatchesAny(command, [
            #"^come(?:\s+(?:here|to\s+me|back))?$"#,
            #"^بیا(?:\s+اینجا)?$"#,
            #"^biya(?:\s+inja)?$"#,
        ]) { return .companionAction(.comeHere) }
        if companionMatchesAny(command, [
            #"^go\s+(?:to|near|by)\s+(?:the\s+)?window$"#,
            #"^برو\s+(?:پیش|کنار|جلوی)\s+پنجره$"#,
            #"^boro\s+(?:pish|kenar|jeloye)\s+panjere$"#,
        ]) { return .companionAction(.goToWindow) }
        if companionMatchesAny(command, [
            #"^(?:get\s+|be\s+|make\s+yourself\s+)?bigger$"#,
            #"^grow$"#,
            #"^بزرگ\s*تر\s*شو$"#,
            #"^bozorg\s*tar\s*sho$"#,
        ]) { return .companionAction(.bigger) }
        if companionMatchesAny(command, [
            #"^(?:get\s+|be\s+|make\s+yourself\s+)?smaller$"#,
            #"^shrink$"#,
            #"^کوچک\s*تر\s*شو$"#,
            #"^(?:kuchik|kochik)\s*tar\s*sho$"#,
        ]) { return .companionAction(.smaller) }
        return nil
    }

    /// Recognizes look commands like “take off your glasses”, “put on your
    /// glasses”, “change your outfit”, “make your shirt blue”, and Persian or
    /// Finglish equivalents.
    private static func companionLookIntent(_ text: String) -> DirectIntent? {
        let normalized = companionNormalized(text)
        guard !normalized.isEmpty, !intentLooksLikeQuestion(normalized) else { return nil }
        let command = stripCompanionLeadIns(normalized)
        guard !command.isEmpty else { return nil }

        if companionMatchesAny(command, [
            #"^(?:take\s+off|remove|drop)\s+(?:your\s+)?(?:glasses|eyeglasses)$"#,
            #"^(?:your\s+)?(?:glasses|eyeglasses)\s+off$"#,
            #"^عینک\s*(?:ت|تان)?\s*(?:رو|را|و)?\s*(?:از\s+صورت\s*ت\s+)?(?:در\s*بیار|بردار|باز\s*کن)$"#,
            #"^(?:eynak|einak)\s*(?:et|eto)?\s*(?:ro\s*)?(?:dar\s*biyar|bardar)$"#,
        ]) { return .companionLook(.glassesOff) }
        if companionMatchesAny(command, [
            #"^(?:put\s+on|wear)\s+(?:your\s+)?(?:glasses|eyeglasses)$"#,
            #"^(?:your\s+)?(?:glasses|eyeglasses)\s+on$"#,
            #"^عینک\s*(?:ت|تان)?\s*(?:رو|را|و)?\s*(?:بزن|بذار|بگذار|به\s*چشم\s*بزن)$"#,
            #"^(?:eynak|einak)\s*(?:et|eto)?\s*(?:ro\s*)?(?:bezan|bezar|bez(?:a|e)r)$"#,
        ]) { return .companionLook(.glassesOn) }
        if companionMatchesAny(command, [
            #"^(?:change|swap)\s+(?:your\s+)?(?:outfit|clothes|shirt|jacket|top|sweater|turtleneck)$"#,
            #"^toggle\s+(?:your\s+)?outfit$"#,
            #"^کت\s*(?:ت|تو|تان)?\s*(?:رو|را|و)?\s*عوض\s*کن$"#,
            #"^(?:lebaset|lebasat|lebas|ketat|ket)\s*(?:o|ro|ra)?\s*avaz\s*kon$"#,
        ]) { return .companionLook(.toggleOutfit) }
        if companionMatchesAny(command, [
            #"^(?:make\s+)?your\s+(?:shirt|top|sweater|turtleneck)\s+blue$"#,
            #"^blue\s+(?:shirt|crewneck|sweater|turtleneck)$"#,
            #"^(?:رنگ\s+)?(?:لباس|پیراهن|تیشرت)\s*(?:ت|تو|تان)?\s*(?:رو|را|و)?\s*(?:آبی|ابی)\s*کن$"#,
            #"^(?:rang\s*e?\s*)?(?:lebaset|lebasat|lebas|pirahanat|pirahan|tishertat|tishert)\s*(?:o|ro|ra)?\s*abi\s*kon$"#,
        ]) { return .companionLook(.blueShirt) }
        if companionMatchesAny(command, [
            #"^(?:make\s+)?your\s+(?:shirt|top|sweater|turtleneck)\s+black$"#,
            #"^black\s+(?:shirt|turtleneck)$"#,
            #"^(?:رنگ\s+)?(?:لباس|پیراهن|تیشرت)\s*(?:ت|تو|تان)?\s*(?:رو|را|و)?\s*(?:مشکی)\s*کن$"#,
            #"^(?:rang\s*e?\s*)?(?:lebaset|lebasat|lebas|pirahanat|pirahan|tishertat|tishert)\s*(?:o|ro|ra)?\s*meshki\s*kon$"#,
        ]) { return .companionLook(.blackShirt) }
        return nil
    }

    // MARK: - Timers and alarms

    /// Normalizes a newly added command without lowercasing the payload and
    /// removes trailing politeness words while keeping the user's text intact.
    private static func newCommandText(_ raw: String) -> String {
        var text = intentNormalizePersian(raw)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n"))
        let trailingFillers = ["please", "pls", "plz", "لطفا", "لطفاً", "برام"]
        var changed = true
        var rounds = 0
        while changed, rounds < 4 {
            changed = false
            rounds += 1
            let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?؟:;،"))
            let lower = trimmed.lowercased()
            for filler in trailingFillers where lower.hasSuffix(" " + filler) || lower == filler {
                if lower == filler {
                    text = ""
                    changed = true
                    break
                }
                text = String(trimmed.dropLast(filler.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?؟:;،"))
                changed = true
                break
            }
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?؟:;،"))
    }

    /// Recognizes "list timers", "what timers do I have", and cancel commands
    /// like "cancel the timer", "cancel my alarm", or "تایمر رو لغو کن".
    private static func timerListOrCancelIntent(_ text: String) -> DirectIntent? {
        let command = stripCompanionLeadIns(companionNormalized(text))
        guard !command.isEmpty else { return nil }
        if companionMatchesAny(command, [
            #"^(?:list|show|see|check)\s+(?:my\s+|the\s+|all\s+)?(?:active\s+)?(?:timers?|alarms?)$"#,
            #"^(?:what|which)\s+(?:timers?|alarms?)(?:\s+(?:do i have|are (?:set|running|active)|are there))?$"#,
            #"^(?:my|active)\s+(?:timers?|alarms?)$"#,
            #"^(?:تایمرها|تایمرهام|تایمر هام|تایمر ها)(?: (?:رو|را))?(?: (?:نشون بده|نشونم بده|بگو|لیست کن))?$"#,
            #"^تایمر(?: (?:رو|را))? (?:نشون بده|نشونم بده|بگو|لیست کن)$"#,
            #"^(?:آلارمها|آلارمهام|آلارم هام|آلارم ها)(?: (?:رو|را))?(?: (?:نشون بده|نشونم بده|بگو|لیست کن))?$"#,
            #"^آلارم(?: (?:رو|را))? (?:نشون بده|نشونم بده|بگو|لیست کن)$"#,
            #"^(?:timerha|timer ham|timer ha|timeram|alarmha|alarm ham|alarm ha|alarmam)(?: (?:ro|ra))?(?: (?:neshon|neshun|nishon) bede| b(?:e|i)go| list kon)?$"#,
            #"^(?:timer|alarm)(?: (?:ro|ra))? (?:neshon|neshun|nishon) bede$"#,
            #"^(?:list|show) (?:timerha|timer ham|alarmha|alarm ham)$"#,
        ]) { return .listTimers }
        if companionMatchesAny(command, [
            #"^(?:cancel|stop|clear|remove|delete)\s+(?:the\s+|my\s+|all\s+)?(?:active\s+)?alarms?$"#,
            #"^(?:cancel|stop|clear|remove|delete)\s+(?:all\s+)?(?:the\s+|my\s+)?timers?$"#,
            #"^(?:آلارمها|آلارمهام|آلارم هام|آلارم ها|آلارم)(?: (?:رو|را))? (?:لغو|کنسل|حذف|پاک) کن$"#,
            #"^(?:تایمرها|تایمرهام|تایمر هام|تایمر ها|تایمر)(?: (?:رو|را))? (?:لغو|کنسل|حذف|پاک) کن$"#,
            #"^(?:alarm(?:ha| ham| ha)?|timer(?:ha| ham| ha)?)(?: (?:ro|ra))? (?:cancel(?: kon)?|laghv(?: kon)?|pak kon|stop)$"#,
            #"^(?:cancel|stop) (?:timer|timerha|alarm|alarmha)(?: (?:ro|ra))?$"#,
        ]) {
            let mentionsAlarm = command.contains("alarm") || command.contains("آلارم")
            let mentionsTimer = command.contains("timer") || command.contains("تایمر")
            if mentionsAlarm && !mentionsTimer { return .cancelTimers(kind: "alarm") }
            if mentionsTimer && !mentionsAlarm { return .cancelTimers(kind: "timer") }
            return .cancelTimers(kind: nil)
        }
        return nil
    }

    /// Recognizes "set a timer for 5 minutes", "5 minute timer",
    /// "remind me in 3 minutes", "تایمر ۵ دقیقه", "تایمر بذار برای ۵ دقیقه",
    /// and Finglish "timer bezar baraye 5 daghiqe". Also keeps an optional
    /// label such as "set a timer for 5 minutes called Tea".
    private static func timerIntent(_ text: String) -> DirectIntent? {
        let command = stripCompanionLeadIns(companionNormalized(text))
        guard !command.isEmpty else { return nil }
        let mentionsTimer = command.range(of: #"\b(?:timer|countdown)\b"#, options: .regularExpression) != nil
            || command.contains("تایمر")
        let remindIn = command.range(of: #"^(?:remind me|remind|wake me(?: up)?)\s+in\s+"#, options: .regularExpression) != nil
        let persianRemindIn = companionMatchesAny(command, [
            #"^\d+(?:\.\d+)?\s*(?:دقیقه|ثانیه|ساعت)\s*(?:دیگه|بعد)?\s*(?:یادم بنداز|یادم بینداز)$"#,
            #"^\d+(?:\.\d+)?\s*(?:daghiqe|daqiqe|daghighe|saniye|saat)\s*(?:dig(?:e|eh)|baad)?\s*(?:yadam bendaz|yadam biyandaz)$"#,
        ])
        guard mentionsTimer || remindIn || persianRemindIn else { return nil }
        if remindIn, companionMatchesAny(command, [
            #"^(?:remind me|remind)\s+in\s+.+?\s+(?:to|about)\s+.+$"#,
        ]) { return nil }
        if !remindIn, !persianRemindIn, intentLooksLikeQuestion(command) { return nil }
        let (durationCommand, label) = timerCommandAndLabel(from: command)
        guard let seconds = TimerDurationParser.parseLoose(durationCommand),
              seconds >= 1, seconds <= 604_800 else { return nil }
        return .setTimer(seconds: Int(seconds.rounded()), label: label)
    }

    /// Splits an optional timer label from the duration command. Supports
    /// "called/named/labeled <label>", "with label <label>", and Finglish
    /// "be esm <label>" / Persian "به اسم <label>".
    private static func timerCommandAndLabel(from command: String) -> (command: String, label: String?) {
        let patterns = [
            #"\s+(?:called|named|labeled|labelled)\s+(.+)$"#,
            #"\s+with\s+(?:the\s+)?label\s+(.+)$"#,
            #"\s+be\s+(?:esm|name)\s+(.+)$"#,
            #"\s+به\s+(?:نام|اسم)\s+(.+)$"#,
        ]
        let fullRange = NSRange(command.startIndex..<command.endIndex, in: command)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: command, options: [], range: fullRange),
                  match.numberOfRanges > 1,
                  let labelRange = Range(match.range(at: 1), in: command),
                  let matchRange = Range(match.range, in: command) else { continue }
            let quoteTrim = CharacterSet(charactersIn: " \"'“”‘’")
            let punctuationTrim = CharacterSet(charactersIn: ".!?؟:;،,")
            let label = String(command[labelRange])
                .trimmingCharacters(in: quoteTrim)
                .trimmingCharacters(in: punctuationTrim)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { continue }
            let prefix = String(command[..<matchRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (prefix.isEmpty ? command : prefix, String(label.prefix(120)))
        }
        return (command, nil)
    }

    /// Recognizes "set an alarm for 7:30 am", "wake me up at 7",
    /// "آلارم ساعت ۷ صبح", "ساعت ۷ آلارم بذار", and Finglish "alarm bezar saat 7".
    private static func alarmIntent(_ text: String, now: Date) -> DirectIntent? {
        let command = stripCompanionLeadIns(companionNormalized(text))
        guard !command.isEmpty else { return nil }
        let mentionsAlarm = command.range(of: #"\balarms?\b"#, options: .regularExpression) != nil
            || command.contains("آلارم")
        let wakeUp = command.range(of: #"^wake me(?: up)?\s+(?:at|by)\s+"#, options: .regularExpression) != nil
        guard mentionsAlarm || wakeUp else { return nil }
        if mentionsAlarm, intentLooksLikeQuestion(command) { return nil }
        let patterns: [String] = [
            #"^(?:set|create|add|make|put)\s+(?:an?\s+|my\s+)?alarm(?:\s+(?:for|at))?\s+(.+)$"#,
            #"^alarm\s+(?:bezar|bez(?:a|e)r|set kon|tanzim kon)\s+(?:baraye\s+|saat\s+)?(.+)$"#,
            #"^(?:ساعت\s+)?(.+?)\s+آلارم\s+(?:بذار|بگذار|تنظیم کن|بزن)$"#,
            #"^برای\s+(.+?)\s+آلارم\s+(?:بذار|بگذار|تنظیم کن|بزن)$"#,
            #"^آلارم\s+(?:بذار|بگذار|تنظیم کن|بزن)\s+(?:برای\s+|ساعت\s+)?(.+)$"#,
            #"^(?:saat\s+)?(.+?)\s+alarm\s+(?:bezar|bez(?:a|e)r|set kon|tanzim kon)$"#,
            #"^wake me(?:\s+up)?\s+(?:at|by)\s+(.+)$"#,
            #"^alarm(?:\s+(?:for|at))?\s+(.+)$"#,
            #"^آلارم\s+(?:برای\s+|ساعت\s+)?(.+?)(?:\s+(?:بذار|بگذار|تنظیم کن|بزن))?$"#,
            #"^alarm\s+(?:baraye|saat|ro\s+baraye)?\s*(.+?)(?:\s+(?:bezar|bez(?:a|e)r|set kon|tanzim kon))?$"#,
        ]
        for pattern in patterns {
            guard let raw = intentFirstMatch(pattern: pattern, in: command) else { continue }
            let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty else { continue }
            if let date = TimerClockParser.parse(candidate, now: now) {
                guard date > now else { return nil }
                return .setAlarm(time: date, label: nil)
            }
        }
        return nil
    }

    // MARK: - Notes and task list

    private static let notesListPhrases: Set<String> = [
        "show my notes", "show notes", "list my notes", "list notes", "my notes",
        "what are my notes", "read my notes", "see my notes", "what notes do i have",
        "یادداشت هام رو نشون بده", "یادداشت هام رو نشونم بده", "یادداشت هام رو بگو", "یادداشت هام",
        "یادداشت هام چیه", "یادداشت ها رو نشون بده", "یادداشت ها", "یادداشتام رو نشون بده", "یادداشتام",
        "نوت هام رو نشون بده", "نوت هام", "نوت ها", "لیست یادداشت هام", "لیست یادداشت ها",
    ]

    private static let taskListPhrases: Set<String> = [
        "show my tasks", "show my task list", "show my to-do list", "show my todo list", "show my to do list",
        "list my tasks", "list tasks", "list my task list", "my tasks", "my task list",
        "my to-do list", "my todo list", "my to do list", "what are my tasks", "what's on my task list",
        "what is on my task list", "what's on my to-do list", "what is on my to-do list",
        "what's on my to do list", "what is on my to do list", "read my task list", "read my tasks",
        "show tasks", "show task list", "show my todo",
        "لیست کارهام رو نشون بده", "لیست کار هام رو نشون بده", "کارهام رو نشون بده", "کار هام رو نشون بده",
        "تسک هام رو نشون بده", "تسکهام رو نشون بده", "لیست کارهام", "لیست کار هام", "لیست تسک هام",
        "تسک هام", "تسکهام", "کارهام", "کار هام", "کارهام چیه", "کار هام چیه", "تسک هام چیه",
        "لیست کارها", "کارها رو نشون بده",
    ]

    /// Recognizes notes and task-list commands: add, list, complete, delete.
    private static func notesTasksIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 600 else { return nil }
        let lower = command.lowercased()

        if notesListPhrases.contains(lower) { return .listNotes }
        if taskListPhrases.contains(lower) { return .listTasks }
        if companionMatchesAny(lower, [
            #"^(?:yaddashtha|yaddashtham|yad dasht ha|yad dasht ham|note ha|noteham)(?: (?:ro|ra))? (?:neshon|neshun|nishon) bede$"#,
            #"^(?:yaddashtha|yaddashtham|note ha|noteham)$"#,
        ]) { return .listNotes }
        if companionMatchesAny(lower, [
            #"^(?:taskha|task ham|kareham|karham|kar ha|liste kar(?:ha|ham)?)(?: (?:ro|ra))? (?:neshon|neshun|nishon) bede$"#,
            #"^(?:taskha|task ham|kareham|karham|liste karam)$"#,
        ]) { return .listTasks }
        if lower.hasPrefix("یادداشت ها") || lower.hasPrefix("یادداشت هام")
            || lower.hasPrefix("نوت ها") || lower.hasPrefix("نوت هام") {
            return nil
        }

        // Delete note (checked before add so "یادداشت X رو پاک کن" is not saved).
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:delete|remove)\s+(?:the\s+|my\s+)?note(?:\s+(?:about|titled|called|saying))?\s*:?\s+(.+)$"#,
            #"^(?:یادداشت|نوت)\s+(.+?)\s+(?:رو|را)\s+(?:پاک|حذف)\s*کن$"#,
            #"^(?:پاک|حذف)\s*کن\s+(?:یادداشت|نوت)\s+(.+)$"#,
            #"^(?:yaddasht|yad dasht|note)\s+(.+?)\s+(?:ro|ra|o)\s+(?:pak|hazf|delete)\s*kon$"#,
            #"^(?:pak|hazf)\s*kon\s+(?:yaddasht|note)\s+(.+)$"#,
        ]) {
            let query = intentCleanTarget(raw)
            if !query.isEmpty, query.count <= 500 { return .deleteNote(query) }
        }

        // Delete task.
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:delete|remove)\s+(?:the\s+)?task\s*:?\s+(.+)$"#,
            #"^(?:delete|remove)\s+(.+?)\s+from\s+(?:my\s+|the\s+)?(?:task|to-?do|to do|todo)\s+list$"#,
            #"^(?:تسک|کار)\s+(.+?)\s+(?:رو|را)\s+(?:پاک|حذف)\s*کن$"#,
            #"^(?:پاک|حذف)\s*کن\s+(?:تسک|کار)\s+(.+)$"#,
            #"^(?:task|kar)\s+(.+?)\s+(?:ro|ra|o)\s+(?:pak|hazf|delete)\s*kon$"#,
            #"^(?:pak|hazf)\s*kon\s+(?:task|kar)\s+(.+)$"#,
        ]) {
            let query = intentCleanTarget(raw)
            if !query.isEmpty, query.count <= 500 { return .deleteTask(query) }
        }

        // Complete task.
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:mark|complete|finish|check off)\s+(?:the\s+)?task\s+(.+?)(?:\s+as\s+done)?$"#,
            #"^(?:mark|complete|finish)\s+(.+?)\s+(?:as\s+)?done$"#,
            #"^(?:i(?:'m| am)?\s+)?done\s+with\s+(?:the\s+)?(?:task\s+)?(.+)$"#,
            #"^(?:تسک|کار)\s+(.+?)\s+(?:رو|را)\s+(?:تیک\s*بزن|انجام\s*شده\s*علامت\s*بزن|تموم\s*کردم|تمام\s*کردم|انجام\s*دادم)$"#,
            #"^(?:تیک\s*بزن|تموم\s*شده\s*علامت\s*بزن)\s+(?:تسک|کار)\s+(.+)$"#,
            #"^(?:task|kar)\s+(.+?)\s+(?:ro|ra|o)\s+(?:tick\s*bezan|tamam\s*kardam|anjam\s*dadam|done\s*kon|tick\s*kon)$"#,
            #"^(?:tick\s*bezan|tamam\s*kardam)\s+(?:task|kar)\s+(.+)$"#,
        ]) {
            let query = intentCleanTarget(raw)
            if !query.isEmpty, query.count <= 500 { return .completeTask(query) }
        }

        // Finglish add note first so "note kon X" is not read as English "note ...".
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:yad\s?dasht|yaddasht|note)\s+(?:kon|bezar|benevis)\s*:?\s+(.+)$"#,
            #"^(?:yad\s?dasht|yaddasht)\s+(.+)$"#,
        ]) {
            let note = intentCleanTarget(raw)
            if !note.isEmpty, note.count <= 500 { return .createNote(note) }
        }
        // Add note.
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:take|make|write|save|add|create)\s+(?:me\s+)?(?:a\s+)?note(?:\s+(?:that|about|saying|on))?\s*:?\s+(.+)$"#,
            #"^note(?:\s+down)?(?:\s+that)?(?:\s*:)?\s+(.+)$"#,
            #"^write\s+down\s+(.+)$"#,
            #"^jot\s+down\s+(.+)$"#,
            #"^(?:یه\s+)?یادداشت(?:\s+بردار|\s+بگیر|\s+بنویس|\s+کن)?\s*:?\s+(.+)$"#,
            #"^(?:یه\s+)?نوت(?:\s+بردار|\s+بگیر|\s+بنویس|\s+کن)?\s*:?\s+(.+)$"#,
        ]) {
            let note = intentCleanTarget(raw)
            if !note.isEmpty, note.count <= 500 { return .createNote(note) }
        }

        // Add task.
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:add|create|new)\s+(?:a\s+|new\s+)?task\s*:?\s+(.+)$"#,
            #"^(?:add|put)\s+(.+?)\s+(?:to|on)\s+(?:my\s+|the\s+)?(?:task|to-?do|to do|todo)\s+list$"#,
            #"^(?:add|put)\s+(.+?)\s+(?:to|on)\s+my\s+(?:tasks|to-?dos)$"#,
            #"^(?:یه\s+)?(?:تسک|کار)\s+اضافه\s*کن\s*:?\s+(.+)$"#,
            #"^(?:یه\s+)?(?:تسک|کار)\s+(.+?)\s+(?:رو|را)\s+(?:به\s+)?(?:لیست\s+کار(?:ها|هام)?\s+)?اضافه\s*کن$"#,
            #"^به\s+(?:لیست\s+کار(?:ها|هام)?|تسک\s*هام|کار\s*هام)\s+اضافه\s*کن\s*:?\s+(.+)$"#,
            #"^(?:task|kar)\s+ezafe\s*kon\s*:?\s+(.+)$"#,
            #"^(?:task|kar)\s+(.+?)\s+(?:ro|ra|o)\s+(?:be\s+)?(?:liste\s+kar(?:ha|ham)?\s+)?ezafe\s*kon$"#,
            #"^be\s+(?:liste\s+kar(?:ha|ham)?|taskha|karha)\s+ezafe\s*kon\s*:?\s+(.+)$"#,
        ]) {
            let task = intentCleanTarget(raw)
            if !task.isEmpty, task.count <= 500 { return .addTask(task) }
        }
        return nil
    }

    // MARK: - Memory and conversation preferences

    /// Recognizes memory commands: remember facts, recall ("remember when I
    /// said...", "what do you remember about..."), summarize past conversations,
    /// and forget facts.
    private static func memoryIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 700 else { return nil }
        let lower = command.lowercased()

        if companionMatchesAny(lower, [
            #"^(?:summarize|summarise|give\s+me\s+(?:a\s+)?summary\s+of|show|list)\s+(?:my\s+|all\s+)?(?:past\s+|previous\s+|earlier\s+)?conversations?(?:\s+(?:summaries|summary|history))?$"#,
            #"^(?:summarize|summarise)\s+(?:my\s+|our\s+)?(?:past|previous|earlier)?\s*conversations?$"#,
            #"^(?:past\s+|previous\s+)?conversations?\s+(?:summaries|summary|history)$"#,
            #"^what\s+did\s+we\s+talk\s+about(?:\s+(?:before|earlier|last\s+time|previously))?$"#,
            #"^what\s+have\s+we\s+talked\s+about(?:\s+(?:before|earlier|previously))?$"#,
            #"^خلاصه\s+(?:مکالمه|گفتگو)(?:\s*(?:ها|هام|های))?(?:\s+(?:قبلی|گذشته|پیشین))?(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده|نشون\s+بده|نشونم\s+بده|کن))?$"#,
            #"^(?:مکالمه|گفتگو)(?:\s*(?:ها|هام|های))?(?:\s+(?:قبلی|گذشته|پیشین))?(?:\s+(?:رو|را))?\s+(?:خلاصه|لیست)\s*(?:کن|بگو|نشون\s+بده)?$"#,
            #"^(?:مکالمه|گفتگو)(?:\s*(?:ها|هام|های))?\s+(?:قبلی|گذشته|پیشین)\s+(?:رو|را)\s+(?:بگو|نشون\s+بده)$"#,
            #"^kholase\s+(?:mokaleme|goftogo|sohbat)(?:\s*(?:ha|ham|haye))?(?:\s+(?:ghabli|gozashte))?(?:\s+(?:ro|ra))?(?:\s+(?:kon|bede|begoo|neshon\s+bede))?$"#,
            #"^(?:mokaleme|goftogo|sohbat)(?:\s*(?:ha|ham|haye))?(?:\s+(?:ghabli|gozashte))?(?:\s+(?:ro|ra))?\s+(?:kholase|check)(?:\s+(?:kon|bede|begoo))?$"#,
        ]) { return .summarizeConversations }

        if let intent = recallMemoryIntent(command, lower: lower) { return intent }

        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^forget\s+(?:that\s+)?(.+)$"#,
            #"^فراموش\s+کن\s+(?:که\s+)?(.+)$"#,
            #"^(.+?)\s+(?:رو|را)\s+از\s+حافظه(?:ت|م)?\s+(?:پاک|حذف)\s+کن$"#,
            #"^faramush\s+kon\s+(?:ke\s+)?(.+)$"#,
            #"^(.+?)\s+(?:ro|ra)\s+az\s+hafeze\s+(?:pak|hazf)\s+kon$"#,
        ]) {
            let query = intentCleanTarget(raw)
            let noise: Set<String> = ["it", "this", "that", "about it", "nothing", "never mind", "nevermind", "what i said"]
            let cleanLower = query.lowercased()
            if query.count >= 2, !noise.contains(cleanLower) {
                return .forgetFact(query)
            }
        }

        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^remember\s+(?:that\s+)?(.+)$"#,
            #"^(?:یادت\s+باشه|یادت\s+باشد|به\s+خاطر\s+بسپار)\s+(?:که\s+)?(.+)$"#,
            #"^(?:yadet\s+bashe|be\s+khatere\s+bespar)\s+(?:ke\s+)?(.+)$"#,
        ]) {
            let fact = intentCleanTarget(raw)
            let factLower = fact.lowercased()
            let recallStarts = [
                "when ", "what ", "how ", "where ", "who ", "if ", "whether ",
                "i said ", "you said ", "when i ", "when we ",
                "هست ", "میاد ", "می ", "گفتم ",
            ]
            if fact.count >= 2, !recallStarts.contains(where: { factLower.hasPrefix($0) }) {
                return .rememberFact(fact)
            }
        }
        return nil
    }

    private static func recallMemoryIntent(_ command: String, lower: String) -> DirectIntent? {
        if companionMatchesAny(lower, [
            #"^what\s+do\s+you\s+(?:remember|know)(?:\s+about\s+(?:me|myself))?$"#,
            #"^do\s+you\s+remember(?:\s+(?:anything|what\s+i\s+said))?$"#,
            #"^what(?:'s|\s+is)\s+in\s+(?:your\s+|my\s+)?memory$"#,
            #"^(?:show|list|open)\s+(?:your\s+|my\s+)?memor(?:y|ies)$"#,
            #"^یادت\s+(?:هست|میاد|می\s+آید)$"#,
            #"^چی\s+از\s+من\s+یادت\s+(?:هست|میاد|می\s+آید)$"#,
            #"^چی(?:زی)?\s+(?:درباره|درمورد)\s+(?:من|خودم)\s+یادت\s+(?:هست|میاد|می\s+آید)$"#,
            #"^(?:حافظه(?:ت|م)?|خاطرات(?:ت|م)?)\s*(?:رو|را)?\s*(?:نشون\s+بده|بگو|لیست\s+کن)$"#,
            #"^چی\s+یادت\s+(?:هست|میاد)$"#,
            #"^yadet\s+(?:hast|miad)$"#,
            #"^chi\s+az\s+man\s+yadet\s+(?:hast|miad)$"#,
        ]) { return .recallMemory(query: nil) }

        let queryPatterns = [
            #"^(?:do\s+you\s+)?remember\s+when\s+(?:i|we)\s+(?:said|told\s+you|mentioned|asked\s+about|talked\s+about)\s+(.+)$"#,
            #"^(?:do\s+you\s+)?remember\s+(?:that\s+)?(?:i|we)\s+(?:said|told\s+you|mentioned)\s+(.+)$"#,
            #"^remember\s+when\s+(.+)$"#,
            #"^what\s+did\s+i\s+(?:say|tell\s+you|ask\s+you|mention)\s+about\s+(.+)$"#,
            #"^what\s+do\s+you\s+(?:remember|know)\s+about\s+(.+)$"#,
            #"^(?:search|check)\s+(?:your\s+)?memory\s+for\s+(.+)$"#,
            #"^یادت\s+(?:هست|میاد|می\s+آید)\s*(?:که\s+)?(?:گفتم\s+)?(?:چیزی\s+)?(?:(?:درباره|درمورد|راجع\s+به)\s+)?(.+)$"#,
            #"^(?:چی|چه\s+چیزی)\s+(?:درباره|درمورد|راجع\s+به)\s+(.+?)\s+یادت\s+(?:هست|میاد|می\s+آید)$"#,
            #"^درباره\s+(.+?)\s+(?:چی|چه\s+چیزی)\s+یادت\s+(?:هست|میاد|می\s+آید)$"#,
            #"^yadet\s+(?:hast|miad)\s+(?:ke\s+)?(?:goftam\s+)?(.+)$"#,
            #"^chi\s+darbare(?:ye)?\s+(.+?)\s+yadet\s+(?:hast|miad)$"#,
        ]
        guard let raw = firstMatchingGroup(in: command, patterns: queryPatterns) else { return nil }
        let query = intentCleanTarget(raw)
        guard !query.isEmpty else { return .recallMemory(query: nil) }
        let noise: Set<String> = ["me", "myself", "my memory", "anything", "something", "everything"]
        if noise.contains(query.lowercased()) {
            return .recallMemory(query: nil)
        }
        return .recallMemory(query: query)
    }

    /// Recognizes reply-length commands: "keep it short", "be brief",
    /// "explain more", "answer normally", and Persian/Finglish equivalents.
    private static func replyLengthIntent(_ text: String) -> DirectIntent? {
        let command = stripCompanionLeadIns(companionNormalized(text))
        guard !command.isEmpty, command.count <= 120 else { return nil }
        if companionMatchesAny(command, [
            #"^keep\s+it\s+short$"#,
            #"^keep\s+(?:answers|replies|responses)\s+short$"#,
            #"^keep\s+(?:it\s+)?brief$"#,
            #"^be\s+brief$"#,
            #"^(?:answer|reply|respond)\s+(?:briefly|brief|shorter)$"#,
            #"^(?:shorter|short)\s+(?:answers|replies|responses)$"#,
            #"^shorter\s+please$"#,
            #"^less\s+detail$"#,
            #"^(?:too\s+long,?\s+)?(?:make\s+it\s+)?shorter$"#,
            #"^please\s+(?:keep\s+it\s+short|be\s+brief)$"#,
            #"^(?:لطفا\s+)?(?:جواب\s+)?(?:کوتاه(?:\s+تر)?|مختصر(?:\s+تر)?)\s*(?:جواب\s+بده|بده|بگو|توضیح\s+بده|کن)$"#,
            #"^(?:لطفا\s+)?(?:کوتاه(?:\s+تر)?|مختصر(?:\s+تر)?|خلاصه(?:\s+تر)?)\s+(?:جواب\s+بده|جواب\s+بگو|بگو|بده)$"#,
            #"^(?:جواب|پاسخ)\s+(?:کوتاه|مختصر|کوتاه\s+تر)\s*(?:بده|بگو)$"#,
            #"^(?:kutah(?:\s+tar)?|mokhtasar)\s+(?:javab\s+bede|begoo|bede|kon)$"#,
            #"^javab\s+(?:kutah|mokhtasar)\s+(?:bede|begoo)$"#,
            #"^kholase(?:\s+tar)?\s+(?:begoo|javab\s+bede|bede)$"#,
        ]) { return .setReplyLength(.short) }
        if companionMatchesAny(command, [
            #"^(?:normal|regular|default)\s+(?:answers|replies|responses|length)(?:\s+please)?$"#,
            #"^(?:answer|reply|respond)\s+(?:normally|in\s+normal\s+length)$"#,
            #"^(?:go\s+back\s+to\s+normal|normal\s+mode|default\s+reply\s+length)$"#,
            #"^please\s+(?:answer|reply)\s+normally$"#,
            #"^(?:جواب\s+)?(?:معمولی|عادی|نرمال)\s+(?:جواب\s+بده|بده|بگو|جواب)$"#,
            #"^جواب(?:\s+های)?\s+(?:معمولی|عادی|نرمال)\s*(?:بده|بگو)?$"#,
            #"^به\s+حالت\s+(?:عادی|معمولی)\s+برگرد$"#,
            #"^(?:normal|adi|mamooli)\s+(?:javab\s+bede|bede|kon)$"#,
            #"^javab(?:\s+ha)?\s+(?:normal|adi|mamooli)\s+(?:bede|begoo)$"#,
        ]) { return .setReplyLength(.normal) }
        if companionMatchesAny(command, [
            #"^explain\s+more$"#,
            #"^explain\s+(?:it\s+)?more\s+(?:fully|completely)$"#,
            #"^(?:give\s+me\s+)?more\s+details?(?:\s+please)?$"#,
            #"^(?:give|tell)\s+me\s+more\s+details?$"#,
            #"^(?:answer|reply|respond|explain)\s+in\s+detail$"#,
            #"^(?:answer|reply|respond)\s+(?:with\s+)?more\s+details?$"#,
            #"^be\s+more\s+detailed$"#,
            #"^(?:longer|more\s+detailed)\s+(?:answers|replies|responses)$"#,
            #"^give\s+longer\s+(?:answers|replies|responses)$"#,
            #"^more\s+detail\s+please$"#,
            #"^(?:لطفا\s+)?(?:بیشتر|کامل(?:\s+تر)?|بلند(?:\s+تر)?)\s*(?:توضیح\s+بده|جواب\s+بده|بگو|بده|کن)$"#,
            #"^(?:لطفا\s+)?با\s+جزئیات\s+(?:بیشتر|کامل)\s*(?:توضیح\s+بده|جواب\s+بده|بگو)$"#,
            #"^(?:جواب|پاسخ)\s+(?:کامل(?:\s+تر)?|بیشتر|بلند(?:\s+تر)?|با\s+جزئیات)\s*(?:بده|بگو)$"#,
            #"^(?:جواب|پاسخ)\s+(?:کامل(?:\s+تر)?|بیشتر|بلند(?:\s+تر)?|با\s+جزئیات)\s+بده$"#,
            #"^(?:bishtar|kamel(?:\s+tar)?|boland(?:\s+tar)?)\s+(?:tozih\s+bede|begoo|javab\s+bede|bede|kon)$"#,
            #"^javab\s+(?:kamel(?:\s+tar)?|bishtar|boland(?:\s+tar)?)\s+(?:bede|begoo)$"#,
            #"^ba\s+joziat\s+(?:bishtar|kamel)\s+(?:tozih\s+bede|begoo)$"#,
        ]) { return .setReplyLength(.detailed) }
        return nil
    }

    /// Recognizes commands that turn continuous conversation (listening for a
    /// follow-up after each reply until silence) on or off.
    private static func continuousConversationIntent(_ text: String) -> DirectIntent? {
        let command = stripCompanionLeadIns(companionNormalized(text))
        guard !command.isEmpty, command.count <= 160 else { return nil }
        if companionMatchesAny(command, [
            #"^(?:turn\s+on|enable|start|activate)\s+(?:continuous|hands[\s-]?free)\s+(?:conversation|listening|mode)$"#,
            #"^(?:turn\s+on|enable|start|activate)\s+(?:the\s+)?(?:continuous\s+mode|follow[\s-]?up\s+listening)$"#,
            #"^(?:continuous\s+conversation|continuous\s+listening|continuous\s+mode|follow[\s-]?up\s+listening)\s+(?:on|enable|enabled)$"#,
            #"^(?:keep\s+listening|keep\s+listening\s+after\s+replies|stay\s+listening|keep\s+the\s+conversation\s+going(?:\s+after\s+replies)?)$"#,
            #"^(?:listen\s+for\s+follow[\s-]?ups?|keep\s+listening\s+for\s+follow[\s-]?ups?)$"#,
            #"^(?:حالت\s+)?(?:مکالمه(?:\s+ی)?\s+پیوسته|مکالمه\s+پیوسته|گوش\s+دادن\s+پیوسته)(?:\s+(?:رو|را))?\s+(?:روشن\s+کن|فعال\s+کن|روشن|فعال)$"#,
            #"^(?:بعد\s+از\s+(?:جواب|پاسخ)(?:\s*(?:ت|م|ت|من))?|بعدش)\s+گوش\s+بده$"#,
            #"^(?:پیوسته\s+گوش\s+بده|بعد\s+از\s+جواب\s+گوش\s+بده)$"#,
            #"^(?:mokaleme(?:\s+ye)?\s+peyvaste|goosh\s+dadan\s+peyvaste)(?:\s+(?:ro|ra))?\s+(?:roshan|faal)\s+kon$"#,
            #"^(?:bad|baad)\s+az\s+javab(?:\s*(?:at|et|am))?\s+goosh\s+bede$"#,
            #"^continuous\s+conversation\s+roshan\s+kon$"#,
        ]) { return .setContinuousConversation(enabled: true) }
        if companionMatchesAny(command, [
            #"^(?:turn\s+off|disable|stop|deactivate)\s+(?:continuous|hands[\s-]?free)\s+(?:conversation|listening|mode)$"#,
            #"^(?:turn\s+off|disable|stop|deactivate)\s+(?:the\s+)?(?:continuous\s+mode|follow[\s-]?up\s+listening)$"#,
            #"^(?:continuous\s+conversation|continuous\s+listening|continuous\s+mode|follow[\s-]?up\s+listening)\s+(?:off|disable|disabled)$"#,
            #"^(?:stop\s+listening\s+after\s+replies|don'?t\s+keep\s+listening|do\s+not\s+keep\s+listening|stop\s+listening\s+for\s+follow[\s-]?ups?)$"#,
            #"^(?:حالت\s+)?(?:مکالمه(?:\s+ی)?\s+پیوسته|مکالمه\s+پیوسته|گوش\s+دادن\s+پیوسته)(?:\s+(?:رو|را))?\s+(?:خاموش\s+کن|غیرفعال\s+کن|خاموش|غیرفعال)$"#,
            #"^(?:بعد\s+از\s+(?:جواب|پاسخ)(?:\s*(?:ت|م|من))?|بعدش)\s+گوش\s+نده$"#,
            #"^(?:mokaleme(?:\s+ye)?\s+peyvaste|goosh\s+dadan\s+peyvaste)(?:\s+(?:ro|ra))?\s+(?:khamush|ghirefaal|off)\s+kon$"#,
            #"^(?:bad|baad)\s+az\s+javab(?:\s*(?:at|et|am))?\s+goosh\s+nade$"#,
            #"^khamush\s+kon\s+mokaleme\s+peyvaste$"#,
        ]) { return .setContinuousConversation(enabled: false) }
        return nil
    }

    // MARK: - Translation

    /// Recognizes "translate hello to persian", "how do you say hello in
    /// farsi", "ترجمه کن سلام به انگلیسی", "سلام به انگلیسی چی میشه", and
    /// Finglish "hello ro be farsi tarjome kon".
    private static func translationIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 300 else { return nil }
        let pairsPatterns: [(pattern: String, textGroup: Int, languageGroup: Int)] = [
            (#"^(?:translate|say)\s+(.+?)\s+(?:to|into|in)\s+(english|persian|farsi)$"#, 1, 2),
            (#"^how\s+(?:do you|do i|can i|to)\s+say\s+(.+?)\s+in\s+(english|persian|farsi)$"#, 1, 2),
            (#"^what(?:'s|\s+is)\s+(.+?)\s+in\s+(english|persian|farsi)$"#, 1, 2),
            (#"^(?:what\s+does|what\s+do)\s+(.+?)\s+mean\s+in\s+(english|persian|farsi)$"#, 1, 2),
            (#"^ترجمه\s*کن\s+(.+?)\s+به\s+(?:زبان\s+)?(انگلیسی|فارسی)$"#, 1, 2),
            (#"^(.+?)\s+(?:رو|را)\s+به\s+(?:زبان\s+)?(انگلیسی|فارسی)\s+ترجمه\s*کن$"#, 1, 2),
            (#"^(.+?)\s+به\s+(?:زبان\s+)?(انگلیسی|فارسی)\s+چی\s*(?:میشه|می\s*شه)$"#, 1, 2),
            (#"^(?:tarjome|tarjomeh)\s*kon\s+(.+?)\s+be\s+(english|engilisi|engelisi|persian|farsi)$"#, 1, 2),
            (#"^(.+?)\s+(?:ro|ra|o)\s+be\s+(english|engilisi|engelisi|persian|farsi)\s+tarjome\s*kon$"#, 1, 2),
        ]
        for item in pairsPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command),
                  groups.count >= 2,
                  let target = translationTarget(groups[item.languageGroup - 1]) else { continue }
            let cleaned = intentCleanTarget(groups[item.textGroup - 1])
            if !cleaned.isEmpty, cleaned.count <= 200 {
                return .translate(text: cleaned, to: target)
            }
        }
        if let groups = intentFirstMatchGroups(
            pattern: #"^به\s+(?:زبان\s+)?(انگلیسی|فارسی)\s+چی\s*(?:میشه|می\s*شه)\s+(.+)$"#,
            in: command
        ), groups.count >= 2, let target = translationTarget(groups[0]) {
            let cleaned = intentCleanTarget(groups[1])
            if !cleaned.isEmpty, cleaned.count <= 200 {
                return .translate(text: cleaned, to: target)
            }
        }
        if let groups = intentFirstMatchGroups(
            pattern: #"^(?:be\s+)?(english|engilisi|engelisi|persian|farsi)\s+chi\s*mishe\s+(.+)$"#,
            in: command
        ), groups.count >= 2, let target = translationTarget(groups[0]) {
            let cleaned = intentCleanTarget(groups[1])
            if !cleaned.isEmpty, cleaned.count <= 200 {
                return .translate(text: cleaned, to: target)
            }
        }
        return nil
    }

    private static func translationTarget(_ raw: String) -> String? {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "english", "engilisi", "engelisi", "انگلیسی":
            return "english"
        case "persian", "farsi", "فارسی":
            return "persian"
        default:
            return nil
        }
    }

    // MARK: - Unit conversion

    /// Recognizes "convert 10 km to miles", "10 km in miles", "how many miles
    /// is 10 km", "۱۰ کیلومتر رو به مایل تبدیل کن", "۱۰ کیلومتر چند مایله", and
    /// Finglish "10 kg chand pounde".
    private static func unitConversionIntent(_ text: String) -> DirectIntent? {
        var command = newCommandText(text)
        command = command.replacingOccurrences(of: "٫", with: ".")
        guard !command.isEmpty, command.count <= 200 else { return nil }
        let triplePatterns: [(pattern: String, valueGroup: Int, fromGroup: Int, toGroup: Int)] = [
            (#"^convert\s+(-?\d+(?:\.\d+)?)\s*(.+?)\s+(?:to|into|in)\s+(.+)$"#, 1, 2, 3),
            (#"^(-?\d+(?:\.\d+)?)\s*(.+?)\s+(?:to|into|in)\s+(.+)$"#, 1, 2, 3),
            (#"^how\s+many\s+(.+?)\s+(?:are\s+there\s+in|are\s+in|in|is)\s+(-?\d+(?:\.\d+)?)\s*(.+)$"#, 2, 3, 1),
            (#"^تبدیل\s*کن\s+(-?\d+(?:\.\d+)?)\s*(.+?)\s+به\s+(.+)$"#, 1, 2, 3),
            (#"^(-?\d+(?:\.\d+)?)\s*(.+?)\s+(?:رو|را)\s+به\s+(.+?)\s+تبدیل\s*کن$"#, 1, 2, 3),
            (#"^(-?\d+(?:\.\d+)?)\s*(.+?)\s+چند\s+(.+?)(?:\s+(?:است|هست|میشه|می\s*شه))?$"#, 1, 2, 3),
            (#"^(-?\d+(?:\.\d+)?)\s*(.+?)\s+(?:ro|ra|o)\s+be\s+(.+?)\s+(?:tabdil|convert)\s*kon$"#, 1, 2, 3),
            (#"^tabdil\s*kon\s+(-?\d+(?:\.\d+)?)\s*(.+?)\s+be\s+(.+)$"#, 1, 2, 3),
            (#"^(-?\d+(?:\.\d+)?)\s*(.+?)\s+chand\s+(.+?)(?:\s+(?:e|ast|mishe|hast))?$"#, 1, 2, 3),
        ]
        for item in triplePatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command),
                  groups.count >= 3 else { continue }
            let valueText = groups[item.valueGroup - 1].trimmingCharacters(in: .whitespaces)
            guard let value = Double(valueText) else { continue }
            let rawFrom = groups[item.fromGroup - 1]
            let rawTo = groups[item.toGroup - 1]
            guard let from = ConversionUnit.parse(rawFrom), let to = ConversionUnit.parse(rawTo) else { continue }
            return .convertUnits(value: value, from: from.id, to: to.id)
        }
        return nil
    }

    // MARK: - HomeKit

    private static let homeLightWords: [String] = [
        "چراغ های", "چراغ‌های", "چراغ ها", "چراغ‌ها",
        "لامپ های", "لامپ‌های", "لامپ ها", "لامپ‌ها",
        "cheragh ha", "lamp ha", "روشنایی", "lights", "light", "lamps", "lamp",
        "cheragh", "چراغ", "لامپ", "نور", "noor", "roshanaee",
    ]

    private static let homeThermostatWords: [String] = [
        "ترموستات های", "ترموستات‌های", "ترموستات ها", "ترموستات‌ها",
        "termostat ha", "thermostats", "thermostat", "temperature", "temperatures",
        "heating", "heater", "گرمایش", "سرمایش", "ترموستات", "دمای", "دما", "بخاری", "کولر",
        "termostat", "damaye", "dama", "kuler", "garmayesh", "sarmayesh",
    ]

    private static func homeNormalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func homeCleanDevice(_ raw: String) -> String {
        var value = intentCleanTarget(raw)
        value = value.replacingOccurrences(of: #"^(?:the|my)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        value = value.replacingOccurrences(of: "^(?:لطفا|لطفاً)\\s+", with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func homeKind(for text: String) -> String? {
        let lower = text.lowercased()
        let thermostatTokens = [
            "thermostat", "thermostats", "heating", "heater", "temperature",
            "ترموستات", "دما", "دمای", "بخاری", "کولر", "گرمایش", "سرمایش",
            "termostat", "damaye", "dama", "kuler", "garmayesh", "sarmayesh",
        ]
        if thermostatTokens.contains(where: { lower.contains($0) }) { return "thermostat" }
        let lightTokens = [
            "light", "lights", "lamp", "lamps", "چراغ", "لامپ", "نور", "روشنایی",
            "cheragh", "noor", "roshanaee", "roshanayi",
        ]
        if lightTokens.contains(where: { lower.contains($0) }) { return "light" }
        return nil
    }

    private static func stripHomeKindWords(_ raw: String, words: [String]) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered = words.sorted { $0.count > $1.count }
        var changed = true
        var rounds = 0
        while changed, rounds < 5 {
            changed = false
            rounds += 1
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            for word in ordered {
                let normalizedWord = word.lowercased()
                if lower == normalizedWord { return "" }
                if lower.hasPrefix(normalizedWord + " ") {
                    text = String(trimmed.dropFirst(normalizedWord.count)).trimmingCharacters(in: .whitespaces)
                    changed = true
                    break
                }
                if lower.hasSuffix(" " + normalizedWord) {
                    text = String(trimmed.dropLast(normalizedWord.count)).trimmingCharacters(in: .whitespaces)
                    changed = true
                    break
                }
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func homeDeviceTarget(_ raw: String, kind: String?) -> (device: String, kind: String?) {
        let cleaned = homeCleanDevice(raw)
        let normalized = homeNormalize(cleaned)
        let genericTokens: Set<String> = [
            "all", "all lights", "all the lights", "all lamps", "all devices", "all thermostats",
            "all the thermostats", "everything", "lights", "light", "lamps", "lamp",
            "the lights", "the light", "the lamps", "thermostat", "thermostats", "the thermostat",
            "heat", "heating", "temperature", "temperatures",
            "چراغ", "چراغ ها", "چراغ‌ها", "لامپ", "لامپ ها", "همه", "همه چیز", "نور", "روشنایی",
            "ترموستات", "ترموستات ها", "دما", "دمای", "بخاری", "کولر",
            "cheragh", "cheragh ha", "lamp", "lamp ha", "hame", "hame chiz", "hame cheragh ha",
            "termostat", "termostat ha", "heater", "kuler", "noor", "roshanaee",
        ]
        let isAll = genericTokens.contains(normalized)
            || normalized.hasPrefix("all ")
            || normalized.hasPrefix("همه")
            || normalized.hasPrefix("hame")
        if isAll {
            let resolvedKind = kind ?? (normalized.contains("thermo") || normalized.contains("ترمو") || normalized.contains("دما") || normalized.contains("heater") || normalized.contains("heating") ? "thermostat" : "light")
            return ("all", resolvedKind)
        }
        var device = cleaned
        if kind == "light" {
            device = stripHomeKindWords(device, words: homeLightWords)
        } else if kind == "thermostat" {
            device = stripHomeKindWords(device, words: homeThermostatWords)
        }
        return (device.isEmpty ? "all" : device, kind)
    }

    /// Recognizes "list my lights", "show my home", "list scenes",
    /// "چراغ‌ها رو نشون بده", "صحنه‌های خانه رو نشون بده", and
    /// "scene ha ro neshon bede".
    private static func homeListIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        if companionMatchesAny(command, [
            #"^(?:list|show|see|what are|what)\s+(?:my\s+|the\s+)?(?:home\s+)?scenes?$"#,
            #"^(?:what|which)\s+scenes(?:\s+do i have|\s+are there)?$"#,
            #"^home scenes$"#,
            #"^(?:صحنه های|صحنه ها|صحنه)(?:\s+خانه)?(?:\s+(?:رو|را))?\s*(?:نشون بده|نشونم بده|بگو|لیست کن)?[؟?]?$"#,
            #"^(?:لیست|نمایش)\s+صحنه(?: ها| های)?(?:\s+خانه)?[؟?]?$"#,
            #"^(?:چه\s+)?صحنه(?:\s+هایی|\s+ها)?\s+(?:دارم|داریم|هست)[؟?]?$"#,
            #"^(?:scene ha|sceneham|scene)(?:\s+(?:ro|ra))?\s+(?:neshon|neshun|nishon)\s*bede$"#,
            #"^(?:list|show)\s+(?:scene ha|sceneham|scene)$"#,
        ]) { return .listHomeScenes }
        let devicePatterns: [(pattern: String, kind: String?)] = [
            (#"^(?:list|show|see|what(?:'s| is| are)?)\s+(?:my\s+|the\s+)?(?:home\s+)?devices?(?:\s+in\s+(?:my\s+)?home)?$"#, nil),
            (#"^(?:show|list)\s+(?:my\s+)?home$"#, nil),
            (#"^(?:list|show|see|what(?:'s| is| are)?)\s+(?:my\s+|the\s+)?(?:lights?|lamps?)$"#, "light"),
            (#"^(?:list|show|see|what(?:'s| is| are)?)\s+(?:my\s+)?(?:thermostats?|temperatures?)$"#, "thermostat"),
            (#"^(?:what|which)\s+(?:lights?|lamps?)\s+do i have$"#, "light"),
            (#"^(?:what|which)\s+thermostats?\s+do i have$"#, "thermostat"),
            (#"^(?:what|which)\s+(?:home\s+)?devices\s+do i have$"#, nil),
            (#"^home devices$"#, nil),
            (#"^(?:چراغ(?: ها| های)?|لامپ(?: ها| های)?)(?:\s+(?:رو|را))?\s*(?:نشون بده|نشونم بده|بگو|لیست کن)[؟?]?$"#, "light"),
            (#"^(?:لیست|نمایش)\s+(?:چراغ(?: ها| های)?|لامپ(?: ها| های)?)[؟?]?$"#, "light"),
            (#"^ترموستات(?: ها| های)?(?:\s+(?:رو|را))?\s*(?:نشون بده|نشونم بده|بگو|لیست کن)[؟?]?$"#, "thermostat"),
            (#"^(?:دستگاه(?: ها| های)?|وسیله(?: ها| های)?)\s+(?:خانه|هوشمند)(?:\s+(?:رو|را))?\s*(?:نشون بده|نشونم بده|بگو|لیست کن)[؟?]?$"#, nil),
            (#"^(?:دستگاه(?: ها| های)?|وسیله(?: ها| های)?)\s+(?:خانه|هوشمند)\s+چی(?:ه|ست)[؟?]?$"#, nil),
            (#"^(?:چه\s+)?چراغ(?: ها| هایی|هایی)?\s+(?:دارم|داریم|هست)[؟?]?$"#, "light"),
            (#"^(?:چه\s+)?ترموستات(?: ها| هایی|هایی)?\s+(?:دارم|داریم|هست)[؟?]?$"#, "thermostat"),
            (#"^(?:cheragh(?: ha| haye)?|lamp(?: ha| haye)?)(?:\s+(?:ro|ra))?\s+(?:neshon|neshun|nishon)\s*bede$"#, "light"),
            (#"^(?:list|show)\s+(?:cheragh(?: ha)?|lamp(?: ha)?)$"#, "light"),
            (#"^termostat(?: ha)?(?:\s+(?:ro|ra))?\s+(?:neshon|neshun|nishon)\s*bede$"#, "thermostat"),
            (#"^(?:list|show)\s+termostat(?: ha)?$"#, "thermostat"),
            (#"^(?:home\s+)?devices?(?:\s+(?:ro|ra))?\s+(?:neshon|neshun|nishon)\s*bede$"#, nil),
        ]
        for item in devicePatterns where companionMatchesAny(command, [item.pattern]) {
            return .listHomeDevices(kind: item.kind)
        }
        return nil
    }

    /// Recognizes "run the movie night scene", "activate good night",
    /// "صحنه فیلم رو اجرا کن", and "scene film ro ejra kon".
    private static func homeSceneIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        let lower = command.lowercased()
        let mentionsScene = lower.range(of: #"\bscenes?\b"#, options: .regularExpression) != nil
            || command.contains("صحنه")
            || lower.range(of: #"\bscene\b"#, options: .regularExpression) != nil
        let patterns: [(pattern: String, requiresSceneWord: Bool)] = [
            (#"^(?:run|activate|trigger|execute)\s+(?:the\s+|my\s+)?(.+?)\s+scene$"#, true),
            (#"^(?:run|activate|trigger|execute)\s+(?:the\s+|my\s+)?scene\s+(.+)$"#, true),
            (#"^start\s+(?:the\s+)?(.+?)\s+scene$"#, true),
            (#"^(?:activate|trigger)\s+(?:the\s+|my\s+)?(.+)$"#, false),
            (#"^صحنه\s*(?:ی\s+)?(.+?)\s+(?:رو|را)\s+(?:اجرا|فعال|راه\s*اندازی)\s*کن$"#, true),
            (#"^(?:اجرا|فعال)\s*کن\s+صحنه\s*(?:ی\s+)?(.+)$"#, true),
            (#"^scene\s+(.+?)\s+(?:ro|ra)\s+(?:ejra|faal|activate)\s+kon$"#, true),
        ]
        for item in patterns {
            if item.requiresSceneWord && !mentionsScene { continue }
            guard let raw = intentFirstMatch(pattern: item.pattern, in: command) else { continue }
            let name = intentCleanTarget(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80 else { continue }
            return .runHomeScene(name: name)
        }
        return nil
    }

    /// Recognizes "set the living room light to 50%", "dim the bedroom lights to 20",
    /// "چراغ پذیرایی رو ۵۰ درصد کن", "نور اتاق رو ۳۰ درصد کن", and
    /// "cheragh otagh ro 40 darsad kon".
    private static func homeBrightnessIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        let lower = command.lowercased()
        let mentionsBrightControl = lower.range(of: #"\b(?:light|lights|lamp|lamps|brightness|dim|dimmer|brighter|brighten)\b"#, options: .regularExpression) != nil
            || command.contains("چراغ") || command.contains("لامپ") || command.contains("نور") || command.contains("روشنایی")
            || lower.range(of: #"\b(?:cheragh|lamp|noor|roshanaee|roshanayi)\b"#, options: .regularExpression) != nil
        guard mentionsBrightControl else { return nil }
        let patterns: [(pattern: String, deviceGroup: Int, percentGroup: Int)] = [
            (#"^(?:set|change|make|dim|brighten)\s+(?:the\s+)?(.+?)\s+brightness\s+to\s+(\d{1,3})\s*(?:%|percent|٪|درصد)?$"#, 1, 2),
            (#"^(?:set|change|dim|brighten)\s+(?:the\s+)?brightness\s+(?:of\s+|for\s+)?(.+?)\s+to\s+(\d{1,3})\s*(?:%|percent|٪|درصد)?$"#, 1, 2),
            (#"^(?:set|change|make|dim|brighten)\s+(?:the\s+)?(.+?)\s+to\s+(\d{1,3})\s*(?:%|percent|٪|درصد)?$"#, 1, 2),
            (#"^(?:dim|brighten)\s+(?:the\s+)?(.+?)\s+to\s+(\d{1,3})\s*(?:%|percent|٪|درصد)?$"#, 1, 2),
            (#"^نور\s+(.+?)\s+(?:رو|را)\s+(\d{1,3})\s*(?:٪|درصد|در\s*صد)?\s*(?:کن|بذار|بگذار)$"#, 1, 2),
            (#"^(.+?)\s+(?:رو|را)\s+(\d{1,3})\s*(?:٪|درصد|در\s*صد)\s*(?:کم|زیاد)?\s*(?:کن|بذار|بگذار)$"#, 1, 2),
            (#"^(.+?)\s+(?:ro|ra)\s+(\d{1,3})\s*(?:%|percent|darsad)\s*(?:kon|bezar|bez(?:a|e)r)?$"#, 1, 2),
        ]
        for item in patterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command), groups.count >= 2 else { continue }
            let raw = homeCleanDevice(groups[item.deviceGroup - 1])
            guard !raw.isEmpty, raw.count <= 80 else { continue }
            let digits = groups[item.percentGroup - 1].replacingOccurrences(of: ",", with: "")
            guard let percent = Int(digits) else { continue }
            let kind = homeKind(for: raw + " " + command)
            let target = homeDeviceTarget(raw, kind: kind)
            return .setHomeBrightness(device: target.device, percent: percent)
        }
        return nil
    }

    /// Recognizes "set the thermostat to 22", "set the living room thermostat to 72 f",
    /// "ترموستات رو ۲۲ کن", "دمای اتاق رو ۲۳ درجه کن", and
    /// "termostat otagh ro 22 kon".
    private static func homeTemperatureIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        let lower = command.lowercased()
        let mentionsThermostat = lower.range(of: #"\b(?:thermostat|thermostats|temperature|heat|heating|heater|cooling)\b"#, options: .regularExpression) != nil
            || command.contains("ترموستات") || command.contains("دما") || command.contains("دمای")
            || command.contains("بخاری") || command.contains("کولر") || command.contains("گرمایش") || command.contains("سرمایش")
            || lower.range(of: #"\b(?:termostat|damaye|dama|heater|kuler|garmayesh|sarmayesh)\b"#, options: .regularExpression) != nil
        guard mentionsThermostat else { return nil }
        let patterns: [(pattern: String, deviceGroup: Int, valueGroup: Int, unitGroup: Int?)] = [
            (#"^(?:set|change|make|put)\s+(?:the\s+)?temperature\s+(?:in\s+|of\s+)?(?:the\s+)?(.+?)\s+to\s+(-?\d+(?:\.\d+)?)\s*(?:°\s*)?(c|celsius|f|fahrenheit|degrees?)?$"#, 1, 2, 3),
            (#"^(?:set|change|make|put)\s+(?:the\s+)?(.+?)\s+to\s+(-?\d+(?:\.\d+)?)\s*(?:°\s*)?(c|celsius|f|fahrenheit|degrees?)?$"#, 1, 2, 3),
            (#"^(.+?)\s+(?:رو|را)\s+(?:بذار\s+)?(?:روی\s+)?(-?\d+(?:\.\d+)?)\s*(?:درجه)?\s*(?:کن|بذار|بگذار|تنظیم\s*کن)$"#, 1, 2, nil),
            (#"^(.+?)\s+(?:رو|را)\s+(?:بذار\s+|بگذار\s+)?(?:روی\s+)(-?\d+(?:\.\d+)?)\s*(?:درجه)?$"#, 1, 2, nil),
            (#"^(.+?)\s+(?:ro|ra)\s+(?:bezar\s+|bez(?:a|e)r\s+)?(?:rooye\s+|roy\s+)?(-?\d+(?:\.\d+)?)\s*(?:daraje|degree)?\s*(?:kon|bezar|tanzim\s*kon)$"#, 1, 2, nil),
            (#"^(.+?)\s+(?:ro|ra)\s+(?:bezar\s+|bez(?:a|e)r\s+)?(?:rooye\s+|roy\s+)(-?\d+(?:\.\d+)?)\s*(?:daraje|degree)?$"#, 1, 2, nil),
        ]
        for item in patterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command), groups.count >= 2 else { continue }
            let raw = homeCleanDevice(groups[item.deviceGroup - 1])
            guard !raw.isEmpty, raw.count <= 80 else { continue }
            guard let value = Double(groups[item.valueGroup - 1]) else { continue }
            var fahrenheit = false
            if let unitGroup = item.unitGroup, groups.count >= unitGroup {
                let unit = groups[unitGroup - 1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if unit == "f" || unit == "fahrenheit" { fahrenheit = true }
            }
            let celsius = fahrenheit ? (value - 32) * 5 / 9 : value
            guard celsius.isFinite else { continue }
            let rounded = (celsius * 10).rounded() / 10
            let target = homeDeviceTarget(raw, kind: "thermostat")
            return .setHomeTemperature(device: target.device, celsius: rounded)
        }
        return nil
    }

    /// Recognizes "turn on the living room light", "turn off all lights",
    /// "lights off", "چراغ پذیرایی رو روشن کن", "همه چراغ‌ها رو خاموش کن", and
    /// "cheragh otagh ro roshan kon".
    private static func homePowerIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 200 else { return nil }
        let lower = command.lowercased()
        let mentionsDeviceWord = lower.range(of: #"\b(?:light|lights|lamp|lamps|thermostat|thermostats|heater|heat|ac|air conditioner)\b"#, options: .regularExpression) != nil
            || command.contains("چراغ") || command.contains("لامپ") || command.contains("ترموستات")
            || command.contains("بخاری") || command.contains("کولر")
            || lower.range(of: #"\b(?:cheragh|lamp|termostat|heater|kuler)\b"#, options: .regularExpression) != nil
        guard mentionsDeviceWord else { return nil }
        var on: Bool?
        var rawDevice: String?
        if let groups = intentFirstMatchGroups(pattern: #"^(?:turn|switch|power)\s+(on|off)\s+(.+)$"#, in: command), groups.count >= 2 {
            on = groups[0].lowercased() == "on"
            rawDevice = groups[1]
        } else if let groups = intentFirstMatchGroups(pattern: #"^turn\s+(.+?)\s+(on|off)$"#, in: command), groups.count >= 2 {
            rawDevice = groups[0]
            on = groups[1].lowercased() == "on"
        } else if let groups = intentFirstMatchGroups(pattern: #"^(?:(all)\s+)?(?:the\s+)?(lights?|lamps?|thermostats?)\s+(on|off)$"#, in: command), groups.count >= 3 {
            rawDevice = groups[0].isEmpty ? groups[1] : "all \(groups[1])"
            on = groups[2].lowercased() == "on"
        } else if let groups = intentFirstMatchGroups(pattern: #"^(.+?)\s+(?:رو|را)\s+(روشن|خاموش)\s*کن$"#, in: command), groups.count >= 2 {
            rawDevice = groups[0]
            on = groups[1] == "روشن"
        } else if let groups = intentFirstMatchGroups(pattern: #"^(روشن|خاموش)\s*کن\s+(.+)$"#, in: command), groups.count >= 2 {
            on = groups[0] == "روشن"
            rawDevice = groups[1]
        } else if let groups = intentFirstMatchGroups(pattern: #"^(.+?)\s+(?:ro|ra)\s+(roshan|khamush|khamoosh)\s*kon$"#, in: command), groups.count >= 2 {
            rawDevice = groups[0]
            on = groups[1].lowercased() == "roshan"
        } else if let groups = intentFirstMatchGroups(pattern: #"^(roshan|khamush|khamoosh)\s*kon\s+(.+)$"#, in: command), groups.count >= 2 {
            on = groups[0].lowercased() == "roshan"
            rawDevice = groups[1]
        }
        guard let on, let rawDevice else { return nil }
        let cleaned = homeCleanDevice(rawDevice)
        guard !cleaned.isEmpty, cleaned.count <= 80 else { return nil }
        let kind = homeKind(for: cleaned + " " + command)
        let target = homeDeviceTarget(cleaned, kind: kind)
        return .setHomePower(device: target.device, kind: target.kind, on: on)
    }

    // MARK: - Inbox summaries and replies

    private static func inboxChannelToken(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let emailWords = ["email", "emails", "mail", "inbox", "ایمیل", "میل", "gmail"]
        let messageWords = ["message", "messages", "text", "texts", "imessage", "imessages", "chat", "chats", "sms", "پیام", "پیامک", "مسیج"]
        if emailWords.contains(lower) { return "email" }
        if messageWords.contains(lower) { return "messages" }
        return nil
    }

    /// Recognizes "summarize my email", "check my messages",
    /// "suggest a reply to my last email", "خلاصه ایمیل‌هام رو بگو", and
    /// "email ham ro kholase kon".
    private static func inboxIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 220 else { return nil }
        let lower = command.lowercased()

        // Suggested reply (checked first so "reply to my email" is not a summary).
        let suggestPatterns: [(pattern: String, channelGroup: Int, queryGroup: Int?)] = [
            (#"^(?:suggest|write|draft|give me)\s+(?:a\s+|an\s+)?(?:short\s+)?(?:reply|response|answer)\s+(?:to|for)\s+(?:my\s+|the\s+)?(?:last\s+|latest\s+|recent\s+|newest\s+)?(email|mail|message|text)(?:\s+(?:from|about)\s+(.+))?$"#, 1, 2),
            (#"^(?:suggest|write|draft|give me)\s+(?:a\s+|an\s+)?(?:short\s+)?(?:email|message|text)\s+reply(?:\s+(?:to|for))?(?:\s+(?:my\s+|the\s+)?(?:last\s+|latest\s+|recent\s+)?(email|mail|message|text))?(?:\s+(?:from|about)\s+(.+))?$"#, 1, 2),
            (#"^reply to (?:my\s+|the\s+)?(?:last\s+|latest\s+|recent\s+)?(email|mail|message|text)(?:\s+(?:from|about)\s+(.+))?$"#, 1, 2),
        ]
        for item in suggestPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            let channelRaw = groups.count >= item.channelGroup ? groups[item.channelGroup - 1] : ""
            guard let channel = inboxChannelToken(channelRaw) else { continue }
            var query: String?
            if let queryGroup = item.queryGroup, groups.count >= queryGroup {
                let cleaned = intentCleanTarget(groups[queryGroup - 1])
                if !cleaned.isEmpty { query = cleaned }
            }
            return .suggestReply(channel: channel, query: query)
        }
        let persianSuggestPatterns: [(pattern: String, channelGroup: Int)] = [
            (#"^پیشنهاد\s+(?:جواب|پاسخ)\s+(?:برای\s+|به\s+)?(ایمیل|میل|پیام|مسیج|پیامک)(?:\s+(?:آخر|اخیر|جدید))?(?:\s+از\s+.+)?(?:\s+(?:بده|بنویس|بگو))?[؟?]?$"#, 1),
            (#"^(?:برای\s+)?(ایمیل|میل|پیام|مسیج|پیامک)(?:\s+(?:آخر|اخیر|جدید))?(?:\s+(?:رو|را))?\s+(?:جواب|پاسخ)\s+پیشنهاد\s+بده[؟?]?$"#, 1),
            (#"^پیشنهاد\s+(?:جواب|پاسخ)\s+(ایمیل|میل|پیام|مسیج|پیامک)(?:\s+(?:آخر|اخیر|جدید))?[؟?]?$"#, 1),
        ]
        for item in persianSuggestPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            guard let channel = inboxChannelToken(groups[item.channelGroup - 1]) else { continue }
            return .suggestReply(channel: channel, query: nil)
        }
        let finglishSuggestPatterns: [(pattern: String, channelGroup: Int, queryGroup: Int?)] = [
            (#"^(?:javal|javab|pasokh)\s+pishnahad\s+bede\s+(?:baraye\s+)?(email|mail|message|text)(?:\s+(?:az|baraye)\s+(.+))?$"#, 1, 2),
            (#"^(email|mail|message|text)(?:\s+(?:ro|ra))?\s+(?:javal|javab)\s+pishnahad\s+bede$"#, 1, nil),
        ]
        for item in finglishSuggestPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            guard let channel = inboxChannelToken(groups[item.channelGroup - 1]) else { continue }
            return .suggestReply(channel: channel, query: nil)
        }

        // Summaries.
        let summaryPatterns: [(pattern: String, channel: String)] = [
            (#"^(?:summarize|summarise|check|read|show|catch me up on|give me (?:a )?summary of)\s+(?:my\s+|the\s+)?(?:recent\s+|latest\s+|new\s+|unread\s+)?(?:emails?|mail|inbox)(?:\s+(?:from|about)\s+(.+))?$"#, "email"),
            (#"^(?:summarize|summarise|check|read|show|catch me up on|give me (?:a )?summary of)\s+(?:my\s+|the\s+)?(?:recent\s+|latest\s+|new\s+|unread\s+)?(?:messages?|texts?|imessages?|chats?|sms)(?:\s+(?:from|about)\s+(.+))?$"#, "messages"),
        ]
        for item in summaryPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            let cleaned = intentCleanTarget(groups.first ?? "")
            return .summarizeInbox(channel: item.channel, query: cleaned.isEmpty ? nil : cleaned, limit: nil)
        }
        let emailExact = ["what's in my inbox", "what is in my inbox", "what's in my email", "what is in my email", "what's in my mail", "what is in my mail", "any new emails", "any new email", "any unread emails", "what are my emails"]
        if emailExact.contains(lower) {
            return .summarizeInbox(channel: "email", query: nil, limit: nil)
        }
        let messageExact = ["what's in my messages", "what is in my messages", "what are my messages", "what's in my texts", "what is in my texts", "any new messages", "any new texts", "any unread messages", "what are my messages"]
        if messageExact.contains(lower) {
            return .summarizeInbox(channel: "messages", query: nil, limit: nil)
        }
        let persianPatterns: [(pattern: String, channel: String)] = [
            (#"^خلاصه\s+(?:ایمیل|میل)(?:\s*(?:ها|هام|هایم|هات|هایت))?(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده|نشون\s*بده|نشونم\s*بده|کن))?[؟?]?$"#, "email"),
            (#"^(?:ایمیل|میل)(?:\s*(?:ها|هام|هایم|هات|هایت))?(?:\s+(?:رو|را))?\s+(?:خلاصه|چک|بخون|نشون)(?:\s+(?:کن|بده|نشون\s*بده|نشونم\s*بده))?[؟?]?$"#, "email"),
            (#"^(?:ایمیل|میل)(?:\s*(?:ها|هام|هایم))?\s+چی(?:ه|ست)[؟?]?$"#, "email"),
            (#"^خلاصه\s+(?:پیام|پیامک|مسیج)(?:\s*(?:ها|هام|هایم|هات|هایت))?(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده|نشون\s*بده|نشونم\s*بده|کن))?[؟?]?$"#, "messages"),
            (#"^(?:پیام|پیامک|مسیج)(?:\s*(?:ها|هام|هایم|هات|هایت))?(?:\s+(?:رو|را))?\s+(?:خلاصه|چک|بخون|نشون)(?:\s+(?:کن|بده|نشون\s*بده|نشونم\s*بده))?[؟?]?$"#, "messages"),
            (#"^(?:پیام|پیامک|مسیج)(?:\s*(?:ها|هام|هایم))?\s+چی(?:ه|ست)[؟?]?$"#, "messages"),
        ]
        for item in persianPatterns {
            if companionMatchesAny(command, [item.pattern]) {
                return .summarizeInbox(channel: item.channel, query: nil, limit: nil)
            }
        }
        let finglishPatterns: [(pattern: String, channel: String)] = [
            (#"^(?:email|mail|inbox)(?:\s*(?:ha|ham|hayam))?(?:\s+(?:ro|ra|o))?\s+(?:kholase|khollase|check|bekhun|neshon)(?:\s+(?:kon|bede|neshon\s*bede))?$"#, "email"),
            (#"^kholase\s+(?:email|mail|inbox)(?:\s*(?:ha|ham|hayam))?(?:\s+(?:ro|ra|o))?(?:\s+(?:kon|bede|begoo))?$"#, "email"),
            (#"^(?:message|messages|text|texts|payam|payamha)(?:\s*(?:ha|ham|hayam))?(?:\s+(?:ro|ra|o))?\s+(?:kholase|khollase|check|bekhun|neshon)(?:\s+(?:kon|bede|neshon\s*bede))?$"#, "messages"),
            (#"^kholase\s+(?:message|messages|text|texts|payam|payamha)(?:\s*(?:ha|ham|hayam))?(?:\s+(?:ro|ra|o))?(?:\s+(?:kon|bede|begoo))?$"#, "messages"),
        ]
        for item in finglishPatterns {
            if companionMatchesAny(command, [item.pattern]) {
                return .summarizeInbox(channel: item.channel, query: nil, limit: nil)
            }
        }
        return nil
    }

    // MARK: - Live information

    private static func rainDayToken(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "today", "tonight", "امروز", "امشب", "emruz", "emshab":
            return "today"
        case "tomorrow", "فردا", "farda":
            return "tomorrow"
        default:
            return nil
        }
    }

    /// Recognizes "will it rain in Tehran tomorrow", "rain alert",
    /// "آیا فردا باران می‌آید", and Finglish "farda baran miad".
    private static func rainAlertIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        let lower = command.lowercased()
        let mentionsRain = lower.range(of: #"\b(?:rain|raining|rainy|umbrella|precipitation)\b"#, options: .regularExpression) != nil
            || command.contains("باران") || command.contains("بارون") || command.contains("بارونی") || command.contains("چتر")
            || lower.range(of: #"\b(?:baran|baroon|barani)\b"#, options: .regularExpression) != nil
        guard mentionsRain else { return nil }

        let englishPatterns = [
            #"^(?:will it|is it going to|is it gonna|does it)\s+rain(?:\s+(today|tonight|tomorrow))?(?:\s+in\s+(.+?))?(?:\s+(today|tonight|tomorrow))?$"#,
            #"^(?:rain alert|rain forecast|rain check|precipitation forecast)(?:\s+(?:for|in)\s+(.+?))?(?:\s+(today|tonight|tomorrow))?$"#,
            #"^(?:any|is there(?: any)?)\s+rain(?:\s+in\s+(.+?))?(?:\s+(today|tonight|tomorrow))?$"#,
            #"^(?:do i need|should i take|should i bring)\s+an?\s+umbrella(?:\s+in\s+(.+?))?(?:\s+(today|tonight|tomorrow))?$"#,
            #"^rain(?:\s+(?:in|for)\s+(.+?))?(?:\s+(today|tonight|tomorrow))?$"#,
        ]
        for pattern in englishPatterns {
            guard let groups = intentFirstMatchGroups(pattern: pattern, in: command) else { continue }
            var day: String?
            var place: String?
            for group in groups {
                let trimmed = intentCleanTarget(group.trimmingCharacters(in: .whitespacesAndNewlines))
                if trimmed.isEmpty { continue }
                if let mappedDay = rainDayToken(trimmed) {
                    if day == nil { day = mappedDay }
                } else if place == nil {
                    place = trimmed
                }
            }
            if let place, place.count > 80 { return nil }
            return .rainAlert(location: place, when: day)
        }

        let persianPatterns: [(pattern: String, dayGroup: Int?, placeGroup: Int?)] = [
            (#"^هشدار\s+(?:باران|بارون)(?:\s+(?:برای|در|توی|تو))?\s*(.*?)(?:\s+(امروز|امشب|فردا))?[؟?]?$"#, 2, 1),
            (#"^(?:(امروز|امشب|فردا)\s+)?(?:در|توی|تو)\s+(.+?)\s+(?:باران|بارون)(?:ی)?\s*(?:می\s*آید|می\s*اید|میاد|می\s*بارد|میباره)?[؟?]?$"#, 1, 2),
            (#"^(امروز|امشب|فردا)\s+(?:باران|بارون)(?:ی)?\s*(?:می\s*آید|می\s*اید|میاد|می\s*بارد|میباره)?[؟?]?$"#, 1, nil),
            (#"^(.+?)\s+(?:باران|بارون)(?:ی)?\s*(?:می\s*آید|می\s*اید|میاد|می\s*بارد|میباره)[؟?]?$"#, nil, 1),
            (#"^(?:باران|بارون)(?:ی)?\s+(امروز|امشب|فردا)\s+(?:می\s*آید|می\s*اید|میاد|می\s*بارد|میباره)?[؟?]?$"#, 1, nil),
            (#"^((?:باران|بارون)(?:ی)?)\s*(?:می\s*آید|می\s*اید|میاد|می\s*بارد|میباره)?[؟?]?$"#, nil, nil),
        ]
        for item in persianPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            var day: String?
            var place: String?
            if let dayGroup = item.dayGroup, groups.count >= dayGroup {
                day = rainDayToken(intentCleanTarget(groups[dayGroup - 1]))
            }
            if let placeGroup = item.placeGroup, groups.count >= placeGroup {
                let cleaned = intentCleanTarget(groups[placeGroup - 1])
                if !cleaned.isEmpty {
                    if let mappedDay = rainDayToken(cleaned) {
                        if day == nil { day = mappedDay }
                    } else {
                        place = cleaned
                    }
                }
            }
            if let place, place.count > 80 { return nil }
            return .rainAlert(location: place, when: day)
        }

        let finglishPatterns: [(pattern: String, dayGroup: Int?, placeGroup: Int?)] = [
            (#"^(?:hoshdar\s+)?(?:baran|baroon)(?:\s+(?:baraye|dar|to))\s+(.+?)(?:\s+(farda|emruz|emshab))?[?]?$"#, 2, 1),
            (#"^(farda|emruz|emshab)?\s*(?:dar|to)?\s*(.+?)?\s*(?:baran|baroon)\s*(?:miad|miyad|mibare|mibarad)[?]?$"#, 1, 2),
        ]
        for item in finglishPatterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command) else { continue }
            var day: String?
            var place: String?
            if let dayGroup = item.dayGroup, groups.count >= dayGroup {
                day = rainDayToken(intentCleanTarget(groups[dayGroup - 1]))
            }
            if let placeGroup = item.placeGroup, groups.count >= placeGroup {
                let cleaned = intentCleanTarget(groups[placeGroup - 1])
                if !cleaned.isEmpty {
                    if day == nil, let mappedDay = rainDayToken(cleaned) {
                        day = mappedDay
                    } else if rainDayToken(cleaned) == nil {
                        place = cleaned
                    }
                }
            }
            if let place, place.count > 80 { return nil }
            return .rainAlert(location: place, when: day)
        }
        return nil
    }

    private static func cleanRoutePlace(_ raw: String) -> String {
        intentCleanTarget(raw)
            .replacingOccurrences(of: #"\s+(?:please|pls|now)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ?؟.!،,"))
    }

    /// Recognizes "traffic from Tehran to Karaj", "how's traffic to work",
    /// "ترافیک از تهران تا کرج", and Finglish "trafik az tehran ta karaj".
    private static func trafficIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 220 else { return nil }
        let patterns: [(pattern: String, originGroup: Int?, destinationGroup: Int)] = [
            (#"^(?:how(?:'s| is| are)?\s+)?traffic(?:\s+like)?\s+from\s+(.+?)\s+to\s+(.+)$"#, 1, 2),
            (#"^(?:how(?:'s| is| are)?\s+)?traffic(?:\s+like)?\s+(?:to|toward|towards)\s+(.+)$"#, nil, 1),
            (#"^(?:how(?:'s| is)\s+the\s+)?(?:commute|drive|drive time)\s+from\s+(.+?)\s+to\s+(.+)$"#, 1, 2),
            (#"^(?:how(?:'s| is)\s+the\s+)?(?:commute|drive|drive time)\s+to\s+(.+)$"#, nil, 1),
            (#"^(?:how\s+long\s+does\s+it\s+take\s+to\s+drive|driving\s+time)\s+from\s+(.+?)\s+to\s+(.+)$"#, 1, 2),
            (#"^(?:how\s+long\s+does\s+it\s+take\s+to\s+drive|driving\s+time)\s+to\s+(.+)$"#, nil, 1),
            (#"^ترافیک\s+از\s+(.+?)\s+تا\s+(.+?)(?:\s+چطوره|\s+چطور\s+است)?[؟?]?$"#, 1, 2),
            (#"^ترافیک\s+(?:مسیر\s+)?(.+?)\s+تا\s+(.+?)(?:\s+چطوره|\s+چطور\s+است)?[؟?]?$"#, 1, 2),
            (#"^ترافیک\s+(?:به|تا)\s+(.+?)(?:\s+چطوره|\s+چطور\s+است)?[؟?]?$"#, nil, 1),
            (#"^trafik\s+az\s+(.+?)\s+ta\s+(.+?)[?]?$"#, 1, 2),
            (#"^trafik\s+(?:be|ta)\s+(.+?)[?]?$"#, nil, 1),
        ]
        for item in patterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command),
                  groups.count >= item.destinationGroup else { continue }
            let destination = cleanRoutePlace(groups[item.destinationGroup - 1])
            guard !destination.isEmpty, destination.count <= 100 else { continue }
            var origin: String?
            if let originGroup = item.originGroup, groups.count >= originGroup {
                let cleaned = cleanRoutePlace(groups[originGroup - 1])
                if !cleaned.isEmpty { origin = cleaned }
            }
            if let origin, origin.count > 100 { continue }
            return .traffic(origin: origin, destination: destination)
        }
        return nil
    }

    private static let currencyAliasPattern: String = {
        let aliases = CurrencyCatalog.all
            .flatMap(\.aliases)
            .map { $0.lowercased() }
            .sorted { $0.count > $1.count }
        return aliases.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    }()

    private static let currencyNumberPattern = #"(\d[\d,]*(?:\.\d+)?)"#

    /// Recognizes "how much is 100 dollars in euros", "dollar rate",
    /// "قیمت دلار", "۱۰۰ دلار چند یورو است", and Finglish "gheymat dollar".
    private static func currencyIntent(_ text: String) -> DirectIntent? {
        var command = newCommandText(text)
        command = command.replacingOccurrences(of: "٫", with: ".")
        guard !command.isEmpty, command.count <= 200 else { return nil }
        let cur = currencyAliasPattern
        let num = currencyNumberPattern
        let patterns: [(pattern: String, amountGroup: Int?, fromGroup: Int, toGroup: Int?)] = [
            ("^how\\s+much\\s+is\\s+" + num + "\\s*(" + cur + ")\\s+in\\s+(" + cur + ")[؟?]?$", 1, 2, 3),
            ("^(?:convert|exchange)\\s+" + num + "\\s*(" + cur + ")\\s+(?:to|into|in)\\s+(" + cur + ")[؟?]?$", 1, 2, 3),
            ("^" + num + "\\s*(" + cur + ")\\s+(?:to|into|in)\\s+(" + cur + ")[؟?]?$", 1, 2, 3),
            ("^(?:exchange\\s+rate\\s+(?:for\\s+|of\\s+)?)?(" + cur + ")\\s+(?:to|into|in|vs)\\s+(" + cur + ")[؟?]?$", nil, 1, 2),
            ("^(?:exchange\\s+rate|rate|price|value)\\s+(?:of\\s+|for\\s+)?(?:the\\s+)?(" + cur + ")(?:\\s+(?:today|now))?[؟?]?$", nil, 1, nil),
            ("^(" + cur + ")\\s+(?:exchange\\s+rate|rate|price|value)(?:\\s+(?:today|now))?[؟?]?$", nil, 1, nil),
            ("^(?:how\\s+much\\s+is|what\\s+is|what's)\\s+(?:the\\s+)?(" + cur + ")(?:\\s+(?:to|in)\\s+(" + cur + "))?(?:\\s+(?:rate|price|value))?(?:\\s+(?:today|now))?[؟?]?$", nil, 1, 2),
            ("^" + num + "\\s*(" + cur + ")(?:\\s*(?:رو|را))?\\s+(?:به\\s+)?(?:چند|چقدر|چنده)?\\s*(" + cur + ")?(?:\\s+(?:است|هست|میشه|میشود|می\\s*شود))?[؟?]?$", 1, 2, 3),
            ("^" + num + "\\s*(" + cur + ")\\s+(?:چند|چقدر|چنده)\\s+(" + cur + ")(?:\\s+(?:است|هست|میشه))?[؟?]?$", 1, 2, 3),
            ("^(?:قیمت|نرخ)\\s+(?:هر\\s+)?(" + cur + ")(?:\\s+(?:امروز|الان|چنده|چقدره|چقدر\\s+است|چند\\s+است))*?(?:\\s+به\\s+(" + cur + "))?[؟?]?$", nil, 1, 2),
            ("^(?:نرخ|قیمت)\\s+(" + cur + ")\\s+(?:به|در\\s+برابر)\\s+(" + cur + ")[؟?]?$", nil, 1, 2),
            ("^(" + cur + ")\\s+(?:به|در\\s+برابر)\\s+(" + cur + ")(?:\\s+(?:چند|چقدر|چنده))?(?:\\s+(?:است|هست|میشه))?[؟?]?$", nil, 1, 2),
            ("^(" + cur + ")\\s+(?:چند|چقدر|چنده)(?:\\s+(?:است|هست|میشه))?[؟?]?$", nil, 1, nil),
            ("^(?:gheymat|nerkh|price)\\s+(?:ye\\s+)?(" + cur + ")(?:\\s+be\\s+(" + cur + "))?[?]?$", nil, 1, 2),
            ("^" + num + "\\s*(" + cur + ")\\s+(?:chand|chande)\\s*(" + cur + ")?(?:\\s+(?:ast|mishe|hast))?[?]?$", 1, 2, 3),
            ("^(" + cur + ")\\s+(?:chand|chande)(?:\\s+(?:ast|mishe))?[?]?$", nil, 1, nil),
            ("^(" + cur + ")\\s+be\\s+(" + cur + ")\\s+(?:chand|chande)(?:\\s+ast)?[?]?$", nil, 1, 2),
        ]
        for item in patterns {
            guard let groups = intentFirstMatchGroups(pattern: item.pattern, in: command),
                  groups.count >= item.fromGroup else { continue }
            guard let from = CurrencyCatalog.code(for: groups[item.fromGroup - 1]) else { continue }
            var to: String?
            if let toGroup = item.toGroup, groups.count >= toGroup {
                let rawTo = groups[toGroup - 1].trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTo.isEmpty {
                    guard let resolved = CurrencyCatalog.code(for: rawTo) else { continue }
                    to = resolved
                }
            }
            if to == nil {
                to = from == "IRR" ? "USD" : "IRR"
            }
            var amount: Double?
            if let amountGroup = item.amountGroup, groups.count >= amountGroup {
                let rawNumber = groups[amountGroup - 1].replacingOccurrences(of: ",", with: "")
                if let parsed = Double(rawNumber), parsed.isFinite {
                    amount = parsed
                }
            }
            return .currencyRate(amount: amount, from: from, to: to ?? "IRR")
        }
        return nil
    }

    /// Recognizes "stock price of Apple", "how's TSLA stock doing",
    /// "قیمت سهام اپل", and Finglish "gheymat saham apple".
    private static func stockPriceIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 180 else { return nil }
        let patterns = [
            #"^(?:what(?:'s| is)\s+)?(?:the\s+)?(?:stock|share)\s+price\s+(?:of|for)\s+(.+?)(?:\s+(?:today|now))?$"#,
            #"^stock\s+price\s+(?:of|for)\s+(.+?)(?:\s+(?:today|now))?$"#,
            #"^(?:how(?:'s| is| are)\s+)(.+?)\s+(?:stock|shares?)(?:\s+doing)?(?:\s+(?:today|now))?$"#,
            #"^(.+?)\s+(?:stock|share)\s+price(?:\s+(?:today|now))?$"#,
            #"^(?:قیمت|نرخ)\s+(?:سهام|سهم)\s+(.+?)(?:\s+(?:امروز|الان|چنده|چقدره))?[؟?]?$"#,
            #"^(?:قیمت|نرخ)\s+(.+?)\s+(?:سهام|سهم)(?:\s+(?:امروز|چنده))?[؟?]?$"#,
            #"^(?:سهام|سهم)\s+(.+?)(?:\s+(?:چنده|چقدره|امروز|الان))?[؟?]?$"#,
            #"^(.+?)\s+(?:سهام|سهم)\s+(?:چنده|چقدره|امروز)[؟?]?$"#,
            #"^(?:gheymat|nerkh)\s+(?:saham|seham)\s+(.+?)(?:\s+(?:emruz|chande|chand))?[?]?$"#,
            #"^(?:saham|seham)\s+(.+?)(?:\s+(?:chande|chand|gheymat|emruz))?[?]?$"#,
            #"^(.+?)\s+(?:saham|seham)\s+(?:chande|chand|gheymat)[?]?$"#,
        ]
        for pattern in patterns {
            guard let raw = intentFirstMatch(pattern: pattern, in: command) else { continue }
            var symbol = intentCleanTarget(raw)
            symbol = symbol.replacingOccurrences(of: #"(?i)\s+(?:stock|share|today|now)$"#, with: "", options: .regularExpression)
            symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !symbol.isEmpty, symbol.count <= 60 else { continue }
            return .stockPrice(symbol: symbol)
        }
        return nil
    }

    // MARK: - Health step count

    private static func healthIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty else { return nil }
        let patterns = [
            #"^(?:how\s+many\s+steps|steps\s+today|step\s+count|steps\s+count|walking\s+steps|steps\s+walked)(?:\s+today)?[?]?$"#,
            #"^(?:چند\s+پا|پاهای\s+امروز|تعداد\s+پا|پا\s+امروز|today\s+steps|steps\s+emruz)[?]?$"#,
            #"^(?:chand\s+pa|pa\s+emruz|tedad\s+pa)[?]?$"#,
        ]
        for pattern in patterns {
            guard intentFirstMatch(pattern: pattern, in: command) != nil else { continue }
            return .healthStepCount
        }
        return nil
    }

    // MARK: - Web search

    private static func searchQuery(_ text: String) -> String? {
        let patterns = [
            #"^(?:search the web for|search the web|search online for|search online|search for|web search for|web search|google for|look up|lookup|find online|search)\s+(.+)$"#,
            #"^(?:search|serch|جستجو|جست و جو|سرچ)\s+kon\s+(.+)$"#,
            #"^(.+?)\s+(?:ro|ra|o)\s+(?:search|serch|google|جستجو|سرچ)\s+kon\b"#,
            #"^(?:جستجو|جست و جو|سرچ)\s+کن\s+(.+)$"#,
            #"^(.+?)\s+رو\s+(?:جستجو|جست و جو|سرچ)\s+کن$"#,
        ]
        for pattern in patterns {
            guard let raw = intentFirstMatch(pattern: pattern, in: text) else { continue }
            var query = intentCleanTarget(stripLeadingArticle(raw.trimmingCharacters(in: .whitespaces)))
            query = query.replacingOccurrences(of: #"(?i)\s+(?:for me|please|pls)$"#, with: "", options: .regularExpression)
            query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = query.lowercased()
            guard query.count >= 2, query.count <= 140 else { continue }
            if ["it", "this", "that", "something", "anything"].contains(lower) { continue }
            return query
        }
        return nil
    }

    // MARK: - Helpers

    private static func intentLooksLikeQuestion(_ text: String) -> Bool {
        let lower = intentNormalizePersian(text).lowercased()
        let blockedPrefixes = [
            "how ", "why ", "what ", "when ", "where ", "who ", "which ",
            "explain", "tell me", "show me", "can i ", "could i ", "do you know",
            "چطور", "چگونه", "چرا", "چیه", "چیست", "چطوری", "کجا",
            "chetor", "chetori", "chejori", "chera", "chiye",
        ]
        if blockedPrefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        let blockedPhrases = [" how to ", " how do i ", " how can i ", "چطور ", "چگونه "]
        return blockedPhrases.contains(where: { lower.contains($0) })
    }

    private static func intentNormalizePersian(_ text: String) -> String {
        intentNormalizeDigits(
            text
                .replacingOccurrences(of: "ي", with: "ی")
                .replacingOccurrences(of: "ك", with: "ک")
                .replacingOccurrences(of: "\u{200C}", with: " ")
        )
    }

    private static func normalizePersianDigits(_ text: String) -> String {
        intentNormalizeDigits(text)
    }

    private static func intentNormalizeDigits(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9:
                result.append(Character(UnicodeScalar(scalar.value - 0x06F0 + 48)!))
            case 0x0660...0x0669:
                result.append(Character(UnicodeScalar(scalar.value - 0x0660 + 48)!))
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func intentStripFillers(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillers = [
            "hey steve", "hi steve", "ok steve", "okay steve", "steve",
            "please", "pls", "plz", "can you", "could you", "would you", "will you",
            "can u", "could u", "i want you to", "i need you to", "go ahead and",
            "hey", "ok", "okay",
            "هی استیو", "استیو", "لطفا", "لطفاً", "میشه", "می تونی", "میتونی", "برام",
            "lotfan", "mishe", "mitooni", "baram",
        ]
        var changed = true
        var rounds = 0
        while changed, rounds < 5 {
            changed = false
            rounds += 1
            let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;"))
            let lower = trimmed.lowercased()
            for filler in fillers {
                if lower == filler { return "" }
                if lower.hasPrefix(filler + " ") || lower.hasPrefix(filler + ",") || lower.hasPrefix(filler + "،") {
                    result = String(trimmed.dropFirst(filler.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?:;،"))
                    changed = true
                    break
                }
            }
        }
        return result
    }

    private static func intentCleanTarget(_ raw: String) -> String {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        target = target.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’.,!?؟:;،"))
        let trailing = [" for me", " please", " pls", " now", " right now", " برام", " لطفا", " لطفاً"]
        var changed = true
        while changed {
            changed = false
            let lower = target.lowercased()
            for suffix in trailing where lower.hasSuffix(suffix) {
                target = String(target.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        return target
    }

    private static func intentFirstMatchGroups(pattern: String, in text: String) -> [String]? {
        let stripped = intentStripFillers(text)
        guard !stripped.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
        guard let match = regex.firstMatch(in: stripped, options: [], range: range),
              match.numberOfRanges > 1 else { return nil }
        var groups: [String] = []
        for index in 1..<match.numberOfRanges {
            if let groupRange = Range(match.range(at: index), in: stripped) {
                groups.append(String(stripped[groupRange]))
            } else {
                groups.append("")
            }
        }
        return groups
    }

    private static func firstMatchingGroup(in text: String, patterns: [String]) -> String? {
        for pattern in patterns {
            if let groups = intentFirstMatchGroups(pattern: pattern, in: text),
               let first = groups.first, !first.isEmpty {
                return first
            }
        }
        return nil
    }

    private static func intentFirstMatch(pattern: String, in text: String) -> String? {
        let stripped = intentStripFillers(text)
        guard !stripped.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
        guard let match = regex.firstMatch(in: stripped, options: [], range: range),
              match.numberOfRanges > 1,
              let targetRange = Range(match.range(at: 1), in: stripped) else { return nil }
        return String(stripped[targetRange])
    }

    // MARK: - Proactive briefings and follow-ups

    private static func proactiveIntent(_ text: String, now: Date) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 700 else { return nil }
        let lower = command.lowercased()

        // Briefings
        if companionMatchesAny(lower, [
            #"^(?:give\s+me|show\s+me|tell\s+me|what(?:'s|\s+is))?\s*(?:my\s+|the\s+)?(?:morning|evening)\s+briefing$"#,
            #"^(?:give\s+me|show\s+me|do|run)\s+(?:a\s+)?briefing(?:\s+(?:for\s+)?(?:the\s+)?(morning|evening))?$"#,
            #"^brief\s+me(?:\s+(?:for\s+)?(?:the\s+)?(morning|evening))?$"#,
            #"^(?:my|the)\s+(?:morning|evening)\s+briefing$"#,
            #"^(?:what\s+should\s+i\s+do\s+today|what(?:'s|\s+is)\s+on\s+my\s+plate\s+today|plan\s+my\s+day)$"#,
            #"^(?:گزارش|خلاصه)\s*(?:صبح|شب)(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده|نشون\s+بده|نشونم\s+بده))?$"#,
            #"^بریفینگ(?:\s+(صبح|شب))?(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده))?$"#,
            #"^گزارش\s+(?:صبح|شب)(?:\s+(?:رو|را))?(?:\s+(?:بگو|بده))?$"#,
            #"^امروز\s+چه\s+کار(?:ی|هایی)?\s+(?:کنم|دارم)\??$"#,
            #"^(?:briefing|gozaresh|kholase)\s+(?:sobh|shab)(?:\s+(?:ro|ra))?(?:\s+(?:bede|begoo|neshon\s+bede))?$"#,
            #"^briefing(?:\s+(?:sobh|shab))?(?:\s+(?:ro|ra))?(?:\s+(?:bede|begoo))?$"#,
            #"^(?:emrooz\s+chi\s+kar\s+konam)$"#,
        ]) {
            let period: String?
            if lower.contains("evening") || lower.contains("شب") || lower.contains("shab") {
                period = "evening"
            } else if lower.contains("morning") || lower.contains("صبح") || lower.contains("sobh") {
                period = "morning"
            } else {
                period = nil
            }
            return .morningBriefing(period: period)
        }

        // Follow-up list
        if companionMatchesAny(lower, [
            #"^(?:list|show|see|check)\s+(?:my\s+|the\s+|all\s+)?follow[- ]?ups?$"#,
            #"^(?:my|open|active)\s+follow[- ]?ups?$"#,
            #"^what\s+follow[- ]?ups?\s+(?:do\s+i\s+have|are\s+open|are\s+there)\??$"#,
            #"^what\s+should\s+i\s+follow\s+up\s+on\??$"#,
            #"^(?:پیگیری‌ها|پیگیری\s*ها|پیگیری\s*هام|پیگیری‌هام)(?:\s+(?:رو|را))?(?:\s+(?:نشون\s+بده|نشونم\s+بده|بگو|لیست\s+کن))?$"#,
            #"^لیست\s+پیگیری(?:‌ها|\s*ها|\s*هام)?$"#,
            #"^(?:follow\s*up\s*ha|followup\s*ha|peygiri\s*ha|peygiriha)(?:\s+(?:ro|ra))?(?:\s+(?:neshon\s+bede|begoo|list\s+kon))?$"#,
        ]) { return .listFollowUps }

        // Complete follow-up
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:mark|complete|finish|check\s+off)\s+(?:the\s+)?follow[- ]?up\s+(.+?)(?:\s+as\s+done)?$"#,
            #"^(?:i(?:'m|\s+am)?\s+)?done\s+with\s+(?:the\s+)?follow[- ]?up\s+(.+)$"#,
            #"^(?:follow[- ]?up)\s+(.+?)\s+(?:is\s+)?(?:done|completed|finished)$"#,
            #"^پیگیری\s+(.+?)\s+(?:رو|را)\s+(?:انجام\s+دادم|تموم\s+کردم|تمام\s+کردم|تیک\s*بزن|انجام\s+شده\s+علامت\s*بزن)$"#,
            #"^(?:تیک\s*بزن|تموم\s+شد|انجام\s+شد)\s+پیگیری\s+(.+)$"#,
            #"^follow\s*up\s+(.+?)\s+(?:ro|ra)\s+(?:tick\s*bezan|tamam\s*kardam|anjam\s*dadam|done\s*kon)$"#,
        ]) {
            var query = intentCleanTarget(raw)
            for suffix in [" done", " completed", " finished"] where query.lowercased().hasSuffix(suffix) {
                query = String(query.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !query.isEmpty, query.count <= 200 { return .completeFollowUp(query: query) }
        }

        // Delete follow-up
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:delete|remove|cancel)\s+(?:the\s+)?follow[- ]?up\s+(.+)$"#,
            #"^پیگیری\s+(.+?)\s+(?:رو|را)\s+(?:پاک|حذف|کنسل)\s*کن$"#,
            #"^(?:پاک|حذف)\s*کن\s+پیگیری\s+(.+)$"#,
            #"^follow\s*up\s+(.+?)\s+(?:ro|ra)\s+(?:pak|hazf|cancel)\s*kon$"#,
        ]) {
            let query = intentCleanTarget(raw)
            if !query.isEmpty, query.count <= 200 { return .deleteFollowUp(query: query) }
        }

        // Add follow-up with explicit due time
        let addPatterns: [String] = [
            #"^(?:follow\s*up|followup)\s+(?:on\s+)?(.+?)\s+(?:due|by|for)\s+(.+)$"#,
            #"^(?:follow\s*up|followup)\s+(?:on\s+)?(.+?)\s+((?:tomorrow|today|tonight|in\s+\d.*))$"#,
            #"^(?:add|create|set)\s+(?:a\s+)?follow[- ]?up\s+(?:to\s+|on\s+)?(.+?)\s+(?:due|by|for)\s+(.+)$"#,
            #"^(?:پیگیری|یادآوری)\s+(?:کن\s+)?(.+?)\s+(?:رو|را)\s+(?:برای|تا|در)\s+(.+)$"#,
            #"^برای\s+(.+?)\s+پیگیری\s+کن\s+(?:برای|تا|در)\s+(.+)$"#,
            #"^(?:follow\s*up|peygiri)\s+(?:kon\s+)?(.+?)\s+(?:ro|ra)\s+(?:baraye|ta|dar)\s+(.+)$"#,
            #"^(?:baraye)\s+(.+?)\s+(?:follow\s*up|peygiri)\s+kon\s+(?:baraye|ta|dar)\s+(.+)$"#,
        ]
        for pattern in addPatterns {
            if let groups = intentFirstMatchGroups(pattern: pattern, in: command), groups.count >= 2 {
                let followText = intentCleanTarget(groups[0])
                let due = intentCleanTarget(groups[1])
                if !followText.isEmpty, !due.isEmpty, followText.count <= 300 {
                    return .addFollowUp(text: followText, due: due)
                }
            }
        }
        // Add follow-up without an explicit due time (defaults to tomorrow morning).
        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:follow\s*up|followup)\s+(?:on\s+)?(.+)$"#,
            #"^(?:add|create|set)\s+(?:a\s+)?follow[- ]?up\s+(?:to\s+|on\s+)?(.+)$"#,
            #"^(?:پیگیری|یادآوری)\s+کن\s+(.+)$"#,
            #"^برای\s+(.+?)\s+پیگیری\s+کن$"#,
            #"^(?:follow\s*up|peygiri)\s+kon\s+(.+)$"#,
        ]) {
            let followText = intentCleanTarget(raw)
            if !followText.isEmpty, followText.count <= 300 {
                return .addFollowUp(text: followText, due: nil)
            }
        }
        return nil
    }

    // MARK: - English coach

    private static func coachIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 800 else { return nil }
        let lower = command.lowercased()

        if companionMatchesAny(lower, [
            #"^(?:my\s+)?english\s+(?:practice\s+)?progress$"#,
            #"^(?:show|check)\s+(?:my\s+)?english\s+progress$"#,
            #"^(?:پیشرفت|وضعیت)\s+(?:تمرین\s+)?انگلیسی(?:\s+من)?(?:\s+(?:رو|را))?(?:\s+(?:نشون\s+بده|بگو))?$"#,
            #"^english\s+progress(?:\s+(?:ro|ra))?(?:\s+(?:neshon\s+bede|begoo))?$"#,
        ]) { return .englishProgress }

        if companionMatchesAny(lower, [
            #"^(?:give\s+me\s+)?(?:an?\s+)?english\s+tip$"#,
            #"^(?:a\s+)?tip\s+(?:for|about)\s+english$"#,
            #"^english\s+tip(?:\s+(?:bede|begoo))?$"#,
            #"^(?:نکته|ترفند)\s+(?:ای|ی|برای)\s*(?:زبان\s+)?انگلیسی(?:\s+(?:بده|بگو))?$"#,
            #"^نکته\s+انگلیسی(?:\s+(?:بده|بگو))?$"#,
        ]) { return .englishTip }

        let checkPatterns: [String] = [
            #"^(?:check|correct|fix|review)\s+(?:my\s+)?english\s*[:,-]?\s+(.+)$"#,
            #"^(?:check|correct|fix|review)\s+this\s+(?:english\s+)?(?:sentence|text)?\s*[:,-]\s*(.+)$"#,
            #"^is\s+this\s+(?:correct|right)\s*[:,-]?\s+(.+)$"#,
            #"^(?:انگلیسی(?:\s+من)?(?:\s+رو|\s+را)?\s+(?:چک|اصلاح)\s*کن|(?:چک|اصلاح)\s*کن\s+انگلیسی(?:\s+من)?)\s*[:،-]?\s+(.+)$"#,
            #"^(?:این\s+(?:جمله|متن)\s+)?(?:درست\s+است|درسته)\s*[:،-]?\s+(.+)$"#,
            #"^(?:english(?:\s+man)?(?:\s+ro|\s+ra)?\s+check\s*kon|check\s*kon\s+english)\s*[:,-]?\s+(.+)$"#,
        ]
        for pattern in checkPatterns {
            if let raw = firstMatchingGroup(in: command, patterns: [pattern]) {
                let payload = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !payload.isEmpty, payload.count <= 600 {
                    return .checkEnglish(text: payload)
                }
            }
        }

        if companionMatchesAny(lower, [
            #"^(?:let'?s\s+|let\s+us\s+)?(?:practice|practise|start|begin|do)\s+(?:some\s+|my\s+)?english(?:\s+practice|\s+lesson)?$"#,
            #"^(?:english\s+practice|english\s+lesson|learn\s+english|practice\s+english\s+with\s+me)$"#,
            #"^(?:speak|talk)\s+english\s+with\s+me$"#,
            #"^(?:بیا\s+)?(?:انگلیسی\s+)?تمرین\s+انگلیسی(?:\s+کنیم)?$"#,
            #"^(?:انگلیسی\s+تمرین\s+کنیم|تمرین\s+زبان\s+انگلیسی)$"#,
            #"^(?:english\s+tamrin(?:\s+konim)?|tamrin\s+english(?:\s+konim)?)$"#,
        ]) {
            let level: String?
            if lower.contains("beginner") || lower.contains("مبتدی") || lower.contains("mobtadi") {
                level = "beginner"
            } else if lower.contains("advanced") || lower.contains("پیشرفته") || lower.contains("pishrafte") {
                level = "advanced"
            } else if lower.contains("intermediate") || lower.contains("متوسط") || lower.contains("motavasset") {
                level = "intermediate"
            } else {
                level = nil
            }
            return .startEnglishPractice(level: level)
        }
        return nil
    }

    // MARK: - Mini games

    private static func gamesIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 400 else { return nil }
        let lower = command.lowercased()

        if companionMatchesAny(lower, [
            #"^(?:show\s+)?(?:my\s+)?(?:game\s+)?score$"#,
            #"^(?:my\s+)?game\s+score$"#,
            #"^(?:امتیاز|امتیازم)\s+(?:بازی|بازی‌ها|بازیهام|بازی\s*هام)(?:\s+(?:رو|را))?(?:\s+(?:بگو|نشون\s+بده))?$"#,
            #"^game\s+score(?:\s+(?:ro|ra))?(?:\s+(?:begoo|neshon\s+bede))?$"#,
        ]) { return .gameScore }

        let rpsMention = lower.contains("rock paper scissors")
            || lower.contains("rock-paper-scissors")
            || lower.contains("rock, paper, scissors")
            || lower.contains("rps")
            || command.contains("سنگ کاغذ قیچی")
            || command.contains("سنگ، کاغذ، قیچی")
            || lower.contains("sang kaghaz gheychi")
            || lower.contains("sang kaghaz gheichi")
        if rpsMention {
            var choice = "rock"
            let choicePatterns: [String] = [
                #"(?:i\s+choose|i\s+pick|choose|pick|with|my\s+choice\s+is|انتخاب\s+من|انتخابم|با)\s+(rock|paper|scissors|سنگ|کاغذ|قیچی)\b"#,
                #"\b(rock|paper|scissors)\s+(?:ro|ra)\s+(?:entekhab|choose|pick)\s*kon\b"#,
            ]
            for pattern in choicePatterns {
                if let raw = firstMatchingGroup(in: command, patterns: [pattern])?.lowercased() {
                    switch raw {
                    case "rock", "سنگ": choice = "rock"
                    case "paper", "کاغذ": choice = "paper"
                    case "scissors", "قیچی": choice = "scissors"
                    default: break
                    }
                    break
                }
            }
            return .rockPaperScissors(choice: choice)
        }

        if companionMatchesAny(lower, [
            #"^(?:play\s+)?(?:a\s+)?word\s+(?:game|guess)$"#,
            #"^(?:start|play)\s+(?:the\s+)?(?:word\s+guess|hangman)$"#,
            #"^hangman$"#,
            #"^(?:بازی\s+)?حدس\s+(?:کلمه|کلمات)(?:\s+(?:رو|را))?(?:\s+(?:شروع\s+کن|بازی\s+کنیم))?$"#,
            #"^(?:word\s+game|word\s+guess|hangman)(?:\s+(?:ro|ra))?(?:\s+(?:bazi\s+konim|shoro\s+kon))?$"#,
        ]) { return .startWordGuess }

        let guessPatterns: [String] = [
            #"^guess\s+(?:letter\s+|word\s+)?([a-zA-Z]|[a-zA-Z]{2,20})$"#,
            #"^حدس\s+بزن\s+(?:حرف\s+|کلمه\s+)?([a-zA-Z]|[a-zA-Z]{2,20})$"#,
            #"^hadse\s+bezan\s+(?:harf\s+|kalame\s+)?([a-zA-Z]|[a-zA-Z]{2,20})$"#,
        ]
        for pattern in guessPatterns {
            if let raw = firstMatchingGroup(in: command, patterns: [pattern]) {
                let guess = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !guess.isEmpty { return .guessWord(guess) }
            }
        }

        if companionMatchesAny(lower, [
            #"^(?:play\s+)?trivia(?:\s+game)?$"#,
            #"^(?:play\s+)?(?:a\s+)?quiz(?:\s+game)?$"#,
            #"^quiz\s+me$"#,
            #"^ask\s+me\s+(?:a\s+)?trivia\s+question$"#,
            #"^(?:بازی\s+)?(?:اطلاعات\s+عمومی|سوال\s+عمومی|ترویا)(?:\s+(?:بازی\s+کنیم|شروع\s+کن))?$"#,
            #"^(?:trivia|quiz)(?:\s+(?:bazi\s+konim|shoro\s+kon))?$"#,
        ]) { return .playTrivia }

        let answerPatterns: [String] = [
            #"^(?:answer|trivia\s+answer)\s+(?:is\s+)?(.{1,40})$"#,
            #"^(?:جواب|پاسخ)\s+(?:سوال\s+)?(?:است\s+)?[:،-]?\s*(.{1,40})$"#,
            #"^(?:javab|pasokh)\s+(?:soal\s+)?[:,-]?\s*(.{1,40})$"#,
        ]
        let hasTriviaContext = lower.contains("trivia") || lower.contains("quiz")
            || lower.contains("سوال") || lower.contains("ترویا")
        for pattern in answerPatterns {
            if let raw = firstMatchingGroup(in: command, patterns: [pattern]) {
                let answer = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let answerLower = answer.lowercased()
                let looksLikeChoice = answer.range(of: #"^(?:[0-9۰-۹]+|[a-dA-D]|[a-dA-D][).:-]?)$"#, options: .regularExpression) != nil
                guard !answer.isEmpty, !answerLower.hasPrefix("me "), !answerLower.hasPrefix("the phone") else { continue }
                if hasTriviaContext || looksLikeChoice {
                    return .answerTrivia(answer)
                }
            }
        }
        return nil
    }

    // MARK: - Routines

    private static func routineIntent(_ text: String) -> DirectIntent? {
        let command = newCommandText(text)
        guard !command.isEmpty, command.count <= 1200 else { return nil }
        let lower = command.lowercased()

        if companionMatchesAny(lower, [
            #"^(?:list|show|see)\s+(?:my\s+|all\s+)?routines?$"#,
            #"^(?:my|all)\s+routines?$"#,
            #"^(?:روتین‌ها|روتین\s*ها|روتین‌هام|روتین\s*هام)(?:\s+(?:رو|را))?(?:\s+(?:نشون\s+بده|نشونم\s+بده|بگو|لیست\s+کن))?$"#,
            #"^لیست\s+روتین(?:‌ها|\s*ها|\s*هام)?$"#,
            #"^(?:routine\s*ha|routineham|routine\s*ham)(?:\s+(?:ro|ra))?(?:\s+(?:neshon\s+bede|begoo|list\s+kon))?$"#,
        ]) { return .listRoutines }

        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:delete|remove)\s+(?:the\s+)?routine\s+(?:called\s+|named\s+)?(.+)$"#,
            #"^روتین\s+(.+?)\s+(?:رو|را)\s+(?:پاک|حذف)\s*کن$"#,
            #"^(?:پاک|حذف)\s*کن\s+روتین\s+(.+)$"#,
            #"^routine\s+(.+?)\s+(?:ro|ra)\s+(?:pak|hazf|delete)\s*kon$"#,
        ]) {
            let name = intentCleanTarget(raw)
            if !name.isEmpty, name.count <= 100 { return .deleteRoutine(name: name) }
        }

        if let raw = firstMatchingGroup(in: command, patterns: [
            #"^(?:run|start|do|execute|play)\s+(?:the\s+)?routine\s+(?:called\s+|named\s+)?(.+)$"#,
            #"^روتین\s+(.+?)\s+(?:رو|را)\s+(?:اجرا|راه\s+اندازی|شروع)\s*کن$"#,
            #"^(?:اجرا|شروع)\s*کن\s+روتین\s+(.+)$"#,
            #"^routine\s+(.+?)\s+(?:ro|ra)\s+(?:run|ejra|shoro)\s*kon$"#,
            #"^(?:run|ejra)\s+kon\s+routine\s+(.+)$"#,
        ]) {
            let name = intentCleanTarget(raw)
            if !name.isEmpty, name.count <= 100 { return .runRoutine(name: name) }
        }

        let createPatterns: [String] = [
            #"^(?:create|make|add|new|set\s+up)\s+(?:a\s+)?routine\s+(?:called\s+|named\s+|for\s+)?(.+?)\s*[:\-]\s*(.+)$"#,
            #"^(?:یه\s+)?روتین\s+(?:به\s+اسم\s+|به\s+نام\s+|برای\s+)?(.+?)\s*(?:بساز|درست\s+کن)\s*[:،\-]\s*(.+)$"#,
            #"^روتین\s+(.+?)\s*[:،\-]\s*(.+?)\s+(?:بساز|درست\s+کن)$"#,
            #"^(?:ye\s+)?routine\s+(?:be\s+esm\s+|be\s+nam\s+|baraye\s+)?(.+?)\s*(?:besaz|dorost\s+kon)\s*[:,-]\s*(.+)$"#,
        ]
        for pattern in createPatterns {
            if let groups = intentFirstMatchGroups(pattern: pattern, in: command), groups.count >= 2 {
                var name = intentCleanTarget(groups[0])
                if name.lowercased().hasPrefix("for ") { name = String(name.dropFirst(4)) }
                if name.lowercased().hasPrefix("baraye ") { name = String(name.dropFirst(7)) }
                name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let steps = RoutineSplitter.split(groups[1], maxSteps: 10)
                if !name.isEmpty, !steps.isEmpty, name.count <= 80 {
                    return .createRoutine(name: name, steps: steps)
                }
            }
        }
        return nil
    }
}

/// Deterministic English/Persian date and time parsing for direct commands.
enum DirectDateTimeParser {
    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }
        if let relative = parseRelative(text, now: now) { return relative }
        if let absolute = parseAbsolute(text, calendar: calendar) { return absolute }
        if let dayWord = parseDayWord(text, now: now, calendar: calendar) { return dayWord }
        if let clock = parseClockOnly(text, now: now, calendar: calendar) { return clock }
        return nil
    }

    private static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // Persian digits and common Persian time words.
        text = text
            .replacingOccurrences(of: "فردا", with: " tomorrow ")
            .replacingOccurrences(of: "امروز", with: " today ")
            .replacingOccurrences(of: "امشب", with: " tonight ")
            .replacingOccurrences(of: "ساعت", with: " at ")
            .replacingOccurrences(of: "بعدازظهر", with: " pm ")
            .replacingOccurrences(of: "صبح", with: " am ")
            .replacingOccurrences(of: "،", with: " ")
        var digits = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9:
                digits.append(Character(UnicodeScalar(scalar.value - 0x06F0 + 48)!))
            case 0x0660...0x0669:
                digits.append(Character(UnicodeScalar(scalar.value - 0x0660 + 48)!))
            default:
                digits.unicodeScalars.append(scalar)
            }
        }
        text = digits
        text = text.replacingOccurrences(of: "a.m.", with: "am")
            .replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "a.m", with: "am")
            .replacingOccurrences(of: "p.m", with: "pm")
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripLeadingFillers(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillers = ["at", "on", "by", "for", "around", "about", "the", "on the"]
        var changed = true
        while changed {
            changed = false
            for filler in fillers where result.hasPrefix(filler + " ") {
                result = String(result.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
                break
            }
        }
        return result
    }

    private static func parseRelative(_ text: String, now: Date) -> Date? {
        let stripped = stripLeadingFillers(text)
        let pattern = #"^in\s+(\d+)\s*(minutes?|mins?|hours?|hrs?|days?)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)),
              let countRange = Range(match.range(at: 1), in: stripped),
              let unitRange = Range(match.range(at: 2), in: stripped),
              let amount = Int(stripped[countRange]) else { return nil }
        let unit = String(stripped[unitRange])
        if unit.hasPrefix("min") { return now.addingTimeInterval(Double(amount) * 60) }
        if unit.hasPrefix("h") { return now.addingTimeInterval(Double(amount) * 3600) }
        if unit.hasPrefix("d") { return now.addingTimeInterval(Double(amount) * 86_400) }
        return nil
    }

    private static func parseAbsolute(_ text: String, calendar: Calendar) -> Date? {
        let stripped = stripLeadingFillers(text)
        let pattern = #"^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ t]+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)) else { return nil }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: stripped) else { return nil }
            return String(stripped[range])
        }
        guard let year = group(1).flatMap(Int.init),
              let month = group(2).flatMap(Int.init),
              let day = group(3).flatMap(Int.init) else { return nil }
        var hour = 9
        var minute = 0
        if let hourText = group(4) {
            guard let clock = resolveClock(hour: Int(hourText) ?? 0, minute: Int(group(5) ?? "0") ?? 0, meridiem: group(6)) else { return nil }
            hour = clock.hour
            minute = clock.minute
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)
    }

    private static func parseDayWord(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let stripped = stripLeadingFillers(text)
        let pattern = #"^(today|tonight|tomorrow)(?:\s+(.*))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)),
              let dayRange = Range(match.range(at: 1), in: stripped) else { return nil }
        let dayWord = String(stripped[dayRange])
        var rest = ""
        if let restRange = Range(match.range(at: 2), in: stripped) {
            rest = String(stripped[restRange]).trimmingCharacters(in: .whitespaces)
        }
        let dayOffset = dayWord == "tomorrow" ? 1 : 0
        let startOfToday = calendar.startOfDay(for: now)
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: startOfToday) else { return nil }
        if rest.isEmpty {
            if dayWord == "tomorrow" {
                return calendar.date(byAdding: .hour, value: 9, to: day)
            }
            if dayWord == "tonight" {
                return calendar.date(byAdding: .hour, value: 20, to: day)
            }
            return calendar.date(byAdding: .hour, value: 1, to: now)
        }
        let timeText = rest.hasPrefix("at ") ? String(rest.dropFirst(3)) : rest
        guard let clock = parseClockText(timeText) else { return nil }
        guard let date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day) else { return nil }
        return date
    }

    private static func parseClockOnly(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let stripped = stripLeadingFillers(text)
        guard let clock = parseClockText(stripped) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = clock.hour
        components.minute = clock.minute
        components.second = 0
        guard var date = calendar.date(from: components) else { return nil }
        if date <= now {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        return date
    }

    private static func parseClockText(_ text: String) -> (hour: Int, minute: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
              let hourRange = Range(match.range(at: 1), in: trimmed) else { return nil }
        let hourText = String(trimmed[hourRange])
        var minute = 0
        if let minuteRange = Range(match.range(at: 2), in: trimmed) {
            minute = Int(trimmed[minuteRange]) ?? 0
        }
        var meridiem: String?
        if let meridiemRange = Range(match.range(at: 3), in: trimmed) {
            meridiem = String(trimmed[meridiemRange])
        }
        guard let hourValue = Int(hourText) else { return nil }
        return resolveClock(hour: hourValue, minute: minute, meridiem: meridiem)
    }

    private static func resolveClock(hour: Int, minute: Int, meridiem: String?) -> (hour: Int, minute: Int)? {
        guard minute >= 0, minute <= 59 else { return nil }
        var resolvedHour = hour
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "pm" {
                resolvedHour = hour == 12 ? 12 : hour + 12
            } else {
                resolvedHour = hour == 12 ? 0 : hour
            }
        } else {
            guard (0...23).contains(hour) else { return nil }
            // In reminders and events, a bare "at 5" usually means 5 PM.
            if (1...7).contains(hour) { resolvedHour = hour + 12 }
        }
        return (resolvedHour, minute)
    }
}
