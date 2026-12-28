# Steve — Code Review & Best Practices Checklist (بررسی کد و بهترین روش‌ها)

اولویت این مرحله **بررسی کد و بهترین روش‌ها** است (قبل از بررسی UI). هر مورد وضعیت فعلی کد را запоّند و اگر نیاز به اصلاح دارد، اصلاح می‌شود.

---

## ۱. ساختار و Architektur (Structure)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 1.1 | Komposition root واحد (`AppServices.shared`) | ✅ انجام شده | `App/Services/AppServices.swift` |
| 1.2 | پکیج‌های مارجولار (SteveCore, AI, Tools, Voice, Avatar3D) | ✅ انجام شده | `Packages/*` |
| 1.3 | `@MainActor` و `@Observable` برای state management | ✅ انجام شده | AppServices, AssistantViewModel, ActionApprovalCenter |
| 1.4 | جداسازی UI از Logic (ViewModel) | ✅ انجام شده | AssistantView ↔ AssistantViewModel |
| 1.5 |conditional compilation برای iOS/macOS | ✅ انجام شده | `#if os(iOS)` / `#if os(macOS)` |

---

## ۲. Security & Privacy ( امنیت و حریم خصوصی)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 2.1 | No `try!`, `as!`, `fatalError`, `preconditionFailure` in production | ✅ scan passed | `APP_STORE_CHECKLIST.md` line 29 |
| 2.2 | No force unwraps in production Swift | ✅ scan passed | same |
| 2.3 | API keys in Keychain only (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) | ✅ | `AppServices.saveCloudSettings` |
| 2.4 | Cloud off by default; hybrid mode required | ✅ | AI Mode settings |
| 2.5 | HTTPS only for remote URLs; http only localhost/private/.local | ✅ | `CloudEndpoint.normalizeBaseURL` |
| 2.6 | No credentials, query strings, or repeated `/chat/completions` | ✅ | Cloud endpoint rules |
| 2.7 | Redirects blocked | ✅ | Cloud provider |
| 2.8 | Action approval fail-closed (deny by default) | ✅ | `ActionApprovalCenter` |
| 2.9 | Model cannot self-approve | ✅ | Approval handler |
| 2.10 | No audio sent to cloud; text only | ✅ | Privacy docs |
| 2.11 | PrivacyInfo.xcprivacy: no tracking, no collected data | ✅ | `App/Resources/PrivacyInfo.xcprivacy` |
| 2.12 | `ITSAppUsesNonExemptEncryption = false` | ✅ | Info.plist |

**نیاز به بررسی:** Scan دوباره پس از هر تغییر جدید برای اطمینان از عدم وجود `try!` / `as!` / force unwrap.

---

## ۳. Error Handling (مدیریت خطا)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 3.1 | No empty `catch {}` blocks | ⚠️ بررسی کنید | هر `do { ... } catch { }` در کد |
| 3.2 | No silent fallbacks masking errors | ⚠️ بررسی کنید | fallbackهای درک نشده |
| 3.3 | User-facing error messages are clear | ✅ بیشتر انجام شده | AssistantView errorBanner, wakeWordErrorBanner |
| 3.4 | Task cancellation handled in streams | ✅ | `Task.isCancelled` checks in AssistantViewModel |
| 3.5 | Optional unwrapping safe (`guard let`, `if let`) | ✅ بیشتر انجام شده | کل کد |

**نیاز به بررسی:** هر جای `try?` یا `guard let ... else { return }` باید پیام خطای کاربرمحور داشته باشد.

---

## ۴. Concurrency (هم‌زمانی)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 4.1 | `@MainActor` on UI-touching classes | ✅ | AppServices, AssistantViewModel, ActionApprovalCenter |
| 4.2 | `Task { @MainActor }` for UI updates from async | ✅ | AppServices observers |
| 4.3 | Stream tasks cancelled on new turn | ✅ | `streamTask?.cancel()` in `beginTurn` |
| 4.4 | Generation counter to prevent stale stream writes | ✅ | `streamGeneration &+= 1` |
| 4.5 | Wake word generation counter for stale starts | ✅ | `wakeStartGeneration &+= 1` |
| 4.6 | No race on shared mutable state | ⚠️ بررسی کنید | `pluginStates`, `providerStatuses` |

**نیاز به بررسی:** هر widers `async` که به UI می‌نویسد، باید `@MainActor` باشد.

---

## ۵. Memory & Persistence (حافظه و ذخیره‌سازی)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 5.1 | SwiftData ModelContainer for conversations | ✅ | `StevePersistence.makeContainer()` |
| 5.2 | In-memory store for UI-test mode | ✅ | `StevePersistence.makeInMemoryContainer()` |
| 5.3 | UserDefaults for settings (SettingsStore) | ✅ | `App/Services/SettingsStore.swift` |
| 5.4 | Keychain for cloud API key | ✅ | `KeychainStore` |
| 5.5 | Conversation restored on launch without overwriting active | ✅ | `restoreLatestConversation` guard |
| 5.6 | Clear chat keeps history (tombstone) | ✅ | `clearPersistedConversation` + history |
| 5.7 | Image files cleaned after ingest | ✅ | `AssistantViewModel.ingest` removes file |

---

## ۶. Voice & Audio (صدا و صوت)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 6.1 | Wake word pauses before recognizer starts | ✅ | `beginListening` → `wakeWordDetector.pause()` |
| 6.2 | Audio session configured for listening/speaking | ✅ | `audioSession.configureForListening/Speaking` |
| 6.3 | Follow-up listening returns to idle on silence | ✅ | `handleVoiceError` + `finishFlow` |
| 6.4 | Wake word resumes after speech with delay | ✅ | `resumeWakeWordIfNeeded` |
| 6.5 | Barge-in on macOS ("Hey Steve, stop") | ✅ | `handleWakeWordTranscript` during speaking |
| 6.6 | Neural voice download progress shown | ✅ | `neuralDownloadStatus` + onboarding |
| 6.7 | Fallback to system voice while neural downloads | ✅ | `useSystemVoiceMeanwhile` |

---

## ۷. Dependencies & Build (بسته‌ها و ساخت)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 7.1 | XcodeGen (`project.yml`, not `.xcodeproj` directly) | ✅ | README |
| 7.2 | Xcode 27.2+, Swift 6, macOS 15+, iOS 18+ | ✅ | Requirements |
| 7.3 | All 5 package tests pass | ✅ | `APP_STORE_CHECKLIST.md` |
| 7.4 | macOS + iOS Simulator builds succeed, no warnings | ✅ | APP_STORE_CHECKLIST |
| 7.5 | `Metadata.appintents` generated, no errors | ✅ | Build check |
| 7.6 | Signed builds blocked (no provisioning profile) | ⚠️ pending | Needs Apple Developer team |

**نیاز به اقدام:** قبل از انتشار، provisioning profiles و capabilities (App Groups, iCloud, WeatherKit, Live Activities) را در developer portal فعال کنید.

---

## ۸. Testability (قابل‌تست بودن)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 8.1 | UI-test mode (`-steve.uiTestMode YES`) | ✅ | DEBUG only, no permission prompts |
| 8.2 | Simulated speech recognizer in tests | ✅ | `SpeechRecognizer(simulated:)` |
| 8.3 | Deterministic local stub provider | ✅ | `LocalTestStubProvider` |
| 8.4 | In-memory SwiftData container | ✅ | `makeInMemoryContainer` |
| 8.5 | Package unit tests for all modules | ✅ | SteveCore 67, AI 75, Tools 84, Voice 37, Avatar 20 |
| 8.6 | XCUITests for onboarding, tabs, mic, customize, settings, share sheet | ✅ | SteveUITests 6 passed |

---

## ۹. نیازمند اصلاح (Action Items از بررسی کد)

1. **تکرار scansecurity:** پس از هر تغییر جدید، دوباره `rg` برای `try!`, `as!`, `fatalError(`, `preconditionFailure(` اجرا شود.
2. **بررسی race condition:** `pluginStates: [String: Bool]` در `AppServices` — اگر از چندین Task cùngزمان نوشته شود، می‌تواند مشکل داشته باشد. Preferably `@MainActor` protected or use actor.
3. **Build امضا شده:** provisioning profile برای `com.steve.assistant` و extensionها بسازید.
4. **XcodeGen regeneration:** هر تغییر در `project.yml` باید با `xcodegen generate` تجدید شود.
