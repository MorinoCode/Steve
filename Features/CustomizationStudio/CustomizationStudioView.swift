import SwiftUI
import AVFoundation
import SteveCore
import SteveAvatar3D
import SteveVoice

/// Live full-body 3D character preview plus the full avatar, anchor, voice, and persona studio.
struct CustomizationStudioView: View {
    @Environment(AppServices.self) private var services

    private let voices = VoiceSynthesizer.availableEnglishVoices()
    private let palette: [RGBAColor] = [
        .pixelWhite, .stevePurple, .stevePurpleDeep, .steveTeal,
        .graphite, .silver, .warmAmber, .haloWhite,
    ]

    private var usesAppleVoice: Bool {
        if let identifier = services.avatarConfig.voice.voiceIdentifier {
            return NeuralVoiceCatalog.neuralVoiceID(for: identifier) == nil
        }
        return !NeuralVoiceCatalog.isSupportedOnThisDevice
    }

    private var config: Binding<AvatarConfig> {
        Binding(
            get: { services.avatarConfig },
            set: { services.updateAvatarConfig($0) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                preview
                presets
                appearance
                stageLook
                accessories
                motionAndAnchor
                voice
                persona
            }
            .padding(20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(SteveTheme.background.ignoresSafeArea())
        .navigationTitle("Customize")
        .onAppear {
            // Let the studio preview animate while nothing else is driving the avatar.
            if services.avatarController.state == .dormant {
                services.avatarController.setState(.idle)
            }
        }
        .onDisappear {
            if services.assistant.flow == .idle {
                services.avatarController.setState(.dormant)
            }
        }
    }

    // MARK: - Preview

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(services.isNightNow ? Color(red: 0.04, green: 0.05, blue: 0.11) : SteveTheme.panel)
            PixelGridBackground(spacing: 18)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            RadialGradient(
                colors: [services.avatarConfig.accentColor.color.opacity(services.isNightNow ? 0.42 : 0.3), .clear],
                center: .center,
                startRadius: 30,
                endRadius: 250
            )
            SteveAvatarView(
                controller: services.avatarController,
                isAnimated: !services.isUITestMode,
                interactive: true
            )
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SteveTheme.border, lineWidth: 1)
        )
        .overlay(alignment: .bottomLeading) {
            PixelChip(text: "TAP STEVE TO HOP", tint: SteveTheme.teal)
                .padding(14)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                services.voiceSynthesizer.speak(
                    "Hi, I'm Steve. This is how I look and sound.",
                    settings: services.avatarConfig.voice
                )
            } label: {
                Label("Test Voice", systemImage: "speaker.wave.2.fill")
                    .font(SteveTheme.label(12))
                    .foregroundStyle(SteveTheme.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(SteveTheme.panel.opacity(0.92))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(services.avatarConfig.accentColor.color.opacity(0.5), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .padding(14)
            .accessibilityLabel("Test current voice")
            .accessibilityIdentifier("customize.testVoice")
        }
    }

    // MARK: - Presets

    private var presets: some View {
        SteveCard(title: "Presets", systemImage: "wand.and.stars") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(AvatarPreset.allCases) { preset in
                        let sample = preset.makeConfig()
                        let isSelected = services.avatarConfig.headPreset == sample.headPreset
                        Button {
                            apply(preset)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(SteveTheme.background)
                                    MiniAvatarView(
                                        primary: sample.primaryColor,
                                        accent: sample.accentColor,
                                        status: .listening,
                                        size: 52
                                    )
                                }
                                .frame(width: 58, height: 58)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? SteveTheme.purple : SteveTheme.border,
                                            lineWidth: isSelected ? 2 : 1
                                        )
                                )
                                Text(preset.title)
                                    .font(SteveTheme.heading(12))
                                    .foregroundStyle(SteveTheme.text)
                                Text(preset.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(SteveTheme.textDim)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                    .frame(height: 28, alignment: .top)
                            }
                            .padding(12)
                            .frame(width: 150, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? SteveTheme.purple.opacity(0.16) : SteveTheme.background.opacity(0.5))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? SteveTheme.purple.opacity(0.6) : SteveTheme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("customize.preset.\(preset.rawValue)")
                    }
                }
            }
        }
    }

    private func apply(_ preset: AvatarPreset) {
        var newConfig = preset.makeConfig()
        // Keep the user's voice and persona choices.
        newConfig.voice = services.avatarConfig.voice
        newConfig.personaTone = services.avatarConfig.personaTone
        newConfig.personaPrompt = services.avatarConfig.personaPrompt
        newConfig.anchorEdge = services.avatarConfig.anchorEdge
        newConfig.name = services.avatarConfig.name
        services.updateAvatarConfig(newConfig)
    }

    // MARK: - Appearance

    private var appearance: some View {
        SteveCard(title: "Appearance", systemImage: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Proportions").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Picker("Proportions", selection: config.headPreset) {
                    ForEach(HeadPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Finish").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Picker("Material", selection: config.material) {
                    ForEach(MaterialPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            colorRow(title: "Key Light Color", selection: \.primaryColor)
            colorRow(title: "Aura Color", selection: \.accentColor)
        }
    }

    private var stageLook: some View {
        SteveCard(title: "Day / Night Look", systemImage: "sun.max.fill") {
            Picker("Stage Look", selection: Binding(
                get: { services.stageAppearance },
                set: { services.setStageAppearance($0) }
            )) {
                ForEach(DayNightMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("customize.stageAppearance")
            Text(services.stageAppearance.detail)
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
            Text("Automatic switches to the night background from 7 PM to 6 AM. The choice also changes the chat stage and preview.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }

    private func colorRow(title: String, selection: WritableKeyPath<AvatarConfig, RGBAColor>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Spacer()
                ColorPicker(
                    title,
                    selection: Binding(
                        get: { services.avatarConfig[keyPath: selection].color },
                        set: { newColor in
                            var updated = services.avatarConfig
                            updated[keyPath: selection] = RGBAColor(color: newColor)
                            services.updateAvatarConfig(updated)
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(palette.indices, id: \.self) { index in
                        let swatch = palette[index]
                        let isSelected = services.avatarConfig[keyPath: selection] == swatch
                        Button {
                            var updated = services.avatarConfig
                            updated[keyPath: selection] = swatch
                            services.updateAvatarConfig(updated)
                        } label: {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(swatch.color)
                                .frame(width: 26, height: 26)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.18), lineWidth: isSelected ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(title) swatch \(swatch.hexString)")
                    }
                }
            }
        }
    }

    // MARK: - Accessories

    private var accessories: some View {
        SteveCard(title: "Accessories", systemImage: "eyeglasses") {
            ForEach(AvatarAccessory.allCases) { accessory in
                Toggle(isOn: Binding(
                    get: { services.avatarConfig.hasAccessory(accessory) },
                    set: { isOn in
                        var updated = services.avatarConfig
                        updated.setAccessory(accessory, enabled: isOn)
                        services.updateAvatarConfig(updated)
                    }
                )) {
                    Label(accessory.title, systemImage: accessory.systemImage)
                        .font(SteveTheme.label(13))
                        .foregroundStyle(SteveTheme.text)
                }
                .tint(SteveTheme.purple)
                .accessibilityIdentifier("customize.accessory.\(accessory.rawValue)")
            }
            Text("Glasses, turtleneck, and aura update the 3D Steve live. Turn the turtleneck off for a crew-neck look, or turn glasses off to see Steve without them.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }

    // MARK: - Motion & Anchor

    private var motionAndAnchor: some View {
        SteveCard(title: "Motion & Spawn Anchor", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
            labeledSlider("Animation Energy", value: config.animationEnergy, range: 0...1)
            labeledSlider("Scale", value: config.scale, range: 0.6...1.4)
            labeledSlider("Glow Intensity", value: config.glowIntensity, range: 0...1)

            VStack(alignment: .leading, spacing: 8) {
                Text("Spawn Anchor").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Picker("Spawn Anchor", selection: config.anchorEdge) {
                    ForEach(AnchorEdge.allCases) { edge in
                        Label(edge.displayName, systemImage: edge.systemImage).tag(edge)
                    }
                }
                .labelsHidden()
                Text("This edge positions the compact HUD panel on Mac. Steve's home stage stays at the top of the Steve tab, and he stands in place instead of wandering over the chat.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }
        }
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(SteveTheme.textDim)
            }
            Slider(value: value, in: range)
                .tint(SteveTheme.purple)
        }
    }

    // MARK: - Voice

    private var voice: some View {
        SteveCard(title: "Voice", systemImage: "waveform") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Voice").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Picker("Voice", selection: Binding(
                    get: { services.avatarConfig.voice.voiceIdentifier ?? "" },
                    set: { newValue in
                        var updated = services.avatarConfig
                        updated.voice.voiceIdentifier = newValue.isEmpty ? nil : newValue
                        services.updateAvatarConfig(updated)
                    }
                )) {
                    Text("Automatic (Natural voice)").tag("")
                    if NeuralVoiceCatalog.isSupportedOnThisDevice {
                        ForEach(NeuralVoiceCatalog.voices) { voice in
                            Text("\(voice.title) · Natural — \(voice.detail)")
                                .tag(NeuralVoiceCatalog.identifier(for: voice.id))
                        }
                    }
                    ForEach(voices, id: \.identifier) { voice in
                        Text("\(VoiceSynthesizer.displayName(for: voice)) · System · \(voice.language)").tag(voice.identifier)
                    }
                }
                .labelsHidden()
                if services.avatarConfig.voice.voiceIdentifier == nil {
                    if let neuralID = NeuralVoiceCatalog.neuralVoiceID(for: nil) {
                        Text("Automatic picks: \(NeuralVoiceCatalog.displayName(forID: neuralID)) (on-device neural voice)")
                            .font(.footnote)
                            .foregroundStyle(SteveTheme.teal)
                            .accessibilityIdentifier("customize.voiceAuto")
                    } else if let autoVoice = VoiceSynthesizer.preferredVoice(for: .default) {
                        Text("Automatic picks: \(VoiceSynthesizer.displayName(for: autoVoice))")
                            .font(.footnote)
                            .foregroundStyle(SteveTheme.teal)
                            .accessibilityIdentifier("customize.voiceAuto")
                    }
                }
            }

            neuralDownloadStatus
            persianVoiceGuide

            if usesAppleVoice {
                labeledSlider(
                    "Pitch",
                    value: Binding(
                        get: { Double(services.avatarConfig.voice.pitch) },
                        set: { newValue in
                            var updated = services.avatarConfig
                            updated.voice.pitch = Float(newValue)
                            services.updateAvatarConfig(updated)
                        }
                    ),
                    range: 0.75...1.35
                )
            }
            labeledSlider(
                "Speaking Rate",
                value: Binding(
                    get: { Double(services.avatarConfig.voice.rate) },
                    set: { newValue in
                        var updated = services.avatarConfig
                        updated.voice.rate = Float(newValue)
                        services.updateAvatarConfig(updated)
                    }
                ),
                range: 0.3...0.85
            )

            Button {
                services.voiceSynthesizer.speak(
                    "Hi, I'm Steve. How can I help you today?",
                    settings: services.avatarConfig.voice
                )
            } label: {
                Label("Preview Voice", systemImage: "play.circle.fill")
            }
            .buttonStyle(.bordered)
            .tint(SteveTheme.purple)
            .accessibilityIdentifier("customize.previewVoice")

            Text("Automatic uses Steve's natural on-device neural voice (Kokoro), which sounds far more human than system voices. The first use downloads about 240 MB once; after that it works offline. Apple system voices stay available as a fallback. Pitch applies to system voices only; Speaking Rate sets the pace for both. Persian replies always use an Apple Persian system voice because the neural voice is English-only.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }

    private var persianVoiceGuide: some View {
        let status = PersianVoiceSupport.status()
        return VStack(alignment: .leading, spacing: 4) {
            Text("Persian Voice")
                .font(SteveTheme.heading(13))
                .foregroundStyle(SteveTheme.text)
            Text(status.summary)
                .font(.footnote)
                .foregroundStyle(status.isNatural ? SteveTheme.teal : SteveTheme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            if !status.isNatural {
                ForEach(Array(status.installSteps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)")
                        .font(.caption)
                        .foregroundStyle(SteveTheme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !status.needsInstall {
                Text("Using: \(status.selected?.displayName ?? "")")
                    .font(.caption2)
                    .foregroundStyle(SteveTheme.textDim)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("customize.persianVoice")
    }

    /// Shows first-download progress for the natural voice and lets the user
    /// switch to an Apple system voice while the download continues.
    @ViewBuilder
    private var neuralDownloadStatus: some View {
        switch services.voiceSynthesizer.neuralVoiceStatus {
        case .preparing(let progress):
            VStack(alignment: .leading, spacing: 8) {
                if let progress {
                    ProgressView(value: progress)
                    Text("Downloading natural voice… \(Int(progress * 100))%")
                        .font(.footnote)
                        .foregroundStyle(SteveTheme.textDim)
                        .accessibilityIdentifier("customize.voiceDownloadProgress")
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing natural voice…")
                            .font(.footnote)
                            .foregroundStyle(SteveTheme.textDim)
                            .accessibilityIdentifier("customize.voiceDownloadProgress")
                    }
                }
                Button {
                    useSystemVoiceMeanwhile()
                } label: {
                    Label("Use System Voice Meanwhile", systemImage: "speaker.wave.2.fill")
                }
                .buttonStyle(.bordered)
                .tint(SteveTheme.purple)
                .accessibilityIdentifier("customize.useSystemVoiceMeanwhile")
                Text("Steve can answer right away with an Apple system voice while the natural voice finishes downloading in the background.")
                    .font(.footnote)
                    .foregroundStyle(SteveTheme.textDim)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text("Natural voice download failed: \(message)")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") {
                    services.voiceSynthesizer.prepareNeuralVoiceIfNeeded(settings: services.avatarConfig.voice)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("customize.retryVoiceDownload")
            }
        case .idle, .ready:
            EmptyView()
        }
    }

    private func useSystemVoiceMeanwhile() {
        guard let autoVoice = VoiceSynthesizer.preferredVoice(for: .default) else { return }
        var updated = services.avatarConfig
        updated.voice.voiceIdentifier = autoVoice.identifier
        services.updateAvatarConfig(updated)
        services.voiceSynthesizer.switchToAppleVoiceNow(settings: updated.voice)
    }

    // MARK: - Persona

    private var persona: some View {
        SteveCard(title: "Personality", systemImage: "person.crop.circle.badge.sparkles") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tone").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                Picker("Tone", selection: config.personaTone) {
                    ForEach(PersonaTone.allCases) { tone in
                        Text(tone.title).tag(tone)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Persona Instructions").font(SteveTheme.heading(13)).foregroundStyle(SteveTheme.text)
                TextField(
                    "e.g. Always answer like a concise product keynote.",
                    text: config.personaPrompt,
                    axis: .vertical
                )
                .font(.footnote)
                .lineLimit(2...5)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SteveTheme.background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(SteveTheme.border, lineWidth: 1)
                )
            }

            Text("The tone and instructions are added to Steve's system prompt for every conversation.")
                .font(.footnote)
                .foregroundStyle(SteveTheme.textDim)
        }
    }
}
