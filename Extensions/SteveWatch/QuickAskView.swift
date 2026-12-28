import SwiftUI
import WatchKit

/// Simple watch interface: tap to ask Steve. Sends the prompt to the iPhone
/// via Watch Connectivity, which opens the `steve://ask` deep link.
struct QuickAskView: View {
    @StateObject private var speech = WatchSpeechRecognizer()
    @State private var isSending = false
    @State private var lastSent: String?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(.purple)
            Text("Steve")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)

            if let lastSent {
                Text("Sent: \(lastSent)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Button {
                Task {
                    await sendAsk()
                }
            } label: {
                if isSending {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                } else {
                    Label("Ask Steve", systemImage: "mic.fill")
                        .font(.headline.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            .disabled(isSending)

            Button {
                speech.start()
            } label: {
                Label("Use Voice", systemImage: "waveform")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(speech.isListening)

            if speech.isListening {
                Text("Listening…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let recognized = speech.recognizedText, !recognized.isEmpty {
                Button {
                    Task {
                        await sendAsk(recognized)
                    }
                } label: {
                    Label("Ask: \(recognized)", systemImage: "arrow.right.circle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func sendAsk(_ prompt: String? = nil) async {
        isSending = true
        let text = prompt ?? "What can you help me with?"
        WatchSessionManager.shared.sendAsk(text)
        lastSent = text
        try? await Task.sleep(for: .seconds(1))
        isSending = false
    }
}

/// Minimal speech recognizer for the watch. Uses the watch's built-in speech
/// recognition to capture a short phrase.
final class WatchSpeechRecognizer: NSObject, ObservableObject {
    @Published var isListening = false
    @Published var recognizedText = ""

    private var recognitionTask: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer()

    func start() {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer, recognizer.isAvailable else {
            isListening = false
            return
        }
        isListening = true
        recognizedText = ""

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode

        recognitionTask = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                self.recognizedText = result.bestTranscription.formattedString
            }
            if error != nil || result?.isFinal == true {
                self.stop()
            }
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputNode.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        audioEngine.prepare()
        try? audioEngine.start()
    }

    func stop() {
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }
}
