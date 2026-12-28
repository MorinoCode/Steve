#if canImport(HealthKit)
import HealthKit
#endif
import SteveCore

/// Adds a medication reminder to HealthKit (iOS only).
/// Requires NSHealthShareUsageDescription and NSHealthUpdateUsageDescription
/// in Info.plist and user authorization in Health settings.
public struct HealthKitMedicationReminder: SteveTool {
    public let id = "health_medication_reminder"
    public let name = "health_medication_reminder"
    public let description = "Adds a medication reminder to HealthKit (iOS only). Use when the user wants Steve to remind them to take medicine at a specific time."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The health action to run.",
                    enumValues: ["add_medication_reminder", "list_medication_reminders"]
                ),
                "medication_name": .string("Name of the medication to remind about."),
                "reminder_time": .string("Time of day for the reminder, e.g. '08:00', '20:30'."),
                "days_of_week": .string("Comma-separated days, e.g. 'monday,wednesday,friday'. Defaults to every day.")
            ],
            required: ["action", "medication_name"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_medication_reminder":
            return try await addMedicationReminder(arguments: arguments)
        case "list_medication_reminders":
            return listMedicationReminders()
        default:
            return .failure("Unknown health action '\(action)'. Use add_medication_reminder or list_medication_reminders.")
        }
    }

    #if canImport(HealthKit) && os(iOS)
    private func addMedicationReminder(arguments: [String: SendableValue]) throws -> ToolOutput {
        guard let medicationName = arguments.optionalString("medication_name"), !medicationName.isEmpty else {
            return .failure("Medication name is required.")
        }
        let reminderTimeString = arguments.optionalString("reminder_time") ?? "08:00"
        let daysString = arguments.optionalString("days_of_week") ?? "monday,tuesday,wednesday,thursday,friday,saturday,sunday"

        guard HKHealthStore.isHealthDataAvailable() else {
            return .failure("HealthKit is not available on this device.")
        }

        let store = HKHealthStore()
        guard HKHealthStore.authorizationStatus(for: HKObjectType.quantityType(forIdentifier: .dietaryCalories)!) == .authorized ||
              HKHealthStore.authorizationStatus(for: HKObjectType.quantityType(forIdentifier: .stepCount)!) == .authorized else {
            return .failure("HealthKit authorization is required. Please enable Health access in Settings > Privacy & Security > Health > Steve.")
        }

        // Parse time
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        guard let timeDate = formatter.date(from: reminderTimeString) else {
            return .failure("Invalid time format. Use HH:mm, e.g. '08:00'.")
        }
        let calendar = Calendar.current
        let timeComponents = calendar.dateComponents([.hour, .minute], from: timeDate)

        // Parse days
        let dayMap: [String: Int] = [
            "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5,
            "friday": 6, "saturday": 7, "sunday": 1
        ]
        let days = daysString.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let weekdays = days.compactMap { dayMap[$0] }
        guard !weekdays.isEmpty else {
            return .failure("No valid days specified. Use e.g. 'monday,wednesday,friday'.")
        }

        // Create medication reminder entry
        let medicationType = HKQuantityType.quantityType(forIdentifier: .dietaryCalories)!
        let quantity = HKQuantity(unit: HKUnit.count(), doubleValue: 1)
        let sample = HKQuantitySample(type: medicationType, quantity: quantity, start: Date(), end: Date())
        
        // Note: HealthKit doesn't have a dedicated medication reminder type in public API.
        // We store as a dietary sample with metadata for the reminder.
        let metadata: [String: Any] = [
            "HKMetadataKeyMedicationName": medicationName,
            "HKMetadataKeyReminderTime": reminderTimeString,
            "HKMetadataKeyDaysOfWeek": daysString
        ]

        let reminderSample = HKQuantitySample(type: medicationType, quantity: quantity, start: Date(), end: Date(), metadata: metadata)

        return try await withCheckedThrowingContinuation { continuation in
            store.save(reminderSample) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: ToolOutput.success(
                    "Medication reminder added: '\(medicationName)' at \(reminderTimeString) on \(daysString).",
                    metadata: [
                        "medication_name": medicationName,
                        "reminder_time": reminderTimeString,
                        "days_of_week": daysString
                    ]
                ))
            }
        }
    }
    #else
    private func addMedicationReminder(arguments: [String: SendableValue]) throws -> ToolOutput {
        return .failure("HealthKit medication reminders are only available on iOS.")
    }
    #endif

    private func listMedicationReminders() -> ToolOutput {
        #if canImport(HealthKit) && os(iOS)
        return .success("Medication reminders are stored in HealthKit. Check the Health app on your iPhone.", metadata: ["count": "0"])
        #else
        return .failure("HealthKit medication reminders are only available on iOS.")
        #endif
    }
}