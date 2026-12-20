import Foundation
import FluidAudio

/// On-device neural voices (Kokoro-82M through FluidAudio, Core ML / Neural Engine).
public enum NeuralVoiceCatalog {
    public struct Voice: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let detail: String

        public init(id: String, title: String, detail: String) {
            self.id = id
            self.title = title
            self.detail = detail
        }
    }

    /// Prefix stored in `VoiceSettings.voiceIdentifier` to select a neural voice.
    public static let identifierPrefix = "neural:"
    /// Picked by "Automatic": a warm, relaxed male voice.
    public static let defaultVoiceID = "am_michael"

    public static let voices: [Voice] = [
        Voice(id: "am_michael", title: "Michael", detail: "warm, relaxed male"),
        Voice(id: "am_fenrir", title: "Fenrir", detail: "deep, cool male"),
        Voice(id: "am_puck", title: "Puck", detail: "lively, upbeat male"),
        Voice(id: "am_adam", title: "Adam", detail: "clear, friendly male"),
        Voice(id: "af_heart", title: "Heart", detail: "warm, friendly female"),
        Voice(id: "af_bella", title: "Bella", detail: "bright, expressive female"),
        Voice(id: "bm_george", title: "George", detail: "British male"),
        Voice(id: "bm_daniel", title: "Daniel", detail: "British male"),
    ]

    /// Neural voices need Core ML on Apple silicon. The iOS Simulator is excluded
    /// so tests and UI tests stay fast and never download model files.
    public static var isSupportedOnThisDevice: Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// The neural voice for a stored identifier. `nil` means "Automatic", which
    /// selects the default neural voice. Apple voice identifiers return `nil`.
    public static func neuralVoiceID(for identifier: String?) -> String? {
        guard isSupportedOnThisDevice else { return nil }
        guard let identifier else { return defaultVoiceID }
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        let id = String(identifier.dropFirst(identifierPrefix.count))
        return id.isEmpty ? defaultVoiceID : id
    }

    public static func identifier(for voiceID: String) -> String {
        identifierPrefix + voiceID
    }

    public static func voice(forID id: String) -> Voice? {
        voices.first { $0.id == id }
    }

    public static func displayName(forID id: String) -> String {
        if let voice = voice(forID: id) {
            return "\(voice.title) · Natural"
        }
        return "\(id) · Natural"
    }

    /// Maps the `0...1` speaking-rate slider to Kokoro's speed multiplier
    /// (`0.5` is the natural pace).
    public static func speed(for rate: Float) -> Float {
        let clamped = min(max(rate, 0), 1)
        return min(max(clamped / 0.5, 0.6), 1.5)
    }
}

/// Visible state of the on-device natural voice download and load.
public enum NeuralVoiceStatus: Equatable, Sendable {
    case idle
    /// `progress` is 0...1 while files arrive, or `nil` while loading/compiling.
    case preparing(progress: Double?)
    case ready
    case failed(String)
}

/// Generates speech samples with the on-device Kokoro model. Models download once
/// into the app cache, then everything runs offline.
actor NeuralVoiceEngine {
    /// Approximate size of the Kokoro-82M model and G2P assets downloaded on first use.
    public static let expectedDownloadBytes: Int64 = 260_000_000

    /// Default cache location shared by all neural voice engines.
    public nonisolated static func defaultModelDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return caches.appendingPathComponent("SteveVoice/KokoroAne", isDirectory: true)
    }

    /// Total bytes currently stored under the model directory.
    public nonisolated static func directorySizeBytes(at directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
    struct Audio: Sendable {
        let samples: [Float]
        let sampleRate: Int
    }

    enum EngineError: Error, LocalizedError {
        case unavailable
        case emptyAudio

        var errorDescription: String? {
            switch self {
            case .unavailable: return "The natural voice is not available on this device."
            case .emptyAudio: return "The natural voice produced no audio."
            }
        }
    }

    private var managers: [String: KokoroAneManager] = [:]
    private var preparing: [String: Task<KokoroAneManager, Error>] = [:]
    private let modelDirectory: URL

    init(modelDirectory: URL? = nil) {
        self.modelDirectory = modelDirectory ?? Self.defaultModelDirectory()
        try? FileManager.default.createDirectory(at: self.modelDirectory, withIntermediateDirectories: true)
    }

    /// Downloads (if missing) and loads the model and voice pack. Concurrent calls
    /// for the same voice share one preparation task, and every caller gets the
    /// ready manager once that task finishes.
    @discardableResult
    func prepare(voiceID: String) async throws -> KokoroAneManager {
        guard NeuralVoiceCatalog.isSupportedOnThisDevice else { throw EngineError.unavailable }
        if let manager = managers[voiceID] { return manager }
        let task: Task<KokoroAneManager, Error>
        if let existing = preparing[voiceID] {
            task = existing
        } else {
            let manager = KokoroAneManager(
                defaultVoice: voiceID,
                directory: modelDirectory,
                version: .v3,
                foldedGenerator: false
            )
            let created = Task {
                try await manager.initialize()
                return manager
            }
            preparing[voiceID] = created
            task = created
        }
        do {
            let manager = try await task.value
            managers[voiceID] = manager
            preparing[voiceID] = nil
            return manager
        } catch {
            preparing[voiceID] = nil
            throw error
        }
    }

    /// True when the voice is already loaded and can synthesize without setup.
    func isReady(voiceID: String) -> Bool {
        managers[voiceID] != nil
    }

    func synthesize(text: String, voiceID: String, speed: Float) async throws -> Audio {
        let manager = try await prepare(voiceID: voiceID)
        let result = try await manager.synthesizeDetailed(text: text, voice: voiceID, speed: speed)
        guard !result.samples.isEmpty else { throw EngineError.emptyAudio }
        return Audio(samples: result.samples, sampleRate: result.sampleRate)
    }
}
