import SwiftUI
import SteveCore
import SteveAvatar3D
#if os(iOS)
import UIKit
import PhotosUI
import Vision
#elseif os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

/// Pixel-bar waveform that reacts to speech amplitude.
struct WaveformView: View {
    var amplitude: Float
    var isActive: Bool
    var tint: Color
    var barCount: Int = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animated = isActive && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<barCount, id: \.self) { index in
                    Rectangle()
                        .fill(tint)
                        .frame(width: 3, height: barHeight(index: index, time: time))
                }
            }
            .frame(height: 22)
        }
        .opacity(isActive ? 1 : 0.55)
        .accessibilityHidden(true)
    }

    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        let wave = 0.5 + 0.5 * sin(time * 6.0 + Double(index) * 0.9)
        let base: Double = isActive ? 0.25 + 0.75 * Double(min(max(amplitude, 0), 1)) : 0.15
        let raw = 4 + 18 * base * (0.35 + 0.65 * wave)
        return CGFloat(max(3, (raw / 2).rounded() * 2))
    }
}

/// Main conversational HUD with the 3D Steve companion, transcript, and input bar.
struct AssistantView: View {
    @Environment(AppServices.self) private var services
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    @State private var showClearConfirmation = false
    @State private var showHistory = false
    @State private var pendingImageData: Data?
    @State private var showImageModeDialog = false
    #if os(iOS)
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showDocumentCamera = false
    #elseif os(macOS)
    @State private var showImageImporter = false
    #endif
    @FocusState private var inputFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let metrics = makeMetrics(proxy: proxy)
            let stageHeight = spotlightStageHeight(metrics: metrics)
            let contentTopPadding: CGFloat = services.focusModeEnabled
                ? 56
                : (assistant.isAvatarPresented ? stageHeight + 24 : 158)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    ScrollViewReader { scrollProxy in
                        ScrollView {
                            VStack(spacing: 14) {
                                if let wakeWordError = services.wakeWordErrorMessage {
                                    wakeWordErrorBanner(wakeWordError)
                                }
                                transcriptSection(metrics: metrics)
                            }
                            .padding(.horizontal, metrics.overlayPadding)
                            .padding(.top, contentTopPadding)
                            .frame(maxWidth: .infinity)
                        }
                        .onChange(of: assistant.messages.count) { _, _ in
                            scrollToBottom(scrollProxy)
                        }
                        .onChange(of: assistant.streamingText) { _, _ in
                            scrollToBottom(scrollProxy)
                        }
                    }
                    if let approval = services.actionApprovals.pending {
                        approvalCard(approval, metrics: metrics)
                            .padding(.horizontal, metrics.overlayPadding)
                            .padding(.top, 8)
                    }
                    inputBar(metrics: metrics)
                    if services.visualSoundIndicatorsEnabled {
                        visualSoundIndicatorView
                    }
                }
                .background(background)
                .overlay(
                    RoundedRectangle(cornerRadius: 0)
                        .strokeBorder(
                            services.visualSoundIndicatorsEnabled &&
                            (assistant.isSpeaking || assistant.isListening)
                            ? services.avatarConfig.accentColor.color
                            : Color.clear,
                            lineWidth: services.visualSoundIndicatorsEnabled &&
                            (assistant.isSpeaking || assistant.isListening)
                            ? 4 : 0
                        )
                        .animation(
                            services.visualSoundIndicatorsEnabled
                            ? .easeInOut(duration: 0.5).repeatForever(autoreverses: true)
                            : .none,
                            value: assistant.isSpeaking || assistant.isListening
                        )
                )

                if !services.focusModeEnabled {
                    if assistant.isAvatarPresented {
                        spotlightStage(metrics: metrics)
                            .frame(maxWidth: CGFloat(metrics.transcriptMaxWidth) + 16)
                            .padding(.horizontal, metrics.overlayPadding)
                            .padding(.top, 8)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .top).combined(with: .opacity))
                    } else {
                        CompanionStageView(
                            controller: services.avatarController,
                            isAnimated: !services.isUITestMode && !reduceMotion,
                            interactive: true,
                            isNight: services.isNightNow
                        )
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                        .transition(.opacity)
                    }
                }
            }
            .animation(reduceMotion ? .none : .easeInOut(duration: 0.22), value: assistant.isAvatarPresented)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 8) {
                    historyButton
                    clearHistoryButton
                }
                .padding(.top, 10)
                .padding(.trailing, metrics.overlayPadding)
            }
        }
        .sheet(isPresented: $showHistory) {
            ConversationHistorySheet()
                .environment(services)
                .environment(assistant)
        }
        .confirmationDialog("What should I do with this image?", isPresented: $showImageModeDialog, titleVisibility: .visible) {
            Button("Explain") { sendPendingImage(mode: .explain) }
            Button("Summarize") { sendPendingImage(mode: .summarize) }
            Button("Translate to Persian") { sendPendingImage(mode: .translate) }
            Button("Ask about it") { sendPendingImage(mode: .ask) }
            Button("Cancel", role: .cancel) { pendingImageData = nil }
        } message: {
            Text("The image is analyzed on this device. Only its text and labels go to the model.")
        }
        #if os(iOS)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    pendingImageData = data
                    showImageModeDialog = true
                } else {
                    assistant.errorMessage = "I couldn't load that photo."
                }
                selectedPhotoItem = nil
            }
        }
        #elseif os(macOS)
        .fileImporter(isPresented: $showImageImporter, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    pendingImageData = data
                    showImageModeDialog = true
                } else {
                    assistant.errorMessage = "I couldn't open that image."
                }
            }
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $showDocumentCamera) {
            DocumentCameraView(
                onComplete: { recognizedText in
                    processScannedText(recognizedText)
                },
                onCancel: {
                    showDocumentCamera = false
                }
            )
        }
        #endif
        .onAppear {
            ensureIdleAvatarVisible()
        }
        .onChange(of: services.avatarController.state) { _, newState in
            if newState == .dormant {
                ensureIdleAvatarVisible()
            }
        }
        .onChange(of: assistant.isAvatarPresented) { _, _ in
            ensureIdleAvatarVisible()
        }
        .alert("Clear conversation history?", isPresented: $showClearConfirmation) {
            Button("Clear History", role: .destructive) {
                assistant.clearConversation()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Messages are cleared from this chat. Past conversations stay in History.")
        }
    }

    // MARK: - Spotlight (active conversation)

    private func spotlightStageHeight(metrics: AdaptiveLayoutMetrics) -> CGFloat {
        max(CGFloat(metrics.avatarDiameter) + 56, 230)
    }

    /// Large talking stage that appears while Steve listens, thinks, or speaks.
    private func spotlightStage(metrics: AdaptiveLayoutMetrics) -> some View {
        let accent = services.avatarConfig.accentColor.color
        let diameter = CGFloat(metrics.avatarDiameter)
        return ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SteveTheme.panel)
            PixelGridBackground(spacing: 18)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            RadialGradient(
                colors: [accent.opacity(0.34), .clear],
                center: .center,
                startRadius: 10,
                endRadius: diameter * 0.6
            )
            SteveAvatarView(
                controller: services.avatarController,
                isAnimated: !services.isUITestMode,
                interactive: false
            )
            .frame(width: diameter, height: diameter)
        }
        .frame(maxWidth: .infinity)
        .frame(height: spotlightStageHeight(metrics: metrics))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SteveTheme.border, lineWidth: 1)
        )
        .overlay(alignment: .bottomLeading) {
            statusPill(metrics: metrics)
                .padding(14)
        }
        .overlay(alignment: .bottomTrailing) {
            if assistant.isSpeaking || assistant.isListening {
                WaveformView(
                    amplitude: services.voiceSynthesizer.amplitude,
                    isActive: !services.isUITestMode,
                    tint: accent
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SteveTheme.panel.opacity(0.9))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(SteveTheme.border, lineWidth: 1)
                )
                .padding(14)
            }
        }
    }

    private var hasConversationHistory: Bool {
        !assistant.messages.isEmpty || !assistant.streamingText.isEmpty || assistant.errorMessage != nil || assistant.flow != .idle
    }

    private var historyButton: some View {
        Button {
            showHistory = true
        } label: {
            Label("History", systemImage: "clock.arrow.circlepath")
                .font(SteveTheme.label(11))
                .foregroundStyle(SteveTheme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(SteveTheme.panel.opacity(0.92)))
                .overlay(
                    Capsule().strokeBorder(SteveTheme.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Conversation history")
        .accessibilityIdentifier("assistant.history")
    }

    /// Always-visible trash control in the stage corner; disabled while there is nothing to clear.
    private var clearHistoryButton: some View {
        Button {
            showClearConfirmation = true
        } label: {
            Label("Clear history", systemImage: "trash")
                .font(SteveTheme.label(11))
                .foregroundStyle(SteveTheme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(SteveTheme.panel.opacity(0.92)))
                .overlay(
                    Capsule().strokeBorder(SteveTheme.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!hasConversationHistory)
        .opacity(hasConversationHistory ? 1 : 0.4)
        .accessibilityLabel("Clear conversation history")
        .accessibilityIdentifier("assistant.clearHistory")
    }

    /// Keeps the 3D avatar visible and animated while no request is active.
    private func ensureIdleAvatarVisible() {
        guard assistant.flow == .idle, !assistant.isAvatarPresented else { return }
        if services.avatarController.state == .dormant {
            services.avatarController.setState(.idle)
        }
    }

    private func statusPill(metrics: AdaptiveLayoutMetrics) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(assistant.statusLabel)
                .font(SteveTheme.label(12))
                .foregroundStyle(SteveTheme.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Capsule().fill(SteveTheme.panel.opacity(0.94)))
        .overlay(
            Capsule().strokeBorder(SteveTheme.border, lineWidth: 1)
        )
        .frame(maxWidth: CGFloat(metrics.transcriptMaxWidth) - 28, alignment: .leading)
    }

    private var statusColor: Color {
        switch assistant.flow {
        case .idle: return SteveTheme.teal
        case .listening: return SteveTheme.purple
        case .thinking: return SteveTheme.warning
        case .speaking: return services.avatarConfig.accentColor.color
        }
    }

    // MARK: - Transcript

    private func transcriptSection(metrics: AdaptiveLayoutMetrics) -> some View {
        VStack(spacing: 10) {
            if assistant.messages.isEmpty && assistant.streamingText.isEmpty && assistant.errorMessage == nil && assistant.annotatedImageURL == nil {
                emptyState
                quickActions
            }
#if os(macOS)
            if let annotatedURL = assistant.annotatedImageURL,
               let caption = assistant.annotatedImageCaption {
                AnnotatedImageBubble(url: annotatedURL, caption: caption)
                    .id("annotated-\(annotatedURL.lastPathComponent)")
            }
#endif
            ForEach(assistant.messages) { message in
                MessageBubble(message: message)
                    .id(message.id)
            }
            if assistant.isThinking && !assistant.streamingText.isEmpty {
                MessageBubble(message: ChatMessage(role: .assistant, content: assistant.streamingText), isPartial: true)
            }
            if assistant.isListening && !assistant.partialTranscript.isEmpty {
                MessageBubble(message: ChatMessage(role: .user, content: assistant.partialTranscript), isPartial: true)
            }
            if let errorMessage = assistant.errorMessage {
                errorBanner(errorMessage)
            }
            if services.pluginStates["weather"] ?? true {
                AppleWeatherAttributionView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: CGFloat(metrics.transcriptMaxWidth), alignment: .leading)
        .padding(.bottom, 12)
    }

    /// Quick action buttons for common direct commands (weather, calendar, reminders, timer, notes, tasks).
    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Actions")
                .font(SteveTheme.label(11))
                .foregroundStyle(SteveTheme.textDim)
                .padding(.horizontal, 13)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    quickActionChip(title: "Weather", icon: "cloud.sun.fill", prompt: "weather in Tehran")
                    quickActionChip(title: "Calendar", icon: "calendar", prompt: "my calendar today")
                    quickActionChip(title: "Reminders", icon: "checklist", prompt: "my reminders")
                    quickActionChip(title: "Timer", icon: "timer", prompt: "set timer for 5 minutes")
                    quickActionChip(title: "Notes", icon: "square.and.pencil", prompt: "my notes")
                    quickActionChip(title: "Tasks", icon: "checkmark.square", prompt: "my tasks")
#if canImport(HealthKit) && os(iOS)
                    quickActionChip(title: "Steps Today", icon: "figure.walk", prompt: "step count today")
                    quickActionChip(title: "Health Reminder", icon: "heart.text.square", prompt: "remind me to take medicine")
#endif
                    quickActionChip(title: "Play Audio", icon: "music.note", prompt: "play audio file")
                    quickActionChip(title: "Stop Audio", icon: "stop.fill", prompt: "stop audio")

                    // User-defined quick replies
                    ForEach(QuickRepliesStore.shared.allReplies) { reply in
                        quickActionChip(title: reply.title, icon: "text.bubble", prompt: reply.prompt)
                    }
                }
                .padding(.horizontal, 13)
            }
        }
    }

    private func quickActionChip(title: String, icon: String, prompt: String) -> some View {
        Button {
            assistant.send(prompt: prompt)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SteveTheme.purple)
                Text(title)
                    .font(SteveTheme.label(11))
                    .foregroundStyle(SteveTheme.text)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(SteveTheme.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SteveTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("quickAction.\(title.lowercased())")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("> SYSTEM READY")
                .font(SteveTheme.label(11))
                .foregroundStyle(SteveTheme.purple)
            Text("Hi, I'm Steve.")
                .font(SteveTheme.title(20))
                .foregroundStyle(SteveTheme.text)
            Text("Your 3D companion is ready. He stands on his dock and talks with his hands. Ask about the weather, transit, your calendar, or say “Open Mail” — talk with the mic, type below, or tap Steve to make him hop.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    /// Shows an inline error banner with a clear user-facing message.
    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SteveTheme.warning)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(SteveTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SteveTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SteveTheme.warning.opacity(0.45), lineWidth: 1)
        )
        .accessibilityLabel("Error: \(message)")
    }

    /// Explains why Wake Word turned itself off, mirroring the error in Settings.
    private func wakeWordErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Wake Word is off")
                    .font(SteveTheme.heading(13))
                    .foregroundStyle(SteveTheme.text)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SteveTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.red.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("assistant.wakeWordError")
    }

    // MARK: - Action approval

    /// Shows the exact action the model requested and waits for an explicit
    /// Allow. The prompt is built locally from the tool arguments, not from the
    /// model's description. Unanswered prompts are denied after a timeout.
    private func approvalCard(_ request: ToolApprovalRequest, metrics: AdaptiveLayoutMetrics) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(SteveTheme.warning)
                Text(request.title)
                    .font(SteveTheme.heading(13))
                    .foregroundStyle(SteveTheme.text)
            }
            Text("Check the exact details before you allow this action. Steve will not run it without your answer.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(request.details) { field in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(field.label)
                            .font(SteveTheme.label(10))
                            .foregroundStyle(SteveTheme.textDim)
                        Text(field.value)
                            .font(.footnote)
                            .foregroundStyle(SteveTheme.text)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SteveTheme.background.opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SteveTheme.border, lineWidth: 1)
            )
            HStack(spacing: 8) {
                Button("Deny", role: .cancel) {
                    services.actionApprovals.resolve(false)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("assistant.approval.deny")
                Spacer()
                if request.toolName == "computer_use" {
                    Button("Allow for 5 Minutes") {
                        services.startComputerUseSession()
                        services.actionApprovals.resolve(true)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("assistant.approval.allowSession")
                }
                Button(request.confirmLabel) {
                    services.actionApprovals.resolve(true)
                }
                .buttonStyle(.borderedProminent)
                .tint(SteveTheme.purple)
                .accessibilityIdentifier("assistant.approval.allow")
            }
        }
        .padding(12)
        .frame(maxWidth: CGFloat(metrics.transcriptMaxWidth), alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SteveTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SteveTheme.warning.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant.approval")
    }

    // MARK: - Input

    private func inputBar(metrics: AdaptiveLayoutMetrics) -> some View {
        HStack(spacing: 10) {
            imagePickerButton

            Button {
                assistant.toggleListening()
            } label: {
                Image(systemName: assistant.isListening ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(assistant.isListening ? Color.red : services.avatarConfig.accentColor.color)
                    .symbolEffect(.pulse, isActive: assistant.isListening && !services.isUITestMode)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(assistant.isListening ? "Stop listening" : "Start listening")
            .accessibilityIdentifier("assistant.mic")

            Button {
                Task {
                    do {
                        try services.voiceMessageRecorder.start(maxDuration: 60)
                    } catch {
                        assistant.errorMessage = "Recording failed: \(error.localizedDescription)"
                    }
                }
            } label: {
                Image(systemName: "waveform.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(services.avatarConfig.accentColor.color)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Record voice message")
            .accessibilityIdentifier("assistant.recordVoice")

#if os(iOS)
            Button {
                showDocumentCamera = true
            } label: {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 28))
                    .foregroundStyle(services.avatarConfig.accentColor.color)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scan document with camera")
            .accessibilityIdentifier("assistant.cameraScan")
#endif

            TextField("Ask Steve anything…", text: $draft)
                .textFieldStyle(.plain)
                .font(SteveTheme.label(13))
                .foregroundStyle(SteveTheme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(SteveTheme.panel)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(SteveTheme.border, lineWidth: 1)
                )
                .focused($inputFocused)
                .onSubmit(submitDraft)
                .submitLabel(.send)
                .accessibilityLabel("Ask Steve")
                .accessibilityIdentifier("assistant.input")

            if assistant.isSpeaking {
                Button {
                    assistant.stopSpeaking()
                } label: {
                    Image(systemName: "speaker.slash.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(SteveTheme.textDim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop speaking")
            } else {
                Button(action: submitDraft) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? SteveTheme.textDim.opacity(0.5) : services.avatarConfig.accentColor.color)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send message")
                .accessibilityIdentifier("assistant.send")
            }
        }
        .padding(.horizontal, metrics.overlayPadding)
        .padding(.vertical, 10)
        .background(SteveTheme.panel)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(SteveTheme.border)
                .frame(height: 1)
        }
    }

    /// Flashing border + subtitle overlay for Deaf and hard-of-hearing users.
    private var visualSoundIndicatorView: some View {
        VStack(spacing: 8) {
            if assistant.isSpeaking || assistant.isListening {
                HStack {
                    Circle()
                        .fill(services.avatarConfig.accentColor.color)
                        .frame(width: 8, height: 8)
                        .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: assistant.isSpeaking || assistant.isListening)
                    Text(services.visualSoundIndicatorsEnabled
                        ? (assistant.isSpeaking ? "Steve is speaking…" : "Steve is listening…")
                        : "")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(services.avatarConfig.accentColor.color)
                    Spacer()
                }
            }
            if let lastReply = assistant.messages.last(where: { $0.role == .assistant }),
               services.visualSoundIndicatorsEnabled,
               !lastReply.content.isEmpty {
                Text(lastReply.content)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .italic()
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SteveTheme.panel.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SteveTheme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var imagePickerButton: some View {
        let accentColor = services.avatarConfig.accentColor.color
        #if os(iOS)
        PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 24))
                .foregroundStyle(accentColor)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send an image")
        .accessibilityIdentifier("assistant.image")
        #elseif os(macOS)
        Button {
            showImageImporter = true
        } label: {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 24))
                .foregroundStyle(accentColor)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send an image")
        .accessibilityIdentifier("assistant.image")
        #endif
    }

    private func sendPendingImage(mode: VisionAnalysisMode) {
        guard let data = pendingImageData else { return }
        let question: String?
        if mode == .ask {
            let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            question = typed.isEmpty ? "What is in this image?" : typed
            if !typed.isEmpty { draft = "" }
        } else {
            question = nil
        }
        pendingImageData = nil
        assistant.sendImage(data: data, mode: mode, question: question)
    }

    private func submitDraft() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        assistant.send(prompt: text)
    }

    /// Processes scanned document text by sending it to the assistant as a user message.
    private func processScannedText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            assistant.errorMessage = "No text found in the scanned document."
            return
        }
        let preview = String(trimmed.prefix(200))
        assistant.send(prompt: "[Scanned document] \(trimmed)")
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard let last = assistant.messages.last?.id else { return }
        withAnimation(reduceMotion ? .none : .easeOut(duration: 0.2)) {
            proxy.scrollTo(last, anchor: .bottom)
        }
    }

    private var background: some View {
        ZStack {
            if services.isNightNow {
                Color(red: 0.035, green: 0.045, blue: 0.09)
            } else {
                Color.steveBackground
            }
            RadialGradient(
                colors: [services.avatarConfig.accentColor.color.opacity(services.isNightNow ? 0.2 : 0.12), .clear],
                center: .top,
                startRadius: 40,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }

    private func makeMetrics(proxy: GeometryProxy) -> AdaptiveLayoutMetrics {
        #if os(macOS)
        let isMac = true
        let hCompact = false
        let vCompact = false
        #else
        let isMac = false
        let hCompact = horizontalSizeClass == .compact
        let vCompact = verticalSizeClass == .compact
        #endif
        return AdaptiveLayoutMetrics(
            horizontalCompact: hCompact,
            verticalCompact: vCompact,
            isMac: isMac,
            topInset: proxy.safeAreaInsets.top,
            bottomInset: proxy.safeAreaInsets.bottom,
            leadingInset: proxy.safeAreaInsets.leading,
            trailingInset: proxy.safeAreaInsets.trailing,
            canvasSize: proxy.size
        )
    }
}

/// Searchable transcript history with resume and delete.
struct ConversationHistorySheet: View {
    @Environment(AppServices.self) private var services
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [ConversationHistoryItem] {
        services.searchHistory(query)
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text(services.conversationHistory.isEmpty
                        ? "No saved conversations yet. Finished chats appear here."
                        : "No conversations match your search.")
                        .font(.footnote)
                        .foregroundStyle(SteveTheme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .listRowBackground(Color.clear)
                }
                ForEach(filtered) { item in
                    Button {
                        Task {
                            await services.resumeConversation(id: item.id)
                            dismiss()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.title)
                                    .font(SteveTheme.heading(14))
                                    .foregroundStyle(SteveTheme.text)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.messageCount) msgs")
                                    .font(SteveTheme.label(10))
                                    .foregroundStyle(SteveTheme.textDim)
                            }
                            Text(item.preview)
                                .font(.footnote)
                                .foregroundStyle(SteveTheme.textDim)
                                .lineLimit(2)
                            if !item.topics.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(item.topics, id: \.self) { topic in
                                        Text(topic.capitalized)
                                            .font(SteveTheme.label(9))
                                            .foregroundStyle(SteveTheme.purple)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(SteveTheme.purple.opacity(0.15))
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .strokeBorder(SteveTheme.purple.opacity(0.4), lineWidth: 1)
                                            )
                                    }
                                }
                            }
                            Text(item.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(SteveTheme.label(10))
                                .foregroundStyle(SteveTheme.textDim)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            Task { await services.deleteHistoryItem(id: item.id) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button("Resume") {
                            Task {
                                await services.resumeConversation(id: item.id)
                                dismiss()
                            }
                        }
                        Button("Delete", role: .destructive) {
                            Task { await services.deleteHistoryItem(id: item.id) }
                        }
                    }
                    .accessibilityIdentifier("history.item.\(item.id.uuidString)")
                }
            }
            .searchable(text: $query, prompt: "Search conversations")
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                services.refreshHistoryList()
            }
        }
    }
}

/// A chat bubble for one message.
struct MessageBubble: View {
    let message: ChatMessage
    var isPartial: Bool = false

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 36) }
            Text(message.content)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(isUser ? Color.white : SteveTheme.text)
                .textSelection(.enabled)
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isUser ? SteveTheme.purple.opacity(isPartial ? 0.55 : 0.9) : SteveTheme.panel)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isUser ? SteveTheme.purple.opacity(0.6) : SteveTheme.border, lineWidth: 1)
                )
                .contextMenu {
                    Button("Copy") {
                        copyToPasteboard(message.content)
                    }
                }
            if !isUser { Spacer(minLength: 36) }
        }
        .frame(maxWidth: .infinity)
    }

    private func copyToPasteboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

#if os(macOS)
/// Displays an annotated screen image from computer_use annotate_screen.
/// Shows the numbered bubble overlay with a caption below it.
struct AnnotatedImageBubble: View {
    let url: URL
    let caption: String

    @State private var image: NSImage?
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "rectangle.dashed.badge.record")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SteveTheme.purple)
                Text("Annotated Screen")
                    .font(SteveTheme.label(11))
                    .foregroundStyle(SteveTheme.textDim)
                Spacer()
                Text(caption)
                    .font(SteveTheme.label(10))
                    .foregroundStyle(SteveTheme.textDim)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)

            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 340, maxHeight: 260)
                        .cornerRadius(8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SteveTheme.border, lineWidth: 1)
                        )
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: 340, maxHeight: 260)
                } else {
                    Text("Image unavailable")
                        .font(SteveTheme.label(11))
                        .foregroundStyle(SteveTheme.textDim)
                        .frame(maxWidth: 340, maxHeight: 260)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SteveTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SteveTheme.border, lineWidth: 1)
        )
        .task(id: url) {
            isLoading = true
            image = NSImage(contentsOf: url)
            isLoading = false
        }
    }
}
#endif
