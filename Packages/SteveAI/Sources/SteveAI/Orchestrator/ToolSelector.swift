import Foundation
import SteveCore

/// Sends only the tools that fit the user's request to the language model.
/// Shorter prompts are faster on small local models and make tool selection
/// more accurate. Unknown/plugin tools are always included.
public enum ToolSelector {
    private static let keywords: [String: [String]] = [
        "open_app": [
            "open", "launch", "start", "run", "app", "apps", "application", "website", "site",
            "url", "link", "browser", "safari", "chrome", "mail", "maps", "notes", "music",
            "photos", "facetime", "shortcuts", "podcasts", "finder", "calculator", "telegram",
            "whatsapp", "spotify", "ticket", "tickets", "buy", "book", "order", "reservation",
            "restaurant", "store", "shopping", "page",
        ],
        "open_settings": [
            "settings", "preferences", "wifi", "wi-fi", "bluetooth", "display", "brightness",
            "notifications", "focus", "keyboard", "trackpad", "mouse", "battery", "wallpaper",
            "appearance", "privacy", "accessibility", "microphone", "settings pane",
            "date and time", "software update", "storage", "network settings",
            "تنظیمات", "وای فای", "وایفای", "بلوتوث", "صدا", "نمایشگر", "اعلان", "باتری",
        ],
        "media_control": [
            "music", "song", "songs", "track", "tracks", "play", "pause", "resume", "skip",
            "playlist", "album", "playback", "next", "previous", "stop",
            "موسیقی", "آهنگ", "پخش", "نگه دار", "قطع کن", "musighi", "ahang",
        ],
        "web_search": [
            "search", "google", "look up", "lookup", "find online", "latest", "news",
            "headlines", "current events", "who is", "what is", "what's the", "when is",
            "where is", "how to", "price of", "stock price", "meaning of", "define",
            "research", "online",
            "جستجو", "جست و جو", "سرچ", "خبر", "اخبار",
        ],
        "get_weather": [
            "weather", "forecast", "temperature", "rain", "raining", "snow", "snowing",
            "sunny", "wind", "windy", "humidity", "hot", "cold", "degrees", "umbrella",
            "هوا", "آب و هوا", "دما", "باران", "برف", "باد", "هواشناسی", "hava",
        ],
        "find_transit": [
            "transit", "metro", "subway", "bus", "train", "tram", "route", "directions",
            "commute", "get to", "how do i get", "travel time", "station",
            "مترو", "اتوبوس", "قطار", "مسیر", "ایستگاه", "ترافیک",
        ],
        "calendar": [
            "calendar", "event", "events", "meeting", "meetings", "appointment", "appointments",
            "schedule", "remind", "reminder", "reminders", "todo", "to-do", "task", "tasks",
            "deadline", "birthday", "agenda",
            "تقویم", "رویداد", "جلسه", "قرار", "یادآوری", "برنامه",
        ],
        "timer": [
            "timer", "timers", "alarm", "alarms", "countdown", "remind me in", "wake me",
            "تایمر", "آلارم", "یادم بنداز", "daghiqe", "saniye",
        ],
        "notes_tasks": [
            "note", "notes", "task", "tasks", "todo", "to-do", "checklist", "write down", "jot",
            "یادداشت", "نوت", "تسک", "کار", "لیست", "yaddasht", "taskha",
        ],
        "memory": [
            "remember", "memory", "memories", "forget", "recall", "what did i say",
            "what did we talk", "what do you remember", "past conversation", "past conversations",
            "conversation summary", "conversation summaries", "conversation history",
            "یادت", "یادم", "حافظه", "فراموش", "خلاصه مکالمه", "مکالمه‌های قبلی", "مکالمه های قبلی",
            "گفتگوهای قبلی", "گفتگو های قبلی", "چی یادته", "yadet", "hafeze", "faramush",
            "kholase mokaleme", "mokaleme haye ghabli",
        ],
        "conversation_prefs": [
            "keep it short", "shorter", "short answers", "short replies", "be brief", "answer briefly",
            "keep answers short", "explain more", "more detail", "more details", "more detailed",
            "longer answer", "longer answers", "in detail", "reply length", "normal replies",
            "normal answers", "continuous conversation", "continuous listening", "continuous mode",
            "keep listening", "keep the conversation going", "stay listening", "follow-up listening",
            "کوتاه‌تر", "کوتاه تر", "کوتاه جواب", "مختصر", "خلاصه‌تر", "خلاصه تر",
            "بیشتر توضیح", "کامل‌تر", "کامل تر", "بلندتر جواب", "با جزئیات", "طول جواب",
            "مکالمه پیوسته", "مکالمه‌ی پیوسته", "گوش بده", "گوش نده", "بعد از جواب",
            "kutah tar", "kutah javab", "kholase tar", "bishtar tozih", "kamel tar",
            "mokaleme peyvaste", "bad az javab goosh",
            "کوتاه", "مختصر", "کامل", "کاملتر", "بیشتر", "توضیح", "پیوسته", "بلندتر",
        ],
        "translate": [
            "translate", "translation", "say", "meaning", "tarjome", "ترجمه", "معنی",
            "انگلیسی", "فارسی",
        ],
        "unit_conversion": [
            "convert", "conversion", "how many", "km", "miles", "kilometers", "kg", "pounds", "celsius",
            "fahrenheit", "liters", "gallons", "تبدیل", "کیلومتر", "مایل", "کیلو", "پوند", "درجه", "tabdil",
        ],
        "live_info": [
            "rain", "raining", "rainy", "umbrella", "precipitation", "traffic", "commute", "drive", "driving", "travel time",
            "currency", "exchange rate", "exchange", "dollar", "dollars", "euro", "euros", "pound", "rial", "dirham", "lira",
            "price of", "rate", "stock", "stocks", "share price", "ticker", "nasdaq",
            "باران", "بارون", "چتر", "ترافیک", "مسیر", "قیمت", "نرخ", "دلار", "یورو", "پوند", "ریال", "درهم", "لیر", "سهام", "سهم",
            "baran", "baroon", "trafik", "gheymat", "nerkh", "dolar", "saham",
        ],
        "homekit": [
            "homekit", "home", "light", "lights", "lamp", "lamps", "brightness", "dim", "dimmer", "brighter",
            "thermostat", "thermostats", "heating", "heater", "temperature",
            "scene", "scenes", "turn on", "turn off", "switch on", "switch off",
            "چراغ", "چراغ‌ها", "لامپ", "نور", "روشنایی", "روشن", "خاموش", "کم نور",
            "ترموستات", "دما", "دمای", "گرمایش", "سرمایش", "بخاری", "کولر", "صحنه", "صحنه‌ها",
            "cheragh", "lamp", "noor", "termostat", "dama", "scene", "roshan", "khamush",
        ],
        "inbox": [
            "email", "emails", "mail", "inbox", "message", "messages", "texts", "imessage", "sms", "summary", "summarize",
            "catch up", "unread", "reply", "suggest",
            "ایمیل", "میل", "پیام", "پیامک", "مسیج", "خلاصه", "جواب", "پاسخ", "پیشنهاد",
            "email ha", "payam", "kholase", "javal", "javab",
        ],
        "compose_message": [
            "message", "messages", "text", "email", "emails", "mail", "send", "draft",
            "compose", "reply", "write to", "contact", "contacts",
            "پیام", "ایمیل", "بفرست", "بنویس", "مسیج",
        ],
        "move_steve": [
            "move", "corner", "corners", "center", "centre", "middle", "walk", "go", "stand",
            "sit", "desktop", "screen", "top left", "top right", "bottom left", "bottom right",
            "top-left", "top-right", "bottom-left", "bottom-right",
            "گوشه", "برو", "وسط", "جابه", "حرکت",
        ],
        "steve_action": [
            "jump", "jumping", "hop", "spin", "turn around", "dance", "dancing", "sit", "sit down",
            "stand", "stand up", "get up", "hide", "come here", "window", "bigger", "smaller",
            "grow", "shrink", "steve", "desktop",
            "بپر", "بچرخ", "برقص", "بشین", "بایست", "پاشو", "مخفی", "بیا", "پنجره", "بزرگ", "کوچک",
            "bepar", "beraghs", "beshin", "biya", "bozorgtar", "kuchiktar",
        ],
        "steve_look": [
            "glasses", "eyeglasses", "outfit", "clothes", "shirt", "turtleneck", "sweater", "jacket",
            "blue shirt", "black shirt", "take off", "put on", "change your",
            "عینک", "لباس", "پیراهن", "کت", "تشرت", "eynak", "einak", "lebaset", "tishert",
        ],
        "computer_use": [
            "screen", "click", "double click", "type", "typing", "scroll", "window", "windows",
            "desktop", "computer", "mouse", "keyboard", "press", "button", "dialog", "menu",
            "on my mac", "front app", "read the screen", "see the screen",
        ],
        "vision": [
            "image", "photo", "picture", "screenshot", "screen shot", "document", "card", "scan",
            "look at", "what does this say", "read this", "translate this image",
            "عکس", "تصویر", "اسکرین شات", "اسکرین‌شات", "کارت", "سند", "مدرک", "اسکن",
            "aks", "tasvir", "screenshot", "kart", "sanad",
        ],
        "proactive": [
            "briefing", "morning briefing", "evening briefing", "follow up", "follow-up", "followups",
            "follow-ups", "what should i do today", "my day", "catch up", "commitments",
            "گزارش صبح", "گزارش شب", "بریفینگ", "پیگیری", "پیگیری کن", "امروز چه کار کنم",
            "briefing sobh", "briefing shab", "peygiri", "follow up kon",
        ],
        "language_coach": [
            "practice english", "english practice", "english lesson", "learn english", "english coach",
            "check my english", "correct my english", "english tip", "english progress", "grammar",
            "تمرین انگلیسی", "انگلیسی تمرین", "مربی انگلیسی", "گرامر", "انگلیسی من رو چک کن",
            "english tamrin", "check kon english",
        ],
        "games": [
            "game", "games", "play", "rock paper scissors", "rps", "word game", "word guess",
            "hangman", "trivia", "quiz", "score", "بازی", "سنگ کاغذ قیچی", "حدس کلمه", "سوال", "امتیاز",
            "bazi", "sang kaghaz gheychi", "hadse kalame", "quiz",
        ],
    ]

    /// Selects tools whose keywords match the user's text. Short follow-up
    /// messages reuse the previous turn's tools.
    public static func select(
        from tools: [ToolDescriptor],
        for text: String,
        previous: Set<String> = []
    ) -> [ToolDescriptor] {
        let lower = text.lowercased()
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let tokens = lower
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        let tokenSet = Set(tokens)
        var selected: [ToolDescriptor] = []
        for tool in tools {
            let name = tool.name.lowercased()
            guard let list = keywords[name] else {
                // Unknown tools (plugins and test tools) are always visible.
                selected.append(tool)
                continue
            }
            let matches = list.contains { keyword in
                if keyword.contains(" ") || keyword.contains("-") {
                    return lower.contains(keyword)
                }
                return tokenSet.contains(keyword)
            }
            if matches { selected.append(tool) }
        }
        if selected.isEmpty, !previous.isEmpty, tokens.count <= 6 {
            let reused = tools.filter { previous.contains($0.name) }
            if !reused.isEmpty { return reused }
        }
        return selected
    }
}
