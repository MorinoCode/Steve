import Foundation
import Testing
@testable import SteveCore

@Suite("SteveCore models")
struct SteveCoreModelTests {
    @Test("AnchorEdge has four edges and round-trips through Codable")
    func anchorEdgeRoundTrip() throws {
        #expect(AnchorEdge.allCases.count == 4)
        for edge in AnchorEdge.allCases {
            let data = try JSONEncoder().encode(edge)
            let decoded = try JSONDecoder().decode(AnchorEdge.self, from: data)
            #expect(decoded == edge)
            #expect(!edge.displayName.isEmpty)
        }
    }

    @Test("RGBAColor parses and formats hex values")
    func colorHexRoundTrip() {
        let orange = RGBAColor(hex: "#FF8800")
        #expect(orange != nil)
        #expect(orange?.red == 1.0)
        #expect(orange?.hexString == "#FF8800")

        let withAlpha = RGBAColor(hex: "11223380")
        #expect(withAlpha != nil)
        #expect(withAlpha?.alpha ?? 0 > 0.49 && (withAlpha?.alpha ?? 0) < 0.51)

        #expect(RGBAColor(hex: "#12345") == nil)
        #expect(RGBAColor(hex: "zzzzzz") == nil)

        let clamped = RGBAColor(red: 2, green: -1, blue: 0.5, alpha: 9)
        #expect(clamped.red == 1)
        #expect(clamped.green == 0)
        #expect(clamped.alpha == 1)
    }

    @Test("SendableValue decodes and encodes JSON")
    func sendableValueJSON() throws {
        let json = """
        {"name":"Steve","year":1976,"active":true,"items":[1,"two",null],"nested":{"ratio":0.5}}
        """
        let value = SendableValue.parse(json: json)
        #expect(value != nil)
        guard case .object(let object) = value else {
            Issue.record("Expected object")
            return
        }
        #expect(object["name"]?.stringValue == "Steve")
        #expect(object["year"]?.intValue == 1976)
        #expect(object["active"]?.boolValue == true)
        #expect(object["items"]?.arrayValue?.count == 3)
        #expect(object["nested"]?.objectValue?["ratio"]?.doubleValue == 0.5)

        let encoded = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(SendableValue.self, from: encoded)
        #expect(decoded == value)
    }

    @Test("SendableValue bridges JSONSerialization objects")
    func sendableValueFromAny() throws {
        let raw: [String: Any] = [
            "text": "hello",
            "count": 3,
            "flag": true,
            "list": [1, 2, 3],
            "nothing": NSNull(),
        ]
        let data = try JSONSerialization.data(withJSONObject: raw)
        let anyObject = try JSONSerialization.jsonObject(with: data)
        guard case .object(let dictionary) = SendableValue.from(any: anyObject) else {
            Issue.record("Expected object")
            return
        }
        #expect(dictionary["text"]?.stringValue == "hello")
        #expect(dictionary["count"]?.intValue == 3)
        #expect(dictionary["flag"]?.boolValue == true)
        #expect(dictionary["list"]?.arrayValue?.count == 3)
        #expect(dictionary["nothing"]?.isNull == true)
    }

    @Test("ToolJSONSchema encodes enum values and required fields")
    func toolSchemaEncoding() throws {
        let schema = ToolJSONSchema.object(
            properties: [
                "city": .string("City name"),
                "units": .string("Units", enumValues: ["c", "f"]),
                "days": .integer("Days ahead"),
            ],
            required: ["city"]
        )
        let encoded = schema.jsonString
        #expect(encoded.contains("\"enum\":[\"c\",\"f\"]"))
        #expect(encoded.contains("\"required\":[\"city\"]"))
        let data = try #require(encoded.data(using: .utf8))
        let decoded = try JSONDecoder().decode(ToolJSONSchema.self, from: data)
        #expect(decoded == schema)
        #expect(decoded.properties["units"]?.enumValues == ["c", "f"])

        let object = schema.jsonObject()
        #expect(object["type"] as? String == "object")
        #expect(object["required"] as? [String] == ["city"])
    }

    @Test("AvatarConfig round-trips and enforces limits")
    func avatarConfigCodable() throws {
        var config = AvatarConfig.default
        #expect(config.anchorEdge == .topIslandOrNotch)
        #expect(config.hasAccessory(.roundGlasses))

        config.setAccessory(.halo, enabled: true)
        #expect(config.hasAccessory(.halo))
        config.setAccessory(.roundGlasses, enabled: false)
        #expect(!config.hasAccessory(.roundGlasses))

        config.scale = 9
        config.animationEnergy = -3
        config.glowIntensity = 5

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AvatarConfig.self, from: data)
        // Values are clamped in the initializer, while Codable restores the stored values.
        let normalized = AvatarConfig(
            id: decoded.id,
            name: decoded.name,
            headPreset: decoded.headPreset,
            material: decoded.material,
            primaryColor: decoded.primaryColor,
            accentColor: decoded.accentColor,
            accessories: decoded.accessories,
            animationEnergy: decoded.animationEnergy,
            scale: decoded.scale,
            anchorEdge: decoded.anchorEdge,
            glowIntensity: decoded.glowIntensity,
            voice: decoded.voice,
            personaTone: decoded.personaTone,
            personaPrompt: decoded.personaPrompt,
            updatedAt: decoded.updatedAt
        )
        #expect(normalized.scale == 1.4)
        #expect(normalized.animationEnergy == 0)
        #expect(normalized.glowIntensity == 1)
        #expect(decoded.accessories.contains(.halo))
    }

    @Test("Legacy warm voice settings migrate to natural playful defaults")
    func avatarConfigLegacyVoiceMigration() {
        #expect(AvatarConfig.default.personaTone == .playful)
        #expect(VoiceSettings.default.pitch >= 0.9 && VoiceSettings.default.pitch < 1.0)
        #expect(VoiceSettings.default.rate >= 0.48 && VoiceSettings.default.rate <= 0.6)

        var legacy = AvatarConfig.default
        legacy.voice = VoiceSettings(voiceIdentifier: nil, pitch: 0.80, rate: 0.38)
        legacy.personaTone = .warm
        legacy.personaPrompt = ""

        let migrated = legacy.migratedFromLegacyVoiceDefaults()
        #expect(migrated.voice == VoiceSettings.default)
        #expect(migrated.personaTone == .playful)

        var tuned = AvatarConfig.default
        tuned.voice = VoiceSettings(voiceIdentifier: nil, pitch: 0.88, rate: 0.42)
        tuned.personaTone = .warm
        tuned.personaPrompt = "Talk like a pirate."
        #expect(tuned.migratedFromLegacyVoiceDefaults() == tuned)

        var chosenVoice = legacy
        chosenVoice.voice.voiceIdentifier = "com.apple.voice.compact.en-US.Samantha"
        let migratedChosen = chosenVoice.migratedFromLegacyVoiceDefaults()
        #expect(migratedChosen.voice.voiceIdentifier == "com.apple.voice.compact.en-US.Samantha")
        #expect(migratedChosen.voice.pitch == VoiceSettings.default.pitch)
        #expect(migratedChosen.voice.rate == VoiceSettings.default.rate)
    }

    @Test("Avatar presets produce valid configs")
    func presets() {
        for preset in AvatarPreset.allCases {
            let config = preset.makeConfig()
            #expect(config.scale >= 0.6 && config.scale <= 1.4)
            #expect(config.animationEnergy >= 0 && config.animationEnergy <= 1)
            #expect(!config.name.isEmpty)
            #expect(!config.personaInstruction.isEmpty)
        }
    }

    @Test("ChatMessage and ToolCall parse arguments")
    func chatMessageToolCall() {
        let call = ToolCall(name: "get_weather", arguments: ["city": .string("Paris")])
        #expect(call.arguments["city"]?.stringValue == "Paris")

        let invalid = ToolCall(name: "broken", argumentsJSON: "not json")
        #expect(invalid.arguments.isEmpty)

        let message = ChatMessage.assistant("Checking.", toolCalls: [call])
        #expect(message.role == .assistant)
        #expect(message.toolCalls.count == 1)

        let data = try? JSONEncoder().encode(message)
        let decoded = data.flatMap { try? JSONDecoder().decode(ChatMessage.self, from: $0) }
        #expect(decoded == message)
    }

    @Test("LLMRequest token estimate grows with input")
    func tokenEstimate() {
        let small = LLMRequest(messages: [.user("Hi")], systemPrompt: "Be helpful.")
        let large = LLMRequest(
            messages: [.user(String(repeating: "word ", count: 400))],
            systemPrompt: "Be helpful."
        )
        #expect(small.estimatedPromptTokens() >= 1)
        #expect(large.estimatedPromptTokens() > small.estimatedPromptTokens() * 10)
    }

    @Test("AI settings default to on-device only with cloud disabled")
    func aiSettingsDefaults() {
        let settings = AISettings.default
        #expect(settings.mode == .onDeviceOnly)
        #expect(settings.openAI.isEnabled == false)
        #expect(settings.allowsCloud == false)

        var hybrid = settings
        hybrid.mode = .hybrid
        #expect(hybrid.allowsCloud == false)

        hybrid.openAI.isEnabled = true
        #expect(hybrid.allowsCloud == true)
    }

    @Test("AvatarState exposes consistent status labels and visibility")
    func avatarState() {
        #expect(!AvatarState.dormant.isVisible)
        #expect(AvatarState.emerging.isVisible)
        #expect(AvatarState.speaking(amplitude: 0.5).amplitude == 0.5)
        #expect(AvatarState.speaking(amplitude: 0.5).status == .speaking)
        #expect(AvatarState.dismissing.statusLabel == "Goodbye")
    }
}

@Suite("SteveCore utilities")
struct SteveCoreUtilityTests {
    @Test("Adaptive layout scales the avatar for compact and wide canvases")
    func adaptiveLayout() {
        let compact = AdaptiveLayoutMetrics(
            horizontalCompact: true,
            verticalCompact: false,
            isMac: false,
            canvasSize: CGSize(width: 390, height: 844)
        )
        #expect(compact.isCompactPhone)
        #expect(!compact.isWideCanvas)

        let unfolded = AdaptiveLayoutMetrics(
            horizontalCompact: false,
            verticalCompact: false,
            isMac: false,
            canvasSize: CGSize(width: 840, height: 390)
        )
        #expect(unfolded.isWideCanvas)
        #expect(unfolded.avatarDiameter > compact.avatarDiameter)

        var short = compact
        short.verticalCompact = true
        #expect(short.avatarDiameter < compact.avatarDiameter)

        let mac = AdaptiveLayoutMetrics(isMac: true, canvasSize: CGSize(width: 1200, height: 800))
        #expect(mac.isWideCanvas)
        #expect(mac.floatingPanelSize.width > mac.avatarDiameter)
        #expect(mac.floatingHUDSize.width == mac.floatingPanelSize.width)
        #expect(mac.floatingHUDSize.height < mac.floatingPanelSize.height)
    }

    @Test("Keychain store round-trips a secret for a unique account")
    func keychainRoundTrip() throws {
        let store = KeychainStore(service: "com.steve.assistant.tests")
        let account = "test.\(UUID().uuidString)"
        defer { try? store.delete(account) }

        #expect(store.get(account) == nil)
        try store.set("secret-value", for: account)
        #expect(store.get(account) == "secret-value")
        #expect(store.contains(account))

        try store.set("updated-value", for: account)
        #expect(store.get(account) == "updated-value")

        try store.delete(account)
        #expect(store.get(account) == nil)
    }

    @Test("Shared storage queues and consumes prompts and deep links")
    func sharedStorage() {
        let prompt = "What is the weather? \(UUID().uuidString)"
        SteveSharedStorage.enqueuePrompt(prompt)
        let consumed = SteveSharedStorage.consumePendingPrompt()
        #expect(consumed == prompt)
        #expect(SteveSharedStorage.consumePendingPrompt() == nil)

        SteveSharedStorage.requestStartListening()
        #expect(SteveSharedStorage.consumeStartListeningRequest())
        #expect(!SteveSharedStorage.consumeStartListeningRequest())

        let url = SteveSharedStorage.askURL(for: "Open Mail")
        #expect(url != nil)
        if let url {
            #expect(SteveSharedStorage.prompt(from: url) == "Open Mail")
            #expect(!SteveSharedStorage.isOpenRequest(url))
        }
        if let open = SteveSharedStorage.openURL() {
            #expect(SteveSharedStorage.isOpenRequest(open))
        }
    }
}

@Suite("Persian text and reply validation")
struct PersianTextGuardTests {
    @Test("Normalizes Arabic letters, diacritics, digits, and spacing")
    func normalize() {
        let raw = "سَلام،   اين يک آزمونِ كوچك ١٢ است.\u{200F}"
        let normalized = PersianText.normalize(raw)
        #expect(!normalized.contains("ي"))
        #expect(!normalized.contains("ك"))
        #expect(normalized.contains("این"))
        #expect(normalized.contains("یک"))
        #expect(normalized.contains("کوچک"))
        #expect(normalized.contains("۱۲"))
        #expect(!normalized.contains("  "))
        #expect(normalized.hasSuffix("است."))
    }

    @Test("Accepts clear Persian and rejects mixed, empty, or garbage replies")
    func guardValidation() {
        let good = ReplyLanguageGuard.validatePersian("پایتخت فرانسه پاریس است.")
        #expect(good.isUsable)
        #expect(good.text == "پایتخت فرانسه پاریس است.")
        #expect(!ReplyLanguageGuard.validatePersian("Paris is the capital of France.").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("سلام\u{FFFD}\u{FFFD}").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("答案 پاریس").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian(String(repeating: "سلام ", count: 10)).isUsable)
        #expect(!ReplyLanguageGuard.validatePersian(String(repeating: "خ", count: 8)).isUsable)
        #expect(ReplyLanguageGuard.validatePersian("باشه، Wi-Fi رو باز کردم.").isUsable)
        #expect(ReplyLanguageGuard.validatePersian("۴").isUsable)
        #expect(ReplyLanguageGuard.validatePersian("2 + 2 = 4").isUsable)
        let emoji = ReplyLanguageGuard.validatePersian("پایتخت ژاپن توکیوست. 🇯😄")
        #expect(emoji.isUsable)
        #expect(emoji.text == "پایتخت ژاپن توکیوست.")
        #expect(!ReplyLanguageGuard.validatePersian("تو یک دستیار صوتی باحال هستی.").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("اینجا چند مثال:\n1) اول\n2) دوم").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("تیکوکیو، تیکوکیو! تویکو هم تیکوکیو است و تیکوکیو تویکو.").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("من نام مدل خودم را نمی‌گویم.").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("پایتخت فرانسه **پاریس** است.").isUsable)
        #expect(!ReplyLanguageGuard.validatePersian("پایتخت فرانسه پاریس است و این پاسخ بسیار طولانی ادامه دارد " + String(repeating: "ادامه ", count: 30) + "می").isUsable)
        #expect(ReplyLanguageGuard.validatePersian("خیلی خیلی ممنون از تو.").isUsable)
    }
}
