import Foundation
import AVFoundation
import SteveCore

/// Records voice messages from the microphone and returns them as audio data.
/// Supports iOS and macOS. Requires microphone permission.
public struct VoiceMessageRecorder: SteveTool {
    public let id = "voice_message_recorder"
    public let name = "voice_message_recorder"
    public let description = "Records a voice message from the microphone. Actions: start_recording (max_duration_seconds optional), stop_recording, list_recordings (list cached voice messages)."

    /// Maximum recording duration allowed (300 seconds / 5 minutes).
    public static let maxDurationSeconds: Double = 300

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The voice message action to run.",
                    enumValues: ["start_recording", "stop_recording", "list_recordings"]
                ),
                "max_duration_seconds": .number("Maximum recording duration in seconds (default 60, max 300).")
            ],
            required: ["action"]
        )
    }

    private let recorder = VoiceRecorderEngine()

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "start_recording":
            let requestedDuration = arguments.optionalDouble("max_duration_seconds") ?? 60
            let maxDuration = min(max(requestedDuration, 1), Self.maxDurationSeconds)
            return try startRecording(maxDuration: maxDuration)
        case "stop_recording":
            return stopRecording()
        case "list_recordings":
            return listRecordings()
        default:
            return .failure("Unknown voice message action '\(action)'. Use start_recording, stop_recording, or list_recordings.")
        }
    }

    // MARK: - Recording

    private func startRecording(maxDuration: Double) throws -> ToolOutput {
        try recorder.start(maxDuration: maxDuration)
        return .success(
            "Voice recording started. Speak now. Use stop_recording when finished.",
            metadata: ["max_duration_seconds": String(maxDuration)]
        )
    }

    private func stopRecording() -> ToolOutput {
        guard let url = recorder.stop() else {
            return .failure("No active recording to stop.")
        }
        return .success(
            "Voice recording saved: \(url.lastPathComponent)",
            metadata: ["file_path": url.path, "file_name": url.lastPathComponent]
        )
    }

    private func listRecordings() -> ToolOutput {
        let files = VoiceRecorderEngine.cachedRecordings()
        guard !files.isEmpty else {
            return .success("No voice recordings found.")
        }
        let list = files.map { "• \($0.lastPathComponent) (\($0.path))" }.joined(separator: "\n")
        return .success(
            "Voice recordings:\n\(list)",
            metadata: ["count": String(files.count)]
        )
    }
}

// MARK: - Voice recorder engine

private final class VoiceRecorderEngine: @unchecked Sendable {
    private var recorder: AVAudioRecorder?
    private let lock = NSLock()
    private let fileManager = FileManager.default

    private static var recordingsDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = caches.appendingPathComponent("SteveVoice/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start(maxDuration: Double) throws {
        lock.lock()
        defer { lock.unlock() }
        stop()

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]

        let url = Self.recordingsDirectory.appendingPathComponent(
            "recording-\(Date().timeIntervalSince1970).m4a",
            isDirectory: false
        )

        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = nil
        recorder.record(forDuration: maxDuration)
        self.recorder = recorder
    }

    func stop() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        recorder?.stop()
        let url = recorder?.url
        recorder = nil
        return url
    }

    static func cachedRecordings() -> [URL] {
        var results: [URL] = []
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .pathExtensionKey],
            options: [.skipsHiddenFiles]
        ) else { return results }
        for case let fileURL as URL in enumerator {
            guard let ext = fileURL.pathExtension.lowercased() as String?,
                  ["m4a", "wav", "mp3", "aac", "caf"].contains(ext) else { continue }
            results.append(fileURL)
        }
        return results.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}


