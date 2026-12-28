#if os(macOS)
import SwiftUI
import SteveCore

/// Compact HUD shown inside the macOS floating panel: status, waveform, stop
/// control, quick input, and microphone. The 3D character lives separately in
/// the free-roaming desktop companion window, so it is not duplicated here.
struct FloatingAssistantContent: View {
    @Environment(AppServices.self) private var services
    @Environment(AssistantViewModel.self) private var assistant
    @State private var draft = ""

    var body: some View {
        let metrics = AdaptiveLayoutMetrics(isMac: true)
        let accent = services.avatarConfig.accentColor.color
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(assistant.statusLabel)
                    .font(SteveTheme.heading(14))
                    .foregroundStyle(SteveTheme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityLabel("Status: \(assistant.statusLabel)")
                    .accessibilityIdentifier("floating.status")
                if assistant.isSpeaking || assistant.isListening {
                    WaveformView(
                        amplitude: services.voiceSynthesizer.amplitude,
                        isActive: !services.isUITestMode,
                        tint: accent
                    )
                }
                Spacer(minLength: 0)
                if assistant.isSpeaking {
                    Button {
                        assistant.stopSpeaking()
                    } label: {
                        Image(systemName: "speaker.slash.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(SteveTheme.textDim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop speaking")
                    .accessibilityIdentifier("floating.stopSpeaking")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                TextField("Ask Steve…", text: $draft)
                    .textFieldStyle(.plain)
                    .font(SteveTheme.label(12))
                    .foregroundStyle(SteveTheme.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(SteveTheme.background)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(SteveTheme.border, lineWidth: 1)
                    )
                    .onSubmit(submit)
                    .accessibilityLabel("Ask Steve input")
                    .accessibilityIdentifier("floating.input")
                Button {
                    assistant.toggleListening()
                } label: {
                    Image(systemName: assistant.isListening ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(assistant.isListening ? Color.red : accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(assistant.isListening ? "Stop listening" : "Start listening")
                .accessibilityIdentifier("floating.mic")
            }

            if let error = assistant.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(SteveTheme.warning)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("floating.error")
            }
        }
        .padding(14)
        .frame(width: metrics.floatingHUDSize.width, height: metrics.floatingHUDSize.height, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SteveTheme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(0.4), lineWidth: 1)
                )
        )
        .preferredColorScheme(.dark)
    }

    private func submit() {
        let text = draft
        draft = ""
        assistant.send(prompt: text)
    }
}
#endif
