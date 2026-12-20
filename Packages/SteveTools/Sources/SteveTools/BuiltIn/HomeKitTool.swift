import Foundation
import SteveCore

/// Controls HomeKit lights, thermostats, and scenes through the Home app.
public struct HomeKitTool: SteveTool {
    public let id = "homekit"
    public let name = "homekit"
    public let description = "List and control HomeKit smart-home lights and thermostats, and run scenes. Actions: list_devices (optional kind: light or thermostat), list_scenes, set_power (device name or room, on true/false, optional kind), set_brightness (device, percent 0-100), set_temperature (device, temperature, optional unit celsius or fahrenheit), run_scene (scene name). Use when the user asks to see, turn on or off, dim, or change the temperature of lights or thermostats, or to run a home scene. The user must allow Home access."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["list_devices", "list_scenes", "set_power", "set_brightness", "set_temperature", "run_scene"]
                ),
                "kind": .string("Optional device kind filter or hint.", enumValues: ["light", "thermostat"]),
                "device": .string("Device name or room name. Use 'all' for every device of that kind."),
                "on": .boolean("For set_power: true to turn on, false to turn off."),
                "percent": .integer("For set_brightness: brightness from 0 to 100."),
                "temperature": .number("For set_temperature: target temperature."),
                "unit": .string("For set_temperature: celsius (default) or fahrenheit.", enumValues: ["celsius", "fahrenheit"]),
                "scene": .string("For run_scene: the scene name."),
            ],
            required: ["action"]
        )
    }

    private let controller: any HomeControlling

    public init(controller: any HomeControlling = HomeKitHomeController()) {
        self.controller = controller
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "list_devices":
            return await listDevices(arguments)
        case "list_scenes":
            return await listScenes()
        case "set_power":
            return await setPower(arguments)
        case "set_brightness":
            return await setBrightness(arguments)
        case "set_temperature":
            return await setTemperature(arguments)
        case "run_scene":
            return await runScene(arguments)
        default:
            return .failure("Unknown home action '\(action)'. Use list_devices, list_scenes, set_power, set_brightness, set_temperature, or run_scene.")
        }
    }

    // MARK: - Listing

    private func listDevices(_ arguments: [String: SendableValue]) async -> ToolOutput {
        var kind: HomeDeviceKind?
        if let rawKind = arguments.optionalString("kind") {
            guard let parsed = Self.parseKind(rawKind) else {
                return .failure("Unknown device kind '\(rawKind)'. Use light or thermostat.")
            }
            kind = parsed
        }
        do {
            let devices = try await controller.listDevices(kind: kind)
            guard !devices.isEmpty else {
                let message: String
                switch kind {
                case .light: message = "I couldn't find any lights in the Home app."
                case .thermostat: message = "I couldn't find any thermostats in the Home app."
                case nil: message = "I couldn't find any lights or thermostats in the Home app."
                }
                return .success(message, metadata: ["count": "0", "items": ""])
            }
            let lines = devices.map { Self.describe($0) }
            let heading: String
            switch kind {
            case .light: heading = "Lights:"
            case .thermostat: heading = "Thermostats:"
            case nil: heading = "Home devices:"
            }
            return .success(
                heading + "\n" + lines.map { "• \($0)" }.joined(separator: "\n"),
                metadata: ["count": String(devices.count), "items": lines.joined(separator: "\n")]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    private func listScenes() async -> ToolOutput {
        do {
            let scenes = try await controller.listScenes()
            guard !scenes.isEmpty else {
                return .success("No scenes found in the Home app.", metadata: ["count": "0", "items": ""])
            }
            let lines = scenes.map(\.name)
            return .success(
                "Home scenes:\n" + lines.map { "• \($0)" }.joined(separator: "\n"),
                metadata: ["count": String(scenes.count), "items": lines.joined(separator: "\n")]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    // MARK: - Power

    private func setPower(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let on = arguments.optionalBool("on") else {
            return .failure("Tell me whether to turn the device on or off.")
        }
        var kind: HomeDeviceKind?
        if let rawKind = arguments.optionalString("kind") {
            guard let parsed = Self.parseKind(rawKind) else {
                return .failure("Unknown device kind '\(rawKind)'. Use light or thermostat.")
            }
            kind = parsed
        }
        do {
            let devices = try await resolveDevices(query: arguments.optionalString("device"), kind: kind)
            var updated: [HomeDevice] = []
            for device in devices {
                updated.append(try await controller.setPower(deviceID: device.id, on: on))
            }
            let verb = on ? "Turned on" : "Turned off"
            if updated.count == 1, let device = updated.first {
                return .success(
                    "\(verb) \(device.name) (\(device.room)).",
                    metadata: [
                        "count": "1",
                        "on": on ? "true" : "false",
                        "device": device.name,
                        "room": device.room,
                        "items": "\(device.name) (\(device.room)) — \(on ? "on" : "off")",
                    ]
                )
            }
            let noun: String
            if devices.allSatisfy({ $0.kind == .light }) {
                noun = "lights"
            } else if devices.allSatisfy({ $0.kind == .thermostat }) {
                noun = "thermostats"
            } else {
                noun = "devices"
            }
            let lines = updated.map { "\($0.name) (\($0.room)) — \(on ? "on" : "off")" }
            return .success(
                "\(verb) \(updated.count) \(noun).",
                metadata: [
                    "count": String(updated.count),
                    "on": on ? "true" : "false",
                    "items": lines.joined(separator: "\n"),
                ]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    // MARK: - Brightness

    private func setBrightness(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let percent = arguments.optionalInt("percent") ?? arguments.optionalDouble("percent").map({ Int($0.rounded()) }) else {
            return .failure("Tell me the brightness percentage from 0 to 100.")
        }
        guard (0...100).contains(percent) else {
            return .failure("Brightness must be between 0 and 100.")
        }
        if let rawKind = arguments.optionalString("kind") {
            guard let parsed = Self.parseKind(rawKind) else {
                return .failure("Unknown device kind '\(rawKind)'. Use light or thermostat.")
            }
            guard parsed == .light else {
                return .failure("Brightness only works on lights.")
            }
        }
        do {
            let devices = try await resolveDevices(query: arguments.optionalString("device"), kind: .light)
            var updated: [HomeDevice] = []
            for device in devices {
                updated.append(try await controller.setBrightness(deviceID: device.id, percent: percent))
            }
            if updated.count == 1, let device = updated.first {
                return .success(
                    "Set \(device.name) (\(device.room)) to \(percent)% brightness.",
                    metadata: [
                        "count": "1",
                        "percent": String(percent),
                        "device": device.name,
                        "room": device.room,
                        "items": "\(device.name) (\(device.room)) — \(percent)%",
                    ]
                )
            }
            let lines = updated.map { "\($0.name) (\($0.room)) — \(percent)%" }
            return .success(
                "Set \(updated.count) lights to \(percent)% brightness.",
                metadata: [
                    "count": String(updated.count),
                    "percent": String(percent),
                    "items": lines.joined(separator: "\n"),
                ]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    // MARK: - Temperature

    private func setTemperature(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard var temperature = arguments.optionalDouble("temperature") ?? arguments.optionalString("temperature").flatMap({ Double($0) }),
              temperature.isFinite else {
            return .failure("Tell me the target temperature.")
        }
        if let rawUnit = arguments.optionalString("unit")?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            switch rawUnit {
            case "c", "celsius", "centigrade":
                break
            case "f", "fahrenheit":
                temperature = (temperature - 32) * 5 / 9
            default:
                return .failure("Use celsius or fahrenheit for the temperature unit.")
            }
        }
        guard temperature >= 5, temperature <= 40 else {
            return .failure("Thermostat temperature must be between 5°C and 40°C.")
        }
        if let rawKind = arguments.optionalString("kind") {
            guard let parsed = Self.parseKind(rawKind) else {
                return .failure("Unknown device kind '\(rawKind)'. Use light or thermostat.")
            }
            guard parsed == .thermostat else {
                return .failure("Temperature only works on thermostats.")
            }
        }
        let temperatureText = Self.formatTemperature(temperature)
        do {
            let devices = try await resolveDevices(query: arguments.optionalString("device"), kind: .thermostat)
            var updated: [HomeDevice] = []
            for device in devices {
                updated.append(try await controller.setTemperature(deviceID: device.id, celsius: temperature))
            }
            if updated.count == 1, let device = updated.first {
                return .success(
                    "Set \(device.name) (\(device.room)) to \(temperatureText)°C.",
                    metadata: [
                        "count": "1",
                        "celsius": String(temperature),
                        "temperature": temperatureText,
                        "device": device.name,
                        "room": device.room,
                        "items": "\(device.name) (\(device.room)) — \(temperatureText)°C",
                    ]
                )
            }
            let lines = updated.map { "\($0.name) (\($0.room)) — \(temperatureText)°C" }
            return .success(
                "Set \(updated.count) thermostats to \(temperatureText)°C.",
                metadata: [
                    "count": String(updated.count),
                    "celsius": String(temperature),
                    "temperature": temperatureText,
                    "items": lines.joined(separator: "\n"),
                ]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    // MARK: - Scenes

    private func runScene(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let rawScene = arguments.optionalString("scene") else {
            return .failure("Tell me which scene to run.")
        }
        do {
            let scenes = try await controller.listScenes()
            let normalized = Self.normalize(rawScene)
            let exact = scenes.filter { Self.normalize($0.name) == normalized }
            let matches: [HomeScene]
            if !exact.isEmpty {
                matches = exact
            } else {
                matches = scenes.filter {
                    let name = Self.normalize($0.name)
                    return name.contains(normalized) || normalized.contains(name)
                }
            }
            guard !matches.isEmpty else {
                let available = scenes.map(\.name).joined(separator: ", ")
                if available.isEmpty {
                    return .failure("No scenes found in the Home app.")
                }
                return .failure("I couldn't find a scene called '\(rawScene)'. Available scenes: \(available).")
            }
            guard matches.count == 1, let scene = matches.first else {
                let names = matches.map(\.name).joined(separator: ", ")
                return .failure("More than one scene matches '\(rawScene)': \(names). Say the full scene name.")
            }
            try await controller.runScene(id: scene.id)
            return .success(
                "Ran scene '\(scene.name)'.",
                metadata: ["scene": scene.name, "count": "1", "items": scene.name]
            )
        } catch {
            return Self.failure(from: error)
        }
    }

    // MARK: - Device matching

    private func resolveDevices(query: String?, kind: HomeDeviceKind?) async throws -> [HomeDevice] {
        guard let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            throw ToolExecutionError.invalidArgument("Tell me which device to control.")
        }
        let normalized = Self.normalize(query)
        let all = try await controller.listDevices(kind: kind)
        let exact = all.filter { Self.normalize($0.name) == normalized }
        if exact.count == 1 {
            return exact
        }
        if Self.isAllQuery(normalized) {
            guard !all.isEmpty else {
                switch kind {
                case .light:
                    throw ToolExecutionError.notAvailable("I couldn't find any lights in the Home app.")
                case .thermostat:
                    throw ToolExecutionError.notAvailable("I couldn't find any thermostats in the Home app.")
                case nil:
                    throw ToolExecutionError.notAvailable("I couldn't find any lights or thermostats in the Home app.")
                }
            }
            return all
        }
        let exactWithRoom = all.filter { Self.normalize("\($0.name) \($0.room)") == normalized }
        if exactWithRoom.count == 1 {
            return exactWithRoom
        }
        let contains = all.filter {
            let name = Self.normalize($0.name)
            let room = Self.normalize($0.room)
            return name.contains(normalized) || room.contains(normalized) || "\(room) \(name)".contains(normalized)
        }
        if contains.count == 1 {
            return contains
        }
        if contains.count > 1 {
            let names = contains.map { "\($0.name) (\($0.room))" }.joined(separator: ", ")
            throw ToolExecutionError.invalidArgument("More than one device matches '\(query)': \(names). Say the full name or room.")
        }
        let available = all.map { "\($0.name) (\($0.room))" }.joined(separator: ", ")
        if available.isEmpty {
            throw ToolExecutionError.invalidArgument("I couldn't find a device called '\(query)'.")
        }
        throw ToolExecutionError.invalidArgument("I couldn't find a device called '\(query)'. Available: \(available).")
    }

    static func parseKind(_ raw: String) -> HomeDeviceKind? {
        switch normalize(raw) {
        case "light", "lights", "lamp", "lamps", "چراغ", "چراغ ها", "لامپ", "لامپ ها", "نور":
            return .light
        case "thermostat", "thermostats", "heat", "heating", "ترموستات", "ترموستات ها", "دما", "بخاری", "کولر":
            return .thermostat
        default:
            return nil
        }
    }

    static func isAllQuery(_ normalized: String) -> Bool {
        let allQueries: Set<String> = [
            "all", "all lights", "all the lights", "all lamps", "all devices", "all thermostats",
            "lights", "light", "lamps", "lamp", "the lights", "the light", "everything",
            "thermostat", "thermostats", "the thermostat", "heater", "temperature", "temperatures",
            "چراغ", "چراغ ها", "چراغ‌ها", "لامپ", "لامپ ها", "همه چراغ ها", "همه چراغ‌ها", "همه",
            "نور", "روشنایی", "ترموستات", "ترموستات ها", "دما", "دمای", "بخاری", "کولر",
            "cheragh", "cheragh ha", "lamp", "lamp ha", "hame", "hame cheragh ha",
            "termostat", "termostat ha", "hame termostat ha", "heater", "kuler",
        ]
        return allQueries.contains(normalized)
    }

    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\u{200C}", with: " ")
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Formatting

    static func describe(_ device: HomeDevice) -> String {
        switch device.kind {
        case .light:
            var parts: [String] = []
            if let isOn = device.isOn { parts.append(isOn ? "on" : "off") }
            if let brightness = device.brightnessPercent { parts.append("\(brightness)%") }
            let state = parts.isEmpty ? "" : " — " + parts.joined(separator: ", ")
            return "\(device.name) (\(device.room))\(state)"
        case .thermostat:
            var parts: [String] = []
            if let current = device.currentTemperatureC { parts.append("now \(formatTemperature(current))°C") }
            if let target = device.targetTemperatureC { parts.append("target \(formatTemperature(target))°C") }
            let state = parts.isEmpty ? "" : " — " + parts.joined(separator: ", ")
            return "\(device.name) (\(device.room))\(state)"
        }
    }

    static func formatTemperature(_ value: Double) -> String {
        LiveInfoTool.decimal(value, maxFractionDigits: 1, grouping: false)
    }

    private static func failure(from error: Error) -> ToolOutput {
        if let toolError = error as? ToolExecutionError {
            return .failure(toolError.localizedDescription)
        }
        return .failure("HomeKit failed: \(error.localizedDescription)")
    }
}
