import Foundation
import SteveCore

/// Turns model output into text that sounds natural when read aloud: no
/// markdown, no bullets, no numbered lists, no code blocks, and no raw links.
public enum SpeechTextCleaner {
    /// Removes non-spoken markup and joins lines into clean sentences.
    public static func cleanForSpeech(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // Clean Arabic letter variants and diacritics from Persian replies so
        // the Persian system voice reads natural Persian.
        if LanguageDetector.containsPersianScript(text) {
            text = PersianText.normalize(text)
        }

        // Remove model tool-call blocks if any leaked through.
        text = text.replacingOccurrences(
            of: "<tool_call>[\\s\\S]*?</tool_call>",
            with: " ",
            options: .regularExpression
        )
        // Remove fenced code blocks.
        text = text.replacingOccurrences(
            of: "```[\\s\\S]*?```",
            with: " ",
            options: .regularExpression
        )
        // Markdown links: keep the visible label.
        text = text.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\([^)]*\\)",
            with: "$1",
            options: .regularExpression
        )
        // Raw URLs are not spoken.
        text = text.replacingOccurrences(
            of: "https?://\\S+|www\\.\\S+",
            with: " ",
            options: .regularExpression
        )

        var lines: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // Horizontal rules and table separators.
            if line.allSatisfy({ "-_*=|: ".contains($0) }) { continue }
            // Headings and blockquotes.
            line = line.replacingOccurrences(of: "^\\s{0,3}#{1,6}\\s*", with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: "^\\s*>+\\s*", with: "", options: .regularExpression)
            // Bullets and numbered list markers.
            line = line.replacingOccurrences(of: "^\\s*[-*+•●▪]\\s+", with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: "^\\s*\\d{1,2}\\s*[.)]\\s+", with: "", options: .regularExpression)
            // Table cells become comma-separated text.
            if line.contains("|") {
                line = line.split(separator: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
            }
            line = stripInlineMarkup(line)
            line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            lines.append(line)
        }
        guard !lines.isEmpty else { return "" }

        var result = ""
        for line in lines {
            if result.isEmpty {
                result = line
            } else if let last = result.last, ".!?؟…:;،".contains(last) {
                result += " " + line
            } else {
                result += ". " + line
            }
        }
        // Clean up duplicated sentence punctuation and spacing.
        result = result.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\s+([,.!?؟;:])", with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\.\\s*\\.", with: ".", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits text into sentence-sized chunks for incremental speech synthesis,
    /// so playback can start after the first sentence instead of waiting for the
    /// whole answer.
    public static func sentences(from text: String) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        var chunks: [String] = []
        var current = ""

        func flush() {
            let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { chunks.append(piece) }
            current = ""
        }

        let characters = Array(cleaned)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            current.append(character)
            let isBoundary: Bool
            switch character {
            case "\n":
                isBoundary = true
            case ".", "!", "?", "؟", "…":
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let nextIsSpaceOrEnd = next == nil || next?.isWhitespace == true || next == "\"" || next == "”" || next == "»"
                let prev = index > 0 ? characters[index - 1] : nil
                let prevIsDigit = prev?.isNumber == true
                let nextIsDigit = next?.isNumber == true
                let token = current
                    .split(whereSeparator: { $0.isWhitespace || ",;:".contains($0) })
                    .last
                    .map(String.init)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: ".!?؟…\"'“”‘’()[]"))
                    .lowercased() ?? ""
                let abbreviation = Self.abbreviations.contains(token)
                isBoundary = nextIsSpaceOrEnd && !prevIsDigit && !nextIsDigit && !abbreviation
            default:
                isBoundary = false
            }
            if isBoundary { flush() }
            index += 1
        }
        flush()

        // Split very long sentences at a natural comma so the first audio arrives sooner.
        var result: [String] = []
        for chunk in chunks {
            if chunk.count <= 180 {
                result.append(chunk)
            } else {
                result.append(contentsOf: splitLongChunk(chunk))
            }
        }
        return result.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e",
        "a.m", "p.m", "u.s", "u.k", "no", "fig", "approx",
    ]

    private static func splitLongChunk(_ chunk: String) -> [String] {
        var pieces: [String] = []
        var remaining = chunk
        while remaining.count > 180 {
            let window = remaining.prefix(180)
            let splitIndex = window.lastIndex(where: { ",;:".contains($0) || $0 == "،" })
                ?? window.lastIndex(of: " ")
            guard let splitIndex, splitIndex > remaining.startIndex else { break }
            let piece = String(remaining[..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { pieces.append(piece) }
            remaining = String(remaining[remaining.index(after: splitIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !remaining.isEmpty { pieces.append(remaining) }
        return pieces
    }

    private static func stripInlineMarkup(_ line: String) -> String {
        var result = line
        for marker in ["**", "__", "~~", "`", "*"] {
            result = result.replacingOccurrences(of: marker, with: "")
        }
        // Remove emoji and variation selectors, keeping normal letters and punctuation.
        let scalars = result.unicodeScalars.filter { scalar in
            let value = scalar.value
            if scalar.properties.isEmojiPresentation { return false }
            if value == 0xFE0F || value == 0x200D { return false }
            if (0x1F000...0x1FAFF).contains(value) { return false }
            if (0x2600...0x27BF).contains(value) { return false }
            return true
        }
        return String(String.UnicodeScalarView(scalars))
    }
}
