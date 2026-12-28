# Steve — Architecture Overview (بررسی معماری)

این سند معماری فنی برنامه استیو را بر اساس کدها توضیح می‌دهد.

---

## ۱. لایه‌های surfaces (UI)

| لایه | مسیر | پلتفرم | توضیح |
|------|------|--------|-------|
| App Entry | `App/SteveApp.swift` | iOS, macOS | نقطه ورودی `@main`، delegate 임명 |
| Root | `App/RootView.swift` | iOS, macOS | TabView (iOS) / NavigationSplitView (macOS)، deep-link handler |
| Assistant | `Features/AssistantOverlay/AssistantView.swift` | iOS, macOS | چت اصلی، spotlight stage، input bar، approval card، تاریخچه |
| Assistant VM | `Features/AssistantOverlay/AssistantViewModel.swift` | iOS, macOS | state machine جریان (idle/listening/thinking/speaking)، wiring صوتی |
| Floating HUD | `Features/AssistantOverlay/FloatingAssistantContent.swift` | macOS | پنل شناور macOS: وضعیت، ورودی، میک |
| Onboarding | `Features/Onboarding/OnboardingView.swift` | iOS, macOS | ۴ مرحله: welcome, permissions, AI engine, ready |
| Customize | `Features/CustomizationStudio/CustomizationStudioView.swift` | iOS, macOS | پیش‌فرض، ظاهر، لوازم، صدا، شخصیت |
| Settings | `Features/Settings/SettingsView.swift` | iOS, macOS | کل تنظیمات برنامه |
| Shared | `Features/Shared/` | iOS, macOS | SteveTheme, SteveCard, AppleWeatherAttributionView |

---

## ۲. لایه خدمات (App Services)

`App/Services/AppServices.swift` — composition root کل برنامه (`@MainActor`, `@Observable`، Singleton)

مسئولیت‌ها:
- Presistence: SwiftData (`ModelContainer`), SettingsStore, MemoryStore, preferences, routines, proactive, sync, tombstones
- Avatar: `AvatarConfig`, `AvatarRigController`
- AI: `AISettings`, `MLXLocalProvider`, `AIRouter`, `ConversationManager`, `ToolRegistry`, `SystemActionExecutor`
- Voice: `AudioSessionController`, `SpeechRecognizer`, `VoiceSynthesizer`, `WakeWordDetector`
- Live Activity: `LiveActivityController`
- Action Approval: `ActionApprovalCenter`
- UI state: onboarding, provider statuses, cloud key, plugin states, wake word, focus mode, computer use session, sync status

---

## ۳. پکیج‌های مشترک (Shared Packages)

| پکیج | مسیر | مسئولیت |
|------|------|----------|
| SteveCore | `Packages/SteveCore/` | مدل‌ها، SwiftData persistence، کلید (Keychain)، قوانین endpoint کلود، مدل تایید اقدام، SharedIngest، Storage مشترک |
| SteveAI | `Packages/SteveAI/` | AI router،providers (Apple/MLX/Cloud)، ConversationManager، ToolApprovalPolicy، Identity guard |
| SteveTools | `Packages/SteveTools/` | ابزارهای داخلی: آب‌وهوا، 트ánsit، launcher، messages, calendar, timer, notes, translate, unit conversion, live_info, vision, proactive, coach, games, homekit, inbox, computer_use |
| SteveVoice | `Packages/SteveVoice/` | تشخیص صدا (Speech)، endpointing،syntez سازنده صدا (Apple/Kokoro neural)، detector Wake word، CoreML 모델 |
| SteveAvatar3D | `Packages/SteveAvatar3D/` | ساتر 3D استیو (SceneKit procedural)، hologram dock، دسکتاپ companion (macOS)، rig controller، presets |

---

## ۴. افزونه‌ها (Extensions)

| افزونه | مسیر | پلتفرم |
|--------|------|--------|
| SteveAppIntents | `Extensions/SteveAppIntents/` | App Intents، Shortcuts |
| SteveShare | `Extensions/SteveShare/` | iOS Share Sheet (text, link, image) |
| SteveWidgets | `Extensions/SteveWidgets/` | ویجت‌ها (small, medium, large) |
| SteveLiveActivity | `Extensions/SteveLiveActivity/` | Live Activity iOS |
| SteveQuickAskControl | `Extensions/SteveWidgets/SteveQuickAskControl.swift` | macOS Control Center |

---

## ۵. جریان داده (Data Flow)

```
User Input (Voice / Text / Image / Share Sheet / Clipboard / Deep Link)
        ↓
AssistantViewModel.beginTurn()
        ↓
ConversationManager.send(managerText, vision:)
        ↓
AIRouter → Provider (Apple / MLX / Cloud BYOK)
        ↓
Stream events: assistantDelta, toolApprovalRequested, toolCallStarted/Finished, phase, completed/failed
        ↓
If tool approval requested → ActionApprovalCenter (Allow/Deny, 30s timeout)
        ↓
Tool execution via ToolRegistry + SystemActionExecutor
        ↓
Assistant response → VoiceSynthesizer.speak()
        ↓
Avatar state: speaking(amplitude) + Live Activity + Widget snapshot
        ↓
Persist: SwiftData ConversationSession + MemoryStore facts + iCloud sync
```

---

## ۶. победи Arcitecture Strengths (نقاط قوتactuel)

- ** Komposition root واحد:** AppServices به عنوان منبع حقیقت واحد، با `@Environment(AppServices.self)` در دست همه Views.
- ** Fail-closed approval:** ActionApprovalCenter پیش‌فرض deny دارد، مدل نمی‌تواند خود تایید کند.
- ** On-device first:** Apple Intelligence → MLX → Cloud (اختیاری، off by default).
- ** Voice state machine:** حالت‌های مشخص (idle/listening/thinking/speaking) با تایم-ауٹ‌های قابل تنظیم.
- ** Cross-platform:** یک کد UI برای iOS و macOS با تعاریف شرطی `#if os(iOS)` / `#if os(macOS)`.
- ** Extensions modular:** Share Sheet، Shortcuts، ویجت‌ها، Live Activity جداگانه.

---

## ۷. خطرات و نقاط میانی (Risks & Gaps)

| خطر | توضیح | اولویت |
|------|--------|---------|
| سگinning امضا (Signing) | Buildهای امضا شده به دلیل عدم ثبت Mac و پروفایل در developer portal شکست می‌خورند. | بالا |
| 실 Hardware tests | استیو دسکتاپ و Wake word روی دستگاه‌های واقعی تست نشده است. | بالا |
| MLX در Simulator | MLX در iOS Simulator کار نمی‌کند (Metal غیرفعال). | mittel |
| صدا فارسی | FluidAudio 0.18.7 صدا neural فارسی ندارد؛ به Sound سیستمی fa-IR وابسته است. | mittel |
| WeatherKit | نیاز به capabilitie امضا شده برای داده‌های زنده؛ فعلاً fallback labelled است. | mittel |
| iCloud Sync | نیاز به Build امضا شده و SteveConversation record type در CloudKit. | mittel |
| Computer Use permissions | Screen Recording و Accessibility باید توسط کاربر در system settings فعال شوند. | mittel |
