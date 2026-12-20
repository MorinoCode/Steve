# Steve — App Store Readiness Checklist

Last updated: 2026-12-20 · Xcode 27.2 · Swift 6.4.2 · iOS 18+ / iPadOS 18+ / macOS 15+

This checklist tracks what is implemented and verified in this repository and what
still needs an Apple Developer team, real hardware, or App Store Connect action.

---

## 1. Verified in this workspace

| Check | Command | Result |
| :--- | :--- | :--- |
| SteveCore tests | `swift test` in `Packages/SteveCore` | 15 tests in 2 suites passed (includes legacy voice/persona migration and new natural voice defaults) |
| SteveTools tests | `swift test` in `Packages/SteveTools` | 28 tests in 6 suites passed |
| SteveVoice tests | `swift test` in `Packages/SteveVoice` | 14 tests in 1 suite passed (includes wake-word pause/resume/restart race tests) |
| SteveAvatar3D tests | `swift test` in `Packages/SteveAvatar3D` | 11 tests in 1 suite passed (pose state machine incl. `.idle`, hop, dissolve, walking frames, mouth cycles at high and zero amplitude, roaming path phases/bounds/wrap, sprite grid integrity, accessories, independent layouts) |
| SteveAI tests | `swift test` in `Packages/SteveAI` | 32 tests in 7 suites passed (includes tool approval, cloud endpoint rules, and real loopback HTTP/SSE + redirect blocking) |
| Full local CI | `./scripts/ci.sh` | All 5 package suites passed (Core 14, AI 32, Tools 28, Voice 14, Avatar 11), macOS build + UI tests passed (1 passed, 1 live Speech skipped), iOS Simulator build + 4 UI tests passed (`All CI checks passed.`) after the roaming companion and mouth animation update |
| Mac Computer Use (Skydive-style subset) | `swift test` in `Packages/SteveTools` and `Packages/SteveAI`; macOS and iOS Simulator builds | Added macOS-only `computer_use` tool: ScreenCaptureKit + Vision OCR `read_screen` returns text lines with clickable center x/y; `click`/`double_click`/`type`/`key`/`scroll`/`wait` via `CGEvent.post`; permission status + request helpers and Settings → Computer Use (Mac) section; every changing action requires Allow in `ToolApprovalPolicy`; prompt guides read_screen → act → verify. SteveTools 31 tests (3 new Mac computer-use tests), SteveAI 32 tests pass. Limitation: App Sandbox blocks AX UI trees, so screen reading uses OCR; no iPhone/iPad control; review Guideline 2.4.5 for Accessibility/PostEvent permission at App Store submission |
| Device access and purchase limits | `swift test` in `Packages/SteveTools`, `Packages/SteveAI`; macOS and iOS Simulator builds | App launcher matches aliases (browser, settings, the Safari app), supports plain domains (`example.com` → `https://example.com`) plus `tel:`/`facetime:` links, and opens them in the browser; plain-domain links now require the same Allow prompt as full URLs; prompt tells Steve it cannot control other apps or complete payments, so it opens the official page and the user finishes payment |
| Voice and playful persona update | `swift test` in `Packages/SteveCore`, `Packages/SteveVoice`, `Packages/SteveAI`; macOS app build | Passed: Core 15, Voice 14, AI 32 tests; natural voice defaults (`pitch 0.94`, `rate 0.52`), rate slider `0.5` = system default, saved legacy defaults migrate to natural voice + Playful tone; default prompt/persona now cool, quick-witted, and lightly joking |
| macOS app build | `xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'platform=macOS' build` | **BUILD SUCCEEDED** (no warnings in app targets) |
| iOS Simulator build | `xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'generic/platform=iOS Simulator' build` | **BUILD SUCCEEDED** (no warnings in app targets) |
| App Intents metadata | `ExtractAppIntentsMetadata` in both builds | `Metadata.appintents` written; no metadata errors |
| iOS extensions embedded | Inspected `Steve.app/PlugIns` | `SteveWidgets.appex` (`com.steve.assistant.widgets`) and `SteveLiveActivity.appex` (`com.steve.assistant.liveactivity`), both `com.apple.widgetkit-extension`, plus `SteveShare.appex` (`com.steve.assistant.share`, `com.apple.share-services`) |
| Extension App Group entitlements | `codesign`/simulated entitlements + `xcodebuild build` for iOS Simulator and generic iOS | `Extensions/SteveWidgets/SteveWidgets.entitlements`, `Extensions/SteveLiveActivity/SteveLiveActivity.entitlements`, and `Extensions/SteveShare/SteveShare.entitlements` declare `com.apple.security.application-groups` with `group.com.steve.assistant.shared` and are wired through `CODE_SIGN_ENTITLEMENTS` in `project.yml`. Simulated entitlements contain the group; simulator and unsigned device builds succeeded. Signed device builds still need the App Group enabled on all extension bundle IDs in the developer portal |
| Info.plist | Inspected built plists | Bundle ID `com.steve.assistant`, `NSSupportsLiveActivities = true`, microphone usage string, `steve://` URL scheme, `public.app-category.productivity` |
| Safety scan | `rg` over `App`, `Features`, `Extensions`, `Packages/*/Sources` | No `try!`, `as!`, `fatalError(`, `preconditionFailure(`, or force unwraps in production Swift sources |
| Fallback labeling | `rg 'TODO'` over production sources | All TODO comments use `// TODO: [Production Asset]` |
| Privacy manifest | `App/Resources/PrivacyInfo.xcprivacy` | No tracking, no collected data declared, UserDefaults reasons `CA92.1` + `1C8F.1` |
| Simulator launch | Installed and launched on iPhone 17 Pro (iOS 26.2, headless Simulator) | App stayed running with no crash logs; screens rendered |
| UI screenshots | `xcrun simctl io ... screenshot` saved to `Screenshots/` | Onboarding, Assistant (roaming realistic 3D Steve bust with hologram dock), Customize (3D bust preview with preset cards and live glasses/turtleneck texture switch), and Settings captured on iPhone 17 Pro and inspected after the 3D avatar update |
| Pixel UI interaction caveat | XCUITest test runs | A Form-wide `.fontDesign(.monospaced)` modifier on Settings prevented XCUITest scroll swipes from moving the Form; the modifier was removed from the Form (headers stay system font, dark background and purple tint kept) and the UI tests pass |
| App icon | `App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | 1024×1024 RGB PNG (no alpha) realistic 3D Steve bust icon on a dark violet studio backdrop with a purple halo, generated with matching iOS and macOS sizes; `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`; compiled into both app bundles |
| 3D Steve companion and dark theme | `swift test` in `Packages/SteveCore`, `Packages/SteveAvatar3D`; SceneKit snapshot renders of the USDZ; iOS Simulator screenshots and UI-test capture | Realistic Steve Jobs-style bust built from a generated realistic portrait: subject mask (Vision), relief depth, Blender mesh → `SteveBust.usdz`, plus four albedo variants for glasses/turtleneck combinations and a mini portrait for widgets/onboarding. `SteveBustSceneView` renders it with SceneKit; `RoamingCompanionView` uses a sleek hologram dock at the configured spawn edge, moves Steve around the screen on a looping path, and rests at the dock; while listening/thinking/speaking, the spotlight stage turns and nods the bust with voice amplitude and draws sparkles, thought dots, and sound bars. Dark `#0E0E0E` theme with purple accent, monospaced labels, and a subtle grid backdrop kept. Realistic 3D app icon and onboarding/customize copy updated. Accessibility identifiers and labels kept; legacy pixel-art code is test-only |
| Conversation restore | Seeded a `ConversationSession` in the Simulator SwiftData store, relaunched the app | Transcript restored in the Assistant tab after restart (verified before the pixel redesign) |
| UI tests (XCUITest) | `./scripts/ci.sh` (runs `SteveUITests` on iPhone 17 Pro, iOS 26.2) | Latest Share Sheet test: `testSharedTextLinkAndImageAreProcessedAfterOpening` passed (multiple queued text, link, and image items processed in FIFO order). Earlier suite: 4 tests passed in `-steve.uiTestMode YES` with no permission prompts: onboarding completes and persists across relaunch; tab switching, simulated mic start/stop, Customize preset/toggles/voice buttons, Settings Refresh Status/Save Cloud Settings/plugin toggle/Save Endpoint, and typing + sending a message; simulated speech + local test provider answer + TTS finish; action approval prompt appears for a calendar event and Deny returns a final answer. UI tests never trigger Speech or microphone dialogs |
| iOS Simulator local-model limits | Manual simulator runs + crash reports + XCUITest probes | MLX is unsupported in the iOS Simulator (Metal is unavailable; loading a model crashed in `mlx::core::metal::Device::Device()`). MLX is now disabled on Simulator so onboarding/Settings show an explanation instead of crashing. Apple Intelligence on Simulator depends on the host model; the host was `.modelNotReady`, so generation failed with `FoundationModels.LanguageModelSession.GenerationError -1`; the app now shows a friendly "Apple Intelligence is not ready" message instead of the raw error |
| iOS Simulator voice path | XCUITest UI test mode (`-steve.uiTestMode YES`) with the DEBUG-only local test provider | Passed on iPhone 17 Pro (iOS 26.2): simulated microphone start/stop and silence timeout returned to idle, the local test provider answered, TTS finished and flow returned to idle with no error or crash. Text conversation + TTS also passed on Simulator. The stub is compiled only in `DEBUG` and does not affect Release builds |
| macOS UI test (XCUITest) | `./scripts/ci.sh` (runs `SteveMacUITests`) | `testFloatingPanelShowsStatusInputAndMic`, `testDesktopCompanionCanBeCalledAndClickedToHide`, and `testVoiceBargeInWhileSpeakingStopsAndHandlesNewRequest` passed: opens the compact HUD with Cmd+Shift+S, checks the status line, types and submits text, checks the simulated mic enters listening, clears history, and returns to idle; calls the desktop companion with Cmd+Shift+C, clicks it to hide it, and calls it back. `SpeechRecognitionMacUITests` is skipped by default (opt-in via `STEVE_RUN_LIVE_SPEECH=1` when Speech is already authorized) |
| macOS live voice path | Manual run on macOS with real microphone + speaker playback (`say` played a question while the app listened) | Passed: transcript captured, local MLX answered "Two plus two equals four.", TTS spoke the answer and flow returned to idle with no error |
| First-launch local model auto-prepare | macOS XCUITest with a temporary invalid model ID (preferences restored after the test) + cached-model load probe | Passed: auto-started on launch without taps when Apple Intelligence was unavailable, showed "Retrying in 2s (attempt 2 of 3)…" / 5s retry, then an error and "Try Download Again" after 3 failed attempts; loading the cached model showed progress and returned to idle without error. The DEBUG simulation flags, generation counter, and separate progress/error/retry fields were removed in favor of one preparation state and a simple retry loop |
| Assistant identity | Unit tests + manual macOS local MLX conversation | Identity questions are answered as "My name is Steve." and never with another model name; prompt contains the identity rule and non-Steve answers are replaced. Verified live local MLX answer to "What is your name?" → "My name is Steve." Also fixed the MLX cache path check so existing models are recognized after relaunch |
| Action approval and cloud endpoint rules | `swift test` in `Packages/SteveAI`; `./scripts/ci.sh` | SteveAI tests passed: model-requested calendar writes, message drafts, and raw link opens ask for explicit Allow with the exact values; denied, cancelled, timed-out, or handler-less requests never run the tool. Cloud base URLs reject remote HTTP, credentials, query/fragment, and repeated `/chat/completions`; redirects are blocked. A real URLSession request to a local loopback SSE server streams tokens and rejects a 302 redirect. iOS UI test confirms the approval prompt appears and Deny returns a final answer |
| WeatherKit attribution | `AppleWeatherAttributionView` in `Features/Shared`; `SteveUITests` | Shows the Apple Weather attribution in the Assistant transcript while the Weather tool is enabled. Uses WeatherKit's official attribution mark/legal link when available and falls back to an Apple Weather text label with the legal link. iOS UI test checks `weather.appleAttribution` is visible. Live WeatherKit data is still untested without provisioning |
| Neural voice, instant app open, follow-up listening (2026-12-17) | `swift test` in `Packages/SteveAI`, `Packages/SteveTools`, `Packages/SteveVoice`; `xcodegen generate`; macOS and iOS Simulator builds; live macOS run via `steve://ask` deep link | Passed: SteveAI 36 tests (7 suites), SteveTools 31 tests (7 suites), SteveVoice 15 tests (1 suite); both builds succeeded. Live on macOS: “Open Google Chrome” → “Opened Google Chrome.” (Chrome activated, direct fast path, no LLM); “Calculator ro baz kon” → “Opened Calculator.” (cold launch verified, then closed); “How are you?” → normal answer from local MLX (system prompt + tool instructions now sent as chat messages; earlier answers lost the prompt). Reply audio played through the on-device Kokoro neural voice (FluidAudio 0.18.7; ~240 MB models downloaded once to `Caches/SteveVoice/KokoroAne`); first reply waited for the download, second reply started speaking immediately after the answer. Follow-up microphone input started as soon as speech stopped, timed out after 7 s of silence, and wake-word listening resumed. Subjective voice naturalness and microphone reply capture were not verified by ear |

| Persian/Finglish quality, guard, and multilingual fallback (2026-12-18) | `swift test` in SteveCore, SteveAI, SteveVoice; `xcodebuild build` for macOS and iOS Simulator; live macOS deep-link runs via `steve://ask` | Passed: Core 17 (3 suites), AI 53 (9 suites), Voice 19 (2 suites) tests; macOS and iOS Simulator builds succeeded. Live on macOS (Apple M4, 16 GB, Debug build): quick Persian/Finglish replies (“سلام، حالت چطوره؟”, “Salam, chetori?”, “2+2 chand mishe?”, “اسمت چیه؟”) returned deterministic replies in 0.5–0.7 s with no model call; with 1.5B selected and Qwen3 4B cached, Persian requests ran on Qwen3 4B (English stayed on 1.5B, verified via model logs) and simple questions answered cleanly (“پایتخت فرانسه پاریس است.”, “پایتخت آلمان، برلین است.”, “پایتخت ژاپن توکیو است.”, “پایتخت اسپانیا مادرید است.”) in about 1.5–2 s warm. Finglish detection covers `paytakht faranse kojast?` (strong marker alone). Long/restored history no longer triggers a summary before every Persian turn; bootstrap is idempotent and history restore does not overwrite an active conversation. Not fully solved: 1.5B/3B still produce unreliable open-ended Persian when Qwen3 4B is not downloaded; Qwen3 4B still makes occasional factual or tonal mistakes on open-ended questions (for example a joke or “قانون جذب”) and those are retried or replaced by the Persian fallback. The Qwen3 4B (~2.1 GB) and 3B (~1.7 GB) files were downloaded into the local model cache for testing; selected model was restored to 1.5B and temperature to 0.7. Cloud preference for Persian is unit-tested only because no cloud key is saved on this Mac |

| Voice, direct commands, language, memory, and model recommendation (2026-12-18) | `swift test` in SteveCore, SteveAI, SteveTools, SteveVoice; `xcodegen generate`; macOS and iOS Simulator builds; live macOS deep-link run | Passed: Core 15, AI 44 (8 suites), Tools 35 (8 suites), Voice 18 (2 suites) tests; both builds succeeded. Live on macOS: deep link web search “search the web for Swift programming language” returned a short spoken-style summary without the model; “pause the music” returned the Accessibility-permission message; “open bluetooth settings” returned “Opened Bluetooth settings.”; Persian message “سلام، حالت چطوره؟” produced a Persian reply (reply audio playback started on Output); direct website/settings/media/calendar/reminder paths and approval deny are covered by SteveAI tests. Local benchmark in the app on Apple M4 16 GB: warm Swift sentence 1.24 s (1.5B) vs 2.88 s (3B); Persian 1.34 s vs 3.01 s; both models returned weak/malformed Persian text; 3B English answers were more natural. Not live verified: voice barge-in (needs mic), memory auto-save UI/prompt injection (unit tested extraction/configuration), follow-up/listening UI labels, Customize download progress (cache already populated), Computer Use (permissions not granted), media key posting (Accessibility not granted), and Persian TTS voice (no Persian voice installed on this Mac) |

| Realistic 3D Steve avatar (2026-12-18) | Generated realistic portrait + Vision foreground mask → numpy/SciPy relief depth → Blender mesh → `SteveBust.usdz` (2.9 MB, `usdchecker` passed); four albedo variants for glasses/turtleneck combinations; SceneKit `SteveBustSceneView`; bundled mini portrait for widgets/onboarding; new realistic app icon and updated copy | Verified: SceneKit snapshots front and ±14° yaw; iPhone 17 Pro simulator screenshots of onboarding, assistant, and customize, including preset cards and live glasses/turtleneck texture switch; full `./scripts/ci.sh` passed (exit 0) after the final code changes: Core 17, AI 53, Tools 35, Voice 20, Avatar 12 tests; macOS UI tests 2 passed + 1 skipped; iOS Simulator UI tests 6 passed (including `testTabsAndMainButtonsRespond`, 69.3 s). The UI test scroll helper now keeps scrolling until a control is clear of the floating tab bar (the Settings Save Cloud button could otherwise sit under it). Not live-verified: roaming motion at all four dock edges on physical devices, iPad Split View, macOS floating panel with the real animation loop, or tap-to-hop on hardware |

| Free desktop companion on macOS (2026-12-18) | `DesktopRoamEngine` and `DesktopCompanionView` in `SteveAvatar3D`; `DesktopCompanionPanel` and `DesktopCompanionController` in `AppDelegate_macOS`; compact HUD in `FloatingAssistantContent`; status item `Call Steve` / `Hide Steve`; Steve menu `Call Steve` (⌘⇧C) | Verified: full `./scripts/ci.sh` passed (exit 0): Core 17, AI 53, Tools 35, Voice 20, Avatar 17 tests; macOS UI tests 3 passed + 1 skipped, including `testDesktopCompanionCanBeCalledAndClickedToHide` (call → click to hide → call again); iOS Simulator UI tests 6 passed. Avatar tests cover free roaming across two displays inside usable bounds, seeded plan variety, all four entrance styles with no immediate repeats, entrance and exit plans, and visual transforms. Live normal-mode run on the two-display Mac (Built-in Retina + Odyssey G5) sampled the real floating panel window: it entered above the screen, paused, then roamed continuously across the external display. UI-test mode keeps the companion still so XCUITest can tap it; the click-to-hide animation path runs only in normal mode. Not live-verified: wake-word voice summon with a microphone, all four entrance styles frame-by-frame on screen (selection and motion are unit-tested), or clicking while another app is active |
| Pixar-style full-body 3D Steve and stationary companion (2026-12-18) | `SteveCharacterSceneView` (procedural SceneKit character with head, hands, fingers, legs, sneakers, glasses, turtleneck/crew-neck, hair, beard); `CompanionStageView` fixed in-app stage; `DesktopCompanionController` stays at the summoned spot; removed USDZ bust and roaming engine | Verified: SceneKit snapshots of idle, listening, thinking, speaking, walking, and plain/crew-neck variants inspected — full body with hands and feet, visible eyes behind round glasses, mouth and hand gestures; `swift test` in SteveAvatar3D: 17 tests passed (character look, accessory visibility, stationary desktop clamp, entrance/exit planning); macOS Debug build, iOS Simulator build, and Mac test build succeeded; macOS UI tests: 3 passed + 1 skipped (desktop call → click hide → call again) with zero leftover Steve processes; iOS Simulator UI test `testTabsAndMainButtonsRespond` passed (checks `assistant.avatarPreview` idle stage, mic, presets, turtleneck switch). Not visually verified live: the desktop panel on the two-display Mac after this change, the in-app fixed stage on iOS Simulator, and tap-to-hop frames. No random roaming: Steve stays at one spot after entering and only breathes, blinks, speaks, and responds to taps. |

`project.yml` now sets `DEVELOPMENT_TEAM` to `4U8B6S6F8A` and no longer hardcodes
`CODE_SIGNING_ALLOWED = NO` for macOS. Local CI still builds the macOS app
unsigned with `CODE_SIGNING_ALLOWED=NO` so it works without provisioning
profiles. Signed builds currently fail provisioning because this Mac is not
registered and no App ID/provisioning profile for `com.steve.assistant` exists
in the developer portal; sign in to Xcode with the developer account and enable
the capabilities listed below first. The macOS UI test target ad-hoc signs its
test runner so Gatekeeper allows it to launch locally.

### Not verified in this environment

These require a connected team, real devices, or manual review and must be
checked before submission:

- [ ] **Signing, capabilities, and entitlements:** `DEVELOPMENT_TEAM` is set to
      `4U8B6S6F8A`, but signed builds fail with "Device … isn't registered" / "No
      profiles for 'com.steve.assistant' were found". Sign in to Xcode with the
      developer account, register this Mac, and enable App Groups,
      iCloud/CloudKit, WeatherKit, and Live Activities for all bundle IDs.
- [ ] **Real-device voice flow:** microphone permission prompts, on-device speech
      recognition, silence endpointing, TTS amplitude lip-sync, and wake word
      (including the "Steve" fallback transcript detector). Verified on macOS with
      the real microphone, local MLX reply, and TTS playback, and on iOS Simulator
      with host speaker audio, Speech recognition, TTS, and a DEBUG-only local
      test provider (MLX cannot run in Simulator and Apple Intelligence host model
      was not ready); still to check on iPhone/iPad hardware with real local
      inference and with the wake word.
- [ ] **3D avatar rendering on device:** SceneKit USDZ load for all four
      glasses/turtleneck texture variants, hologram dock at all four spawn
      edges, roaming path, tap-to-hop, speaking/listening/thinking motion,
      foldable/wide iPhone layout, iPad Split View, and macOS floating panel
      with the real animation loop.
- [ ] **Live Activity, widgets, and controls on device/simulator:** Dynamic Island
      compact/minimal/expanded views, Lock Screen presentation, Home/Lock Screen
      widget families, and the Control Center "Ask Steve" control.
- [ ] **Siri / Shortcuts / Action Button:** confirm "Ask Steve" and "Open Steve"
      appear in Shortcuts and Siri after first install (App Shortcuts register
      shortly after first launch).
- [ ] **Cloud BYOK and MLX:** live OpenAI-compatible streaming request to a real
      vendor with a real key is still unchecked (no API key is available in this
      environment). The real URLSession SSE streaming path and redirect blocking
      are verified against a local loopback server. MLX model download from Hugging
      Face, local answer, and provider status refresh were verified on macOS.
- [ ] **WeatherKit:** live WeatherKit responses with the provisioning profile; the
      simulated fallback is always labeled `isFallback = true`. The Apple Weather
      attribution UI is implemented, but `WeatherService.shared.attribution` and
      live weather could not be verified without the WeatherKit entitlement.
- [ ] **iCloud sync:** SwiftData CloudKit container creation while signed into
      iCloud (the app uses `.automatic` only when an iCloud identity exists and
      falls back to local storage otherwise).
- [ ] **macOS signed sandbox build:** launch the signed app with App Sandbox,
      Hardened Runtime, microphone, network client, location, calendars, contacts,
      and App Groups entitlements active. A signed build could not be produced
      locally because no provisioning profile exists yet.
- [x] **CoreML wake-word model:** trained CreateML sound classifier bundled at
      `Packages/SteveVoice/Sources/SteveVoice/Resources/SteveWakeWord.mlmodel`
      (with hard negatives such as "Hey Steven" and a holdout-voice report in
      `App/Resources/MLModels/WAKE_WORD_EVALUATION.md`); real-device human and
      noise testing is still pending.
- [ ] **UI interaction walkthrough beyond automated coverage:** `SteveUITests`
      covers onboarding completion and persistence, tab switching, simulated mic
      start/stop, Customize presets/toggles/voice buttons, Settings save/toggle
      buttons, typing + sending a message, the local stub voice + TTS flow, the
      action approval Deny path, and the Weather attribution row in UI test mode.
      `SteveMacUITests` covers opening the macOS floating panel, its status line,
      text input submission, the simulated mic button, and clearing history.
      Remaining manual checks: iPad and macOS layouts, picker/slider edge cases,
      denied-permission paths on device, iPhone/iPad live voice/TTS on real
      hardware, Siri/Shortcuts registration, and the wake word.

### Mission verification — 2026-12-19

| Item | Result |
| :--- | :--- |
| Trained wake word | Bundled `SteveWakeWord.mlmodel` (CreateML `.audioFeaturePrint` + `.multilayerPerceptron` sound classifier) compiles into `SteveVoice_SteveVoice.bundle`; `WakeWordDetector` resamples to 16 kHz, keeps a rolling `[15600]` window, needs two consecutive windows at or above threshold 0.7, and requests microphone permission before capture. Training includes hard negatives such as "Hey Steven", "Steven", "Stephen", "Stefan", "Stevie", "Sleeve", "Leave", and "Please". Holdout evaluation (`App/Resources/MLModels/WAKE_WORD_EVALUATION.md`) on three unseen voices (Moira, Aman, Tessa; 175/200 wpm, 7 lead offsets, 0.2 s window step): detection 58.7% of trials (86.1% of positive clips triggered at any offset), overall negative false positives 0.6% (hard negatives 0.9%, general negatives 0.0%), "Hey Steven" false positives 0.0%, negative windows 4.0%. Threshold 0.7 was selected on five separate calibration voices (Daria, Geeta, Ioana, Laura, Melina) with a 1% false-positive budget. Real human voices, accents, and noisy rooms are not verified. |
| iOS Share Sheet | `SteveShare.appex` embedded in `Steve.app/PlugIns` with `com.apple.share-services`, accepts text, links, and images, writes images to the shared App Group container, and queues `SharedIngestItem` values. SteveCore tests: 73 passed, including 6 Share Sheet loader tests (text, URL provider, URL-only text, JPEG image storage, image priority, empty input). iPhone 17 Pro Simulator UI test `testSharedTextLinkAndImageAreProcessedAfterOpening` passed: text, link, and image fixtures staged together in the isolated shared queue while Steve was closed all appeared in the transcript in FIFO order with an answer each after Steve opened; a relaunch confirmed none was processed twice. Auto-opening Steve from the extension is not possible on iOS (the share extension queues the item and asks the user to open Steve). The system Share Sheet UI and a signed-device handoff are not yet tested. |
| Full conversation transcript sync | CloudKit private-database store (`SteveConversation`, `CKAsset` payload, deletion tombstones) with newest-wins merge; AppServices merges remote records into SwiftData and Settings shows transcript sync time/errors. Core tests: 67 passed, including merge, upload, tombstone, and in-memory remote tests. Live iCloud sync needs a signed build, iCloud capability, and the `SteveConversation` record type in the container schema. |
| Richer image understanding | Vision adds animals, face count, barcode/QR payloads, and scene description to summaries, prompts, deterministic replies, and `VisionTool`. Core 67 and Tools 84 tests passed; old summary text stays unchanged when no extras exist. |
| Persian voice preview | Settings → Persian Voice has a Preview Voice button using the selected `fa-IR` Apple voice plus the existing install guidance. FluidAudio 0.18.7 still has no Persian neural TTS, so quality depends on the installed Apple voice. |
| More Siri / Shortcuts actions | `RunSteveRoutineIntent`, `AddSteveReminderIntent`, `RememberInSteveIntent`, and `SteveBriefingIntent` are registered in App Shortcuts; `Metadata.appintents` contains all four actions and phrases. Parser tests cover the exact enqueued prompt strings. |
| Release cleanup | All 5 package test suites pass with default `swift test` (Core 67, AI 75, Tools 84, Voice 37, Avatar 20); a fresh scratch build of SteveAI also passed 75 tests. Mac, generic iOS device, and iOS Simulator builds succeeded; iPhone 17 Pro Simulator `SteveUITests`: 6 passed, 0 failures. One metadata warning remains for `SteveShare`, which does not link AppIntents; app targets build without warnings. |

---

## 2. App Review compliance matrix

| Area | Implementation | Status |
| :--- | :--- | :--- |
| iOS/iPadOS wake word | Foreground-only wake word, on by default (users can turn it off in Settings); microphone and speech permission prompts appear through onboarding or on first listener start; SpeechRecognizer configures the iOS audio session itself so the wake-word listener captures audio. No background microphone mode is declared in `Info.plist`. Siri/Shortcuts (“Hey Siri, talk to Steve”), Control Center, widgets, and deep links provide launch paths. | Compliant design; `SteveVoice` tests pass (37, including wake-word model checks) |
| macOS wake word | Menu bar agent (`NSStatusItem`) with wake word on by default while the app runs; if permission is denied, Wake Word turns off, the error shows in Assistant and Settings, and an Open Privacy Settings button opens the Microphone privacy pane. | Compliant design; macOS app builds |
| Private APIs | Only public Apple frameworks are imported (SwiftUI, SceneKit, ActivityKit, WidgetKit, AppIntents, AVFoundation, Speech, EventKit, MapKit, WeatherKit, CoreLocation, MessageUI, Security, OSLog, SwiftData, CoreML, CloudKit, UniformTypeIdentifiers). The full-body character is built procedurally with SceneKit; mini portraits are bundled PNG resources. | Verify with App Store static analysis at upload |
| No force unwraps / `try!` | Production sources scanned clean. | Verified by scan |
| API keys | Stored only in Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); never logged or committed. | Implemented; loopback streaming tested; live vendor call not tested |
| Logging | OSLog subsystem `com.steve.assistant`, categories per module; transcripts and errors use `privacy: .public` only for non-secret diagnostics. | Review log statements before release |
| Cloud inference | Off by default. Requires hybrid mode + enabled cloud fallback + saved key. On-Device Only mode makes no inference network calls. Remote base URLs require HTTPS; HTTP is allowed only for localhost/private networks. Changing the base URL removes the saved key. Redirects are blocked. | Implemented; tests cover routing and endpoint rules |
| Model actions | Model-issued calendar event/reminder creation, message/email drafts, and raw link opens show a local Allow/Deny prompt with exact values before running. No answer, timeout, or cancellation denies; the model cannot approve itself. Opening apps by name and read-only tools do not ask. Setting: Settings → Action Safety. | Implemented; SteveAI tests + iOS UI test cover the deny path |
| Speech data | Prefers on-device recognition; `NSSpeechRecognitionUsageDescription` and `NSMicrophoneUsageDescription` present. | Info.plist verified |
| Weather attribution | Apple Weather mark and legal attribution link shown in the Assistant transcript while the Weather tool is enabled; falls back to the Apple Weather text label and legal link when the WeatherKit attribution fetch is unavailable. | Implemented; iOS UI test checks visibility; live WeatherKit fetch pending provisioning |
| Messages & email | Only opens draft composers for the user to review and send; never sends silently. | Implemented; device UI not tested |
| App launching | Uses documented URL schemes / `NSWorkspace`; `LSApplicationQueriesSchemes` lists the schemes checked with `canOpenURL`. | Info.plist verified |
| Data collection / privacy manifest | `PrivacyInfo.xcprivacy` declares no tracking and no collected data. Confirm the App Store Connect privacy questionnaire matches the optional BYOK cloud flow. | Manifest added; questionnaire pending |
| Encryption | `ITSAppUsesNonExemptEncryption = false` (standard HTTPS only). Confirm with your export-compliance answer. | Info.plist verified |

---

## 3. Required before submission

- [x] **App icon:** realistic 3D Steve bust 1024×1024 App Icon set included at
      `App/Resources/Assets.xcassets/AppIcon.appiconset` (full-bleed RGB PNG, no
      alpha, plus matching macOS sizes) and `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`
      is set. Review the rendered icon on the Home Screen and in App Store Connect
      before release.
- [ ] **Developer team & capabilities:** `DEVELOPMENT_TEAM` is set in
      `project.yml`; sign in to Xcode and register this Mac / create profiles,
      then enable:
  - App Groups: `group.com.steve.assistant.shared` (app + widget/Live Activity extensions; entitlements files for both extensions are wired in `project.yml` and verified in simulator builds — enable the group for `com.steve.assistant.widgets` and `com.steve.assistant.liveactivity` in the developer portal)
  - iCloud: CloudKit container `iCloud.com.steve.assistant`
  - WeatherKit
  - Live Activities (already declared in Info.plist via `NSSupportsLiveActivities`)
- [x] **WeatherKit attribution:** `AppleWeatherAttributionView` shows the Apple
      Weather mark/link in the Assistant transcript when the Weather tool is
      enabled, with an Apple Weather text + legal link fallback.
- [x] **CoreML wake-word model:** bundled trained model with hard-negative
      training and holdout evaluation; see `App/Resources/MLModels/README.md`
      and `App/Resources/MLModels/WAKE_WORD_EVALUATION.md`. Real-device validation
      with human voices and background noise is still needed.
- [ ] **App Store metadata:** draft description, subtitle, keywords,
      promotional text, release notes, privacy policy, and support text are in
      `AppStore/`. Still needed: screenshots for iPhone (6.9"/6.5"), iPad (13"),
      and Mac; public support URL and privacy policy URL; final review in App
      Store Connect.
- [ ] **Age rating & category:** Productivity; no user-generated content, no ads,
      no account system.
- [ ] **Archive & upload:** build a Release archive for iOS and macOS with
      automatic signing (blocked until profiles/capabilities are set up), validate
      in Xcode Organizer, then upload to App Store Connect / TestFlight.
- [ ] **Final device pass:** run through onboarding, mic/speech permissions,
      assistant conversation with tools, Live Activity, widgets, Control Center
      control, Siri shortcuts, customization persistence across launches, and
      iCloud sync on at least one iPhone and one Mac.

---

## 4. Build commands

```bash
cd Steve
xcodegen generate

# Package tests
for p in SteveCore SteveAI SteveTools SteveVoice SteveAvatar3D; do
  (cd "Packages/$p" && swift test)
done

# Unsigned local app builds (CI uses CODE_SIGNING_ALLOWED=NO for macOS)
xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

# Full local CI (all package tests + macOS/iOS UI tests)
./scripts/ci.sh

# UI tests (real XCUITest run on the iOS Simulator)
xcodebuild test -project Steve.xcodeproj -scheme Steve \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SteveUITests

# macOS UI test (floating panel)
xcodebuild test -project Steve.xcodeproj -scheme SteveMac -destination 'platform=macOS'
```

`Steve.xcodeproj` is generated from `project.yml` by XcodeGen; edit `project.yml`,
not the project file directly.

### Opt-in live Speech test

`SpeechRecognitionMacUITests` is skipped by default and never opens a permission prompt.
On a Mac where Speech Recognition is already authorized for the test runner, enable it with one environment variable:

```bash
STEVE_RUN_LIVE_SPEECH=1 ./scripts/ci.sh

# Or run only the live Speech test (xcodebuild passes TEST_RUNNER_ variables
# to the UI test runner as STEVE_RUN_LIVE_SPEECH=1):
TEST_RUNNER_STEVE_RUN_LIVE_SPEECH=1 xcodebuild test \
  -project Steve.xcodeproj -scheme SteveMac -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  -only-testing:SteveMacUITests/SpeechRecognitionMacUITests
```
