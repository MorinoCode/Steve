import Foundation
import AVFoundation

/// Centralizes audio session and microphone permission handling.
@MainActor
public final class AudioSessionController {
    public init() {}

    #if os(iOS)
    /// Configures the shared audio session for microphone capture.
    public func configureForListening() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try session.setActive(true)
    }

    /// Configures the shared audio session for spoken output.
    public func configureForSpeaking() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try session.setActive(true)
    }

    public func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    public func requestRecordPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
    #else
    // macOS has no AVAudioSession; the system manages the default audio device.

    public func configureForListening() throws {}

    public func configureForSpeaking() throws {}

    public func deactivate() {}

    public func requestRecordPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }
    #endif
}
