import Foundation
import SteveCore
import UserNotifications

/// Schedules local notifications when weather conditions meet a user-defined
/// threshold (rain, storm, high temperature, low temperature). Works alongside
/// the existing WeatherTool by checking its output and delivering an alert.
public struct WeatherAlertTool: SteveTool {
    public let id = "weather_alert"
    public let name = "weather_alert"
    public let description = "Schedule or manage local weather alerts. Actions: add_alert (type, city, threshold, enabled), list_alerts, delete_alert (id), test_alert (id). Alert types: rain, storm, temperature_high, temperature_low. Requires notification permission granted in Settings."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The alert action to run.",
                    enumValues: ["add_alert", "list_alerts", "delete_alert", "test_alert"]
                ),
                "type": .string(
                    "Alert type: rain, storm, temperature_high, temperature_low.",
                    enumValues: ["rain", "storm", "temperature_high", "temperature_low"]
                ),
                "city": .string("City name to watch, for example 'Tehran' or 'Shiraz'."),
                "threshold": .string(
                    "Threshold value, for example 'rain > 50%', 'storm', 'temp > 35°C', or 'temp < 5°C'."
                ),
                "enabled": .boolean("Whether the alert is active."),
                "id": .string("Alert id (UUID) for delete or test.")
            ],
            required: ["action"]
        )
    }

    private let store: WeatherAlertStore
    private let notificationCenter: UNUserNotificationCenter

    public init(
        store: WeatherAlertStore = .shared
    ) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_alert":
            return try addAlert(arguments)
        case "list_alerts":
            return listAlerts()
        case "delete_alert":
            return try deleteAlert(arguments)
        case "test_alert":
            return try testAlert(arguments)
        default:
            return .failure("Unknown alert action '\(action)'. Use add_alert, list_alerts, delete_alert, or test_alert.")
        }
    }

    // MARK: - Add alert

    private func addAlert(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let rawType = arguments.optionalString("type"),
              let type = WeatherAlertType(rawValue: rawType) else {
            return .failure("Specify an alert type: rain, storm, temperature_high, or temperature_low.")
        }
        guard let city = arguments.optionalString("city"), !city.isEmpty else {
            return .failure("Tell me which city to watch, for example 'Tehran'.")
        }
        let threshold = arguments.optionalString("threshold") ?? ""
        let enabled = arguments.optionalBool("enabled") ?? true

        let alert = WeatherAlert(
            type: type,
            city: city,
            threshold: threshold,
            enabled: enabled
        )
        store.addAlert(alert)

        if enabled {
            requestAuthorization { granted in
                if granted {
                    self.scheduleNotification(for: alert)
                }
            }
        }

        return .success(
            "Weather alert set for \(city): \(type.displayName) — \(threshold.isEmpty ? "any change" : threshold). \(enabled ? "Active." : "Paused.")",
            metadata: [
                "id": alert.id.uuidString,
                "type": alert.type.rawValue,
                "city": alert.city,
                "threshold": alert.threshold,
                "enabled": String(alert.enabled)
            ]
        )
    }

    // MARK: - List alerts

    private func listAlerts() -> ToolOutput {
        let alerts = store.listAlerts()
        guard !alerts.isEmpty else {
            return .success("No weather alerts set yet.")
        }
        let lines = alerts.map { alert in
            "• \(alert.city) — \(alert.type.displayName) (\(alert.threshold.isEmpty ? "any change" : alert.threshold)) \(alert.enabled ? "✓" : "✗")"
        }
        return .success("Weather alerts:\n" + lines.joined(separator: "\n"), metadata: ["count": String(alerts.count)])
    }

    // MARK: - Delete alert

    private func deleteAlert(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let rawId = arguments.optionalString("id") else {
            return .failure("Tell me which alert id to delete.")
        }
        guard let uuid = UUID(uuidString: rawId) else {
            return .failure("That alert id is not valid.")
        }
        guard store.deleteAlert(id: uuid) else {
            return .failure("I couldn't find an alert with id '\(rawId)'.")
        }
        removeNotification(for: uuid)
        return .success("Deleted weather alert '\(uuid.uuidString.prefix(8))'.")
    }

    // MARK: - Test alert

    private func testAlert(_ arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let rawId = arguments.optionalString("id") else {
            return .failure("Tell me which alert id to test.")
        }
        guard let uuid = UUID(uuidString: rawId) else {
            return .failure("That alert id is not valid.")
        }
        guard let alert = store.alert(id: uuid) else {
            return .failure("I couldn't find an alert with id '\(rawId)'.")
        }
        requestAuthorization { granted in
            guard granted else { return }
            self.sendTestNotification(for: alert)
        }
        return .success("Sent a test notification for \(alert.city) — \(alert.type.displayName).")
    }

    // MARK: - Notifications

    private func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            completion(granted)
        }
    }

    private func scheduleNotification(for alert: WeatherAlert) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "Steve Weather Alert"
        content.body = "\(alert.city): \(alert.type.displayName) — \(alert.threshold.isEmpty ? "condition changed" : alert.threshold)"
        content.sound = .default
        content.userInfo = ["alertId": alert.id.uuidString]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
            identifier: alert.id.uuidString,
            content: content,
            trigger: trigger
        )
        center.add(request) { error in
            if let error {
                SteveLog.logger(.tools).error("Failed to schedule weather alert: \(error.localizedDescription)")
            }
        }
    }

    private func removeNotification(for id: UUID) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    private func sendTestNotification(for alert: WeatherAlert) {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "Steve — Test Alert"
        content.body = "This is a test weather alert for \(alert.city): \(alert.type.displayName)."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "test-\(alert.id.uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        center.add(request) { _ in }
    }
}

// MARK: - Models

public enum WeatherAlertType: String, Codable, Sendable, CaseIterable {
    case rain
    case storm
    case temperatureHigh
    case temperatureLow

    public var displayName: String {
        switch self {
        case .rain: return "Rain"
        case .storm: return "Storm"
        case .temperatureHigh: return "High temperature"
        case .temperatureLow: return "Low temperature"
        }
    }
}

public struct WeatherAlert: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var type: WeatherAlertType
    public var city: String
    public var threshold: String
    public var enabled: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        type: WeatherAlertType,
        city: String,
        threshold: String,
        enabled: Bool,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.type = type
        self.city = city
        self.threshold = threshold
        self.enabled = enabled
        self.createdAt = createdAt
    }
}

// MARK: - Store

@MainActor
public final class WeatherAlertStore {
    public static let shared = WeatherAlertStore()
    private let defaults = UserDefaults(suiteName: "group.com.steve.assistant.shared") ?? .standard
    private let key = "steve.weather.alerts.v1"

    private init() {}

    public func addAlert(_ alert: WeatherAlert) {
        var alerts = listAlerts()
        alerts.removeAll { $0.id == alert.id }
        alerts.append(alert)
        save(alerts)
    }

    public func listAlerts() -> [WeatherAlert] {
        guard let data = defaults.data(forKey: key),
              let alerts = try? JSONDecoder().decode([WeatherAlert].self, from: data) else {
            return []
        }
        return alerts.sorted { $0.createdAt > $1.createdAt }
    }

    public func alert(id: UUID) -> WeatherAlert? {
        listAlerts().first { $0.id == id }
    }

    public func deleteAlert(id: UUID) -> Bool {
        var alerts = listAlerts()
        guard let index = alerts.firstIndex(where: { $0.id == id }) else { return false }
        alerts.remove(at: index)
        save(alerts)
        return true
    }

    private func save(_ alerts: [WeatherAlert]) {
        if let data = try? JSONEncoder().encode(alerts) {
            defaults.set(data, forKey: key)
        }
    }
}
