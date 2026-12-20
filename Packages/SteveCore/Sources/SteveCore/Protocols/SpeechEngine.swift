import Foundation

/// Events produced by any speech engine implementation.
public enum SpeechEvent: Sendable, Equatable {
    case authorization(Bool)
    case startedListening
    case partialTranscript(String)
    case finalTranscript(String)
    case speechStarted
    case speechFinished
    case amplitude(Float)
    case wakeWordDetected
    case failed(String)
}

/// The speech pipeline contract (listening, transcription, and speech synthesis).
@MainActor
public protocol SpeechEngine: AnyObject {
    var events: AsyncStream<SpeechEvent> { get }
    func startListening() async throws
    func stopListening()
    func speak(_ text: String, settings: VoiceSettings)
    func stopSpeaking()
}
