import Foundation
import SteveCore
#if canImport(HomeKit)
import HomeKit
#endif

/// The kinds of HomeKit accessories Steve can list and control.
public enum HomeDeviceKind: String, Codable, Hashable, Sendable {
    case light
    case thermostat
}

/// A light or thermostat exposed by the Home app.
public struct HomeDevice: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var room: String
    public var kind: HomeDeviceKind
    public var isOn: Bool?
    public var brightnessPercent: Int?
    public var targetTemperatureC: Double?
    public var currentTemperatureC: Double?

    public init(
        id: String,
        name: String,
        room: String,
        kind: HomeDeviceKind,
        isOn: Bool? = nil,
        brightnessPercent: Int? = nil,
        targetTemperatureC: Double? = nil,
        currentTemperatureC: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.room = room
        self.kind = kind
        self.isOn = isOn
        self.brightnessPercent = brightnessPercent
        self.targetTemperatureC = targetTemperatureC
        self.currentTemperatureC = currentTemperatureC
    }
}

/// A scene (action set) in the Home app.
public struct HomeScene: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Abstraction over HomeKit so the tool can be tested without real accessories.
public protocol HomeControlling: Sendable {
    func listDevices(kind: HomeDeviceKind?) async throws -> [HomeDevice]
    func listScenes() async throws -> [HomeScene]
    func setPower(deviceID: String, on: Bool) async throws -> HomeDevice
    func setBrightness(deviceID: String, percent: Int) async throws -> HomeDevice
    func setTemperature(deviceID: String, celsius: Double) async throws -> HomeDevice
    func runScene(id: String) async throws
}

/// Default HomeKit access. HomeKit is available on iPhone and iPad only;
/// the macOS SDK does not provide the framework, so the Mac build reports
/// that HomeKit needs an iPhone or iPad.
public struct HomeKitHomeController: HomeControlling {
    public init() {}

    public func listDevices(kind: HomeDeviceKind?) async throws -> [HomeDevice] {
        #if canImport(HomeKit)
        return try await HomeKitSession.shared.listDevices(kind: kind)
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }

    public func listScenes() async throws -> [HomeScene] {
        #if canImport(HomeKit)
        return try await HomeKitSession.shared.listScenes()
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }

    public func setPower(deviceID: String, on: Bool) async throws -> HomeDevice {
        #if canImport(HomeKit)
        return try await HomeKitSession.shared.setPower(deviceID: deviceID, on: on)
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }

    public func setBrightness(deviceID: String, percent: Int) async throws -> HomeDevice {
        #if canImport(HomeKit)
        return try await HomeKitSession.shared.setBrightness(deviceID: deviceID, percent: percent)
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }

    public func setTemperature(deviceID: String, celsius: Double) async throws -> HomeDevice {
        #if canImport(HomeKit)
        return try await HomeKitSession.shared.setTemperature(deviceID: deviceID, celsius: celsius)
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }

    public func runScene(id: String) async throws {
        #if canImport(HomeKit)
        try await HomeKitSession.shared.runScene(id: id)
        #else
        throw ToolExecutionError.notAvailable("HomeKit control is only available on iPhone and iPad.")
        #endif
    }
}

#if canImport(HomeKit)

/// All HomeKit objects stay on the main actor because HomeKit types are not
/// sendable and HomeKit expects main-thread access.
@MainActor
private final class HomeKitSession: NSObject, HMHomeManagerDelegate {
    static let shared = HomeKitSession()

    private static let permissionMessage = "Home access is off. Turn on Home access for Steve in Settings, under Privacy & Security > HomeKit."

    private var manager: HMHomeManager?
    private var isLoaded = false
    private var loadContinuation: CheckedContinuation<HMHomeManager, Error>?
    private var timeoutTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    // MARK: - Device listing

    func listDevices(kind: HomeDeviceKind?) async throws -> [HomeDevice] {
        do {
            let home = try await primaryHome()
            var devices: [HomeDevice] = []
            for entry in serviceEntries(in: home) {
                guard Self.matches(entry.service.serviceType, kind: kind) else { continue }
                if let device = await makeDevice(service: entry.service, accessory: entry.accessory) {
                    devices.append(device)
                }
            }
            return devices.sorted { ($0.room, $0.name) < ($1.room, $1.name) }
        } catch {
            throw Self.mapError(error)
        }
    }

    func listScenes() async throws -> [HomeScene] {
        do {
            let home = try await primaryHome()
            return home.actionSets
                .map { HomeScene(id: $0.uniqueIdentifier.uuidString, name: $0.name) }
                .sorted { $0.name < $1.name }
        } catch {
            throw Self.mapError(error)
        }
    }

    // MARK: - Device control

    func setPower(deviceID: String, on: Bool) async throws -> HomeDevice {
        do {
            let home = try await primaryHome()
            let entry = try findService(id: deviceID, in: home)
            switch entry.service.serviceType {
            case HMServiceTypeLightbulb:
                guard let power = entry.service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypePowerState }) else {
                    throw ToolExecutionError.notAvailable("That light doesn't support power control.")
                }
                try await power.writeValue(on)
            case HMServiceTypeThermostat:
                guard let mode = entry.service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeTargetHeatingCooling }) else {
                    throw ToolExecutionError.notAvailable("That thermostat doesn't support power control. Try setting its temperature instead.")
                }
                if on {
                    let current = await readInt(mode)
                    if current == 0 || current == nil {
                        try await mode.writeValue(NSNumber(value: 1))
                    }
                } else {
                    try await mode.writeValue(NSNumber(value: 0))
                }
            default:
                throw ToolExecutionError.invalidArgument("That accessory is not a light or thermostat.")
            }
            guard let device = await makeDevice(service: entry.service, accessory: entry.accessory) else {
                throw ToolExecutionError.executionFailed("HomeKit didn't return the updated device.")
            }
            return device
        } catch {
            throw Self.mapError(error)
        }
    }

    func setBrightness(deviceID: String, percent: Int) async throws -> HomeDevice {
        do {
            let home = try await primaryHome()
            let entry = try findService(id: deviceID, in: home)
            guard entry.service.serviceType == HMServiceTypeLightbulb else {
                throw ToolExecutionError.invalidArgument("That accessory is not a light.")
            }
            guard let brightness = entry.service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeBrightness }) else {
                throw ToolExecutionError.notAvailable("That light doesn't support brightness.")
            }
            try await brightness.writeValue(NSNumber(value: percent))
            guard let device = await makeDevice(service: entry.service, accessory: entry.accessory) else {
                throw ToolExecutionError.executionFailed("HomeKit didn't return the updated device.")
            }
            return device
        } catch {
            throw Self.mapError(error)
        }
    }

    func setTemperature(deviceID: String, celsius: Double) async throws -> HomeDevice {
        do {
            let home = try await primaryHome()
            let entry = try findService(id: deviceID, in: home)
            guard entry.service.serviceType == HMServiceTypeThermostat else {
                throw ToolExecutionError.invalidArgument("That accessory is not a thermostat.")
            }
            guard let target = entry.service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeTargetTemperature }) else {
                throw ToolExecutionError.notAvailable("That thermostat doesn't support setting temperature.")
            }
            if let minimum = target.metadata?.minimumValue?.doubleValue, celsius < minimum {
                throw ToolExecutionError.invalidArgument("That thermostat's lowest setting is \(Self.formatTemperature(minimum))°C.")
            }
            if let maximum = target.metadata?.maximumValue?.doubleValue, celsius > maximum {
                throw ToolExecutionError.invalidArgument("That thermostat's highest setting is \(Self.formatTemperature(maximum))°C.")
            }
            try await target.writeValue(NSNumber(value: celsius))
            guard let device = await makeDevice(service: entry.service, accessory: entry.accessory) else {
                throw ToolExecutionError.executionFailed("HomeKit didn't return the updated device.")
            }
            return device
        } catch {
            throw Self.mapError(error)
        }
    }

    func runScene(id: String) async throws {
        do {
            let home = try await primaryHome()
            guard let scene = home.actionSets.first(where: { $0.uniqueIdentifier.uuidString == id }) else {
                throw ToolExecutionError.invalidArgument("I couldn't find that scene in the Home app anymore.")
            }
            try await home.executeActionSet(scene)
        } catch {
            throw Self.mapError(error)
        }
    }

    // MARK: - Home manager

    private func loadedManager() async throws -> HMHomeManager {
        if isLoaded, let manager {
            return manager
        }
        let manager: HMHomeManager
        if let existing = self.manager {
            manager = existing
        } else {
            let created = HMHomeManager()
            created.delegate = self
            self.manager = created
            manager = created
        }
        let status = manager.authorizationStatus
        if status.contains(.restricted) {
            throw ToolExecutionError.permissionDenied("Home access is restricted on this device.")
        }
        if status.contains(.determined) && !status.contains(.authorized) {
            throw ToolExecutionError.permissionDenied(Self.permissionMessage)
        }
        if isLoaded {
            return manager
        }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HMHomeManager, Error>) in
            loadContinuation = continuation
            timeoutTask?.cancel()
            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finishLoad(.failure(ToolExecutionError.executionFailed("HomeKit didn't respond. Make sure you're signed in to iCloud and the Home app has a home set up.")))
            }
        }
    }

    private func finishLoad(_ result: Result<HMHomeManager, Error>) {
        guard let continuation = loadContinuation else { return }
        loadContinuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation.resume(with: result)
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.manager else { return }
            self.isLoaded = true
            self.finishLoad(.success(current))
        }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if status.contains(.restricted) {
                self.finishLoad(.failure(ToolExecutionError.permissionDenied("Home access is restricted on this device.")))
            } else if status.contains(.determined) && !status.contains(.authorized) {
                self.finishLoad(.failure(ToolExecutionError.permissionDenied(Self.permissionMessage)))
            }
        }
    }

    private func primaryHome() async throws -> HMHome {
        let manager = try await loadedManager()
        if let home = manager.homes.first(where: { $0.isPrimary }) ?? manager.homes.first {
            return home
        }
        throw ToolExecutionError.notAvailable("No home found in the Home app. Set up a home and accessories first.")
    }

    // MARK: - Device conversion

    private func serviceEntries(in home: HMHome) -> [(service: HMService, accessory: HMAccessory)] {
        var entries: [(service: HMService, accessory: HMAccessory)] = []
        for accessory in home.accessories {
            for service in accessory.services {
                entries.append((service, accessory))
            }
        }
        return entries
    }

    private func findService(id: String, in home: HMHome) throws -> (service: HMService, accessory: HMAccessory) {
        let entries = serviceEntries(in: home)
        guard let entry = entries.first(where: { $0.service.uniqueIdentifier.uuidString == id }) else {
            throw ToolExecutionError.invalidArgument("I couldn't find that accessory in the Home app anymore.")
        }
        return entry
    }

    private static func matches(_ serviceType: String, kind: HomeDeviceKind?) -> Bool {
        switch kind {
        case .light:
            return serviceType == HMServiceTypeLightbulb
        case .thermostat:
            return serviceType == HMServiceTypeThermostat
        case nil:
            return serviceType == HMServiceTypeLightbulb || serviceType == HMServiceTypeThermostat
        }
    }

    private func makeDevice(service: HMService, accessory: HMAccessory) async -> HomeDevice? {
        let trimmedName = service.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? accessory.name : trimmedName
        let room = accessory.room?.name ?? "Default Room"
        if service.serviceType == HMServiceTypeLightbulb {
            let power = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypePowerState })
            let brightness = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeBrightness })
            let isOn = await readBool(power)
            let percent = await readInt(brightness)
            return HomeDevice(
                id: service.uniqueIdentifier.uuidString,
                name: name,
                room: room,
                kind: .light,
                isOn: isOn,
                brightnessPercent: percent
            )
        }
        if service.serviceType == HMServiceTypeThermostat {
            let target = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeTargetTemperature })
            let current = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeCurrentTemperature })
            let targetC = await readDouble(target)
            let currentC = await readDouble(current)
            return HomeDevice(
                id: service.uniqueIdentifier.uuidString,
                name: name,
                room: room,
                kind: .thermostat,
                targetTemperatureC: targetC,
                currentTemperatureC: currentC
            )
        }
        return nil
    }

    private func readBool(_ characteristic: HMCharacteristic?) async -> Bool? {
        guard let characteristic else { return nil }
        try? await characteristic.readValue()
        if let value = characteristic.value as? Bool { return value }
        if let value = characteristic.value as? NSNumber { return value.boolValue }
        return nil
    }

    private func readInt(_ characteristic: HMCharacteristic?) async -> Int? {
        guard let characteristic else { return nil }
        try? await characteristic.readValue()
        if let value = characteristic.value as? NSNumber { return value.intValue }
        if let value = characteristic.value as? Int { return value }
        return nil
    }

    private func readDouble(_ characteristic: HMCharacteristic?) async -> Double? {
        guard let characteristic else { return nil }
        try? await characteristic.readValue()
        if let value = characteristic.value as? NSNumber { return value.doubleValue }
        if let value = characteristic.value as? Double { return value }
        return nil
    }

    private static func formatTemperature(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        formatter.decimalSeparator = "."
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static func mapError(_ error: Error) -> Error {
        if let toolError = error as? ToolExecutionError {
            return toolError
        }
        if let hmError = error as? HMError {
            switch hmError.code {
            case .homeAccessNotAuthorized:
                return ToolExecutionError.permissionDenied(permissionMessage)
            case .operationNotSupported, .readOnlyCharacteristic, .writeOnlyCharacteristic:
                return ToolExecutionError.executionFailed("This accessory doesn't support that action.")
            case .accessDenied, .insufficientPrivileges:
                return ToolExecutionError.permissionDenied("HomeKit refused access. Check Home access in Settings.")
            case .operationTimedOut:
                return ToolExecutionError.executionFailed("The accessory didn't respond in time.")
            default:
                return ToolExecutionError.executionFailed("HomeKit said: \(error.localizedDescription)")
            }
        }
        return ToolExecutionError.executionFailed("HomeKit said: \(error.localizedDescription)")
    }
}

#endif
