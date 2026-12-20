import Foundation
import SteveCore

/// Languages supported by the offline translator.
public enum TranslationLanguage: String, Equatable, Sendable {
    case english = "en"
    case persian = "fa"

    public var displayName: String {
        self == .english ? "English" : "Persian"
    }

    /// Parses names like "english", "persian", "farsi", "fa", or "انگلیسی".
    public static func parseTarget(_ raw: String) -> TranslationLanguage? {
        switch OfflineTranslator.normalize(raw) {
        case "english", "engilisi", "engelisi", "en", "انگلیسی":
            return .english
        case "persian", "farsi", "fa", "فارسی":
            return .persian
        default:
            return nil
        }
    }
}

public enum OfflineTranslationResult: Equatable, Sendable {
    case translated(text: String, source: TranslationLanguage)
    case sameLanguage
    case unknown
}

/// Deterministic on-device translation for common English and Persian words
/// and short phrases. Unknown text returns `.unknown` so Steve stays honest.
public enum OfflineTranslator {
    private static let englishToPersian: [String: String] = [
        // Greetings and polite phrases
        "hello": "سلام",
        "hi": "سلام",
        "goodbye": "خداحافظ",
        "bye": "خداحافظ",
        "good morning": "صبح بخیر",
        "good afternoon": "عصر بخیر",
        "good evening": "عصر بخیر",
        "good night": "شب بخیر",
        "how are you": "حال شما چطور است؟",
        "thank you": "متشکر",
        "thank you very much": "خیلی ممنون",
        "thanks": "ممنون",
        "please": "لطفاً",
        "sorry": "متاسفم",
        "i am sorry": "متاسفم",
        "excuse me": "ببخشید",
        "yes": "بله",
        "no": "نه",
        "maybe": "شاید",
        "ok": "باشه",
        "okay": "باشه",
        "welcome": "خوش آمدید",
        "what is your name": "اسم شما چیست؟",
        "nice to meet you": "از آشنایی با شما خوشبختم",
        "yes please": "بله لطفاً",
        "no thanks": "نه ممنون",
        "see you later": "بعداً می‌بینمت",
        "see you tomorrow": "فردا می‌بینمت",
        "take care": "مراقب خودت باش",
        "congratulations": "تبریک",
        "happy birthday": "تولدت مبارک",
        "good luck": "موفق باشی",
        "no problem": "مشکلی نیست",
        "of course": "البته",
        "sure": "حتماً",
        "really": "واقعاً",
        "no problem at all": "اصلاً مشکلی نیست",
        // Questions and travel
        "where is": "کجاست",
        "where is the bathroom": "دستشویی کجاست؟",
        "where is the toilet": "دستشویی کجاست؟",
        "where is the hotel": "هتل کجاست؟",
        "where is the airport": "فرودگاه کجاست؟",
        "where is the station": "ایستگاه کجاست؟",
        "where is the restaurant": "رستوران کجاست؟",
        "where is the hospital": "بیمارستان کجاست؟",
        "where is the pharmacy": "داروخانه کجاست؟",
        "how much is this": "این چقدر است؟",
        "how much does it cost": "چقدر هزینه دارد؟",
        "how much": "چقدر",
        "how many": "چند",
        "how": "چطور",
        "where": "کجا",
        "when": "چه وقت",
        "what": "چه",
        "who": "چه کسی",
        "why": "چرا",
        "can you help me": "می‌توانی به من کمک کنی؟",
        "help": "کمک",
        "help me": "به من کمک کن",
        "i need help": "به کمک نیاز دارم",
        "i don't understand": "متوجه نمی‌شوم",
        "i don't know": "نمی‌دانم",
        "i love you": "دوستت دارم",
        "i am hungry": "گرسنه‌ام",
        "i am thirsty": "تشنه‌ام",
        "i am tired": "خسته‌ام",
        "i am fine": "خوبم",
        "i am okay": "خوبم",
        "i am lost": "گم شده‌ام",
        "i need a doctor": "به دکتر نیاز دارم",
        "call the police": "به پلیس زنگ بزن",
        "call a doctor": "به دکتر زنگ بزن",
        "do you speak english": "انگلیسی صحبت می‌کنی؟",
        "speak english": "انگلیسی صحبت کن",
        "i speak persian": "فارسی صحبت می‌کنم",
        "please wait": "لطفاً صبر کن",
        "come here": "بیا اینجا",
        "let's go": "برویم",
        "hurry up": "عجله کن",
        "very good": "خیلی خوب",
        "very much": "خیلی زیاد",
        "a little": "کمی",
        "more": "بیشتر",
        "less": "کمتر",
        // Everyday words
        "water": "آب",
        "tea": "چای",
        "coffee": "قهوه",
        "bread": "نان",
        "food": "غذا",
        "breakfast": "صبحانه",
        "lunch": "ناهار",
        "dinner": "شام",
        "restaurant": "رستوران",
        "hotel": "هتل",
        "airport": "فرودگاه",
        "taxi": "تاکسی",
        "bus": "اتوبوس",
        "train": "قطار",
        "metro": "مترو",
        "subway": "مترو",
        "station": "ایستگاه",
        "hospital": "بیمارستان",
        "pharmacy": "داروخانه",
        "bank": "بانک",
        "money": "پول",
        "ticket": "بلیط",
        "passport": "پاسپورت",
        "phone": "تلفن",
        "friend": "دوست",
        "family": "خانواده",
        "mother": "مادر",
        "father": "پدر",
        "sister": "خواهر",
        "brother": "برادر",
        "home": "خانه",
        "house": "خانه",
        "school": "مدرسه",
        "work": "کار",
        "office": "دفتر",
        "city": "شهر",
        "country": "کشور",
        "today": "امروز",
        "tomorrow": "فردا",
        "yesterday": "دیروز",
        "now": "حالا",
        "later": "بعداً",
        "morning": "صبح",
        "afternoon": "بعدازظهر",
        "evening": "عصر",
        "night": "شب",
        "day": "روز",
        "week": "هفته",
        "month": "ماه",
        "year": "سال",
        "time": "زمان",
        "hour": "ساعت",
        "minute": "دقیقه",
        "second": "ثانیه",
        "one": "یک",
        "two": "دو",
        "three": "سه",
        "four": "چهار",
        "five": "پنج",
        "six": "شش",
        "seven": "هفت",
        "eight": "هشت",
        "nine": "نه",
        "ten": "ده",
        "red": "قرمز",
        "blue": "آبی",
        "green": "سبز",
        "black": "مشکی",
        "white": "سفید",
        "yellow": "زرد",
        "big": "بزرگ",
        "small": "کوچک",
        "good": "خوب",
        "bad": "بد",
        "beautiful": "زیبا",
        "happy": "خوشحال",
        "sad": "غمگین",
        "hot": "گرم",
        "cold": "سرد",
        "new": "جدید",
        "old": "قدیمی",
        "fast": "سریع",
        "slow": "آهسته",
        "open": "باز",
        "closed": "بسته",
        "left": "چپ",
        "right": "راست",
        "straight": "مستقیم",
        "here": "اینجا",
        "there": "آنجا",
        "this": "این",
        "that": "آن",
        "these": "این‌ها",
        "those": "آن‌ها",
        "and": "و",
        "or": "یا",
        "with": "با",
        "without": "بدون",
        "in": "در",
        "on": "روی",
        "under": "زیر",
        "before": "قبل",
        "after": "بعد",
    ]

    private static let persianOverrides: [String: String] = [
        "سلام": "hello",
        "خداحافظ": "goodbye",
        "ممنون": "thank you",
        "متشکر": "thank you",
        "لطفاً": "please",
        "متاسفم": "sorry",
        "ببخشید": "excuse me",
        "بله": "yes",
        "نه": "no",
        "باشه": "okay",
        "آب": "water",
        "چای": "tea",
        "قهوه": "coffee",
        "نان": "bread",
        "غذا": "food",
        "خانه": "home",
        "دوست": "friend",
        "امروز": "today",
        "فردا": "tomorrow",
        "دیروز": "yesterday",
        "حال شما چطور است": "how are you",
        "اسم شما چیست": "what is your name",
        "دستشویی کجاست": "where is the bathroom",
        "این چقدر است": "how much is this",
    ]

    private static let persianToEnglish: [String: String] = {
        var map: [String: String] = [:]
        for key in englishToPersian.keys.sorted() {
            guard let value = englishToPersian[key] else { continue }
            let normalizedValue = normalize(value)
            if map[normalizedValue] == nil {
                map[normalizedValue] = key
            }
        }
        for (persian, english) in persianOverrides {
            map[normalize(persian)] = english
        }
        return map
    }()

    /// Translates `text` into `target`. Detects Persian from the script.
    public static func translate(
        _ text: String,
        to target: TranslationLanguage,
        from explicitSource: TranslationLanguage? = nil
    ) -> OfflineTranslationResult {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return .unknown }
        let source = explicitSource ?? detectLanguage(cleaned)
        guard source != target else { return .sameLanguage }
        let key = normalize(cleaned)
        guard !key.isEmpty else { return .unknown }
        let lookup = source == .english ? englishToPersian : persianToEnglish
        guard let translated = lookup[key] else { return .unknown }
        return .translated(text: translated, source: source)
    }

    public static func detectLanguage(_ text: String) -> TranslationLanguage {
        let hasPersian = text.unicodeScalars.contains { scalar in
            (0x0600...0x06FF).contains(scalar.value) || (0xFB50...0xFDFF).contains(scalar.value)
        }
        return hasPersian ? .persian : .english
    }

    /// Lowercases, normalizes Arabic/Persian letter variants, replaces ZWNJ,
    /// removes punctuation and diacritics, and collapses spaces.
    static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let replacements: [(String, String)] = [
            ("ي", "ی"), ("ك", "ک"), ("أ", "ا"), ("إ", "ا"), ("آ", "ا"),
            ("ة", "ه"), ("ؤ", "و"), ("ئ", "ی"), ("\u{200C}", " "), ("اً", "ا"),
        ]
        for (from, to) in replacements {
            text = text.replacingOccurrences(of: from, with: to)
        }
        let diacritics = (0x064B...0x065F).compactMap { UnicodeScalar($0) }
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            !diacritics.contains(scalar)
        }))
        let punctuation = CharacterSet(charactersIn: ".,!?؟:;،\"'«»()…-–—")
        text = text
            .components(separatedBy: punctuation)
            .joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text
    }
}

/// Translates common words and short phrases offline between English and Persian.
public struct TranslationTool: SteveTool {
    public let id = "translate"
    public let name = "translate"
    public let description = "Translate common words and short phrases offline between English and Persian (Farsi). Arguments: text (what to translate) and to (english or persian). Use when the user asks how to say something in Persian or English or asks for a translation."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "text": .string("The word, phrase, or sentence to translate."),
                "to": .string("Target language.", enumValues: ["english", "persian", "farsi"]),
                "from": .string("Optional source language: english or persian. Detected automatically when omitted."),
            ],
            required: ["text", "to"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let text = try arguments.requiredString("text")
        let rawTarget = try arguments.requiredString("to")
        guard let target = TranslationLanguage.parseTarget(rawTarget) else {
            return .failure("I can translate to English or Persian.")
        }
        var source: TranslationLanguage?
        if let rawFrom = arguments.optionalString("from") {
            source = TranslationLanguage.parseTarget(rawFrom)
        }
        switch OfflineTranslator.translate(text, to: target, from: source) {
        case .translated(let translation, let detected):
            return .success(
                "\"\(text)\" in \(target.displayName) is \"\(translation)\".",
                metadata: [
                    "translation": translation,
                    "source": detected.rawValue,
                    "target": target.rawValue,
                ]
            )
        case .sameLanguage:
            return .failure("That text is already in \(target.displayName).")
        case .unknown:
            return .failure("I don't know how to translate that offline yet. I can translate common words and short phrases between English and Persian.")
        }
    }
}
