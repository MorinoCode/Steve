import Foundation

/// Measurement families the unit converter understands.
public enum ConversionCategory: String, Sendable, Hashable {
    case length
    case mass
    case temperature
    case volume
    case speed
    case time
    case data
}

/// One unit with its display names and factor to the category's base unit.
/// Temperature ignores `factor` and uses explicit formulas.
public struct ConversionUnit: Hashable, Sendable {
    public let id: String
    public let category: ConversionCategory
    public let symbol: String
    public let name: String
    public let persianName: String
    let factor: Double

    public init(
        id: String,
        category: ConversionCategory,
        symbol: String,
        name: String,
        persianName: String,
        factor: Double
    ) {
        self.id = id
        self.category = category
        self.symbol = symbol
        self.name = name
        self.persianName = persianName
        self.factor = factor
    }

    public static let all: [ConversionUnit] = [
        // Length (base meter)
        ConversionUnit(id: "mm", category: .length, symbol: "mm", name: "millimeters", persianName: "میلی‌متر", factor: 0.001),
        ConversionUnit(id: "cm", category: .length, symbol: "cm", name: "centimeters", persianName: "سانتی‌متر", factor: 0.01),
        ConversionUnit(id: "m", category: .length, symbol: "m", name: "meters", persianName: "متر", factor: 1),
        ConversionUnit(id: "km", category: .length, symbol: "km", name: "kilometers", persianName: "کیلومتر", factor: 1000),
        ConversionUnit(id: "in", category: .length, symbol: "in", name: "inches", persianName: "اینچ", factor: 0.0254),
        ConversionUnit(id: "ft", category: .length, symbol: "ft", name: "feet", persianName: "فوت", factor: 0.3048),
        ConversionUnit(id: "yd", category: .length, symbol: "yd", name: "yards", persianName: "یارد", factor: 0.9144),
        ConversionUnit(id: "mi", category: .length, symbol: "mi", name: "miles", persianName: "مایل", factor: 1609.344),
        // Mass (base kilogram)
        ConversionUnit(id: "mg", category: .mass, symbol: "mg", name: "milligrams", persianName: "میلی‌گرم", factor: 0.000001),
        ConversionUnit(id: "g", category: .mass, symbol: "g", name: "grams", persianName: "گرم", factor: 0.001),
        ConversionUnit(id: "kg", category: .mass, symbol: "kg", name: "kilograms", persianName: "کیلوگرم", factor: 1),
        ConversionUnit(id: "oz", category: .mass, symbol: "oz", name: "ounces", persianName: "اونس", factor: 0.028349523125),
        ConversionUnit(id: "lb", category: .mass, symbol: "lb", name: "pounds", persianName: "پوند", factor: 0.45359237),
        ConversionUnit(id: "stone", category: .mass, symbol: "st", name: "stone", persianName: "استون", factor: 6.35029318),
        // Temperature (special formulas)
        ConversionUnit(id: "c", category: .temperature, symbol: "°C", name: "degrees Celsius", persianName: "درجه سلسیوس", factor: 1),
        ConversionUnit(id: "f", category: .temperature, symbol: "°F", name: "degrees Fahrenheit", persianName: "درجه فارنهایت", factor: 1),
        ConversionUnit(id: "k", category: .temperature, symbol: "K", name: "kelvin", persianName: "کلوین", factor: 1),
        // Volume (base liter)
        ConversionUnit(id: "ml", category: .volume, symbol: "ml", name: "milliliters", persianName: "میلی‌لیتر", factor: 0.001),
        ConversionUnit(id: "l", category: .volume, symbol: "l", name: "liters", persianName: "لیتر", factor: 1),
        ConversionUnit(id: "tsp", category: .volume, symbol: "tsp", name: "teaspoons", persianName: "قاشق چای‌خوری", factor: 0.00492892159375),
        ConversionUnit(id: "tbsp", category: .volume, symbol: "tbsp", name: "tablespoons", persianName: "قاشق غذاخوری", factor: 0.01478676478125),
        ConversionUnit(id: "cup", category: .volume, symbol: "cup", name: "cups", persianName: "پیمانه", factor: 0.2365882365),
        ConversionUnit(id: "pint", category: .volume, symbol: "pt", name: "pints", persianName: "پینت", factor: 0.473176473),
        ConversionUnit(id: "quart", category: .volume, symbol: "qt", name: "quarts", persianName: "کوارت", factor: 0.946352946),
        ConversionUnit(id: "gallon", category: .volume, symbol: "gal", name: "gallons", persianName: "گالن", factor: 3.785411784),
        // Speed (base meter per second)
        ConversionUnit(id: "m/s", category: .speed, symbol: "m/s", name: "meters per second", persianName: "متر بر ثانیه", factor: 1),
        ConversionUnit(id: "km/h", category: .speed, symbol: "km/h", name: "kilometers per hour", persianName: "کیلومتر بر ساعت", factor: 0.2777777777777778),
        ConversionUnit(id: "mph", category: .speed, symbol: "mph", name: "miles per hour", persianName: "مایل بر ساعت", factor: 0.44704),
        ConversionUnit(id: "kn", category: .speed, symbol: "kn", name: "knots", persianName: "گره", factor: 0.5144444444444445),
        // Time (base second)
        ConversionUnit(id: "s", category: .time, symbol: "s", name: "seconds", persianName: "ثانیه", factor: 1),
        ConversionUnit(id: "min", category: .time, symbol: "min", name: "minutes", persianName: "دقیقه", factor: 60),
        ConversionUnit(id: "h", category: .time, symbol: "h", name: "hours", persianName: "ساعت", factor: 3600),
        ConversionUnit(id: "day", category: .time, symbol: "day", name: "days", persianName: "روز", factor: 86400),
        // Data (base byte, decimal)
        ConversionUnit(id: "kb", category: .data, symbol: "KB", name: "kilobytes", persianName: "کیلوبایت", factor: 1000),
        ConversionUnit(id: "mb", category: .data, symbol: "MB", name: "megabytes", persianName: "مگابایت", factor: 1_000_000),
        ConversionUnit(id: "gb", category: .data, symbol: "GB", name: "gigabytes", persianName: "گیگابایت", factor: 1_000_000_000),
        ConversionUnit(id: "tb", category: .data, symbol: "TB", name: "terabytes", persianName: "ترابایت", factor: 1_000_000_000_000),
    ]

    private static let extraAliases: [String: [String]] = [
        "mm": ["millimeter", "millimetre", "millimetres"],
        "cm": ["centimeter", "centimetre", "centimetres"],
        "m": ["meter", "metre", "metres"],
        "km": ["kilometer", "kilometre", "kilometres", "klick", "klicks"],
        "in": ["inch"],
        "ft": ["foot"],
        "yd": ["yard"],
        "mi": ["mile"],
        "mg": ["milligram", "milligrams"],
        "g": ["gram", "grams"],
        "kg": ["kilogram", "kilograms", "kilo", "kilos", "کیلو"],
        "oz": ["ounce", "ounces"],
        "lb": ["lbs", "pound", "pounds"],
        "stone": ["stones"],
        "c": ["celsius", "centigrade", "degree celsius", "degrees celsius", "°c", "سلسیوس", "سانتی گراد", "سانتیگراد", "درجه سانتی گراد", "درجه سلسیوس"],
        "f": ["fahrenheit", "degree fahrenheit", "degrees fahrenheit", "°f", "فارنهایت", "درجه فارنهایت"],
        "k": ["kelvin", "kelvins", "کلوین"],
        "ml": ["milliliter", "millilitre", "milliliters", "millilitres"],
        "l": ["liter", "litre", "liters", "litres"],
        "tsp": ["teaspoon", "teaspoons", "قاشق چای خوری", "قاشق چایخوری"],
        "tbsp": ["tablespoon", "tablespoons", "قاشق غذاخوری"],
        "cup": ["cups", "فنجان", "پیمانه"],
        "pint": ["pints"],
        "quart": ["quarts"],
        "gallon": ["gallons", "gal"],
        "m/s": ["mps", "meters per second", "meter per second", "metres per second", "متر بر ثانیه"],
        "km/h": ["kph", "kmh", "km/hr", "kilometers per hour", "kilometer per hour", "kilometres per hour", "کیلومتر بر ساعت", "کیلومتر در ساعت"],
        "mph": ["mi/h", "miles per hour", "mile per hour", "مایل بر ساعت", "مایل در ساعت"],
        "kn": ["knot", "knots", "گره"],
        "s": ["sec", "secs", "second", "seconds", "ثانیه"],
        "min": ["mins", "minute", "minutes", "دقیقه", "daghiqe", "daqiqe", "daghighe"],
        "h": ["hr", "hrs", "hour", "hours", "ساعت", "saat"],
        "day": ["days", "روز", "rooz", "ruz"],
        "kb": ["kilobyte", "kilobytes", "کیلوبایت"],
        "mb": ["megabyte", "megabytes", "مگابایت"],
        "gb": ["gigabyte", "gigabytes", "گیگابایت"],
        "tb": ["terabyte", "terabytes", "ترابایت"],
    ]

    private static let aliasMap: [String: ConversionUnit] = {
        var map: [String: ConversionUnit] = [:]
        for unit in ConversionUnit.all {
            let aliases = [unit.id, unit.symbol, unit.name, unit.persianName] + extraAliases[unit.id, default: []]
            for alias in aliases {
                for key in lookupKeys(alias) where map[key] == nil {
                    map[key] = unit
                }
            }
        }
        return map
    }()

    /// Parses unit names like "km", "kilometers", "مایل", "lb", "°C", or "pound".
    public static func parse(_ raw: String) -> ConversionUnit? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for key in lookupKeys(trimmed) {
            if let unit = aliasMap[key] { return unit }
        }
        // Colloquial trailing "ه" or "e", for example "مایله" or "pounde".
        for suffix in ["ه", "e"] where trimmed.lowercased().hasSuffix(suffix) && trimmed.count > suffix.count {
            let base = String(trimmed.dropLast(suffix.count))
            for key in lookupKeys(base) {
                if let unit = aliasMap[key] { return unit }
            }
        }
        return nil
    }

    static func normalizeKey(_ raw: String) -> String {
        let text = raw.lowercased()
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }

    private static func lookupKeys(_ raw: String) -> [String] {
        let key = normalizeKey(raw)
        guard !key.isEmpty else { return [] }
        let compact = key.replacingOccurrences(of: " ", with: "")
        return compact == key ? [key] : [key, compact]
    }
}

/// Pure unit conversion and number formatting.
public enum UnitConverter {
    /// Converts `value` between two units of the same category. Returns `nil`
    /// when the categories differ or the value is not finite.
    public static func convert(_ value: Double, from: ConversionUnit, to: ConversionUnit) -> Double? {
        guard from.category == to.category, value.isFinite else { return nil }
        if from.category == .temperature {
            return convertTemperature(value, from: from.id, to: to.id)
        }
        return value * from.factor / to.factor
    }

    private static func convertTemperature(_ value: Double, from: String, to: String) -> Double? {
        let celsius: Double
        switch from {
        case "c": celsius = value
        case "f": celsius = (value - 32) * 5 / 9
        case "k": celsius = value - 273.15
        default: return nil
        }
        switch to {
        case "c": return celsius
        case "f": return celsius * 9 / 5 + 32
        case "k": return celsius + 273.15
        default: return nil
        }
    }

    /// Formats a result with up to 4 significant digits, trimming trailing zeros.
    public static func formatNumber(_ value: Double) -> String {
        guard value.isFinite else { return "\(value)" }
        if value == 0 { return "0" }
        let magnitude = Int(floor(log10(abs(value))))
        let decimals = max(0, min(6, 4 - magnitude - 1))
        var text = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}
