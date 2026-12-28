import Foundation
import AVFoundation
import SteveCore

/// Plays local MP3/WAV audio files on demand. Supports iOS and macOS.
/// Uses AVAudioPlayer for broad format compatibility without external dependencies.
///
/// Security: Only reads files from user-accessible directories (Music, Downloads,
/// Documents, or temporary directory). Prevents path traversal attacks by
/// resolving and validating the canonical path before reading.
public struct AudioFilePlayer: SteveTool {
    public let id = "audio_file_player"
    public let name = "audio_file_player"
    public let description = "Plays a local MP3, WAV, M4A, or AAC audio file from the device. Use when the user asks to play an audio file, song, or recording. Actions: play_audio (give file_path), stop_audio, list_audio (list cached audio files)."

    /// Maximum file size allowed for playback (100 MB).
    public static let maxFileSize: Int64 = 100 * 1024 * 1024

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The audio action to run.",
                    enumValues: ["play_audio", "stop_audio", "list_audio"]
                ),
                "file_path": .string("Full path to an MP3, WAV, M4A, or AAC file on this device.")
            ],
            required: ["action"]
        )
    }

    private let player = AudioPlayerEngine()

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "play_audio":
            guard let filePath = arguments.optionalString("file_path") else {
                return .failure("play_audio needs a file_path argument.")
            }
            return try playAudio(filePath: filePath)
        case "stop_audio":
            return stopAudio()
        case "list_audio":
            return listAudio()
        default:
            return .failure("Unknown audio action '\(action)'. Use play_audio, stop_audio, or list_audio.")
        }
    }

    // MARK: - Playback

    private func playAudio(filePath: String) throws -> ToolOutput {
        let url = URL(fileURLWithPath: filePath)

        // Resolve symlinks and validate path stays within user-accessible directories
        guard let resolvedURL = url.resolvingSymlinksInPath() else {
            return .failure("I couldn't resolve the file path '\(filePath)'. Check the path and try again.")
        }
        let resolvedPath = resolvedURL.path

        guard isPathWithinAllowedDirectories(resolvedPath) else {
            return .failure("Access to '\(filePath)' is not allowed. Audio files must be stored in Music, Downloads, Documents, or temporary folders.")
        }

        guard FileManager.default.fileExists(atPath: resolvedPath) else {
            return .failure("I couldn't find an audio file at '\(filePath)'. Check the path and try again.")
        }

        let ext = resolvedPath.lowercased().split(separator: ".").last?.lowercased() ?? ""
        guard ["mp3", "wav", "m4a", "aac", "caf"].contains(ext) else {
            return .failure("Unsupported audio format '\(ext)'. Use MP3, WAV, M4A, AAC, or CAF.")
        }

        // Check file size before reading
        let fileSize = try FileManager.default.attributesOfItem(atPath: resolvedPath)[.size] as? Int64 ?? 0
        guard fileSize <= Self.maxFileSize else {
            return .failure("The audio file is too large (\(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))). Maximum allowed size is \(ByteCountFormatter.string(fromByteCount: Self.maxFileSize, countStyle: .file)).")
        }

        do {
            try player.play(url: resolvedURL)
            return .success(
                "Now playing: \(resolvedURL.lastPathComponent)",
                metadata: ["file_path": resolvedPath, "file_name": resolvedURL.lastPathComponent, "format": ext]
            )
        } catch {
            return .failure("Could not play audio: \(error.localizedDescription)")
        }
    }

    /// Validates that the resolved file path is within user-accessible directories
    /// (Music, Downloads, Documents, or temporary directory) to prevent
    /// directory traversal attacks.
    private func isPathWithinAllowedDirectories(_ path: String) -> Bool {
        let fileManager = FileManager.default
        let homeDir = fileManager.homeDirectoryForCurrentUser.path
        
        let allowedDirs = [
            fileManager.urls(for: .musicDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?.path,
            NSTemporaryDirectory()
        ].compactMap { $0 }

        guard let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath()?.path else {
            return false
        }

        return allowedDirs.contains { dir in
            resolvedPath.hasPrefix(dir + "/") || resolvedPath == dir
        }
    }

    private func stopAudio() -> ToolOutput {
        player.stop()
        return .success("Audio playback stopped.")
    }

    private func listAudio() -> ToolOutput {
        let files = AudioFilePlayer.cachedAudioFiles()
        guard !files.isEmpty else {
            return .success("No cached audio files found.")
        }
        let list = files.map { "• \($0.lastPathComponent) (\($0.path))" }.joined(separator: "\n")
        return .success(
            "Cached audio files:\n\(list)",
            metadata: ["count": String(files.count)]
        )
    }

    // MARK: - File discovery

    /// Looks for audio files in common user directories (Music, Downloads, Documents).
    private static func cachedAudioFiles() -> [URL] {
        var results: [URL] = []
        let extensions: Set<String> = ["mp3", "wav", "m4a", "aac", "caf"]
        let fileManager = FileManager.default

        func searchDirectory(_ url: URL) {
            guard let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .pathExtensionKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { return }
            for case let fileURL as URL in enumerator {
                guard let ext = fileURL.pathExtension.lowercased() as String?,
                      extensions.contains(ext) else { continue }
                results.append(fileURL)
            }
        }

        let musicDir = fileManager.urls(for: .musicDirectory, in: .userDomainMask).first
        let downloadsDir = fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let documentsDir = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first

        if let musicDir { searchDirectory(musicDir) }
        if let downloadsDir { searchDirectory(downloadsDir) }
        if let documentsDir { searchDirectory(documentsDir) }

        return results
    }
}

// MARK: - Audio player engine

private final class AudioPlayerEngine: @unchecked Sendable {
    private var player: AVAudioPlayer?
    private let lock = NSLock()

    func play(url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        stop()
        let newPlayer = try AVAudioPlayer(contentsOf: url)
        newPlayer.prepareToPlay()
        newPlayer.play()
        player = newPlayer
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        player?.stop()
        player = nil
    }
}
