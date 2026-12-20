import Foundation
import SteveCore

/// Live information: rain alerts, driving traffic, currency rates, and stock prices.
public struct LiveInfoTool: SteveTool {
    public let id = "live_info"
    public let name = "live_info"
    public let description = "Get live information: rain alerts and precipitation forecasts (action rain, optional location and when: next_24_hours, today, or tomorrow), driving traffic and travel time (action traffic, destination required, origin optional and defaults to the user's current location), currency exchange rates (action exchange_rate, from, to, optional amount), and stock prices (action stock_price, symbol). Use when the user asks about rain, an umbrella, traffic or commute time, exchange rates or currency prices, or stock prices."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["rain", "traffic", "exchange_rate", "stock_price"]
                ),
                "location": .string("For rain: city or place name. Leave empty to use the current location."),
                "when": .string("For rain: next_24_hours, today, or tomorrow. Defaults to next_24_hours.", enumValues: ["next_24_hours", "today", "tomorrow"]),
                "origin": .string("For traffic: starting address or place. Leave empty to use the current location."),
                "destination": .string("For traffic: destination address or place."),
                "from": .string("For exchange_rate: source currency code or name, for example USD or euro."),
                "to": .string("For exchange_rate: target currency code or name, for example EUR or dollar."),
                "amount": .number("For exchange_rate: amount to convert. Defaults to 1."),
                "symbol": .string("For stock_price: ticker symbol or company name, for example AAPL or Apple."),
            ],
            required: ["action"]
        )
    }

    private let rainProvider: any RainForecastProviding
    private let trafficRouter: any TrafficRouting
    private let exchangeProvider: any ExchangeRateProviding
    private let stockProvider: any StockQuoteProviding
    private let now: @Sendable () -> Date

    public init(
        rainProvider: any RainForecastProviding = OpenMeteoRainProvider(),
        trafficRouter: any TrafficRouting = MapKitTrafficRouter(),
        exchangeProvider: any ExchangeRateProviding = OpenExchangeRateProvider(),
        stockProvider: any StockQuoteProviding = YahooStockQuoteProvider(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.rainProvider = rainProvider
        self.trafficRouter = trafficRouter
        self.exchangeProvider = exchangeProvider
        self.stockProvider = stockProvider
        self.now = now
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "rain":
            return await rain(arguments)
        case "traffic":
            return await traffic(arguments)
        case "exchange_rate", "currency", "exchange":
            return await exchangeRate(arguments)
        case "stock_price", "stock":
            return await stockPrice(arguments)
        default:
            return .failure("Unknown live info action '\(action)'. Use rain, traffic, exchange_rate, or stock_price.")
        }
    }

    // MARK: - Rain

    private func rain(_ arguments: [String: SendableValue]) async -> ToolOutput {
        var window = RainWindow.next24Hours
        if let rawWhen = arguments.optionalString("when")?.trimmingCharacters(in: .whitespacesAndNewlines), !rawWhen.isEmpty {
            guard let parsed = RainWindow(rawText: rawWhen) else {
                return .failure("Use when: today, tomorrow, or next_24_hours.")
            }
            window = parsed
        }
        let rawLocation = arguments.optionalString("location")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let location: String? = rawLocation.isEmpty ? nil : rawLocation
        do {
            let forecast = try await rainProvider.rainForecast(location: location, window: window, now: now())
            return .success(forecast.summary, metadata: [
                "location": forecast.location,
                "window": forecast.window.rawValue,
                "chance": String(forecast.chancePercent),
                "mm": String(forecast.totalMm),
                "hasAlert": forecast.hasAlert ? "true" : "false",
                "peakHour": forecast.peakHour ?? "",
                "summary": forecast.summary,
                "source": "Open-Meteo",
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't check rain right now: \(error.localizedDescription)")
        }
    }

    // MARK: - Traffic

    private func traffic(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let rawDestination = arguments.optionalString("destination")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawDestination.isEmpty else {
            return .failure("Tell me where you're driving to.")
        }
        let rawOrigin = arguments.optionalString("origin")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let origin: String? = rawOrigin.isEmpty ? nil : rawOrigin
        do {
            let report = try await trafficRouter.drivingRoute(from: origin, to: rawDestination, now: now())
            return .success(report.summary, metadata: [
                "origin": report.origin,
                "destination": report.destination,
                "minutes": String(report.travelMinutes),
                "distanceKm": String(report.distanceKm),
                "level": report.level,
                "summary": report.summary,
                "source": report.source,
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't check traffic right now: \(error.localizedDescription)")
        }
    }

    // MARK: - Currency

    private func exchangeRate(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let rawFrom = arguments.optionalString("from"), !rawFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure("Tell me which currency to convert from, for example USD or euro.")
        }
        guard let rawTo = arguments.optionalString("to"), !rawTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure("Tell me which currency to convert to, for example EUR or Iranian rial.")
        }
        guard let from = CurrencyCatalog.code(for: rawFrom) else {
            return .failure("I don't know the currency '\(rawFrom)'. Try USD, EUR, GBP, IRR, AED, TRY, or another common currency.")
        }
        guard let to = CurrencyCatalog.code(for: rawTo) else {
            return .failure("I don't know the currency '\(rawTo)'. Try USD, EUR, GBP, IRR, AED, TRY, or another common currency.")
        }
        var amount = 1.0
        if let value = arguments.optionalDouble("amount") {
            amount = value
        } else if let rawAmount = arguments.optionalString("amount"), let parsed = Double(rawAmount) {
            amount = parsed
        }
        guard amount.isFinite, amount >= 0 else {
            return .failure("Tell me a valid amount to convert.")
        }
        do {
            let quote = try await exchangeProvider.exchangeRate(from: from, to: to)
            let converted = amount * quote.rate
            let amountText = Self.formatCurrency(amount)
            let rateText = Self.formatCurrency(quote.rate)
            let convertedText = Self.formatCurrency(converted)
            let baseName = CurrencyCatalog.englishName(for: quote.base)
            let quoteName = CurrencyCatalog.englishName(for: quote.quote)
            var content: String
            if amount == 1 {
                content = "1 \(quote.base) (\(baseName)) is about \(rateText) \(quote.quote) (\(quoteName))."
            } else {
                content = "\(amountText) \(quote.base) is about \(convertedText) \(quote.quote). 1 \(quote.base) = \(rateText) \(quote.quote)."
            }
            content += " Source: \(quote.source)."
            return .success(content, metadata: [
                "from": quote.base,
                "to": quote.quote,
                "amount": amountText,
                "amountRaw": String(amount),
                "rate": rateText,
                "rateRaw": String(quote.rate),
                "converted": convertedText,
                "convertedRaw": String(converted),
                "source": quote.source,
                "summary": content,
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't get the exchange rate right now: \(error.localizedDescription)")
        }
    }

    // MARK: - Stocks

    private func stockPrice(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let rawSymbol = arguments.optionalString("symbol")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSymbol.isEmpty else {
            return .failure("Tell me a stock ticker or company name, for example AAPL or Apple.")
        }
        guard let symbol = StockSymbolCatalog.resolve(rawSymbol) else {
            return .failure("I don't recognize the stock symbol '\(rawSymbol)'. Try a ticker like AAPL or a company name like Apple.")
        }
        do {
            let quote = try await stockProvider.quote(for: symbol)
            let priceText = Self.formatPrice(quote.price)
            var content = "\(quote.name) (\(quote.symbol)) is \(priceText) \(quote.currency.uppercased())"
            if let change = quote.changePercent, change.isFinite {
                let direction = change >= 0 ? "up" : "down"
                content += ", \(direction) \(Self.formatPercent(abs(change)))% from the previous close"
            }
            content += ". Source: \(quote.source)."
            return .success(content, metadata: [
                "symbol": quote.symbol,
                "name": quote.name,
                "price": String(quote.price),
                "priceText": priceText,
                "currency": quote.currency.uppercased(),
                "changePercent": quote.changePercent.map { String($0) } ?? "",
                "source": quote.source,
                "summary": content,
            ])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't get the stock price right now: \(error.localizedDescription)")
        }
    }

    // MARK: - Formatting

    static func formatCurrency(_ value: Double) -> String {
        let magnitude = abs(value)
        let digits: Int
        if magnitude >= 1000 {
            digits = 0
        } else if magnitude >= 10 {
            digits = 2
        } else {
            digits = 4
        }
        return decimal(value, maxFractionDigits: digits, grouping: magnitude >= 1000)
    }

    static func formatPrice(_ value: Double) -> String {
        decimal(value, maxFractionDigits: 2, grouping: value >= 1000)
    }

    static func formatPercent(_ value: Double) -> String {
        decimal(value, maxFractionDigits: 2, grouping: false)
    }

    static func decimal(_ value: Double, maxFractionDigits: Int, grouping: Bool) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = grouping
        formatter.groupingSeparator = ","
        formatter.decimalSeparator = "."
        formatter.maximumFractionDigits = maxFractionDigits
        formatter.minimumFractionDigits = 0
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
