import Foundation
import CoreLocation
import SteveCore
#if canImport(WeatherKit)
import WeatherKit
#endif

public struct GeoCoordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct WeatherReport: Codable, Hashable, Sendable {
    public var city: String
    public var temperatureC: Double
    public var apparentC: Double
    public var condition: String
    public var humidityPercent: Int
    public var windKph: Double
    public var highC: Double?
    public var lowC: Double?
    public var isFallback: Bool
    public var note: String?

    public init(
        city: String,
        temperatureC: Double,
        apparentC: Double,
        condition: String,
        humidityPercent: Int,
        windKph: Double,
        highC: Double? = nil,
        lowC: Double? = nil,
        isFallback: Bool = false,
        note: String? = nil
    ) {
        self.city = city
        self.temperatureC = temperatureC
        self.apparentC = apparentC
        self.condition = condition
        self.humidityPercent = humidityPercent
        self.windKph = windKph
        self.highC = highC
        self.lowC = lowC
        self.isFallback = isFallback
        self.note = note
    }

    /// A concise spoken summary of the report.
    public var spokenSummary: String {
        var parts: [String] = []
        parts.append("Weather in \(city): \(condition), \(Self.format(temperatureC))°C, feels like \(Self.format(apparentC))°C")
        if let highC, let lowC {
            parts.append("High \(Self.format(highC))°, low \(Self.format(lowC))°")
        }
        parts.append("Humidity \(humidityPercent)%")
        parts.append("Wind \(Self.format(windKph)) km/h")
        if let note, !note.isEmpty {
            parts.append(note)
        }
        return parts.joined(separator: ". ") + "."
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.0f", value)
    }
}

public protocol WeatherProviding: Sendable {
    func currentWeather(at coordinate: GeoCoordinate) async throws -> WeatherReport
}

public protocol LocationProviding: Sendable {
    func currentLocation() async throws -> GeoCoordinate
}

public protocol GeocodingProviding: Sendable {
    func coordinate(for placeName: String) async throws -> GeoCoordinate
}

/// Live weather from WeatherKit.
public struct WeatherKitWeatherService: WeatherProviding {
    public init() {}

    public func currentWeather(at coordinate: GeoCoordinate) async throws -> WeatherReport {
        #if canImport(WeatherKit)
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let weather = try await WeatherService.shared.weather(for: location)
        let current = weather.currentWeather
        let daily = weather.dailyForecast
        return WeatherReport(
            city: "your location",
            temperatureC: current.temperature.converted(to: .celsius).value,
            apparentC: current.apparentTemperature.converted(to: .celsius).value,
            condition: Self.humanize(String(describing: current.condition)),
            humidityPercent: Int((current.humidity * 100).rounded()),
            windKph: current.wind.speed.converted(to: .kilometersPerHour).value,
            highC: daily.first?.highTemperature.converted(to: .celsius).value,
            lowC: daily.first?.lowTemperature.converted(to: .celsius).value,
            isFallback: false,
            note: nil
        )
        #else
        throw ToolExecutionError.notAvailable("WeatherKit is not available on this platform.")
        #endif
    }

    static func humanize(_ condition: String) -> String {
        var result = ""
        for character in condition {
            if character.isUppercase && !result.isEmpty {
                result.append(" ")
            }
            result.append(character)
        }
        return result.prefix(1).uppercased() + result.dropFirst()
    }
}

/// Deterministic simulated weather used when WeatherKit is not provisioned.
public struct SimulatedWeatherService: WeatherProviding {
    public init() {}

    public func currentWeather(at coordinate: GeoCoordinate) async throws -> WeatherReport {
        let latitudePart = Int((abs(coordinate.latitude) * 10).rounded())
        let longitudePart = Int((abs(coordinate.longitude) * 10).rounded())
        let seed = (latitudePart + longitudePart) % 97
        let conditions = ["Partly Cloudy", "Clear", "Light Breeze", "Overcast"]
        let temperature = 16.0 + Double(seed % 12)
        return WeatherReport(
            city: "your location",
            temperatureC: temperature,
            apparentC: temperature - 0.5,
            condition: conditions[seed % conditions.count],
            humidityPercent: 40 + seed % 25,
            windKph: 6 + Double(seed % 10),
            highC: temperature + 3,
            lowC: temperature - 4,
            isFallback: true,
            note: "Simulated data."
        )
    }
}

/// Converts city names to coordinates with `CLGeocoder`.
public struct DefaultGeocoder: GeocodingProviding {
    public init() {}

    public func coordinate(for placeName: String) async throws -> GeoCoordinate {
        let placemarks = try await CLGeocoder().geocodeAddressString(placeName)
        guard let location = placemarks.first?.location else {
            throw ToolExecutionError.invalidArgument("I couldn't find a place called '\(placeName)'.")
        }
        return GeoCoordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
    }
}

/// Requests the device's current location via `CLLocationManager`.
@MainActor
public final class DeviceLocationProvider: NSObject, LocationProviding, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<GeoCoordinate, Error>?

    public override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    public func currentLocation() async throws -> GeoCoordinate {
        if continuation != nil {
            throw ToolExecutionError.executionFailed("A location request is already in progress.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse:
                manager.requestLocation()
            case .denied, .restricted:
                finish(.failure(ToolExecutionError.permissionDenied("Location access is off. Allow location access or tell me a city name.")))
            @unknown default:
                manager.requestLocation()
            }
        }
    }

    private func finish(_ result: Result<GeoCoordinate, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    private func authorizationChanged() {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(.failure(ToolExecutionError.permissionDenied("Location access is off. Allow location access or tell me a city name.")))
        default:
            break
        }
    }

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.authorizationChanged()
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last.map {
            GeoCoordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
        }
        Task { @MainActor [weak self] in
            if let coordinate {
                self?.finish(.success(coordinate))
            } else {
                self?.finish(.failure(ToolExecutionError.executionFailed("Location is not available.")))
            }
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.finish(.failure(ToolExecutionError.executionFailed(message)))
        }
    }
}

/// Answers weather questions using WeatherKit, with a labeled simulated fallback
/// when the WeatherKit capability is not yet provisioned.
public struct WeatherTool: SteveTool {
    public let id = "weather"
    public let name = "get_weather"
    public let description = "Get the current weather and today's high and low temperature for a city or the user's current location."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "city": .string("City name such as 'San Francisco' or 'Tehran'. Leave empty to use the current location.")
            ],
            required: []
        )
    }

    private let weatherService: any WeatherProviding
    private let locationProvider: (any LocationProviding)?
    private let geocoder: any GeocodingProviding
    private let fallbackService: any WeatherProviding
    private let publishWidgetSnapshot: Bool

    public init(
        weatherService: any WeatherProviding = WeatherKitWeatherService(),
        locationProvider: (any LocationProviding)? = nil,
        geocoder: any GeocodingProviding = DefaultGeocoder(),
        fallbackService: any WeatherProviding = SimulatedWeatherService(),
        publishWidgetSnapshot: Bool = false
    ) {
        self.weatherService = weatherService
        self.locationProvider = locationProvider
        self.geocoder = geocoder
        self.fallbackService = fallbackService
        self.publishWidgetSnapshot = publishWidgetSnapshot
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let city = arguments.optionalString("city")

        let coordinate: GeoCoordinate
        let resolvedName: String
        do {
            if let city {
                coordinate = try await geocoder.coordinate(for: city)
                resolvedName = city
            } else {
                coordinate = try await resolveLocation()
                resolvedName = "your location"
            }
        } catch let error as ToolExecutionError {
            if city == nil {
                return .failure("I need a city name or location access to check the weather. \(error.localizedDescription)")
            }
            return .failure(error.localizedDescription)
        } catch {
            if let city {
                return .failure("I couldn't find '\(city)'. \(error.localizedDescription)")
            }
            return .failure("I need a city name or location access to check the weather. \(error.localizedDescription)")
        }

        do {
            var report = try await weatherService.currentWeather(at: coordinate)
            report.city = resolvedName
            publishWidget(report)
            return .success(
                report.spokenSummary,
                metadata: ["source": report.isFallback ? "fallback" : "weatherkit", "isFallback": report.isFallback ? "true" : "false"]
            )
        } catch {
            // TODO: [Production Asset] WeatherKit needs the WeatherKit capability and a provisioning
            // profile from an Apple Developer team. Until it is provisioned, return a clearly labeled
            // simulated report so conversations still finish end to end.
            var report = try await fallbackService.currentWeather(at: coordinate)
            report.city = resolvedName
            report.note = "Simulated data because live weather is unavailable right now."
            publishWidget(report)
            return .success(
                report.spokenSummary,
                metadata: ["source": "fallback", "isFallback": "true", "error": error.localizedDescription]
            )
        }
    }

    private func publishWidget(_ report: WeatherReport) {
        guard publishWidgetSnapshot else { return }
        let summary = report.spokenSummary
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return }
        SteveSharedStorage.updateWidgetSnapshot(weather: String(summary.prefix(140)))
    }

    private func resolveLocation() async throws -> GeoCoordinate {
        if let locationProvider {
            return try await locationProvider.currentLocation()
        }
        let provider = await MainActor.run { DeviceLocationProvider() }
        return try await provider.currentLocation()
    }
}
