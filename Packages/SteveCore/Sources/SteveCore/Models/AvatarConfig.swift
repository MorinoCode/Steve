import Foundation

/// Composition family for the 3D Steve bust.
public enum HeadPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case classic
    case round
    case tall
    case orb

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: return "Classic"
        case .round: return "Round"
        case .tall: return "Tall"
        case .orb: return "Orb"
        }
    }
}

/// Surface finish for the avatar materials.
public enum MaterialPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case matte
    case glossy
    case metallic
    case glass

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .matte: return "Matte"
        case .glossy: return "Glossy"
        case .metallic: return "Metallic"
        case .glass: return "Glass"
        }
    }
}

/// Optional accessory pieces attached to the avatar.
public enum AvatarAccessory: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case roundGlasses
    case turtleneck
    case halo

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .roundGlasses: return "Round Glasses"
        case .turtleneck: return "Black Turtleneck"
        case .halo: return "Studio Aura"
        }
    }

    public var systemImage: String {
        switch self {
        case .roundGlasses: return "eyeglasses"
        case .turtleneck: return "tshirt"
        case .halo: return "sparkles"
        }
    }
}

/// Speaking style that shapes the persona prompt.
public enum PersonaTone: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case warm
    case concise
    case playful
    case visionary

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .warm: return "Warm"
        case .concise: return "Concise"
        case .playful: return "Playful"
        case .visionary: return "Visionary"
        }
    }

    public var instruction: String {
        switch self {
        case .warm: return "Speak like a warm, close friend: relaxed, natural, and encouraging. Use contractions and sound human."
        case .concise: return "Be brief and direct, like a sharp friend. Prefer short natural sentences, contractions, and no filler."
        case .playful: return "Be cool, casual, and quick-witted. Use contractions and natural phrasing. Drop one short clever joke or playful one-liner when it fits, but keep it cool: never cringey, never mean, and never let the joke bury the answer."
        case .visionary: return "Be inspiring and forward-looking, like a product keynote, with a natural conversational voice."
        }
    }
}

/// Voice parameters forwarded to the speech synthesizer.
public struct VoiceSettings: Codable, Hashable, Sendable {
    /// `nil` picks the natural neural voice automatically; `neural:<id>` selects a neural voice;
    /// an Apple `AVSpeechSynthesisVoice` identifier selects a system voice.
    public var voiceIdentifier: String?
    /// Pitch multiplier in `0.5...2.0`. `1.0` is the natural voice; `0.94` keeps a natural, slightly cool tone.
    public var pitch: Float
    /// Speaking rate in `0.0...1.0`. `0.5` is the system default pace; `0.52` is a natural, lively conversational pace.
    public var rate: Float

    public init(voiceIdentifier: String? = nil, pitch: Float = 0.94, rate: Float = 0.52) {
        self.voiceIdentifier = voiceIdentifier
        self.pitch = min(max(pitch, 0.5), 2.0)
        self.rate = min(max(rate, 0.0), 1.0)
    }

    public static let `default` = VoiceSettings()
}

/// Everything the user can customize about Steve.
public struct AvatarConfig: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var headPreset: HeadPreset
    public var material: MaterialPreset
    public var primaryColor: RGBAColor
    public var accentColor: RGBAColor
    public var accessories: [AvatarAccessory]
    /// `0` = calm, `1` = energetic. Scales idle and speaking motion.
    public var animationEnergy: Double
    /// Overall avatar scale in `0.6...1.4`.
    public var scale: Double
    public var anchorEdge: AnchorEdge
    /// Strength of the halo / aura glow in `0.0...1.0`.
    public var glowIntensity: Double
    public var voice: VoiceSettings
    public var personaTone: PersonaTone
    public var personaPrompt: String
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "Steve",
        headPreset: HeadPreset = .classic,
        material: MaterialPreset = .glossy,
        primaryColor: RGBAColor = .pixelWhite,
        accentColor: RGBAColor = .stevePurple,
        accessories: [AvatarAccessory] = [.roundGlasses, .turtleneck],
        animationEnergy: Double = 0.6,
        scale: Double = 1.0,
        anchorEdge: AnchorEdge = .topIslandOrNotch,
        glowIntensity: Double = 0.45,
        voice: VoiceSettings = .default,
        personaTone: PersonaTone = .playful,
        personaPrompt: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.headPreset = headPreset
        self.material = material
        self.primaryColor = primaryColor
        self.accentColor = accentColor
        self.accessories = accessories
        self.animationEnergy = min(max(animationEnergy, 0), 1)
        self.scale = min(max(scale, 0.6), 1.4)
        self.anchorEdge = anchorEdge
        self.glowIntensity = min(max(glowIntensity, 0), 1)
        self.voice = voice
        self.personaTone = personaTone
        self.personaPrompt = personaPrompt
        self.updatedAt = updatedAt
    }

    public static let `default` = AvatarConfig()

    public func hasAccessory(_ accessory: AvatarAccessory) -> Bool {
        accessories.contains(accessory)
    }

    public mutating func setAccessory(_ accessory: AvatarAccessory, enabled: Bool) {
        var set = Set(accessories)
        if enabled { set.insert(accessory) } else { set.remove(accessory) }
        accessories = AvatarAccessory.allCases.filter { set.contains($0) }
    }

    /// Upgrades the old stored voice defaults (`pitch 0.80`, `rate 0.38`) to the natural,
    /// conversational defaults. Explicit user tuning is left alone. The old unmodified
    /// "Warm" tone also becomes the cool, playful default.
    public func migratedFromLegacyVoiceDefaults() -> AvatarConfig {
        let legacyTuning = abs(voice.pitch - 0.80) < 0.001 && abs(voice.rate - 0.38) < 0.001
        guard legacyTuning else { return self }
        var updated = self
        updated.voice = VoiceSettings(voiceIdentifier: voice.voiceIdentifier)
        let trimmed = personaPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if personaTone == .warm && trimmed.isEmpty {
            updated.personaTone = .playful
        }
        return updated
    }

    /// System prompt fragment built from the tone and the custom persona prompt.
    public var personaInstruction: String {
        let trimmed = personaPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return personaTone.instruction
        }
        return "\(personaTone.instruction) \(trimmed)"
    }
}

/// Curated ready-to-use looks for the customization studio.
public enum AvatarPreset: String, CaseIterable, Hashable, Sendable, Identifiable {
    case classicKeynote
    case midnightHalo
    case minimalOrb
    case friendAva
    case friendLeo
    case friendMaya
    case friendZoe
    case friendKai
    case friendSora

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classicKeynote: return "Keynote Classic"
        case .midnightHalo: return "Midnight Glow"
        case .minimalOrb: return "Studio Minimal"
        case .friendAva: return "Ava"
        case .friendLeo: return "Leo"
        case .friendMaya: return "Maya"
        case .friendZoe: return "Zoe"
        case .friendKai: return "Kai"
        case .friendSora: return "Sora"
        }
    }

    public var subtitle: String {
        switch self {
        case .classicKeynote: return "Round glasses, black turtleneck, classic studio light"
        case .midnightHalo: return "Round glasses, crew-neck, purple aura"
        case .minimalOrb: return "No glasses, crew-neck, warm amber glow"
        case .friendAva: return "Steve's friend · teal studio look with glasses"
        case .friendLeo: return "Steve's friend · warm amber round look"
        case .friendMaya: return "Steve's friend · silver glass look with aura"
        case .friendZoe: return "Steve's friend · rose gold round look with halo"
        case .friendKai: return "Steve's friend · slate blue tall look, matte finish"
        case .friendSora: return "Steve's friend · warm amber orb look, glossy finish"
        }
    }

    public func makeConfig() -> AvatarConfig {
        switch self {
        case .classicKeynote:
            return AvatarConfig(
                name: "Steve",
                headPreset: .classic,
                material: .glossy,
                primaryColor: .pixelWhite,
                accentColor: .stevePurple,
                accessories: [.roundGlasses, .turtleneck],
                animationEnergy: 0.6,
                glowIntensity: 0.45,
                personaTone: .playful
            )
        case .midnightHalo:
            return AvatarConfig(
                name: "Steve",
                headPreset: .tall,
                material: .metallic,
                primaryColor: .silver,
                accentColor: .stevePurple,
                accessories: [.roundGlasses, .halo],
                animationEnergy: 0.75,
                glowIntensity: 0.85,
                personaTone: .concise
            )
        case .minimalOrb:
            return AvatarConfig(
                name: "Steve",
                headPreset: .orb,
                material: .glass,
                primaryColor: .haloWhite,
                accentColor: .warmAmber,
                accessories: [.halo],
                animationEnergy: 0.45,
                glowIntensity: 0.7,
                personaTone: .playful
            )
        case .friendAva:
            return AvatarConfig(
                name: "Ava",
                headPreset: .round,
                material: .glossy,
                primaryColor: .pixelWhite,
                accentColor: .steveTeal,
                accessories: [.roundGlasses],
                animationEnergy: 0.7,
                glowIntensity: 0.6,
                personaTone: .warm
            )
        case .friendLeo:
            return AvatarConfig(
                name: "Leo",
                headPreset: .classic,
                material: .matte,
                primaryColor: .silver,
                accentColor: .warmAmber,
                accessories: [.turtleneck],
                animationEnergy: 0.55,
                glowIntensity: 0.5,
                personaTone: .playful
            )
        case .friendMaya:
            return AvatarConfig(
                name: "Maya",
                headPreset: .tall,
                material: .glass,
                primaryColor: .haloWhite,
                accentColor: .stevePurpleDeep,
                accessories: [.halo, .roundGlasses],
                animationEnergy: 0.65,
                glowIntensity: 0.8,
                personaTone: .concise
            )
        case .friendZoe:
            return AvatarConfig(
                name: "Zoe",
                headPreset: .round,
                material: .glossy,
                primaryColor: .pixelWhite,
                accentColor: .warmAmber,
                accessories: [.roundGlasses, .halo],
                animationEnergy: 0.7,
                glowIntensity: 0.75,
                personaTone: .warm
            )
        case .friendKai:
            return AvatarConfig(
                name: "Kai",
                headPreset: .tall,
                material: .matte,
                primaryColor: .silver,
                accentColor: .steveTeal,
                accessories: [.turtleneck],
                animationEnergy: 0.5,
                glowIntensity: 0.4,
                personaTone: .concise
            )
        case .friendSora:
            return AvatarConfig(
                name: "Sora",
                headPreset: .orb,
                material: .glossy,
                primaryColor: .haloWhite,
                accentColor: .stevePurple,
                accessories: [.halo],
                animationEnergy: 0.6,
                glowIntensity: 0.65,
                personaTone: .playful
            )
        }
    }
}
