#if canImport(HealthKit)
import HealthKit
#endif
import SteveCore

/// Reads step count from HealthKit (iOS only). Requires NSHealthShareUsageDescription
/// in Info.plist and user authorization in Health settings.
public struct HealthKitStepCounter: SteveTool {
    public let id = "health_step_counter"
    public let name = "health_step_counter"
    public let description = "Reads today's step count from HealthKit (iOS only). Use when the user asks about steps, walking, or fitness activity."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The health action to run.",
                    enumValues: ["step_count_today"]
                )
            ],
            required: ["action"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        guard action == "step_count_today" else {
            return .failure("Unknown health action '\(action)'. Use step_count_today.")
        }
        #if canImport(HealthKit) && os(iOS)
        return try await stepCountToday()
        #else
        return .failure("HealthKit step counting is only available on iOS.")
        #endif
    }

    #if canImport(HealthKit) && os(iOS)
    private func stepCountToday() async throws -> ToolOutput {
        let store = HKHealthStore()
        guard HKHealthStore.isHealthDataAvailable() else {
            return .failure("HealthKit is not available on this device.")
        }
        let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount)!
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: Date(), options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let sum = result?.sumQuantity()
                let steps = Int(sum?.doubleValue(for: HKUnit.count()) ?? 0)
                continuation.resume(returning: ToolOutput.success(
                    "You have taken \(steps) steps today.",
                    metadata: ["steps": String(steps), "date": Date().formatted(date: .abbreviated, time: .omitted)]
                ))
            }
            store.execute(query)
        }
    }
    #endif
}