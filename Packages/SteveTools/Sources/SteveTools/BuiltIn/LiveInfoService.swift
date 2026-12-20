import Foundation
import CoreLocation
import MapKit
import SteveCore

// MARK: - Rain forecast

/// Time window for a rain forecast.
public enum RainWindow: String, Codable, Hashable, Sendable {
    case next24Hours = "next_24_hours"
    case today
    case tomorrow

    public init?(rawText: String) {
        switch rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "next_24_hours", "next 24 hours", "next24", "24h", "next":
            self = .next24Hours
        case "today", "tonight":
            self = .today
        case "tomorrow":
            self = .tomorrow
        default:
            return nil
        }
    }
}

/// A rain forecast with a clear alert flag.
public struct RainForecast: Codable, Hashable, Sendable {
    public var location: String
    public var window: RainWindow
    public var chancePercent: Int
    public var totalMm: Double
    public var peakHour: String?
    public var hasAlert: Bool
    public var summary: String

    public init(
        location: String,
        window: RainWindow,
        chancePercent: Int,
        totalMm: Double,
        peakHour: String? = nil,
        hasAlert: Bool,
        summary: String
    ) {
        self.location = location
        self.window = window
        self.chancePercent = chancePercent
        self.totalMm = totalMm
        self.peakHour = peakHour
        self.hasAlert = hasAlert
        self.summary = summary
    }
}

public protocol RainForecastProviding: Sendable {
    func rainForecast(location: String?, window: RainWindow, now: Date) async throws -> RainForecast
}

/// Live rain forecast from Open-Meteo (no API key needed).
public struct OpenMeteoRainProvider: RainForecastProviding {
    private let session: URLSession
    private let geocoder: any GeocodingProviding
    private let locationProvider: (any LocationProviding)?

    public init(
        session: URLSession = .shared,
        geocoder: any GeocodingProviding = DefaultGeocoder(),
        locationProvider: (any LocationProviding)? = nil
    ) {
        self.session = session
        self.geocoder = geocoder
        self.locationProvider = locationProvider
    }

    public func rainForecast(location: String?, window: RainWindow, now: Date) async throws -> RainForecast {
        let requested = location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let coordinate: GeoCoordinate
        let resolvedName: String
        if !requested.isEmpty {
            do {
                coordinate = try await geocoder.coordinate(for: requested)
            } catch {
                throw ToolExecutionError.invalidArgument("I couldn't find a place called '\(requested)'.")
            }
            resolvedName = requested
        } else {
            do {
                coordinate = try await resolveLocation()
            } catch let error as ToolExecutionError {
                throw error
            } catch {
                throw ToolExecutionError.executionFailed("I need a city name or location access to check rain. \(error.localizedDescription)")
            }
            resolvedName = "your location"
        }

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", coordinate.longitude)),
            URLQueryItem(name: "hourly", value: "precipitation_probability,precipitation"),
            URLQueryItem(name: "forecast_hours", value: "24"),
            URLQueryItem(name: "daily", value: "precipitation_probability_max,precipitation_sum"),
            URLQueryItem(name: "forecast_days", value: "2"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        guard let url = components?.url else {
            throw ToolExecutionError.invalidArgument("The rain forecast request is not valid.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolExecutionError.executionFailed("The rain forecast service did not respond.")
        }
        return try Self.parse(data: data, location: resolvedName, window: window, now: now)
    }

    private func resolveLocation() async throws -> GeoCoordinate {
        if let locationProvider {
            return try await locationProvider.currentLocation()
        }
        let provider = await MainActor.run { DeviceLocationProvider() }
        return try await provider.currentLocation()
    }

    struct Response: Decodable {
        struct Hourly: Decodable {
            let time: [String]?
            let precipitation_probability: [Double?]?
            let precipitation: [Double?]?
        }
        struct Daily: Decodable {
            let time: [String]?
            let precipitation_probability_max: [Double?]?
            let precipitation_sum: [Double?]?
        }
        let hourly: Hourly?
        let daily: Daily?
    }

    static func parse(data: Data, location: String, window: RainWindow, now: Date) throws -> RainForecast {
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ToolExecutionError.executionFailed("I couldn't read the rain forecast from Open-Meteo.")
        }
        let times = decoded.hourly?.time ?? []
        let probs = decoded.hourly?.precipitation_probability ?? []
        let precip = decoded.hourly?.precipitation ?? []
        let dailyTimes = decoded.daily?.time ?? []
        let dailyProbs = decoded.daily?.precipitation_probability_max ?? []
        let dailySums = decoded.daily?.precipitation_sum ?? []

        func value(_ array: [Double?], _ index: Int) -> Double {
            index < array.count ? (array[index] ?? 0) : 0
        }

        var chance: Double = 0
        var total: Double = 0
        var peakHour: String?
        var peakHourChance: Double = -1

        switch window {
        case .next24Hours:
            for index in times.indices {
                let probability = value(probs, index)
                chance = max(chance, probability)
                total += value(precip, index)
                if probability > peakHourChance {
                    peakHourChance = probability
                    peakHour = Self.hourLabel(times[index])
                }
            }
        case .today, .tomorrow:
            let dayIndex = window == .today ? 0 : 1
            if dayIndex < dailyTimes.count {
                chance = value(dailyProbs, dayIndex)
                total = value(dailySums, dayIndex)
            }
            if dayIndex < dailyTimes.count {
                let prefix = dailyTimes[dayIndex]
                for index in times.indices where times[index].hasPrefix(prefix) {
                    let probability = value(probs, index)
                    if probability > peakHourChance {
                        peakHourChance = probability
                        peakHour = Self.hourLabel(times[index])
                    }
                }
            }
            _ = now
        }

        let chanceInt = min(100, max(0, Int(chance.rounded())))
        let totalRounded = (total * 10).rounded() / 10
        let hasAlert = chanceInt >= 60 || (chanceInt >= 40 && totalRounded >= 1)
        let whenPhrase: String
        switch window {
        case .next24Hours:
            whenPhrase = " in the next 24 hours"
        case .today:
            whenPhrase = " today"
        case .tomorrow:
            whenPhrase = " tomorrow"
        }
        let mmText = Self.formatMm(totalRounded)
        var summary: String
        if hasAlert {
            summary = "Rain alert for \(location): up to \(chanceInt)% chance\(whenPhrase), about \(mmText) mm expected."
            if let peakHour, chanceInt > 0 {
                summary += " Highest chance around \(peakHour) local time."
            }
        } else if chanceInt > 0 {
            summary = "No rain alert for \(location): the highest chance\(whenPhrase) is \(chanceInt)%."
        } else {
            summary = "No rain expected for \(location)\(whenPhrase)."
        }
        if peakHourChance <= 0 {
            peakHour = nil
        }
        return RainForecast(
            location: location,
            window: window,
            chancePercent: chanceInt,
            totalMm: totalRounded,
            peakHour: peakHour,
            hasAlert: hasAlert,
            summary: summary
        )
    }

    static func hourLabel(_ timestamp: String) -> String? {
        guard let marker = timestamp.firstIndex(of: "T") else { return nil }
        let rest = timestamp[timestamp.index(after: marker)...]
        let hourPart = rest.prefix(2)
        guard hourPart.count == 2, Int(hourPart) != nil else { return nil }
        return String(hourPart) + ":00"
    }

    static func formatMm(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.000001 {
            return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded)
    }
}

// MARK: - Traffic

/// A driving route estimate with a simple traffic level.
public struct TrafficReport: Codable, Hashable, Sendable {
    public var origin: String
    public var destination: String
    public var travelMinutes: Int
    public var distanceKm: Double
    /// "light", "moderate", or "heavy" based on average speed.
    public var level: String
    public var routeName: String?
    public var summary: String
    public var source: String

    public init(
        origin: String,
        destination: String,
        travelMinutes: Int,
        distanceKm: Double,
        level: String,
        routeName: String? = nil,
        summary: String,
        source: String = "Apple Maps"
    ) {
        self.origin = origin
        self.destination = destination
        self.travelMinutes = travelMinutes
        self.distanceKm = distanceKm
        self.level = level
        self.routeName = routeName
        self.summary = summary
        self.source = source
    }
}

public protocol TrafficRouting: Sendable {
    /// `origin` nil means the user's current location.
    func drivingRoute(from origin: String?, to destination: String, now: Date) async throws -> TrafficReport
}

/// Apple Maps driving directions via `MKDirections`.
public struct MapKitTrafficRouter: TrafficRouting {
    private let locationProvider: (any LocationProviding)?

    public init(locationProvider: (any LocationProviding)? = nil) {
        self.locationProvider = locationProvider
    }

    public func drivingRoute(from origin: String?, to destination: String, now: Date) async throws -> TrafficReport {
        let dest = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty else {
            throw ToolExecutionError.invalidArgument("Tell me where you're driving to.")
        }
        let requestedOrigin = origin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let originPlacemark: CLPlacemark
        var originLabel = "your location"
        if !requestedOrigin.isEmpty {
            do {
                guard let placemark = try await CLGeocoder().geocodeAddressString(requestedOrigin).first else {
                    throw ToolExecutionError.invalidArgument("I couldn't find a place called '\(requestedOrigin)'.")
                }
                originPlacemark = placemark
            } catch let error as ToolExecutionError {
                throw error
            } catch {
                throw ToolExecutionError.invalidArgument("I couldn't find a place called '\(requestedOrigin)'.")
            }
            originLabel = requestedOrigin
        } else {
            let coordinate: GeoCoordinate
            do {
                coordinate = try await resolveLocation()
            } catch let error as ToolExecutionError {
                throw error
            } catch {
                throw ToolExecutionError.executionFailed("I need a starting point or location access to check traffic. \(error.localizedDescription)")
            }
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            if let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location),
               let name = placemarks.first?.locality ?? placemarks.first?.name,
               !name.isEmpty {
                originLabel = name
            }
            originPlacemark = MKPlacemark(coordinate: location.coordinate)
        }

        let destPlacemark: CLPlacemark
        do {
            guard let placemark = try await CLGeocoder().geocodeAddressString(dest).first else {
                throw ToolExecutionError.invalidArgument("I couldn't find a destination called '\(dest)'.")
            }
            destPlacemark = placemark
        } catch let error as ToolExecutionError {
            throw error
        } catch {
            throw ToolExecutionError.invalidArgument("I couldn't find a destination called '\(dest)'.")
        }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(placemark: originPlacemark))
        request.destination = MKMapItem(placemark: MKPlacemark(placemark: destPlacemark))
        request.transportType = .automobile
        request.departureDate = now

        do {
            let response = try await MKDirections(request: request).calculate()
            guard let route = response.routes.first else {
                throw ToolExecutionError.notAvailable("I couldn't find a driving route from \(originLabel) to \(dest).")
            }
            let minutes = max(1, Int((route.expectedTravelTime / 60).rounded()))
            let distanceKm = (route.distance / 1000 * 10).rounded() / 10
            let speed = distanceKm / (Double(minutes) / 60)
            let level: String
            if speed < 18 {
                level = "heavy"
            } else if speed < 35 {
                level = "moderate"
            } else {
                level = "light"
            }
            let levelText: String
            switch level {
            case "heavy": levelText = "heavy"
            case "moderate": levelText = "moderate"
            default: levelText = "light"
            }
            var summary = "Driving from \(originLabel) to \(dest) takes about \(minutes) minutes (\(Self.formatKm(distanceKm)) km) with current traffic."
            if !route.name.isEmpty {
                summary += " Route: \(route.name)."
            }
            summary += " Traffic looks \(levelText) (average about \(Int(speed.rounded())) km/h)."
            return TrafficReport(
                origin: originLabel,
                destination: dest,
                travelMinutes: minutes,
                distanceKm: distanceKm,
                level: level,
                routeName: route.name.isEmpty ? nil : route.name,
                summary: summary,
                source: "Apple Maps"
            )
        } catch let error as MKError {
            if error.code == .directionsNotFound {
                throw ToolExecutionError.notAvailable("I couldn't find a driving route from \(originLabel) to \(dest). Apple Maps may not have driving directions for that area.")
            }
            throw ToolExecutionError.executionFailed("I couldn't calculate the drive: \(error.localizedDescription)")
        } catch let error as ToolExecutionError {
            throw error
        } catch {
            throw ToolExecutionError.executionFailed("I couldn't calculate the drive: \(error.localizedDescription)")
        }
    }

    private func resolveLocation() async throws -> GeoCoordinate {
        if let locationProvider {
            return try await locationProvider.currentLocation()
        }
        let provider = await MainActor.run { DeviceLocationProvider() }
        return try await provider.currentLocation()
    }

    static func formatKm(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.000001 {
            return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

// MARK: - Currency

public struct CurrencyInfo: Hashable, Sendable {
    public let code: String
    public let name: String
    public let persianName: String
    public let aliases: [String]

    public init(code: String, name: String, persianName: String, aliases: [String]) {
        self.code = code
        self.name = name
        self.persianName = persianName
        self.aliases = aliases
    }
}

/// Common currencies and their English, Persian, and Finglish names.
public enum CurrencyCatalog {
    public static let all: [CurrencyInfo] = [
        CurrencyInfo(code: "USD", name: "US dollar", persianName: "دلار آمریکا", aliases: ["usd", "dollar", "dollars", "us dollar", "us dollars", "دلار", "دلار آمریکا", "دلار امریکا", "dolar", "dollar amrika"]),
        CurrencyInfo(code: "EUR", name: "euro", persianName: "یورو", aliases: ["eur", "euro", "euros", "یورو"]),
        CurrencyInfo(code: "GBP", name: "British pound", persianName: "پوند انگلیس", aliases: ["gbp", "pound", "pounds", "british pound", "پوند", "پوند انگلیس"]),
        CurrencyInfo(code: "IRR", name: "Iranian rial", persianName: "ریال ایران", aliases: ["irr", "rial", "rials", "iranian rial", "ریال", "ریال ایران"]),
        CurrencyInfo(code: "AED", name: "UAE dirham", persianName: "درهم امارات", aliases: ["aed", "dirham", "dirhams", "درهم", "درهم امارات"]),
        CurrencyInfo(code: "TRY", name: "Turkish lira", persianName: "لیر ترکیه", aliases: ["try", "lira", "turkish lira", "لیر", "لیر ترکیه"]),
        CurrencyInfo(code: "JPY", name: "Japanese yen", persianName: "ین ژاپن", aliases: ["jpy", "yen", "ین", "ین ژاپن"]),
        CurrencyInfo(code: "CNY", name: "Chinese yuan", persianName: "یوان چین", aliases: ["cny", "yuan", "یوان", "یوآن"]),
        CurrencyInfo(code: "CAD", name: "Canadian dollar", persianName: "دلار کانادا", aliases: ["cad", "canadian dollar", "دلار کانادا"]),
        CurrencyInfo(code: "AUD", name: "Australian dollar", persianName: "دلار استرالیا", aliases: ["aud", "australian dollar", "دلار استرالیا"]),
        CurrencyInfo(code: "CHF", name: "Swiss franc", persianName: "فرانک سوئیس", aliases: ["chf", "swiss franc", "franc", "فرانک", "فرانک سوئیس"]),
        CurrencyInfo(code: "SAR", name: "Saudi riyal", persianName: "ریال عربستان", aliases: ["sar", "saudi riyal", "ریال عربستان", "ریال سعودی"]),
        CurrencyInfo(code: "RUB", name: "Russian ruble", persianName: "روبل روسیه", aliases: ["rub", "ruble", "rubles", "روبل", "روبل روسیه"]),
        CurrencyInfo(code: "INR", name: "Indian rupee", persianName: "روپیه هند", aliases: ["inr", "rupee", "rupees", "روپیه", "روپیه هند"]),
    ]

    /// Resolves a currency code or name in English, Persian, or Finglish.
    public static func code(for raw: String) -> String? {
        let needle = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !needle.isEmpty else { return nil }
        for info in all where info.code.lowercased() == needle || info.aliases.contains(needle) {
            return info.code
        }
        return nil
    }

    public static func info(for code: String) -> CurrencyInfo? {
        let upper = code.uppercased()
        return all.first { $0.code == upper }
    }

    public static func englishName(for code: String) -> String {
        info(for: code)?.name ?? code.uppercased()
    }

    public static func persianName(for code: String) -> String {
        info(for: code)?.persianName ?? code.uppercased()
    }
}

public struct ExchangeRateQuote: Codable, Hashable, Sendable {
    public var base: String
    public var quote: String
    public var rate: Double
    public var updatedAt: Date?
    public var source: String

    public init(base: String, quote: String, rate: Double, updatedAt: Date? = nil, source: String) {
        self.base = base
        self.quote = quote
        self.rate = rate
        self.updatedAt = updatedAt
        self.source = source
    }
}

public protocol ExchangeRateProviding: Sendable {
    func exchangeRate(from base: String, to quote: String) async throws -> ExchangeRateQuote
}

/// Live exchange rates from open.er-api.com (no API key needed).
public struct OpenExchangeRateProvider: ExchangeRateProviding {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func exchangeRate(from base: String, to quote: String) async throws -> ExchangeRateQuote {
        let baseCode = base.uppercased()
        let quoteCode = quote.uppercased()
        guard baseCode.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
              quoteCode.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else {
            throw ToolExecutionError.invalidArgument("Use three-letter currency codes like USD, EUR, or IRR.")
        }
        guard let url = URL(string: "https://open.er-api.com/v6/latest/\(baseCode)") else {
            throw ToolExecutionError.invalidArgument("The currency request is not valid.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolExecutionError.executionFailed("The currency service did not respond.")
        }
        return try Self.parse(data: data, base: baseCode, quote: quoteCode)
    }

    struct Response: Decodable {
        let result: String?
        let base_code: String?
        let rates: [String: Double]?
        let time_last_update_unix: Double?
    }

    static func parse(data: Data, base: String, quote: String) throws -> ExchangeRateQuote {
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              decoded.result == "success" || decoded.result == nil,
              let rate = decoded.rates?[quote] else {
            throw ToolExecutionError.executionFailed("The currency service didn't return a \(base) to \(quote) rate.")
        }
        let updated = decoded.time_last_update_unix.map { Date(timeIntervalSince1970: $0) }
        return ExchangeRateQuote(
            base: decoded.base_code ?? base,
            quote: quote,
            rate: rate,
            updatedAt: updated,
            source: "ExchangeRate-API"
        )
    }
}

// MARK: - Stocks

public struct StockQuote: Codable, Hashable, Sendable {
    public var symbol: String
    public var name: String
    public var price: Double
    public var previousClose: Double?
    public var changePercent: Double?
    public var currency: String
    public var marketTime: Date?
    public var source: String

    public init(
        symbol: String,
        name: String,
        price: Double,
        previousClose: Double? = nil,
        changePercent: Double? = nil,
        currency: String,
        marketTime: Date? = nil,
        source: String
    ) {
        self.symbol = symbol
        self.name = name
        self.price = price
        self.previousClose = previousClose
        self.changePercent = changePercent
        self.currency = currency
        self.marketTime = marketTime
        self.source = source
    }
}

public protocol StockQuoteProviding: Sendable {
    func quote(for symbol: String) async throws -> StockQuote
}

/// Maps common company names to stock ticker symbols.
public enum StockSymbolCatalog {
    private static let aliases: [String: String] = [
        "apple": "AAPL", "اپل": "AAPL",
        "tesla": "TSLA", "تسلا": "TSLA",
        "microsoft": "MSFT", "مایکروسافت": "MSFT",
        "nvidia": "NVDA", "انویدیا": "NVDA",
        "amazon": "AMZN", "آمازون": "AMZN",
        "google": "GOOGL", "alphabet": "GOOGL", "گوگل": "GOOGL",
        "meta": "META", "facebook": "META", "متا": "META", "فیسبوک": "META",
        "netflix": "NFLX", "نتفلیکس": "NFLX",
        "amd": "AMD",
        "intel": "INTC", "اینتل": "INTC",
        "boeing": "BA", "بوئینگ": "BA",
        "disney": "DIS", "دیزنی": "DIS",
        "coca cola": "KO", "coca-cola": "KO", "کوکاکولا": "KO",
        "mcdonalds": "MCD", "مک دونالد": "MCD",
        "toyota": "TM", "تویوتا": "TM",
        "samsung": "005930.KS", "سامسونگ": "005930.KS",
    ]

    /// Resolves a company name or ticker. Returns an uppercase symbol.
    public static func resolve(_ raw: String) -> String? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?؟:;\"'«»"))
            .lowercased()
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !cleaned.isEmpty else { return nil }
        if let mapped = aliases[cleaned] {
            return mapped
        }
        let upper = cleaned.uppercased()
        let tickerPattern = #"^[A-Z0-9^][A-Z0-9.\-]{0,9}$"#
        if upper.range(of: tickerPattern, options: .regularExpression) != nil {
            return upper
        }
        return nil
    }
}

/// Live stock quotes from Yahoo Finance's public chart endpoint.
public struct YahooStockQuoteProvider: StockQuoteProviding {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func quote(for symbol: String) async throws -> StockQuote {
        let upper = symbol.uppercased()
        guard upper.range(of: #"^[A-Z0-9^][A-Z0-9.\-]{0,9}$"#, options: .regularExpression) != nil else {
            throw ToolExecutionError.invalidArgument("I don't recognize the stock symbol '\(symbol)'.")
        }
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(upper)")
        components?.queryItems = [
            URLQueryItem(name: "range", value: "1d"),
            URLQueryItem(name: "interval", value: "1d"),
        ]
        guard let url = components?.url else {
            throw ToolExecutionError.invalidArgument("The stock request is not valid.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ToolExecutionError.executionFailed("The stock service did not respond for '\(upper)'.")
        }
        return try Self.parse(data: data, symbol: upper)
    }

    struct Response: Decodable {
        struct Chart: Decodable {
            let result: [Result]?
        }
        struct Result: Decodable {
            let meta: Meta?
        }
        struct Meta: Decodable {
            let symbol: String?
            let currency: String?
            let regularMarketPrice: Double?
            let previousClose: Double?
            let chartPreviousClose: Double?
            let regularMarketTime: Int?
            let shortName: String?
            let longName: String?
        }
        let chart: Chart?
    }

    static func parse(data: Data, symbol: String) throws -> StockQuote {
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              let meta = decoded.chart?.result?.first?.meta,
              let price = meta.regularMarketPrice, price.isFinite else {
            throw ToolExecutionError.notAvailable("I couldn't find a stock quote for '\(symbol)'.")
        }
        let previous = meta.previousClose ?? meta.chartPreviousClose
        var changePercent: Double?
        if let previous, previous > 0 {
            changePercent = (price - previous) / previous * 100
        }
        let name = [meta.longName, meta.shortName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? symbol
        let marketTime = meta.regularMarketTime.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        return StockQuote(
            symbol: meta.symbol?.uppercased() ?? symbol,
            name: name,
            price: price,
            previousClose: previous,
            changePercent: changePercent,
            currency: meta.currency ?? "USD",
            marketTime: marketTime,
            source: "Yahoo Finance"
        )
    }
}
