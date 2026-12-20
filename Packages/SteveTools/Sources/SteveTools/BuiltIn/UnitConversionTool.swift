import Foundation
import SteveCore

/// Converts a value between length, mass, temperature, volume, speed, time,
/// and data units.
public struct UnitConversionTool: SteveTool {
    public let id = "unit_conversion"
    public let name = "unit_conversion"
    public let description = "Convert a value between units: length (mm, cm, m, km, inches, feet, yards, miles), mass (mg, g, kg, ounces, pounds, stone), temperature (Celsius, Fahrenheit, Kelvin), volume (ml, liters, teaspoons, tablespoons, cups, pints, quarts, gallons), speed (m/s, km/h, mph, knots), time (seconds, minutes, hours, days), and data (KB, MB, GB, TB). Arguments: value, from, to. Use when the user asks to convert or compare measurements."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "value": .number("The number to convert."),
                "from": .string("Source unit, for example km, miles, kg, pounds, Celsius, Fahrenheit, liters, or gallons."),
                "to": .string("Target unit, for example km, miles, kg, pounds, Celsius, Fahrenheit, liters, or gallons."),
            ],
            required: ["value", "from", "to"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        guard let value = arguments.optionalDouble("value")
            ?? arguments.optionalString("value").flatMap({ Double($0) }) else {
            return .failure("Tell me the number to convert.")
        }
        guard value.isFinite else {
            return .failure("Tell me a valid number to convert.")
        }
        let rawFrom = try arguments.requiredString("from")
        let rawTo = try arguments.requiredString("to")
        guard let from = ConversionUnit.parse(rawFrom) else {
            return .failure("I don't know the unit '\(rawFrom)'. Try km, miles, kg, pounds, Celsius, Fahrenheit, liters, gallons, and more.")
        }
        guard let to = ConversionUnit.parse(rawTo) else {
            return .failure("I don't know the unit '\(rawTo)'. Try km, miles, kg, pounds, Celsius, Fahrenheit, liters, gallons, and more.")
        }
        guard let converted = UnitConverter.convert(value, from: from, to: to) else {
            return .failure("I can't convert \(from.name) to \(to.name). They measure different things.")
        }
        let valueText = UnitConverter.formatNumber(value)
        let resultText = UnitConverter.formatNumber(converted)
        return .success("\(valueText) \(from.name) is \(resultText) \(to.name).", metadata: [
            "value": valueText,
            "result": resultText,
            "from": from.id,
            "to": to.id,
            "fromName": from.name,
            "toName": to.name,
        ])
    }
}
