import Foundation
import CoreLocation
import MapKit
import SteveCore

public struct TransitPlan: Codable, Hashable, Sendable {
    public var origin: String
    public var destination: String
    public var summary: String
    public var departureTime: Date?
    public var arrivalTime: Date?
    public var travelTimeMinutes: Int
    public var steps: [String]
    public var lines: [String]
    public var source: String

    public init(
        origin: String,
        destination: String,
        summary: String,
        departureTime: Date? = nil,
        arrivalTime: Date? = nil,
        travelTimeMinutes: Int,
        steps: [String] = [],
        lines: [String] = [],
        source: String = "Apple Maps Transit"
    ) {
        self.origin = origin
        self.destination = destination
        self.summary = summary
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.travelTimeMinutes = travelTimeMinutes
        self.steps = steps
        self.lines = lines
        self.source = source
    }
}

/// City-specific live transit extension point. Return `nil` to defer to the next provider.
public protocol TransitProviderPlugin: Sendable {
    var id: String { get }
    var displayName: String { get }
    func transitPlan(from origin: String, to destination: String) async throws -> TransitPlan?
}

public protocol TransitRouting: Sendable {
    func plan(from origin: String, to destination: String) async throws -> TransitPlan
}

/// Apple Maps transit directions via `MKDirections`.
public struct MapKitTransitRouter: TransitRouting {
    public init() {}

    public func plan(from origin: String, to destination: String) async throws -> TransitPlan {
        let originPlacemark = try await CLGeocoder().geocodeAddressString(origin).first
        let destinationPlacemark = try await CLGeocoder().geocodeAddressString(destination).first
        guard let originPlacemark, let destinationPlacemark else {
            throw ToolExecutionError.invalidArgument("I couldn't find one of those places. Check the station or address names.")
        }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(placemark: originPlacemark))
        request.destination = MKMapItem(placemark: MKPlacemark(placemark: destinationPlacemark))
        request.transportType = .transit

        let directions = MKDirections(request: request)
        let response = try await directions.calculate()
        guard let route = response.routes.first else {
            throw ToolExecutionError.notAvailable("No transit route was found from \(origin) to \(destination).")
        }

        var steps: [String] = []
        for step in route.steps where !step.instructions.isEmpty {
            steps.append(step.instructions)
        }

        var departure: Date?
        var arrival: Date?
        let eta = try? await directions.calculateETA()
        if let eta {
            departure = eta.expectedDepartureDate
            arrival = eta.expectedArrivalDate
        }

        let minutes = max(1, Int((route.expectedTravelTime / 60).rounded()))
        return TransitPlan(
            origin: origin,
            destination: destination,
            summary: route.name.isEmpty ? "Public transit route" : route.name,
            departureTime: departure,
            arrivalTime: arrival ?? Date().addingTimeInterval(route.expectedTravelTime),
            travelTimeMinutes: minutes,
            steps: steps,
            lines: [],
            source: "Apple Maps Transit"
        )
    }
}

/// Finds metro, bus, and train routes. City-specific live APIs can be added by
/// passing `TransitProviderPlugin` implementations.
public struct TransitMetroTool: SteveTool {
    public let id = "transit_metro"
    public let name = "find_transit"
    public let description = "Find public transit routes (metro, bus, train) between an origin and a destination, including departure and arrival estimates."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "origin": .string("Starting station, stop, or address."),
                "destination": .string("Destination station, stop, or address."),
            ],
            required: ["origin", "destination"]
        )
    }

    private let router: any TransitRouting
    private let plugins: [any TransitProviderPlugin]

    public init(
        router: any TransitRouting = MapKitTransitRouter(),
        plugins: [any TransitProviderPlugin] = []
    ) {
        self.router = router
        self.plugins = plugins
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let origin = try arguments.requiredString("origin")
        let destination = try arguments.requiredString("destination")

        for plugin in plugins {
            if let plan = try? await plugin.transitPlan(from: origin, to: destination) {
                return .success(Self.format(plan), metadata: ["source": plan.source, "plugin": plugin.id])
            }
        }

        do {
            let plan = try await router.plan(from: origin, to: destination)
            return .success(Self.format(plan), metadata: ["source": plan.source])
        } catch let error as ToolExecutionError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("I couldn't get transit directions from \(origin) to \(destination). \(error.localizedDescription)")
        }
    }

    /// Formats a transit plan for both display and speech.
    public static func format(_ plan: TransitPlan) -> String {
        var lines: [String] = []
        lines.append("Transit route from \(plan.origin) to \(plan.destination): \(plan.summary), about \(plan.travelTimeMinutes) minutes.")
        if let departure = plan.departureTime {
            lines.append("Departs around \(departure.formatted(date: .omitted, time: .shortened)).")
        }
        if let arrival = plan.arrivalTime {
            lines.append("Arrives around \(arrival.formatted(date: .omitted, time: .shortened)).")
        }
        if !plan.lines.isEmpty {
            lines.append("Lines: \(plan.lines.joined(separator: ", ")).")
        }
        if !plan.steps.isEmpty {
            lines.append("Steps: " + plan.steps.prefix(8).joined(separator: " Then ") + ".")
        }
        return lines.joined(separator: " ")
    }
}
