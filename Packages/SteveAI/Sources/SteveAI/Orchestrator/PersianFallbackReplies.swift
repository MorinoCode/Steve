import Foundation
import SteveCore
import SteveTools

/// Clear Persian replies for small talk, direct commands, and as a fallback
/// when a local model cannot produce usable Persian text.
enum PersianFallbackReplies {
    private static let greetings: Set<String> = [
        "سلام", "درود", "صبح بخیر", "عصر بخیر", "شب بخیر", "وقت بخیر",
        "سلام استیو", "هی استیو", "سلام سلام",
        "salam", "salām", "dorood", "hi", "hello", "hey steve", "hi steve", "hello steve",
    ]

    private static let howAreYou: Set<String> = [
        "حالت چطوره", "حالتون چطوره", "حال شما چطوره", "حال تو چطوره",
        "حالت چطور است", "حال شما چطور است", "چطوری", "چطورید", "خوبی", "خوبید", "چه خبر",
        "chetori", "chejori", "halet chetore", "hale shoma chetore", "khubi", "khobi",
    ]

    private static let thanks: Set<String> = [
        "مرسی", "ممنون", "متشکرم", "دمت گرم", "mersi", "mamnoon", "thanks", "thank you",
    ]

    private static let farewells: Set<String> = [
        "خداحافظ", "فعلا", "بای", "khodafez", "bye", "goodbye",
    ]

    private static let capabilityPhrases: Set<String> = [
        "چیکار می تونی بکنی", "چیکار میتونی بکنی", "چه کارایی می تونی بکنی",
        "چه کارهایی بلدی", "چیکار بلدی", "چه کارهایی می تونی انجام بدی",
        "چیکار می تونی انجام بدی", "che karha mitoni", "chi kar mitoni", "che karaei mitoni",
    ]

    private static let timePhrases: Set<String> = [
        "ساعت چنده", "ساعت چند است", "ساعت چند", "ساعت چقدره", "ساعت رو بگو",
        "saat chande", "saat chand ast", "saat chandro bego",
    ]

    private static let datePhrases: Set<String> = [
        "امروز چندمه", "امروز چندم است", "تاریخ امروز چیه", "امروز چه روزیه",
        "چندمه", "emrooz chandme", "emruz chandme", "tarikh emrooz",
    ]

    /// Fast, deterministic replies for common Persian/Finglish small talk.
    /// Returns nil for anything that needs the model or a tool.
    static func quickReply(for text: String, now: Date = Date()) -> String? {
        let rawNormalized = PersianText.normalize(text).lowercased()
        if let math = mathReply(for: rawNormalized) {
            return math
        }
        let normalized = matchText(text)
        guard !normalized.isEmpty else { return nil }

        if greetings.contains(normalized) {
            return "سلام! من استیو هستم. چطور می‌تونم کمکت کنم؟"
        }
        if howAreYou.contains(normalized) {
            return "خوبم، ممنون! تو چطوری؟"
        }
        for greeting in greetings where normalized.hasPrefix(greeting + " ") {
            let rest = String(normalized.dropFirst(greeting.count + 1))
                .trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                return "سلام! من استیو هستم. چطور می‌تونم کمکت کنم؟"
            }
            if howAreYou.contains(rest) {
                return "سلام! خوبم، ممنون. تو چطوری؟"
            }
            if thanks.contains(rest) {
                return "خواهش می‌کنم! کاری هست که بتونم برات بکنم؟"
            }
        }
        if thanks.contains(normalized) {
            return "خواهش می‌کنم! کاری هست که بتونم برات بکنم؟"
        }
        if farewells.contains(normalized) {
            return "خداحافظ! هر وقت لازم داشتی صدام کن."
        }
        if capabilityPhrases.contains(normalized) {
            return "می‌تونم برنامه‌ها و سایت‌ها رو باز کنم، توی وب جستجو کنم، موسیقی رو کنترل کنم، یادآوری و رویداد بسازم، و به سوال‌هات جواب بدم."
        }
        if timePhrases.contains(normalized) {
            return "ساعت \(formattedTime(now)) است."
        }
        if datePhrases.contains(normalized) {
            return "امروز \(formattedDate(now)) است."
        }
        return nil
    }

    /// Reply used when the model retry still did not give usable Persian text.
    static func fallbackReply(for text: String, now: Date = Date()) -> String {
        quickReply(for: text, now: now)
            ?? "ببخشید، نتونستم جواب مناسبی بدم. می‌شه یه‌جور دیگه‌ای بپرسی؟"
    }

    /// Persian version of a direct command confirmation.
    static func directReply(for intent: DirectIntent, output: ToolOutput) -> String {
        if output.isError {
            switch intent {
            case .openApp, .openWebsite:
                return "متاسفم، نتونستم بازش کنم."
            case .webSearch:
                return "متاسفم، جستجو انجام نشد. اتصال اینترنت رو بررسی کن."
            case .media:
                return "متاسفم، نتونستم موسیقی رو کنترل کنم. شاید اجازه دسترسی نداری."
            case .openSettings:
                return "متاسفم، نتونستم تنظیمات رو باز کنم."
            case .moveCompanion, .companionAction, .companionLook:
                return "متاسفم، نتونستم این کار رو انجام بدم."
            case .createEvent, .createReminder:
                return "متاسفم، نتونستم انجامش بدم. شاید اجازه تقویم رو نداری."
            case .createNote, .listNotes, .deleteNote, .addTask, .listTasks, .completeTask, .deleteTask:
                return "متاسفم، نتونستم یادداشت یا لیست کار رو به‌روز کنم."
            case .setTimer, .setAlarm, .listTimers, .cancelTimers:
                return "متاسفم، نتونستم تایمر یا آلارم رو تنظیم کنم."
            case .translate:
                return "متاسفم، این عبارت رو آفلاین بلد نیستم ترجمه کنم. می‌تونی ازم بخوای توی وب جستجو کنم."
            case .convertUnits:
                return "متاسفم، نتونستم این تبدیل رو انجام بدم."
            case .summarizeInbox, .suggestReply:
                return "متاسفم، نتونستم ایمیل یا پیام‌ها رو بخونم. شاید اجازه دسترسی نداری."
            case .rainAlert:
                return "متاسفم، نتونستم وضعیت باران رو بگیرم. اتصال اینترنت رو بررسی کن یا اسم شهر رو بگو."
            case .traffic:
                return "متاسفم، نتونستم مسیر و ترافیک رو حساب کنم. اسم مبدا و مقصد رو دقیق‌تر بگو."
            case .currencyRate:
                return "متاسفم، نتونستم قیمت ارز رو بگیرم. اتصال اینترنت یا اسم ارز رو بررسی کن."
            case .stockPrice:
                return "متاسفم، نتونستم قیمت سهام رو بگیرم. اسم شرکت یا نماد سهام رو بررسی کن."
            case .listHomeDevices, .listHomeScenes, .setHomePower, .setHomeBrightness, .setHomeTemperature, .runHomeScene:
                return "متاسفم، نتونستم با خانه هوشمند کار کنم. شاید اجازه دسترسی به Home داده نشده یا دستگاه پیدا نشد."
            case .rememberFact, .recallMemory, .summarizeConversations, .forgetFact:
                return "متاسفم، نتونستم حافظه‌م رو به‌روز کنم."
            case .setReplyLength, .setContinuousConversation:
                return "متاسفم، نتونستم این تنظیم رو عوض کنم."
            case .morningBriefing, .addFollowUp, .listFollowUps, .completeFollowUp, .deleteFollowUp:
                return "متاسفم، نتونستم گزارش یا پیگیری رو انجام بدم."
            case .startEnglishPractice, .checkEnglish, .englishTip, .englishProgress:
                return "متاسفم، نتونستم تمرین انگلیسی رو انجام بدم."
            case .rockPaperScissors, .startWordGuess, .guessWord, .playTrivia, .answerTrivia, .gameScore:
                return "متاسفم، نتونستم بازی رو انجام بدم."
            case .createRoutine, .runRoutine, .listRoutines, .deleteRoutine:
                return "متاسفم، نتونستم روتین رو اجرا کنم."
            }
        }
        switch intent {
        case .openApp(let target):
            return "باشه، «\(target)» رو باز کردم."
        case .openWebsite(let target):
            return "باشه، سایت «\(target)» رو باز کردم."
        case .webSearch:
            let summary = output.metadata["summary"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if summary.isEmpty { return "جستجو انجام شد." }
            return "نتیجه جستجو: \(summary)"
        case .media(let action):
            switch action {
            case .play: return "موسیقی رو پخش کردم."
            case .pause: return "موسیقی رو متوقف کردم."
            case .toggle: return "پخش موسیقی رو عوض کردم."
            case .next: return "آهنگ بعدی رو پخش کردم."
            case .previous: return "آهنگ قبلی رو پخش کردم."
            case .stop: return "موسیقی رو قطع کردم."
            }
        case .openSettings(let pane):
            if pane == "general" { return "تنظیمات رو باز کردم." }
            return "تنظیمات \(settingsPaneName(pane)) رو باز کردم."
        case .moveCompanion(let position):
            switch position {
            case .topLeft: return "باشه، رفتم گوشه بالا چپ."
            case .topRight: return "باشه، رفتم گوشه بالا راست."
            case .bottomLeft: return "باشه، رفتم گوشه پایین چپ."
            case .bottomRight: return "باشه، رفتم گوشه پایین راست."
            case .center: return "باشه، رفتم وسط صفحه."
            }
        case .companionAction(let action):
            switch action {
            case .jump: return "باشه، پریدم!"
            case .spin: return "باشه، چرخیدم."
            case .dance: return "باشه، برقصیم!"
            case .sit: return "باشه، نشستم."
            case .stand: return "باشه، ایستادم."
            case .hide: return "باشه، مخفی شدم."
            case .comeHere: return "باشه، اومدم وسط صفحه."
            case .goToWindow: return "باشه، رفتم پیش پنجره."
            case .bigger: return "باشه، بزرگ‌تر شدم."
            case .smaller: return "باشه، کوچک‌تر شدم."
            }
        case .companionLook(let change):
            switch change {
            case .glassesOn: return "باشه، عینکم رو زدم."
            case .glassesOff: return "باشه، عینکم رو درآوردم."
            case .blackShirt: return "باشه، لباس مشکی تنم کردم."
            case .blueShirt: return "باشه، لباس آبی تنم کردم."
            case .toggleOutfit: return "باشه، لباسم رو عوض کردم."
            }
        case .createEvent(let title, _, _, _, _):
            return "رویداد «\(title)» رو به تقویم اضافه کردم."
        case .createReminder(let title, _, _):
            return "یادآوری «\(title)» رو ساختم."
        case .createNote(let text):
            return "باشه، یادداشتش کردم: «\(text)»"
        case .listNotes:
            let items = listItems(from: output)
            if items.isEmpty { return "یادداشتی نداری." }
            return "یادداشت‌هات:\n" + items.joined(separator: "\n")
        case .deleteNote(let query):
            return "باشه، یادداشت «\(query)» رو پاک کردم."
        case .addTask(let text):
            return "باشه، «\(text)» رو به لیست کارهات اضافه کردم."
        case .listTasks:
            let items = listItems(from: output)
            if items.isEmpty { return "هیچ کاری توی لیستت نیست." }
            return "لیست کارهات:\n" + items.joined(separator: "\n")
        case .completeTask(let text):
            return "باشه، «\(text)» رو انجام‌شده علامت زدم."
        case .deleteTask(let text):
            return "باشه، «\(text)» رو از لیست کارهات پاک کردم."
        case .setTimer(let seconds, _):
            return "باشه، تایمر \(persianDuration(seconds)) رو گذاشتم."
        case .setAlarm(let time, _):
            return "باشه، آلارم رو برای ساعت \(formattedTime(time)) گذاشتم."
        case .listTimers:
            let items = listItems(from: output)
            if items.isEmpty { return "تایمر یا آلارمی فعال نیست." }
            return "تایمرها و آلارم‌های فعال:\n" + items.joined(separator: "\n")
        case .cancelTimers:
            let count = Int(output.metadata["count"] ?? "") ?? 0
            if count == 0 { return "تایمر یا آلارمی برای لغو پیدا نکردم." }
            return "باشه، \(formatNumber(Double(count))) مورد رو لغو کردم."
        case .translate(let text, let to):
            let translation = output.metadata["translation"] ?? ""
            if translation.isEmpty { return "ترجمه انجام شد." }
            let languageName = to == "persian" ? "فارسی" : "انگلیسی"
            return "«\(text)» به \(languageName) میشه «\(translation)»."
        case .convertUnits(let value, _, _):
            let resultText = output.metadata["result"] ?? ""
            let fromName = output.metadata["fromName"] ?? ""
            let toName = output.metadata["toName"] ?? ""
            guard let result = Double(resultText), !fromName.isEmpty, !toName.isEmpty else {
                return output.content
            }
            return "\(formatUnitNumber(value)) \(persianUnitName(fromName)) میشه \(formatUnitNumber(result)) \(persianUnitName(toName))."
        case .summarizeInbox(let channel, _, _):
            let items = listItems(from: output)
            if items.isEmpty {
                return channel == "messages" ? "پیامی پیدا نکردم." : "ایمیلی پیدا نکردم."
            }
            let heading = channel == "messages" ? "خلاصه پیام‌های اخیر:" : "خلاصه ایمیل‌های اخیر:"
            return heading + "\n" + items.joined(separator: "\n")
        case .suggestReply(let channel, _):
            let reply = output.metadata["reply"] ?? ""
            if reply.isEmpty {
                return channel == "messages" ? "پیامی برای پیشنهاد جواب پیدا نکردم." : "ایمیلی برای پیشنهاد جواب پیدا نکردم."
            }
            let sender = output.metadata["sender"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if sender.isEmpty {
                return "پیشنهاد جواب: «\(reply)»"
            }
            return "پیشنهاد جواب برای \(sender): «\(reply)»"
        case .rainAlert:
            let location = output.metadata["location"] ?? ""
            let chance = Int(output.metadata["chance"] ?? "") ?? 0
            let mm = Double(output.metadata["mm"] ?? "") ?? 0
            let hasAlert = output.metadata["hasAlert"] == "true"
            let peakHour = output.metadata["peakHour"] ?? ""
            let place = location.isEmpty || location == "your location" ? "" : " برای \(location)"
            if hasAlert {
                var text = "هشدار باران\(place): تا \(formatNumber(Double(chance)))٪ احتمال باران، حدود \(formatUnitNumber(mm)) میلی‌متر بارش."
                if !peakHour.isEmpty {
                    text += " بیشترین احتمال حدود ساعت \(persianDigits(peakHour)) به وقت محلی است."
                }
                return text
            }
            return "بارانی\(place) پیش‌بینی نمی‌شه؛ بیشترین احتمال \(formatNumber(Double(chance)))٪ است."
        case .traffic:
            let rawOrigin = output.metadata["origin"] ?? ""
            let origin = rawOrigin.isEmpty || rawOrigin == "your location" ? "موقعیت فعلیت" : rawOrigin
            let destination = output.metadata["destination"] ?? ""
            let minutes = Int(output.metadata["minutes"] ?? "") ?? 0
            let distance = Double(output.metadata["distanceKm"] ?? "") ?? 0
            let level = output.metadata["level"] ?? ""
            let levelText: String
            switch level {
            case "heavy": levelText = "ترافیک سنگینه."
            case "moderate": levelText = "ترافیک متوسطه."
            case "light": levelText = "ترافیک سبکه."
            default: levelText = ""
            }
            var text = "مسیر \(origin) تا \(destination) با ماشین حدود \(formatNumber(Double(minutes))) دقیقه است (حدود \(formatUnitNumber(distance)) کیلومتر)."
            if !levelText.isEmpty { text += " \(levelText)" }
            return text
        case .currencyRate:
            let from = output.metadata["from"] ?? ""
            let to = output.metadata["to"] ?? ""
            guard let rate = Double(output.metadata["rateRaw"] ?? "") else { return output.content }
            let amount = Double(output.metadata["amountRaw"] ?? "") ?? 1
            let converted = Double(output.metadata["convertedRaw"] ?? "") ?? amount * rate
            let fromName = CurrencyCatalog.persianName(for: from)
            let toName = CurrencyCatalog.persianName(for: to)
            if amount == 1 {
                return "هر \(fromName) حدود \(formatUnitNumber(rate)) \(toName) است."
            }
            return "\(formatNumber(amount)) \(fromName) حدود \(formatUnitNumber(converted)) \(toName) می‌شه (هر \(fromName) حدود \(formatUnitNumber(rate)) \(toName))."
        case .stockPrice:
            let symbol = output.metadata["symbol"] ?? ""
            let name = output.metadata["name"] ?? symbol
            guard let price = Double(output.metadata["price"] ?? "") else { return output.content }
            let currencyCode = output.metadata["currency"] ?? "USD"
            let currencyName = CurrencyCatalog.persianName(for: currencyCode)
            var text = "قیمت سهام \(name) (\(symbol)) الان حدود \(formatDecimal(price)) \(currencyName) است"
            if let rawChange = output.metadata["changePercent"], let change = Double(rawChange) {
                let changeText = formatDecimal(abs(change), maxFractionDigits: 2)
                if change >= 0 {
                    text += " و نسبت به قیمت قبلی \(changeText)٪ بالا رفته."
                } else {
                    text += " و نسبت به قیمت قبلی \(changeText)٪ پایین اومده."
                }
            } else {
                text += "."
            }
            return text
        case .listHomeDevices(let kind):
            let items = listItems(from: output)
            if items.isEmpty {
                switch kind {
                case "light": return "چراغی پیدا نکردم."
                case "thermostat": return "ترموستاتی پیدا نکردم."
                default: return "چراغ یا ترموستاتی پیدا نکردم."
                }
            }
            let heading: String
            switch kind {
            case "light": heading = "چراغ‌ها:"
            case "thermostat": heading = "ترموستات‌ها:"
            default: heading = "دستگاه‌های خانه:"
            }
            return heading + "\n" + items.joined(separator: "\n")
        case .listHomeScenes:
            let items = listItems(from: output)
            if items.isEmpty { return "صحنه‌ای توی Home پیدا نکردم." }
            return "صحنه‌های خانه:\n" + items.joined(separator: "\n")
        case .setHomePower(_, let kind, let on):
            let count = Int(output.metadata["count"] ?? "1") ?? 1
            let actionText = on ? "روشن" : "خاموش"
            if count > 1 {
                let noun: String
                switch kind {
                case "thermostat": noun = "ترموستات"
                case "light": noun = "چراغ"
                default: noun = "دستگاه"
                }
                return "\(formatNumber(Double(count))) \(noun) رو \(actionText) کردم."
            }
            let name = output.metadata["device"] ?? ""
            let room = output.metadata["room"] ?? ""
            guard !name.isEmpty else { return "دستگاه رو \(actionText) کردم." }
            let place = room.isEmpty ? name : "\(name) (\(room))"
            return "\(place) رو \(actionText) کردم."
        case .setHomeBrightness(_, let percent):
            let count = Int(output.metadata["count"] ?? "1") ?? 1
            let value = formatNumber(Double(percent)) + "٪"
            if count > 1 {
                return "روشنایی \(formatNumber(Double(count))) چراغ رو روی \(value) گذاشتم."
            }
            let name = output.metadata["device"] ?? ""
            let room = output.metadata["room"] ?? ""
            guard !name.isEmpty else { return "روشنایی رو روی \(value) گذاشتم." }
            let place = room.isEmpty ? name : "\(name) (\(room))"
            return "روشنایی \(place) رو روی \(value) گذاشتم."
        case .setHomeTemperature(_, let celsius):
            let count = Int(output.metadata["count"] ?? "1") ?? 1
            let rawCelsius = Double(output.metadata["celsius"] ?? "") ?? celsius
            let value = formatDecimal(rawCelsius, maxFractionDigits: 1) + " درجه سلسیوس"
            if count > 1 {
                return "دمای \(formatNumber(Double(count))) ترموستات رو روی \(value) گذاشتم."
            }
            let name = output.metadata["device"] ?? ""
            let room = output.metadata["room"] ?? ""
            guard !name.isEmpty else { return "دمای ترموستات رو روی \(value) گذاشتم." }
            let place = room.isEmpty ? name : "\(name) (\(room))"
            return "دمای \(place) رو روی \(value) گذاشتم."
        case .runHomeScene(let name):
            let scene = output.metadata["scene"] ?? name
            return "صحنه «\(scene)» رو اجرا کردم."
        case .rememberFact(let text):
            let fact = output.metadata["fact"] ?? text
            let shown = text.isEmpty ? fact : text
            if output.metadata["inserted"] == "false" {
                return "این رو از قبل یادم بود: «\(shown)»"
            }
            return "باشه، یادم می‌مونه: «\(shown)»"
        case .recallMemory(let query):
            let items = listItems(from: output)
            guard !items.isEmpty else {
                let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty {
                    return "چیزی درباره «\(trimmed)» توی حافظه‌ام پیدا نکردم."
                }
                return "چیزی توی حافظه‌ام ندارم."
            }
            let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let heading = trimmed.isEmpty ? "چیزهایی که یادمه:" : "از حافظه:"
            return heading + "\n" + items.joined(separator: "\n")
        case .summarizeConversations:
            let items = listItems(from: output)
            if items.isEmpty { return "هنوز خلاصه مکالمه‌ای ندارم." }
            return "خلاصه مکالمه‌های قبلی:\n" + items.joined(separator: "\n")
        case .forgetFact(let query):
            return "باشه، «\(query)» رو از حافظه‌ام پاک کردم."
        case .setReplyLength(let length):
            switch length {
            case .short: return "باشه، از این به بعد کوتاه‌تر جواب می‌دم."
            case .normal: return "باشه، از این به بعد معمولی جواب می‌دم."
            case .detailed: return "باشه، از این به بعد کامل‌تر توضیح می‌دم."
            }
        case .setContinuousConversation(let enabled):
            if enabled {
                return "باشه، بعد از جواب گوش می‌دم تا وقتی ساکت بمونی."
            }
            return "باشه، دیگه بعد از جواب خودم گوش نمی‌دم."
        case .morningBriefing(let period):
            let heading = period == "evening" ? "گزارش شب:" : (period == "morning" ? "گزارش صبح:" : "گزارش امروز:")
            return heading + "\n" + output.content
        case .addFollowUp(let text, _):
            return "باشه، پیگیری «\(text)» رو ذخیره کردم."
        case .listFollowUps:
            let items = listItems(from: output)
            if items.isEmpty { return "پیگیری بازی نداری." }
            return "پیگیری‌هات:\n" + items.joined(separator: "\n")
        case .completeFollowUp(let query):
            return "باشه، پیگیری «\(query)» رو انجام‌شده علامت زدم."
        case .deleteFollowUp(let query):
            return "باشه، پیگیری «\(query)» رو پاک کردم."
        case .startEnglishPractice, .checkEnglish, .englishTip, .englishProgress,
             .rockPaperScissors, .startWordGuess, .guessWord, .playTrivia, .answerTrivia, .gameScore:
            return output.content
        case .createRoutine(let name, let steps):
            return "روتین «\(name)» با \(steps.count) مرحله ذخیره شد."
        case .runRoutine(let name):
            return "روتین «\(name)» اجرا شد."
        case .listRoutines:
            return output.content
        case .deleteRoutine(let name):
            return "روتین «\(name)» رو پاک کردم."
        }
    }

    /// Persian version of a declined direct command.
    static func declinedDirectReply(for intent: DirectIntent) -> String {
        switch intent {
        case .openApp, .openWebsite:
            return "باشه، بازش نکردم."
        case .createEvent, .createReminder:
            return "باشه، نساختمش."
        default:
            return "باشه، انجام ندادم."
        }
    }

    private static func listItems(from output: ToolOutput) -> [String] {
        (output.metadata["items"] ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func persianDuration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(formatNumber(Double(hours))) ساعت") }
        if minutes > 0 { parts.append("\(formatNumber(Double(minutes))) دقیقه") }
        if secs > 0 { parts.append("\(formatNumber(Double(secs))) ثانیه") }
        return parts.isEmpty ? "۰ ثانیه" : parts.joined(separator: " و ")
    }

    private static func persianUnitName(_ name: String) -> String {
        switch name {
        case "millimeters": return "میلی‌متر"
        case "centimeters": return "سانتی‌متر"
        case "meters": return "متر"
        case "kilometers": return "کیلومتر"
        case "inches": return "اینچ"
        case "feet": return "فوت"
        case "yards": return "یارد"
        case "miles": return "مایل"
        case "milligrams": return "میلی‌گرم"
        case "grams": return "گرم"
        case "kilograms": return "کیلوگرم"
        case "ounces": return "اونس"
        case "pounds": return "پوند"
        case "stone": return "استون"
        case "degrees Celsius": return "درجه سلسیوس"
        case "degrees Fahrenheit": return "درجه فارنهایت"
        case "kelvin": return "کلوین"
        case "milliliters": return "میلی‌لیتر"
        case "liters": return "لیتر"
        case "teaspoons": return "قاشق چای‌خوری"
        case "tablespoons": return "قاشق غذاخوری"
        case "cups": return "پیمانه"
        case "pints": return "پینت"
        case "quarts": return "کوارت"
        case "gallons": return "گالن"
        case "meters per second": return "متر بر ثانیه"
        case "kilometers per hour": return "کیلومتر بر ساعت"
        case "miles per hour": return "مایل بر ساعت"
        case "knots": return "گره"
        case "seconds": return "ثانیه"
        case "minutes": return "دقیقه"
        case "hours": return "ساعت"
        case "days": return "روز"
        case "kilobytes": return "کیلوبایت"
        case "megabytes": return "مگابایت"
        case "gigabytes": return "گیگابایت"
        case "terabytes": return "ترابایت"
        default: return name
        }
    }

    private static func persianDigits(_ raw: String) -> String {
        let characters = raw.map { character -> Character in
            guard let ascii = character.asciiValue, ascii >= 48, ascii <= 57,
                  let scalar = UnicodeScalar(0x06F0 + UInt32(ascii - 48)) else { return character }
            return Character(scalar)
        }
        return String(characters)
    }

    /// Formats a decimal number with up to `maxFractionDigits` digits in Persian digits.
    private static func formatDecimal(_ value: Double, maxFractionDigits: Int = 2) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = maxFractionDigits
        formatter.minimumFractionDigits = 0
        let raw = formatter.string(from: NSNumber(value: value)) ?? String(value)
        let characters = raw.map { character -> Character in
            guard let ascii = character.asciiValue, ascii >= 48, ascii <= 57,
                  let scalar = UnicodeScalar(0x06F0 + UInt32(ascii - 48)) else { return character }
            return Character(scalar)
        }
        return String(characters).replacingOccurrences(of: ".", with: "٫")
    }

    /// Formats a unit-conversion number with up to 4 significant digits in Persian digits.
    private static func formatUnitNumber(_ value: Double) -> String {
        let text = SteveTools.UnitConverter.formatNumber(value)
        let characters = text.map { character -> Character in
            guard let ascii = character.asciiValue, ascii >= 48, ascii <= 57,
                  let scalar = UnicodeScalar(0x06F0 + UInt32(ascii - 48)) else { return character }
            return Character(scalar)
        }
        return String(characters).replacingOccurrences(of: ".", with: "٫")
    }

    private static func settingsPaneName(_ pane: String) -> String {
        switch pane.lowercased() {
        case "wifi": return "وای‌فای"
        case "bluetooth": return "بلوتوث"
        case "sound": return "صدا"
        case "display": return "نمایشگر"
        case "notifications": return "اعلان‌ها"
        case "keyboard": return "کیبورد"
        case "mouse": return "ماوس"
        case "battery": return "باتری"
        case "privacy": return "حریم خصوصی"
        case "accessibility": return "دسترسی‌پذیری"
        case "appearance": return "ظاهر"
        case "network": return "شبکه"
        case "focus": return "تمرکز"
        case "date and time": return "تاریخ و ساعت"
        case "wallpaper": return "والپیپر"
        case "software update": return "به‌روزرسانی نرم‌افزار"
        case "general": return "عمومی"
        default: return pane
        }
    }

    private static func formattedTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fa_IR")
        formatter.calendar = Calendar(identifier: .persian)
        formatter.timeZone = .current
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fa_IR")
        formatter.calendar = Calendar(identifier: .persian)
        formatter.timeZone = .current
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Answers simple arithmetic questions like "۲+۲ چند میشه؟" reliably.
    private static func mathReply(for normalized: String) -> String? {
        let triggers = ["چند", "چنده", "میشه", "می‌شود", "مساوی", "حاصل", "ضربدر", "منهای", "تقسیم", "جمع", "chand", "mishe", "barabar", "hasel"]
        let isOnlyExpression = normalized.range(
            of: #"^[\d\s+\-×xX*÷/=؟?]+$"#,
            options: .regularExpression
        ) != nil
        guard triggers.contains(where: { normalized.contains($0) }) || isOnlyExpression else { return nil }
        let text = latinDigits(normalized)
        let pattern = #"(\d+(?:\.\d+)?)\s*([+\-×xX*÷/])\s*(\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let aRange = Range(match.range(at: 1), in: text),
              let opRange = Range(match.range(at: 2), in: text),
              let bRange = Range(match.range(at: 3), in: text),
              let a = Double(text[aRange]),
              let b = Double(text[bRange]) else { return nil }
        let op = String(text[opRange])
        let result: Double
        let opText: String
        switch op {
        case "+":
            result = a + b
            opText = "به‌علاوهٔ"
        case "-":
            result = a - b
            opText = "منهای"
        case "×", "x", "X", "*":
            result = a * b
            opText = "ضربدر"
        case "÷", "/":
            guard b != 0 else { return "تقسیم بر صفر ممکن نیست." }
            result = a / b
            opText = "تقسیم بر"
        default:
            return nil
        }
        guard result.isFinite else { return nil }
        return "\(formatNumber(a)) \(opText) \(formatNumber(b)) می‌شه \(formatNumber(result))."
    }

    private static func latinDigits(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x06F0...0x06F9:
                if let mapped = UnicodeScalar(scalar.value - 0x06F0 + 48) { result.unicodeScalars.append(mapped) }
            case 0x0660...0x0669:
                if let mapped = UnicodeScalar(scalar.value - 0x0660 + 48) { result.unicodeScalars.append(mapped) }
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func formatNumber(_ value: Double) -> String {
        let rounded = value.rounded()
        let text: String
        if abs(value - rounded) < 0.000001 {
            text = String(Int(rounded))
        } else {
            text = String(format: "%.2f", value)
        }
        let characters = text.map { character -> Character in
            guard let ascii = character.asciiValue, ascii >= 48, ascii <= 57,
                  let scalar = UnicodeScalar(0x06F0 + UInt32(ascii - 48)) else { return character }
            return Character(scalar)
        }
        return String(characters)
    }

    private static func matchText(_ raw: String) -> String {
        var text = PersianText.normalize(raw).lowercased()
        text = text.replacingOccurrences(of: "\u{200C}", with: " ")
        text = text.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }
}
