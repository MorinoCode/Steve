#if os(macOS)
import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SteveCore
import Vision

/// Checks and requests the two macOS permissions needed by Computer Use.
///
/// App Sandbox blocks reading other apps' accessibility trees, so Steve uses
/// ScreenCaptureKit + Vision OCR to see the screen and `CGEvent.post` to click
/// and type. `CGEvent.post` uses the sandbox-compatible PostEvent privilege,
/// which appears under Accessibility in System Settings.
public enum MacComputerUsePermissions {
    public static var hasScreenRecording: Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static var hasControlAccess: Bool {
        CGPreflightPostEventAccess()
    }

    /// Shows the system prompt for Screen Recording when needed.
    @discardableResult
    public static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Asks for permission to post mouse and keyboard events.
    @discardableResult
    public static func requestControlAccess() -> Bool {
        CGRequestPostEventAccess()
    }

    public static var screenRecordingSettingsURL: URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    public static var accessibilitySettingsURL: URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
}

/// A parsed keyboard shortcut such as `cmd+l`, `cmd+shift+g`, or `return`.
public struct MacKeyCombo: Sendable, Equatable {
    public var keyCode: CGKeyCode
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(keyCode: CGKeyCode, command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.keyCode = keyCode
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if command { flags.insert(.maskCommand) }
        if shift { flags.insert(.maskShift) }
        if option { flags.insert(.maskAlternate) }
        if control { flags.insert(.maskControl) }
        return flags
    }

    /// Parses a key name with optional `cmd`, `shift`, `opt`, and `ctrl` modifiers.
    /// Returns `nil` for unknown key names.
    public static func parse(_ input: String) -> MacKeyCombo? {
        let parts = input
            .lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !parts.isEmpty else { return nil }

        var command = false
        var shift = false
        var option = false
        var control = false
        var keyName: String?

        for part in parts where !part.isEmpty {
            switch part {
            case "cmd", "command", "⌘":
                command = true
            case "shift", "⇧":
                shift = true
            case "opt", "option", "alt", "⌥":
                option = true
            case "ctrl", "control", "⌃":
                control = true
            default:
                guard keyName == nil else { return nil }
                keyName = part
            }
        }

        guard let keyName, let keyCode = keyCode(for: keyName) else { return nil }
        return MacKeyCombo(keyCode: keyCode, command: command, shift: shift, option: option, control: control)
    }

    private static func keyCode(for key: String) -> CGKeyCode? {
        if let named = namedKeys[key] {
            return named
        }
        if let letter = letterKeys[key] {
            return letter
        }
        if let digit = digitKeys[key] {
            return digit
        }
        return symbolKeys[key]
    }

    private static let namedKeys: [String: CGKeyCode] = [
        "return": 36,
        "enter": 36,
        "tab": 48,
        "space": 49,
        "delete": 51,
        "backspace": 51,
        "forwarddelete": 117,
        "escape": 53,
        "esc": 53,
        "up": 126,
        "arrowup": 126,
        "down": 125,
        "arrowdown": 125,
        "left": 123,
        "arrowleft": 123,
        "right": 124,
        "arrowright": 124,
        "home": 115,
        "end": 119,
        "pageup": 116,
        "pagedown": 121,
        "f1": 122,
        "f2": 120,
        "f3": 99,
        "f4": 118,
        "f5": 96,
        "f6": 97,
        "f7": 98,
        "f8": 100,
        "f9": 101,
        "f10": 109,
        "f11": 103,
        "f12": 111,
    ]

    private static let letterKeys: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7,
        "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
        "j": 38, "k": 40, "n": 45, "m": 46,
    ]

    private static let digitKeys: [String: CGKeyCode] = [
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "9": 25, "7": 26, "8": 28, "0": 29,
    ]

    private static let symbolKeys: [String: CGKeyCode] = [
        "=": 24, "-": 27, "]": 30, "[": 33, "'": 39, ";": 41, "\\": 42,
        ",": 43, "/": 44, ".": 47, "`": 50,
    ]
}

/// One text line found on the main display by Vision OCR.
public struct ScreenTextLine: Sendable, Equatable {
    /// Center point in main-display points, with origin at the top-left.
    public var centerX: Int
    public var centerY: Int
    public var text: String

    public init(centerX: Int, centerY: Int, text: String) {
        self.centerX = centerX
        self.centerY = centerY
        self.text = text
    }
}

/// macOS computer-use tool: reads visible text on the main screen with OCR and
/// sends clicks, typing, key presses, and scrolling with the user's permission.
/// Changing actions need approval through `ToolApprovalPolicy` unless a
/// time-limited `ComputerUseSession` is active. Every action is recorded in a
/// local audit journal, and screen reads cache the front app and OCR lines for
/// clearer approval prompts and structured summaries.
public struct MacComputerUseTool: SteveTool {
    public let id = "computer_use"
    public let name = "computer_use"
    public let description = "On this Mac, see the screen as OCR text and control the Mac when the user allows it. Actions: check_permissions, read_screen (returns visible text lines with clickable center x/y in main-display points; optional query puts matching lines first), describe_screen (structured summary of the last screen read: front app, size, top OCR lines, optional query filter), annotate_screen (returns a numbered list of clickable elements and saves an annotated PNG), history (recent actions from the local audit log), click, double_click, drag (from_x, from_y, to_x, to_y), type, key (for example cmd+l or return), scroll (positive up, negative down), wait. Call read_screen first and after actions to verify. Click and double_click report the nearest visible text line when known. Needs Screen Recording and Accessibility (control) permission. Do not enter passwords, payment details, or send messages without clear confirmation."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The computer-use action to run.",
                    enumValues: [
                        "check_permissions", "read_screen", "screen_context", "describe_screen", "history",
                        "click", "double_click", "drag", "type", "key", "scroll", "wait",
                        "annotate_screen", "stream_screen", "start_agent_session",
                        "stop_agent_session", "agent_step", "capture_media"
                    ]
                ),
                "display_id": .number("Optional CGDirectDisplayID to target a specific screen (defaults to main display)."),
                "x": .number("X coordinate in display points for click, double_click, drag, or scroll."),
                "y": .number("Y coordinate in display points for click, double_click, drag, or scroll."),
                "from_x": .number("Starting X coordinate for drag."),
                "from_y": .number("Starting Y coordinate for drag."),
                "to_x": .number("Ending X coordinate for drag."),
                "to_y": .number("Ending Y coordinate for drag."),
                "text": .string("Text to type for the type action."),
                "frames": .integer("Number of frames to capture for stream_screen (1 to 10, default 3)."),
                "interval": .number("Seconds between frames for stream_screen (0.1 to 2, default 0.5)."),
                "duration": .number("Session duration in seconds for start_agent_session (1 to 3600, default 300)."),
                "agent_action": .string("Action to run inside an active agent session (click, type, key, scroll, wait, read_screen, describe_screen)."),
                "key": .string("Key or shortcut for the key action, such as return, tab, cmd+l, or cmd+shift+g."),
                "amount": .number("Scroll amount in pixels for scroll. Positive scrolls up, negative scrolls down. Default 400."),
                "seconds": .number("Wait time in seconds for wait (0.1 to 5). Default 0.5."),
                "query": .string("Optional text filter for read_screen or describe_screen. Matching OCR lines are returned first."),
                "limit": .integer("For history: number of recent actions to return (1 to 50). Default 10."),
            ],
            required: ["action"]
        )
    }

    private let journal: ComputerUseJournal

    public init(journal: ComputerUseJournal = .shared) {
        self.journal = journal
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        let output: ToolOutput
        switch action {
        case "check_permissions":
            output = permissionStatus()
        case "read_screen":
            output = await readScreen(query: arguments.optionalString("query"))
        case "screen_context":
            output = await screenContext(query: arguments.optionalString("query"))
        case "describe_screen":
            output = await describeScreen(query: arguments.optionalString("query"))
        case "history":
            output = history(arguments)
        case "click":
            output = await click(arguments: arguments, count: 1)
        case "double_click":
            output = await click(arguments: arguments, count: 2)
        case "drag":
            output = await drag(arguments: arguments)
        case "type":
            output = await type(arguments: arguments)
        case "key":
            output = await pressKey(arguments: arguments)
        case "scroll":
            output = await scroll(arguments: arguments)
        case "wait":
            output = await wait(arguments: arguments)
        case "annotate_screen":
            output = await annotateScreen(query: arguments.optionalString("query"), displayId: arguments.optionalInt("display_id"))
        case "stream_screen":
            output = await streamScreen(arguments: arguments)
        case "start_agent_session":
            output = startAgentSession(arguments: arguments)
        case "stop_agent_session":
            output = stopAgentSession()
        case "agent_step":
            output = await agentStep(arguments: arguments)
        case "capture_media":
            output = await captureMedia(arguments: arguments)
        default:
            output = .failure("Unknown computer_use action '\(action)'. Use check_permissions, read_screen, describe_screen, history, click, double_click, type, key, scroll, or wait.")
        }
        record(action: action, arguments: arguments, output: output)
        return output
    }

    // MARK: - Audit log

    private func record(action: String, arguments: [String: SendableValue], output: ToolOutput) {
        journal.record(
            action: action,
            summary: auditSummary(action: action, arguments: arguments, output: output),
            succeeded: !output.isError
        )
    }

    private func auditSummary(
        action: String,
        arguments: [String: SendableValue],
        output: ToolOutput
    ) -> String {
        if output.isError {
            return "Failed: " + String(output.content.prefix(180))
        }
        switch action {
        case "check_permissions":
            return "Checked Screen Recording and Accessibility permissions"
        case "read_screen":
            if let snapshot = journal.lastScreenSnapshot() {
                let app = snapshot.frontmostApp ?? "Unknown"
                return "Read screen in \(app): \(snapshot.lines.count) text lines"
            }
            return "Read screen: \(output.metadata["lines"] ?? "0") text lines"
        case "describe_screen":
            let app = output.metadata["front_app"] ?? "Unknown"
            let lines = output.metadata["lines"] ?? "0"
            return "Described screen in \(app): \(lines) text lines"
        case "history":
            return "Read \(output.metadata["count"] ?? "0") recent actions"
        case "click", "double_click":
            let x = arguments.optionalDouble("x").map { Int($0.rounded()) } ?? 0
            let y = arguments.optionalDouble("y").map { Int($0.rounded()) } ?? 0
            let verb = action == "double_click" ? "Double-clicked" : "Clicked"
            if let target = output.metadata["target_text"] {
                return "\(verb) (\(x), \(y)) near '\(String(target.prefix(80)))'"
            }
            return "\(verb) at (\(x), \(y))"
        case "type":
            let count = arguments.optionalString("text")?.count ?? 0
            return "Typed \(count) characters"
        case "key":
            return "Pressed \(arguments.optionalString("key") ?? "(missing)")"
        case "scroll":
            let amount = Int(arguments.optionalDouble("amount") ?? 400)
            return "Scrolled \(amount) pixels"
        case "wait":
            let seconds = min(max(arguments.optionalDouble("seconds") ?? 0.5, 0.1), 5.0)
            return "Waited \(String(format: "%.1f", seconds)) seconds"
        default:
            return String(output.content.prefix(180))
        }
    }

    private func history(_ arguments: [String: SendableValue]) -> ToolOutput {
        let requested = arguments.optionalInt("limit") ?? Int(arguments.optionalDouble("limit") ?? 10)
        let limit = min(max(requested, 1), 50)
        let records = journal.recentRecords(limit: limit)
        guard !records.isEmpty else {
            return .success("No Mac computer-use actions have run yet.", metadata: ["count": "0", "actions": ""])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withTime, .withColonSeparatorInTime, .withTimeZone]
        var lines: [String] = ["Recent computer-use actions (newest first):"]
        for (index, entry) in records.enumerated() {
            let status = entry.succeeded ? "ok" : "failed"
            lines.append("\(index + 1). [\(formatter.string(from: entry.timestamp))] \(entry.action) — \(entry.summary) (\(status))")
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: [
                "count": String(records.count),
                "actions": records.map(\.action).joined(separator: ","),
            ]
        )
    }

    // MARK: - Permissions

    private func permissionStatus() -> ToolOutput {
        let screen = MacComputerUsePermissions.hasScreenRecording
        let control = MacComputerUsePermissions.hasControlAccess
        let message = """
        Screen Recording: \(screen ? "allowed" : "not allowed")
        Accessibility (mouse and keyboard control): \(control ? "allowed" : "not allowed")
        \(screen && control ? "Computer Use is ready." : "Ask the user to allow missing permissions in System Settings → Privacy & Security, then try again. Steve also has shortcut buttons in Settings → Computer Use (Mac).")
        """
        return .success(
            message,
            metadata: [
                "screen_recording": screen ? "true" : "false",
                "control_access": control ? "true" : "false",
            ]
        )
    }

    private func ensureControlAccess() -> ToolOutput? {
        guard MacComputerUsePermissions.hasControlAccess else {
            _ = MacComputerUsePermissions.requestControlAccess()
            return .failure("Accessibility control permission is off. Open System Settings → Privacy & Security → Accessibility and turn on Steve (or use Steve → Settings → Computer Use → Request Control Permission), then try again.")
        }
        return nil
    }

    // MARK: - Screen reading

    private func readScreen(query: String? = nil, displayId: Int? = nil) async -> ToolOutput {
        guard MacComputerUsePermissions.hasScreenRecording else {
            _ = MacComputerUsePermissions.requestScreenRecording()
            return .failure("Screen Recording permission is off. Open System Settings → Privacy & Security → Screen Recording and turn on Steve (or use Steve → Settings → Computer Use → Request Screen Recording Permission), then try again.")
        }

        let targetDisplayID = displayId.map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
        let screenBounds = CGDisplayBounds(targetDisplayID)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays.first else {
                return .failure("No display is available to capture.")
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            let maxWidth = 1600.0
            let scale = min(1.0, maxWidth / Double(max(display.width, 1)))
            configuration.width = max(1, Int(Double(display.width) * scale))
            configuration.height = max(1, Int(Double(display.height) * scale))
            configuration.showsCursor = false

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let lines = try Self.recognizeText(in: image, screenSize: screenBounds.size)
            let frontApp = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            }
            let width = Int(screenBounds.width.rounded())
            let height = Int(screenBounds.height.rounded())
            journal.updateScreen(
                frontmostApp: frontApp,
                width: width,
                height: height,
                lines: lines.map {
                    ComputerUseScreenLine(centerX: $0.centerX, centerY: $0.centerY, text: $0.text)
                }
            )
            let cleanQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let matchingCount = cleanQuery.isEmpty ? 0 : lines.filter { Self.lineMatches($0, query: cleanQuery) }.count
            var metadata = [
                "front_app": frontApp,
                "screen_width": String(width),
                "screen_height": String(height),
                "total_lines": String(lines.count),
                "matches": String(matchingCount),
            ]
            if !cleanQuery.isEmpty { metadata["query"] = cleanQuery }

            guard !lines.isEmpty else {
                var message = "No readable text was found on the main screen. Front app: \(frontApp). Screen size: \(width)x\(height) points."
                if !cleanQuery.isEmpty {
                    message += " No visible lines matched '\(cleanQuery)'."
                }
                metadata["lines"] = "0"
                return .success(message, metadata: metadata)
            }

            let ordered = Self.orderedLines(lines, query: cleanQuery)
            var header = "Front app: \(frontApp). Main screen: \(width)x\(height) points. "
            if cleanQuery.isEmpty {
                header += "Text lines (use the x, y center to click):\n"
            } else if matchingCount > 0 {
                header += "Found \(matchingCount) \(matchingCount == 1 ? "line" : "lines") matching '\(cleanQuery)' (shown first). Text lines (use the x, y center to click):\n"
            } else {
                header += "No visible lines matched '\(cleanQuery)'. Showing all text lines (use the x, y center to click):\n"
            }

            var output = header
            var included = 0
            for line in ordered {
                let row = "[x=\(line.centerX), y=\(line.centerY)] \(line.text)\n"
                if output.count + row.count > 6000 || included >= 80 { break }
                output += row
                included += 1
            }
            if included < ordered.count {
                output += "(\(ordered.count - included) more lines were omitted.)"
            }
            metadata["lines"] = String(included)
            return .success(output, metadata: metadata)
        } catch {
            return .failure("Screen capture failed: \(error.localizedDescription). Make sure Screen Recording permission is allowed for Steve and try again.")
        }
    }

    /// Reads the screen and returns front app + OCR text formatted as context
    /// for the model to answer questions about what's currently visible.
    private func screenContext(query: String? = nil) async -> ToolOutput {
        guard MacComputerUsePermissions.hasScreenRecording else {
            _ = MacComputerUsePermissions.requestScreenRecording()
            return .failure("Screen Recording permission is required to read the screen. Enable it in System Settings → Privacy & Security → Screen Recording.")
        }

        let targetDisplayID = CGMainDisplayID()
        let screenBounds = CGDisplayBounds(targetDisplayID)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == targetDisplayID }) ?? content.displays.first else {
                return .failure("No display is available to capture.")
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            let maxWidth = 1600.0
            let scale = min(1.0, maxWidth / Double(max(display.width, 1)))
            configuration.width = max(1, Int(Double(display.width) * scale))
            configuration.height = max(1, Int(Double(display.height) * scale))
            configuration.showsCursor = false

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let lines = try Self.recognizeText(in: image, screenSize: screenBounds.size)
            let frontApp = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            }
            let width = Int(screenBounds.width.rounded())
            let height = Int(screenBounds.height.rounded())

            let cleanQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let matchingLines: [ScreenTextLine]
            if cleanQuery.isEmpty {
                matchingLines = lines
            } else {
                matchingLines = lines.filter { Self.lineMatches($0, query: cleanQuery) }
            }

            guard !matchingLines.isEmpty else {
                return .success(
                    "No readable text was found on the screen. Front app: \(frontApp).",
                    metadata: ["front_app": frontApp, "screen_width": String(width), "screen_height": String(height), "lines": "0"]
                )
            }

            var context = "Screen context — front app: \(frontApp). Screen: \(width)x\(height) points.\n"
            context += "Visible text:\n"
            var included = 0
            for line in matchingLines {
                let row = "[x=\(line.centerX), y=\(line.centerY)] \(line.text)\n"
                if context.count + row.count > 6000 || included >= 60 { break }
                context += row
                included += 1
            }
            if included < matchingLines.count {
                context += "(\(matchingLines.count - included) more lines omitted.)\n"
            }
            context += "\nUse this visible text to answer the user's question about what's on screen."

            return .success(
                context,
                metadata: [
                    "front_app": frontApp,
                    "screen_width": String(width),
                    "screen_height": String(height),
                    "lines": String(included)
                ]
            )
        } catch {
            return .failure("Screen capture failed: \(error.localizedDescription).")
        }
    }

    /// Structured summary of the last screen read. If no snapshot exists yet,
    /// it runs one screen read first so the result still reflects the screen.
    private func describeScreen(query: String? = nil) async -> ToolOutput {
        if journal.lastScreenSnapshot() == nil {
            let read = await readScreen(query: nil)
            if read.isError { return read }
        }
        guard let snapshot = journal.lastScreenSnapshot() else {
            return .failure("No screen snapshot is available yet. Run read_screen first.")
        }
        let cleanQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lines = snapshot.lines
        let matching: [ComputerUseScreenLine]
        let ordered: [ComputerUseScreenLine]
        if cleanQuery.isEmpty {
            matching = []
            ordered = lines
        } else {
            let needle = ComputerUseJournal.normalize(cleanQuery)
            matching = lines.filter { ComputerUseJournal.normalize($0.text).contains(needle) }
            ordered = matching + lines.filter { !ComputerUseJournal.normalize($0.text).contains(needle) }
        }
        let app = snapshot.frontmostApp ?? "Unknown"
        var parts: [String] = [
            "Screen summary",
            "Front app: \(app)",
            "Screen size: \(snapshot.width)x\(snapshot.height) points",
            "OCR lines: \(lines.count)",
        ]
        if !cleanQuery.isEmpty {
            parts.append(matching.isEmpty
                ? "No visible lines matched '\(cleanQuery)'."
                : "\(matching.count) \(matching.count == 1 ? "line matches" : "lines match") '\(cleanQuery)'.")
        }
        var shown = 0
        if lines.isEmpty {
            parts.append("No readable text lines were found in the last screen read.")
        } else {
            parts.append(cleanQuery.isEmpty
                ? "Top OCR lines:"
                : (matching.isEmpty ? "All visible OCR lines:" : "Matching lines first, then other visible lines:"))
            for line in ordered {
                if shown >= 20 { break }
                parts.append("- [x=\(line.centerX), y=\(line.centerY)] \(line.text)")
                shown += 1
            }
            if ordered.count > shown {
                parts.append("(\(ordered.count - shown) more lines are not shown.)")
            }
        }
        var metadata = [
            "front_app": app,
            "screen_width": String(snapshot.width),
            "screen_height": String(snapshot.height),
            "lines": String(shown),
            "total_lines": String(lines.count),
            "matches": String(matching.count),
        ]
        if !cleanQuery.isEmpty { metadata["query"] = cleanQuery }
        return .success(parts.joined(separator: "\n"), metadata: metadata)
    }

    private static func lineMatches(_ line: ScreenTextLine, query: String) -> Bool {
        let needle = ComputerUseJournal.normalize(query)
        guard !needle.isEmpty else { return false }
        return ComputerUseJournal.normalize(line.text).contains(needle)
    }

    /// Returns matching lines first, keeping the original reading order inside
    /// each group. With an empty query the original order is unchanged.
    static func orderedLines(_ lines: [ScreenTextLine], query: String) -> [ScreenTextLine] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return lines }
        let matches = lines.filter { lineMatches($0, query: clean) }
        let others = lines.filter { !lineMatches($0, query: clean) }
        return matches + others
    }

    private static func recognizeText(in image: CGImage, screenSize: CGSize) throws -> [ScreenTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if #available(macOS 13.0, *) {
            request.automaticallyDetectsLanguage = true
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let observations = request.results ?? []
        var lines: [ScreenTextLine] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let box = observation.boundingBox
            let centerX = Int((box.midX * screenSize.width).rounded())
            let centerY = Int(((1.0 - box.midY) * screenSize.height).rounded())
            lines.append(ScreenTextLine(centerX: centerX, centerY: centerY, text: text))
        }
        return lines.sorted { lhs, rhs in
            if abs(lhs.centerY - rhs.centerY) > 12 { return lhs.centerY < rhs.centerY }
            return lhs.centerX < rhs.centerX
        }
    }

    // MARK: - Actions

    private func click(arguments: [String: SendableValue], count: Int) async -> ToolOutput {
        if let failure = ensureControlAccess() { return failure }
        guard let x = arguments.optionalDouble("x"), let y = arguments.optionalDouble("y") else {
            return .failure("click needs numeric x and y coordinates in display points. Call read_screen first to find the target.")
        }
        let targetDisplayID = arguments.optionalInt("display_id").map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(targetDisplayID)
        guard x >= 0, y >= 0, x <= bounds.width, y <= bounds.height else {
            return .failure("The point (\(Int(x)), \(Int(y))) is outside display \(targetDisplayID.rawValue) (\(Int(bounds.width))x\(Int(bounds.height))). Use read_screen to get valid coordinates.")
        }

        let targetLine = journal.nearestLine(toX: Int(x.rounded()), y: Int(y.rounded()), maxDistance: 160)
        let point = CGPoint(x: x, y: y)
        let source = CGEventSource(stateID: .hidSystemState)
        for clickNumber in 1...count {
            guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
                return .failure("Could not create mouse events.")
            }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            down.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(40))
            up.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(70))
        }
        let label = count == 2 ? "Double-clicked" : "Clicked"
        var metadata = ["x": String(Int(x)), "y": String(Int(y))]
        var message = "\(label) at (\(Int(x)), \(Int(y)))."
        if let targetLine {
            let text = targetLine.text.count > 120 ? String(targetLine.text.prefix(120)) + "…" : targetLine.text
            message += " Nearest visible text: \"\(text)\" at x=\(targetLine.centerX), y=\(targetLine.centerY)."
            metadata["target_text"] = text
            metadata["target_x"] = String(targetLine.centerX)
            metadata["target_y"] = String(targetLine.centerY)
        }
        message += " Call read_screen to check the result."
        return .success(message, metadata: metadata)
    }

    private func type(arguments: [String: SendableValue]) async -> ToolOutput {
        if let failure = ensureControlAccess() { return failure }
        guard let text = arguments["text"]?.stringValue, !text.isEmpty else {
            return .failure("type needs non-empty text.")
        }
        guard text.count <= 4000 else {
            return .failure("The text is too long to type at once. Keep it under 4000 characters.")
        }

        let source = CGEventSource(stateID: .hidSystemState)
        let lines = text.components(separatedBy: "\n")
        for (lineIndex, line) in lines.enumerated() {
            if lineIndex > 0 {
                guard postKey(keyCode: 36, flags: [], source: source) else {
                    return .failure("Could not create keyboard events.")
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
            let units = Array(line.utf16)
            var offset = 0
            while offset < units.count {
                let end = min(offset + 20, units.count)
                let chunk = Array(units[offset..<end])
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                    return .failure("Could not create keyboard events.")
                }
                chunk.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
                    }
                }
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                offset = end
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        return .success("Typed \(text.count) characters into the focused field. Call read_screen to verify.", metadata: ["characters": String(text.count)])
    }

    private func pressKey(arguments: [String: SendableValue]) async -> ToolOutput {
        if let failure = ensureControlAccess() { return failure }
        guard let rawKey = arguments.optionalString("key") else {
            return .failure("key needs a key name such as return, tab, cmd+l, or cmd+shift+g.")
        }
        guard let combo = MacKeyCombo.parse(rawKey) else {
            return .failure("Unknown key '\(rawKey)'. Use names like return, tab, escape, up, down, space, cmd+l, cmd+shift+g, or a single letter.")
        }
        let source = CGEventSource(stateID: .hidSystemState)
        guard postKey(keyCode: combo.keyCode, flags: combo.eventFlags, source: source) else {
            return .failure("Could not create keyboard events.")
        }
        try? await Task.sleep(for: .milliseconds(80))
        return .success("Pressed \(rawKey). Call read_screen to check the result.", metadata: ["key": rawKey])
    }

    private func postKey(keyCode: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) -> Bool {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func scroll(arguments: [String: SendableValue]) async -> ToolOutput {
        if let failure = ensureControlAccess() { return failure }
        let amount = arguments.optionalDouble("amount") ?? 400
        guard amount != 0 else { return .success("Scroll amount was zero; nothing moved.") }
        let clamped = Int32(max(-10000, min(10000, amount)))
        let source = CGEventSource(stateID: .hidSystemState)

        if let x = arguments.optionalDouble("x"), let y = arguments.optionalDouble("y") {
            let targetDisplayID = arguments.optionalInt("display_id").map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
            let bounds = CGDisplayBounds(targetDisplayID)
            guard x >= 0, y >= 0, x <= bounds.width, y <= bounds.height else {
                return .failure("The scroll point (\(Int(x)), \(Int(y))) is outside display \(targetDisplayID.rawValue).")
            }
            if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left) {
                move.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(40))
            }
        }

        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: clamped, wheel2: 0, wheel3: 0) else {
            return .failure("Could not create a scroll event.")
        }
        event.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(80))
        return .success("Scrolled \(clamped) pixels. Call read_screen to check the result.", metadata: ["amount": String(clamped)])
    }

    // MARK: - Drag

    private func drag(arguments: [String: SendableValue]) async -> ToolOutput {
        if let failure = ensureControlAccess() { return failure }
        guard let fromX = arguments.optionalDouble("from_x"),
              let fromY = arguments.optionalDouble("from_y"),
              let toX = arguments.optionalDouble("to_x"),
              let toY = arguments.optionalDouble("to_y") else {
            return .failure("drag needs from_x, from_y, to_x, and to_y coordinates in main-display points.")
        }
        let targetDisplayID = arguments.optionalInt("display_id").map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(targetDisplayID)
        guard fromX >= 0, fromY >= 0, fromX <= bounds.width, fromY <= bounds.height,
              toX >= 0, toY >= 0, toX <= bounds.width, toY <= bounds.height else {
            return .failure("Drag coordinates are outside display \(targetDisplayID.rawValue) (\(Int(bounds.width))x\(Int(bounds.height))).")
        }

        let source = CGEventSource(stateID: .hidSystemState)
        let fromPoint = CGPoint(x: fromX, y: fromY)
        let toPoint = CGPoint(x: toX, y: toY)

        guard let moveDown = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: fromPoint, mouseButton: .left),
              let moveUp = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: toPoint, mouseButton: .left),
              let moveTo = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: toPoint, mouseButton: .left) else {
            return .failure("Could not create drag events.")
        }

        // Move to start position
        moveDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(40))

        // Drag: post intermediate mouse-dragged events along the path
        let steps = 10
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            let interpX = fromX + (toX - fromX) * t
            let interpY = fromY + (toY - fromY) * t
            guard let dragEvt = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: CGPoint(x: interpX, y: interpY), mouseButton: .left) else {
                break
            }
            dragEvt.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(25))
        }

        // Release at destination
        moveUp.post(tap: .cghidEventTap)
        moveTo.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(70))

        let targetLine = journal.nearestLine(toX: Int(toX.rounded()), y: Int(toY.rounded()), maxDistance: 160)
        var metadata = ["from_x": String(Int(fromX)), "from_y": String(Int(fromY)), "to_x": String(Int(toX)), "to_y": String(Int(toY))]
        var message = "Dragged from (\(Int(fromX)), \(Int(fromY))) to (\(Int(toX)), \(Int(toY)))."
        if let targetLine {
            let text = targetLine.text.count > 120 ? String(targetLine.text.prefix(120)) + "…" : targetLine.text
            message += " Nearest visible text at destination: \"\(text)\" at x=\(targetLine.centerX), y=\(targetLine.centerY)."
            metadata["target_text"] = text
            metadata["target_x"] = String(targetLine.centerX)
            metadata["target_y"] = String(targetLine.centerY)
        }
        message += " Call read_screen to check the result."
        return .success(message, metadata: metadata)
    }

    // MARK: - Wait

    private func wait(arguments: [String: SendableValue]) async -> ToolOutput {
        let requested = arguments.optionalDouble("seconds") ?? 0.5
        let seconds = min(max(requested, 0.1), 5.0)
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        return .success("Waited \(String(format: "%.1f", seconds)) seconds.")
    }

    // MARK: - Annotate screen

    /// Captures the main screen, runs OCR, and returns a numbered list of
    /// clickable-looking text elements (buttons, menu items, links). Each
    * element gets a bubble number the model can reference. An annotated PNG
    /// is also written to the temporary directory so a vision-capable model
    /// can see the markings.
    private func annotateScreen(query: String? = nil, displayId: Int? = nil) async -> ToolOutput {
        guard MacComputerUsePermissions.hasScreenRecording else {
            _ = MacComputerUsePermissions.requestScreenRecording()
            return .failure("Screen Recording permission is off. Enable it in System Settings → Privacy & Security → Screen Recording, then try again.")
        }

        let targetDisplayID = displayId.map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
        let screenBounds = CGDisplayBounds(targetDisplayID)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays.first else {
                return .failure("No display is available to capture.")
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            let maxWidth = 1600.0
            let scale = min(1.0, maxWidth / Double(max(display.width, 1)))
            configuration.width = max(1, Int(Double(display.width) * scale))
            configuration.height = max(1, Int(Double(display.height) * scale))
            configuration.showsCursor = false

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let lines = try Self.recognizeText(in: image, screenSize: screenBounds.size)

            // Heuristic: elements that look clickable — short lines, title case,
            // or containing button-like words.
            let buttonWords = ["settings", "settings", "تنظیمات", "close", "بستن", "save", "ذخیره", "cancel", "لغو", "ok", "ب.accept", "submit", "ارسال", "search", "جستجو", "menu", "منو", "back", "بازگشت", "next", "بعدی", "previous", "قبلی", "continue", "ادامه", "apply", "اجراء", "delete", "حذف", "edit", "ویرایش", "add", "افزودن", "remove", "حذف", "buy", "خرید", "install", "نصب", "uninstall", "حذف програма", "run", "اجرا", "stop", "توقف", "pause", "توقف موقت", "resume", "ادامه", "submit", "ثبت", "login", "ورود", "logout", "خروج", "sign", "ثبت", "register", "ثبت نام", "password", "رمز", "username", "نام کاربری", "email", "ایمیل", "phone", "تلفن", "address", "آدرس", "search", "جست و جو", "filter", "فیلتر", "sort", "مرتب‌سازی", "view", "نمایش", "show", "نمایش", "hide", "مخفی", "open", "باز کردن", "new", "جدید", "create", "ایجاد", "duplicate", "کپی", "copy", "کپی", "paste", "چسباندن", "cut", "برش", "undo", "بازگشت", "redo", "باز انجام", "select", "انتخاب", "all", "همه", "none", "هیچ", "ok", "باست"]
            let cleanQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            var annotated: [(Int, ScreenTextLine)] = []
            var bubble = 1
            for line in lines {
                let lower = line.text.lowercased()
                let looksClickable = line.text.count <= 60 &&
                    (buttonWords.contains { lower.contains($0) } ||
                     lower.first?.isUppercase == true ||
                     lower.contains("http"))
                if cleanQuery.isEmpty || Self.lineMatches(line, query: cleanQuery) {
                    if looksClickable || cleanQuery.isEmpty {
                        annotated.append((bubble, line))
                        bubble += 1
                    }
                }
            }

            // Build numbered list text
            var output = "Screen annotated with \(annotated.count) clickable element" + (annotated.count == 1 ? "" : "s") + ".\n\n"
            for (num, line) in annotated.prefix(50) {
                output += "\(num). [x=\(line.centerX), y=\(line.centerY)] \(line.text)\n"
            }
            if annotated.count > 50 {
                output += "(\(annotated.count - 50) more elements omitted.)\n"
            }
            output += "\nUse click with the x, y of the element, or reference the bubble number if your model supports vision on the annotated image."

            // Save annotated PNG to temp dir
            var imagePath: String?
            if let annotatedImage = Self.drawBubbles(on: image, elements: annotated, screenSize: screenBounds.size) {
                let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("SteveComputerUse", isDirectory: true)
                try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                let url = tempDir.appendingPathComponent("annotated-\(UUID().uuidString).png")
                if let data = annotatedImage.pngRep {
                    try? data.write(to: url)
                    imagePath = url.path
                }
            }
            if let path = imagePath {
                output += "\nAnnotated image saved at: \(path)"
            }

            var metadata = [
                "annotated_count": String(annotated.count),
                "screen_width": String(Int(screenBounds.width.rounded())),
                "screen_height": String(Int(screenBounds.height.rounded())),
            ]
            if let path = imagePath { metadata["annotated_image_path"] = path }
            return .success(output, metadata: metadata)
        } catch {
            return .failure("Screen capture failed: \(error.localizedDescription).")
        }
    }
}

// MARK: - Annotation drawing

extension CGImage {
    var pngRep: Data? {
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable, kUTTypePNG, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, self, [:])
        CGImageDestinationFinalize(dest)
        return mutable as Data
    }
}

private extension MacComputerUseTool {
    static func drawBubbles(on image: CGImage, elements: [(Int, ScreenTextLine)], screenSize: CGSize) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let scaleX = width / screenSize.width
        let scaleY = height / screenSize.height

        context.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.9))
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(3)

        for (bubble, line) in elements.prefix(30) {
            let cx = line.centerX * scaleX
            let cy = (1.0 - Double(line.centerY) / screenSize.height) * height // flip Y for CoreGraphics
            let radius: CGFloat = 22
            let bubbleRect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
            context.addEllipse(in: bubbleRect)
            context.drawPath(using: .fillStroke)

            // Draw bubble number
            let number = "\(bubble)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 14),
                .foregroundColor: NSColor.white
            ]
            let numSize = number.size(withAttributes: attrs)
            let numRect = CGRect(x: cx - numSize.width / 2, y: cy - numSize.height / 2, width: numSize.width, height: numSize.height)
            number.draw(in: numRect, withAttributes: attrs)
        }

        return context.makeImage()
    }

    // MARK: - Live screen stream

    /// Captures `frames` screenshots at `interval` seconds apart and returns
    /// each frame as base64 PNG plus OCR text. Gives the model a near-live
    /// view of the screen for sequential decision making.
    private func streamScreen(arguments: [String: SendableValue]) async -> ToolOutput {
        guard MacComputerUsePermissions.hasScreenRecording else {
            _ = MacComputerUsePermissions.requestScreenRecording()
            return .failure("Screen Recording permission is off. Enable it in System Settings → Privacy & Security → Screen Recording, then try again.")
        }

        let frameCount = min(max(arguments.optionalInt("frames") ?? 3, 1), 10)
        let frameInterval = min(max(arguments.optionalDouble("interval") ?? 0.5, 0.1), 2.0)
        let targetDisplayID = arguments.optionalInt("display_id").map { CGDirectDisplayID($0) } ?? CGMainDisplayID()
        let screenBounds = CGDisplayBounds(targetDisplayID)

        var frames: [[String: Any]] = []
        for index in 0..<frameCount {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == targetDisplayID }) ?? content.displays.first else {
                    return .failure("No display is available to capture.")
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let configuration = SCStreamConfiguration()
                let maxWidth = 1200.0
                let scale = min(1.0, maxWidth / Double(max(display.width, 1)))
                configuration.width = max(1, Int(Double(display.width) * scale))
                configuration.height = max(1, Int(Double(display.height) * scale))
                configuration.showsCursor = false

                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let lines = try Self.recognizeText(in: image, screenSize: screenBounds.size)
                let frontApp = await MainActor.run {
                    NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
                }

                var pngData: Data?
                if let mutable = NSMutableData() as NSMutableData?,
                   let dest = CGImageDestinationCreateWithData(mutable, kUTTypePNG, 1, nil) {
                    CGImageDestinationAddImage(dest, image, [:] as [CFString: Any])
                    CGImageDestinationFinalize(dest)
                    pngData = mutable as Data
                }
                let base64 = pngData?.base64EncodedString() ?? ""

                frames.append([
                    "index": index,
                    "base64": base64,
                    "front_app": frontApp,
                    "width": Int(screenBounds.width.rounded()),
                    "height": Int(screenBounds.height.rounded()),
                    "lines": lines.map { ["x": $0.centerX, "y": $0.centerY, "text": $0.text] },
                    "line_count": lines.count
                ])

                if index < frameCount - 1 {
                    try? await Task.sleep(for: .milliseconds(Int(frameInterval * 1000)))
                }
            } catch {
                return .failure("Stream frame \(index) failed: \(error.localizedDescription)")
            }
        }

        let metadata = [
            "frame_count": String(frames.count),
            "interval_seconds": String(frameInterval),
            "display_id": String(targetDisplayID.rawValue)
        ]
        return .success(
            "Captured \(frames.count) screen frame\(frames.count == 1 ? "" : "s") at \(String(format: "%.1f", frameInterval))s intervals.",
            metadata: metadata.merging(["frames": frames]) { _, new in new }
        )
    }

    // MARK: - Persistent agent session

    private func startAgentSession(arguments: [String: SendableValue]) -> ToolOutput {
        let duration = min(max(arguments.optionalDouble("duration") ?? 300, 1), 3600)
        ComputerUseSession.shared.start(duration: duration)
        let remaining = Int(ComputerUseSession.shared.remainingSeconds().rounded())
        return .success(
            "Agent session started for \(remaining) seconds. While active, click/type/key/scroll/wait/read_screen/describe_screen run without per-step approval.",
            metadata: ["duration_seconds": String(remaining)]
        )
    }

    private func stopAgentSession() -> ToolOutput {
        ComputerUseSession.shared.stop()
        return .success("Agent session stopped.")
    }

    /// Runs one step inside an active agent session. Requires an active
    /// session; otherwise falls back to normal approval flow.
    private func agentStep(arguments: [String: SendableValue]) async -> ToolOutput {
        guard ComputerUseSession.shared.isActive() else {
            return .failure("No active agent session. Start one with start_agent_session first, or use the individual action directly.")
        }
        guard let rawAction = arguments.optionalString("agent_action") else {
            return .failure("agent_step needs agent_action (click, type, key, scroll, wait, read_screen, describe_screen).")
        }
        let stepArguments = arguments.filter { $0.key != "agent_action" }

        switch rawAction {
        case "click":
            return await click(arguments: stepArguments, count: 1)
        case "double_click":
            return await click(arguments: stepArguments, count: 2)
        case "drag":
            return await drag(arguments: stepArguments)
        case "type":
            return await type(arguments: stepArguments)
        case "key":
            return await pressKey(arguments: stepArguments)
        case "scroll":
            return await scroll(arguments: stepArguments)
        case "wait":
            return await wait(arguments: stepArguments)
        case "read_screen":
            return await readScreen(query: arguments.optionalString("query"), displayId: arguments.optionalInt("display_id"))
        case "describe_screen":
            return await describeScreen(query: arguments.optionalString("query"), displayId: arguments.optionalInt("display_id"))
        default:
            return .failure("Unknown agent action '\(rawAction)'. Use click, double_click, drag, type, key, scroll, wait, read_screen, or describe_screen.")
        }
    }

    // MARK: - Audio + video capture

    /// Captures screen + microphone audio for `duration` seconds and saves a
    /// movie file to the temporary directory. Requires Screen Recording and
    /// Microphone permissions.
    private func captureMedia(arguments: [String: SendableValue]) async -> ToolOutput {
        guard MacComputerUsePermissions.hasScreenRecording else {
            _ = MacComputerUsePermissions.requestScreenRecording()
            return .failure("Screen Recording permission is off. Enable it in System Settings → Privacy & Security → Screen Recording, then try again.")
        }

        let duration = min(max(arguments.optionalDouble("duration") ?? 10, 1), 300)
        let targetDisplayID = arguments.optionalInt("display_id").map { CGDirectDisplayID($0) } ?? CGMainDisplayID()

        do {
            let session = AVCaptureSession()
            session.sessionPreset = .high

            // Screen input
            if let screenInput = AVCaptureScreenInput(displayID: targetDisplayID),
               session.canAddInput(screenInput) {
                session.addInput(screenInput)
            } else {
                return .failure("Could not add screen capture input.")
            }

            // Audio input (optional)
            if let audioDevice = AVCaptureDevice.default(for: .audio),
               let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
               session.canAddInput(audioInput) {
                session.addInput(audioInput)
            }

            let output = AVCaptureMovieFileOutput()
            guard session.canAddOutput(output) else {
                return .failure("Could not add movie file output.")
            }
            session.addOutput(output)

            session.startRunning()

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("SteveComputerUse", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let outputURL = tempDir.appendingPathComponent("capture-\(UUID().uuidString).mov")

            let delegate = CaptureMediaDelegate()
            let finished = AsyncThrowingStream<Void, Error> { continuation in
                delegate.onFinish = { error in
                    if let error {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            output.startRecording(to: outputURL, recordingDelegate: delegate)

            try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))

            output.stopRecording()
            session.stopRunning()

            // Wait for the delegate to confirm the file was written
            for try await _ in finished { }

            return .success(
                "Captured \(String(format: "%.1f", duration)) seconds of screen + audio to \(outputURL.path).",
                metadata: ["path": outputURL.path, "duration_seconds": String(duration)]
            )
        } catch {
            return .failure("Media capture failed: \(error.localizedDescription).")
        }
    }
}

/// Delegate for AVCaptureMovieFileOutput recording completion.
private final class CaptureMediaDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    var onFinish: ((Error?) -> Void)?

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {}

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        onFinish?(error)
    }
}
#endif
