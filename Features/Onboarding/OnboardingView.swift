import SwiftUI
import AVFoundation
import Speech
import SteveCore
import SteveAI
import SteveAvatar3D

/// First-run walkthrough: welcome, progressive permission requests, AI engine
/// status, and a short usage primer, styled as a dark companion app.
struct OnboardingView: View {
    @Environment(AppServices.self) private var services
    var onFinish: () -> Void

    @State private var step = 0
    @State private var micAuthorized = false
    @State private var speechStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    @State private var isRequesting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stepCount = 4

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case 0: welcomeStep
                    case 1: permissionsStep
                    case 2: aiEngineStep
                    default: readyStep
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .background(SteveTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            await refreshPermissions()
        }
        .interactiveDismissDisabled()
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: 12) {
            MiniAvatarView(primary: .pixelWhite, accent: .stevePurple, status: step == 0 ? .emerging : .listening, size: 36)
            Text("Welcome to Steve")
                .font(SteveTheme.heading(15))
                .foregroundStyle(SteveTheme.text)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<stepCount, id: \.self) { index in
                    Rectangle()
                        .fill(index == step ? SteveTheme.purple : SteveTheme.border)
                        .frame(width: index == step ? 14 : 6, height: 6)
                }
            }
            .accessibilityLabel("Step \(step + 1) of \(stepCount)")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(SteveTheme.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(SteveTheme.border).frame(height: 1)
        }
    }

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("Back") {
                    withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.2)) { step -= 1 }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 8))
                .accessibilityIdentifier("onboarding.back")
            }
            Spacer()
            if step == 0 {
                Button("Skip") {
                    onFinish()
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 8))
                .tint(SteveTheme.textDim)
                .accessibilityIdentifier("onboarding.skip")
            }
            if step < stepCount - 1 {
                Button("Continue") {
                    withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.2)) { step += 1 }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 8))
                .tint(SteveTheme.purple)
                .accessibilityIdentifier("onboarding.continue")
            } else {
                Button("Get Started") {
                    onFinish()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 8))
                .tint(SteveTheme.purple)
                .accessibilityIdentifier("onboarding.getStarted")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(SteveTheme.panel)
        .overlay(alignment: .top) {
            Rectangle().fill(SteveTheme.border).frame(height: 1)
        }
    }

    // MARK: - Steps

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(SteveTheme.panel)
                PixelGridBackground(spacing: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                RadialGradient(
                    colors: [SteveTheme.purple.opacity(0.32), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: 220
                )
                MiniAvatarView(primary: .pixelWhite, accent: .stevePurple, status: .speaking, amplitude: 0.6, size: 210)
            }
            .frame(height: 240)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(SteveTheme.border, lineWidth: 1)
            )

            Text("> HELLO, WORLD")
                .font(SteveTheme.label(11))
                .foregroundStyle(SteveTheme.purple)
            Text("Hi, I'm Steve.")
                .font(SteveTheme.title(28))
                .foregroundStyle(SteveTheme.text)
            Text("A private, Apple-native voice assistant with a playful, Pixar-style 3D Steve companion that lives on your iPhone, iPad, and Mac.")
                .font(.body)
                .foregroundStyle(SteveTheme.textDim)

            featureRow("bubble.left.and.bubble.right.fill", "Talk or type", "Ask questions, draft messages, check weather, calendar, transit, and search the web.")
            featureRow("sparkles", "Meet your 3D companion", "A full-body Pixar-style Steve with round glasses, a black turtleneck, hands, and sneakers. He stands on his hologram dock and talks with his hands. Tap him to make him hop.")
            featureRow("lock.shield.fill", "Private by default", "On-device Apple Intelligence and MLX models first. Cloud is optional and off by default.")
        }
    }

    private func featureRow(_ systemImage: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(SteveTheme.purple)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SteveTheme.heading(13))
                    .foregroundStyle(SteveTheme.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }
        }
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Permissions, only when you need them")
                .font(SteveTheme.title(22))
                .foregroundStyle(SteveTheme.text)
            Text("Steve asks for each permission at the moment it is first used. You can grant voice permissions now or later when you tap the mic.")
                .font(.subheadline)
                .foregroundStyle(SteveTheme.textDim)

            SteveCard(title: "Microphone", systemImage: "mic.fill") {
                HStack {
                    Text(micAuthorized ? "Allowed" : "Not granted yet")
                        .font(.subheadline)
                        .foregroundStyle(micAuthorized ? SteveTheme.teal : SteveTheme.textDim)
                    Spacer()
                    if !micAuthorized {
                        Button(isRequesting ? "Requesting…" : "Allow Microphone") {
                            isRequesting = true
                            Task {
                                micAuthorized = await services.audioSession.requestRecordPermission()
                                isRequesting = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(SteveTheme.purple)
                        .disabled(isRequesting)
                        .accessibilityIdentifier("onboarding.allowMicrophone")
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(SteveTheme.teal)
                    }
                }
                Text("Used for voice input. Audio stays on device when on-device recognition is available.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }

            SteveCard(title: "Speech Recognition", systemImage: "waveform") {
                HStack {
                    Text(speechStatusText)
                        .font(.subheadline)
                        .foregroundStyle(speechStatus == .authorized ? SteveTheme.teal : SteveTheme.textDim)
                    Spacer()
                    if speechStatus == .notDetermined {
                        Button(isRequesting ? "Requesting…" : "Allow Speech") {
                            isRequesting = true
                            Task {
                                speechStatus = await services.speechRecognizer.requestAuthorization()
                                isRequesting = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(SteveTheme.purple)
                        .disabled(isRequesting)
                        .accessibilityIdentifier("onboarding.allowSpeech")
                    } else if speechStatus == .authorized {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(SteveTheme.teal)
                    }
                }
                Text("Transcribes what you say with SFSpeechRecognizer (en-US). Steve prefers on-device recognition when the device supports it.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }

            SteveCard(title: "Wake Word (“Steve”)", systemImage: "waveform") {
                Text("On by default after setup. Say “Steve” or “Hey Steve” to wake Steve and start talking. It uses Microphone and Speech Recognition permission, which the system asks for first. On iPhone and iPad it listens only while the app is open; on Mac it listens while Steve is running. You can turn it off in Settings, or say “Hey Siri, talk to Steve” for hands-free use when the app is closed.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }

            SteveCard(title: "Other permissions", systemImage: "hand.raised.fill") {
                Text("Calendar, Reminders, Contacts, Location, and Weather are requested only when you ask Steve to use them. Notifications let Live Activities appear on the Lock Screen and Dynamic Island.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }
        }
    }

    private var aiEngineStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("On-device first AI")
                .font(SteveTheme.title(22))
                .foregroundStyle(SteveTheme.text)
            Text("Steve picks the best available engine in this order: Apple Intelligence (Foundation Models), then a local MLX model, then optional Cloud BYOK only if you turn it on in Settings.")
                .font(.subheadline)
                .foregroundStyle(SteveTheme.textDim)

            if services.providerStatuses.isEmpty {
                ProgressView("Checking available engines…")
                    .tint(SteveTheme.purple)
            } else {
                ForEach(services.providerStatuses) { status in
                    SteveCard(title: status.tier.shortTitle, systemImage: status.tier.systemImage) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: status.availability.isAvailable ? "checkmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(status.availability.isAvailable ? SteveTheme.teal : SteveTheme.textDim)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(status.availability.isAvailable ? "Available" : "Unavailable")
                                    .font(SteveTheme.heading(13))
                                    .foregroundStyle(SteveTheme.text)
                                if let reason = status.availability.reason {
                                    Text(reason).font(.footnote).foregroundStyle(SteveTheme.textDim)
                                }
                            }
                        }
                    }
                }
            }

            localModelCard

            Button("Refresh Status") {
                Task { await services.refreshProviderStatuses() }
            }
            .buttonStyle(.bordered)
            .tint(SteveTheme.purple)
            .accessibilityIdentifier("onboarding.refreshStatus")

            Text("Steve downloads the local MLX model automatically when no on-device engine is ready yet. No API key is needed for on-device engines; cloud is optional in Settings.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }

    /// Shows readiness of the local MLX model with a clear download action or progress.
    @ViewBuilder
    private var localModelCard: some View {
        let appleReady = services.providerStatuses.first(where: { $0.tier == .appleFoundationModels })?.availability.isAvailable ?? false
        let mlxReady = services.providerStatuses.first(where: { $0.tier == .mlxLocal })?.availability.isAvailable ?? false
        let failureMessage: String? = {
            if case .failed(let message) = services.localModelPreparationState { return message }
            return nil
        }()
        SteveCard(title: "Local Model", systemImage: "arrow.down.circle.fill") {
            switch services.localModelPreparationState {
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: progress)
                        .tint(SteveTheme.purple)
                    Text("Downloading and preparing the local model… \(Int(progress * 100))%")
                        .font(SteveTheme.label(12))
                        .foregroundStyle(SteveTheme.text)
                        .accessibilityIdentifier("onboarding.localModelStatus")
                    Text("You can continue. Steve will use it as soon as it is ready.")
                        .font(.footnote)
                        .foregroundStyle(SteveTheme.textDim)
                }
            case .retrying(let seconds, let attempt, let totalAttempts):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(SteveTheme.purple)
                    Text("Retrying in \(seconds)s (attempt \(attempt) of \(totalAttempts))…")
                        .font(SteveTheme.label(12))
                        .foregroundStyle(SteveTheme.text)
                        .accessibilityIdentifier("onboarding.localModelStatus")
                }
            case .idle, .failed:
                if mlxReady {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(SteveTheme.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ready on this device")
                                .font(SteveTheme.heading(13))
                                .foregroundStyle(SteveTheme.text)
                                .accessibilityIdentifier("onboarding.localModelStatus")
                            Text("Steve can answer locally without an API key.")
                                .font(.footnote)
                                .foregroundStyle(SteveTheme.textDim)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "circle.dashed")
                                .foregroundStyle(SteveTheme.textDim)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Not ready yet")
                                    .font(SteveTheme.heading(13))
                                    .foregroundStyle(SteveTheme.text)
                                    .accessibilityIdentifier("onboarding.localModelStatus")
                                Text(appleReady
                                    ? "Download the local MLX model as an on-device fallback for Apple Intelligence."
                                    : "Apple Intelligence is not ready yet. Download the local MLX model once so Steve can answer on-device.")
                                    .font(.footnote)
                                    .foregroundStyle(SteveTheme.textDim)
                            }
                        }
                        if let failureMessage {
                            Text("Download failed: \(failureMessage)")
                                .font(.footnote)
                                .foregroundStyle(SteveTheme.warning)
                        }
                        if !MLXModelCatalog.isSupportedOnThisDevice {
                            Text("Local MLX models are not supported in the iOS Simulator.")
                                .font(.footnote)
                                .foregroundStyle(SteveTheme.textDim)
                        } else if MLXModelCatalog.hasSufficientRAM {
                            Button(failureMessage == nil ? "Download Local Model" : "Try Download Again") {
                                services.prepareMLXModel()
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.roundedRectangle(radius: 8))
                            .tint(SteveTheme.purple)
                            .accessibilityIdentifier("onboarding.downloadModel")
                        } else {
                            Text("Local models need at least 8 GB of RAM.")
                                .font(.footnote)
                                .foregroundStyle(SteveTheme.textDim)
                        }
                    }
                }
            }
        }
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("You're all set")
                .font(SteveTheme.title(22))
                .foregroundStyle(SteveTheme.text)
            Text("Here are a few ways to talk to Steve.")
                .font(.subheadline)
                .foregroundStyle(SteveTheme.textDim)

            tipRow("mic.fill", "Tap the mic or type", "Use the mic button in the Steve tab to start listening, or type any request in the input bar.")
            tipRow("hand.tap.fill", "Tap Steve", "Steve stands on his hologram dock in the Steve tab. Tap him to make him hop, and watch him gesture, nod, and move his mouth while he speaks. On Mac, press ⌘⇧C to call him onto the desktop; click him to hide him.")
            tipRow("waveform", "Say “Steve”", "Wake word is on by default. While the app is open on iPhone or iPad — or whenever Steve runs on Mac — say “Steve” or “Hey Steve” to start listening. Steve asks for Microphone and Speech Recognition permission first. You can turn it off in Settings.")
            tipRow("sparkles", "Siri & Shortcuts", "Add Steve to the Action Button, Control Center, or Lock Screen. Say “Hey Siri, talk to Steve” to wake Steve even when the app is closed.")
            tipRow("paintpalette.fill", "Customize", "Change Steve's glasses, turtleneck, aura, lighting, size, dock edge, voice, and persona in the Customize tab.")
            tipRow("key.fill", "Cloud is optional", "On-Device Only mode never sends requests to a cloud model. Add an OpenAI-compatible key in Settings if you want cloud fallback.")
        }
    }

    private func tipRow(_ systemImage: String, _ title: String, _ detail: String) -> some View {
        SteveCard(title: title, systemImage: systemImage) {
            Text(detail)
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }

    // MARK: - Permissions

    private var speechStatusText: String {
        switch speechStatus {
        case .authorized: return "Allowed"
        case .denied: return "Denied in Settings"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not granted yet"
        @unknown default: return "Unknown"
        }
    }

    private func refreshPermissions() async {
        speechStatus = services.speechRecognizer.authorizationStatus
        #if os(iOS)
        micAuthorized = AVAudioApplication.shared.recordPermission == .granted
        #elseif os(macOS)
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        #endif
    }
}
