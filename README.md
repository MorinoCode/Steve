# Steve

Steve is a native Apple voice assistant for iPhone, iPad, and Mac. It listens by
voice or text, shows a playful, Pixar-style full-body 3D Steve companion (round
glasses, black turtleneck, hands, sneakers, purple aura) who stands on a sleek
hologram dock, talks with his hands, turns and nods while speaking, and hops
when tapped, and answers with an on-device first AI stack. On Mac, the 3D
character also lives in its own transparent desktop window: call him from the
menu bar or with ⌘⇧C and he enters at a random spot with a fresh entrance
animation, stays there with gentle idle motion, and glides off-screen to hide
when clicked. Apple Intelligence (Foundation Models), then an MLX Swift local
model, then an optional OpenAI-compatible cloud endpoint with your own key.
Built-in tools cover weather, transit, app launching, system settings panes,
media control, message/email drafts, calendar and reminders, and web search. He
speaks with a natural on-device neural voice (Kokoro) and keeps listening after
each reply for follow-up questions.

Steve works across iPhone, iPad, and Mac. With the normal system permissions it
can open apps (Safari, Mail, Maps, Photos, Notes, Calendar, Messages,
Reminders, Music, FaceTime, Shortcuts, App Store, Podcasts, Weather, Finder,
System Settings, or an installed Mac app), open web links and plain domains
such as `example.com` in the browser, compose messages and email drafts, read
and create calendar events and reminders, and open `tel:` or `facetime:` links.

Apple does not let third-party apps control other apps, read their screens, or
tap through a checkout page. When asked to buy a ticket or something from a
site, Steve searches the web if needed, asks for approval to open the official
page, and tells the user to finish payment and confirmation themselves. Steve
never claims a purchase or booking happened unless a tool confirms it.

### Mac Computer Use (Skydive-style subset)

Research notes (December 2026): **GPT-6.3 Astra** is OpenAI's flagship model
(Dec 11, 2026) with persistent reasoning, audio/video input, and a
`computer_use` API tool. **Skydive** (Dec 14, 2026) is the voice/type
desktop agent in the ChatGPT Mac app, powered by GPT-6.1 Terra: it sees the
screen as live video, uses its own cursor, clicks and types, draws overlays,
and stops for sensitive actions. It is Mac-only and requires Screen Recording
and Accessibility permission.

On macOS, Steve now has a `computer_use` tool (plugin: Computer Use (Mac)):

- `read_screen` captures the main display with ScreenCaptureKit and runs Vision
  OCR, returning visible text lines with clickable center `x, y` points (plus
  the frontmost app).
- `click`, `double_click`, `type`, `key` (for example `cmd+l`,
  `cmd+shift+g`, `return`), `scroll`, and `wait` act on the Mac through
  `CGEvent.post`.
- Every changing action asks for Allow first through the existing approval
  card; `read_screen`, `check_permissions`, and `wait` do not.
- Settings → Computer Use (Mac) shows Screen Recording and Accessibility
  (control) status with Request/Refresh buttons. After a permission change,
  click Refresh Permissions.
- App Sandbox blocks reading other apps' accessibility trees (AX APIs), so
  Steve uses OCR instead of an element tree. iPhone and iPad cannot control
  other apps and do not include this tool.
- App Store review note: `CGEvent.post` uses the sandbox-compatible PostEvent
  privilege. Check Guideline 2.4.5 before release for how the Accessibility
  permission is presented; this feature may need a clear accessibility or
  user-control justification.

## Requirements

- macOS 15 or later, Xcode 27.2 or later, Swift 6
- iOS 18 or later / iPadOS 18 or later for the iOS app
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Apple Developer team for signed device, archive, and App Store builds

## Quick start

```bash
cd Steve
xcodegen generate
open Steve.xcodeproj
```

`Steve.xcodeproj` is generated from `project.yml`. Edit `project.yml`, not the
project file.

Command-line builds:

```bash
# macOS app (unsigned local build)
xcodebuild -project Steve.xcodeproj -scheme SteveMac \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

# iOS Simulator build
xcodebuild -project Steve.xcodeproj -scheme Steve \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

### Signing and capabilities

`project.yml` sets `DEVELOPMENT_TEAM` to the local team (`4U8B6S6F8A`). A
signed build needs these capabilities enabled for the app and extension bundle
IDs in the Apple Developer portal, plus a signed-in Xcode account and a
registered Mac/device:

- App Groups: `group.com.steve.assistant.shared` (app, widgets, Live Activity, Share Sheet)
- iCloud: CloudKit container `iCloud.com.steve.assistant`
- WeatherKit
- Live Activities (`NSSupportsLiveActivities` is already in `Info.plist`)

Entitlements are attached in `project.yml`: `App/Entitlements/Steve_iOS.entitlements`
and `Steve_macOS.entitlements` for the app, plus
`Extensions/SteveWidgets/SteveWidgets.entitlements`,
`Extensions/SteveLiveActivity/SteveLiveActivity.entitlements`, and
`Extensions/SteveShare/SteveShare.entitlements` for the extension App Group
access.

Bundle IDs: `com.steve.assistant`, `com.steve.assistant.widgets`,
`com.steve.assistant.liveactivity`, `com.steve.assistant.share`.

Local CI builds the macOS app unsigned with `CODE_SIGNING_ALLOWED=NO`, so it
does not verify the signed sandbox, iCloud sync, or live WeatherKit.

## Project layout

| Path | Purpose |
| :--- | :--- |
| `App/` | App entry point, services (`AppServices`, `SettingsStore`, `SystemActionExecutor`, `ActionApprovalCenter`), resources, entitlements |
| `Features/` | SwiftUI screens: onboarding, assistant overlay, customization studio, settings, shared views |
| `Extensions/` | App Intents/Shortcuts, Home/Lock Screen widgets and Control Center control, Live Activity |
| `Packages/SteveCore` | Shared models, persistence (SwiftData), protocols, keychain, cloud endpoint rules, tool approval model |
| `Packages/SteveAI` | AI router, Apple/MLX/cloud providers, conversation manager, tool approval policy, identity guard |
| `Packages/SteveTools` | Built-in tools (weather, transit, app launcher, messaging, calendar, web search, and macOS-only computer use with OCR and UI actions) |
| `Packages/SteveVoice` | Speech recognition, silence endpointing, Apple and neural (Kokoro) voice synthesizer, wake-word detector |
| `Packages/SteveAvatar3D` | Pixar-style full-body 3D Steve companion: procedural SceneKit character with hands and feet, hologram dock, fixed in-app stage, macOS desktop panel with random entrance/exit animations, tap-to-hop, state motion, glow/sparkle overlays, customization |
| `UITests/`, `UITestsMac/` | iOS Simulator and macOS XCUITests |
| `scripts/ci.sh` | Full local CI: package tests, macOS build + UI tests, iOS Simulator build + UI tests |
| `Screenshots/` | Captured simulator screenshots used while verifying UI |
| `AppStore/` | Draft App Store metadata, privacy policy, and support text |
| `APP_STORE_CHECKLIST.md` | Verified checks, compliance matrix, remaining release work |

## Tests

```bash
# All package tests
for p in SteveCore SteveAI SteveTools SteveVoice SteveAvatar3D; do
  (cd "Packages/$p" && swift test)
done

# Full local CI (packages + macOS and iOS Simulator UI tests)
./scripts/ci.sh

# Share Sheet ingestion UI test (staged text, link, and image fixtures)
xcodebuild test -project Steve.xcodeproj -scheme Steve \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:SteveUITests/SteveUITests/testSharedTextLinkAndImageAreProcessedAfterOpening
```

UI tests launch the app with `-steve.uiTestMode YES` (DEBUG only). This mode
uses a simulated speech recognizer, a deterministic local stub provider, an
in-memory store, an isolated defaults suite for shared requests, no wake word,
a static avatar, and no Keychain/Live Activity/widget writes. It never opens
permission prompts and never touches real user history. Every UI test closes the app in a teardown block, even after a failed
assertion; macOS UI tests also stop any Steve instance left from an earlier run
before launching, so repeated test runs never stack up app windows.

The live Speech test is skipped by default. On a Mac where Speech Recognition
is already authorized for the test runner:

```bash
STEVE_RUN_LIVE_SPEECH=1 ./scripts/ci.sh
```

## Privacy and safety

- Cloud inference is off by default. It requires hybrid mode, an enabled cloud
  fallback, and a key stored in the Keychain. Only text is sent to the cloud
  endpoint, never microphone audio.
- Remote cloud URLs must use `https://`; `http://` is allowed only for
  localhost, private network addresses, and `.local` hosts. Credentials, query
  strings, and repeated `/chat/completions` paths are rejected, redirects are
  blocked, and changing the base URL removes the saved key.
- Model-requested calendar writes, message/email drafts, and raw link opens ask
  for explicit Allow first with the exact values. No answer or cancellation
  denies the action; the model cannot approve itself. This can be turned off in
  Settings → Action Safety.
- Weather data is shown with Apple Weather attribution (`WeatherKit` official
  mark and legal link when available, with a text fallback).

## Wake-word model and production notes

The "Steve" wake word uses a bundled CoreML sound classifier
(`Packages/SteveVoice/Sources/SteveVoice/Resources/SteveWakeWord.mlmodel`). It
runs on-device on 16 kHz mono audio, analyzes a rolling window, and requires two
consecutive windows at or above the selected threshold (0.7) before waking. The
bundled model was trained with CreateML `MLSoundClassifier`
(`.audioFeaturePrint` + `.multilayerPerceptron`, 50 iterations) on synthetic
macOS voices. Training includes hard negatives such as "Hey Steven", "Steven",
"Stephen", "Stefan", "Stevie", "Even", "Sleeve", "Leave", and "Please".
The threshold is calibrated on five separate natural voices (Daria, Geeta,
Ioana, Laura, Melina) with a 1% false-positive budget, and the separate
holdout-voice evaluation is reproducible with
`scripts/wake-word/train_wake_word.sh`; results are in
`App/Resources/MLModels/WAKE_WORD_EVALUATION.md`. On three holdout voices
(Moira, Aman, Tessa) at threshold 0.7, detection is 58.7% of trials (86.1% of
positive clips triggered at any offset), overall negative false positives are
0.6% (hard negatives 0.9%, general negatives 0.0%), and "Hey Steven" false
positives are 0.0%; two consecutive windows are required.
These numbers use synthetic voices only, so real human voices, accent
differences, and noisy rooms still need validation on physical devices. To
override the model, add a compiled `SteveWakeWord.mlmodelc` (16 kHz mono,
`audioSamples` shape `[15600]`, labels `wake` / `other`) to the app bundle. If no
model is available, the detector falls back to on-device speech recognition.

The full-body 3D Steve character is built in code with SceneKit primitives
(`SteveCharacterSceneView`): big head, round glasses, swept gray hair, short
beard, black turtleneck (or blue crew-neck when the accessory is off), blue
jeans, white sneakers, arms with hands and fingers, and legs with feet. He has
no external model file. A 512px portrait in
`SteveCore/Resources/steve-bust-portrait.png` is still used for small circular
badges in widgets, Live Activities, and onboarding. In the Assistant tab,
`CompanionStageView` shows Steve standing on his hologram dock in a fixed stage
at the top, so he never covers the chat or wanders across it. While a request
is active, the spotlight stage shows his voice-driven mouth movement, hand
gestures, sparkles, thought dots, and sound bars.

On macOS, `DesktopCompanionPanel` hosts a transparent, non-activating
`DesktopCompanionView` above other windows. Steve stays at the spot where he
was called; he no longer roams at random. Clicking him plays an exit animation
past the nearest outer screen edge and hides the panel. Calling him (the status
item `Call Steve`, the Steve menu `Call Steve` with ⌘⇧C, or a request through
the floating HUD) brings him back at a random spot with one of four random
entrance animations (`glide`, `drop`, `pop`, or `warp`, never the same twice in
a row). If a display is removed or resized, he moves back onto the nearest
usable screen area. The floating HUD panel is compact (status, waveform, stop,
input, microphone) and does not duplicate the character. The legacy pixel-art
sprite code stays only for unit tests and is no longer used to draw the
character.

Steve speaks by default with an on-device neural voice (Kokoro-82M through
FluidAudio, Core ML / Neural Engine). The first use downloads about 240 MB
once into the app cache with visible progress, then everything runs offline. Customize lets you pick
from eight neural voices (Michael, Fenrir, Puck, Adam, Heart, Bella, George,
Daniel) or any installed Apple system voice (Siri Natural, Premium, Enhanced,
compact); Apple voices remain the automatic fallback on the iOS Simulator,
non-arm64 devices, or if neural synthesis fails. The Apple path keeps a normal
conversational pace (`pitch 0.94`, `rate 0.52`; the slider midpoint `0.5`
matches the system default rate), and the Speaking Rate slider controls both
voice engines. His default persona is cool, quick-witted, and playful, with a
short clever joke when it fits; the tone and custom persona prompt can be
changed in Customize. Saved profiles using the old slow/low voice defaults
(`pitch 0.80`, `rate 0.38`, unmodified Warm tone) are upgraded automatically.

Wake word is on by default: say “Steve” or “Hey Steve” to start listening.
Steve uses the bundled on-device CoreML wake-word model while the app is open
on iPhone and iPad or while Steve is running on Mac, so it does not keep the
speech recognizer active continuously. The detector requests Microphone access
before opening audio capture; if microphone access is denied, Wake Word turns
off and Settings → Voice Activation shows an Open Privacy Settings button.
Settings → Voice Activation shows the active engine (trained model or speech
fallback). Apple does not allow third-party always-on background hotword
listening on iPhone and iPad, so there the wake word works only while the app
is open. For hands-free use when the app is closed, the registered Siri
Shortcut “Hey Siri, talk to Steve” opens Steve and starts listening. Without the
CoreML model (for example a custom build), the listener falls back to on-device
speech recognition and watches for the token “Steve”.

When a reply finishes, Steve keeps listening for about 7 seconds so you can
follow up without saying the wake word again; silence returns him to idle.
Settings → “Keep listening after replies” turns this off. Simple app commands
such as “Open Google Chrome” or “Calculator ro baz kon” run the app tool
directly, so Steve opens the app instead of explaining how.

### Share Sheet, transcript sync, and Shortcuts

- **Share Sheet (iOS):** the `SteveShare` app extension accepts text, links,
  and images from any app. Tap **Send**, then open Steve; queued items wait in
  the shared App Group container and Steve processes them in order, one turn at
  a time, with the same vision and link handling as in-app sharing. iOS does not let a share extension launch
  its host app directly (`NSExtensionContext.open` is honored only for Today
  widgets, and responder-chain workarounds use non-public behavior), so the
  sheet tells the user to open Steve. The loader is unit-tested in
  `Packages/SteveCore/Tests/SteveCoreTests/SharedContentLoaderTests.swift` for
  text, URL links, URL-only text, images, image priority, and empty input. The
  UI test `testSharedTextLinkAndImageAreProcessedAfterOpening` stages text,
  link, and image items together while Steve is closed, opens Steve, checks all
  three appear in FIFO order with an answer each, and confirms no item is
  processed again after relaunch.
- **Full transcript sync:** when Sync with iCloud is on, signed-in devices
  exchange complete chat transcripts through the CloudKit private database
  (`SteveConversation` records with a `CKAsset` payload). The newest update
  wins and deletions are kept as tombstones across iPhone, iPad, and Mac. Live
  CloudKit sync needs a signed build with the iCloud capability and the
  `SteveConversation` record type in the container schema; merging, uploads,
  and tombstones are unit-tested.
- **More Siri and Shortcuts actions:** run a routine, add a reminder with an
  optional time, remember a fact, and get the daily briefing, in addition to
  the open, ask, note, and task actions. Free-form values are intent
  parameters because Siri does not accept free text inside App Shortcut
  phrases.
- **Persian voice preview:** Settings → Persian Voice has a Preview Voice
  button that speaks a sample with the selected Persian voice and keeps the
  install guidance for Apple Premium/Enhanced voices (FluidAudio 0.18.7 still
  has no Persian neural TTS).

### Direct commands, spoken replies, language, and memory

- **Spoken-style replies:** the system prompt asks for one or two short spoken
  sentences with no markdown, lists, numbers, links, or code.
  `SpeechTextCleaner` cleans model output before TTS, and the neural voice
  synthesizes sentence by sentence so the first sentence plays sooner. The Stop
  Speaking button interrupts an answer and opens follow-up listening; on macOS
  the wake-word listener stays active while Steve speaks, so “Hey Steve, stop”
  or “Hey Steve, <request>” interrupts with voice.
- **Direct fast-path commands:** open an app, open a website/domain, search the
  web, play/pause/skip music, open macOS Settings panes (Wi-Fi, Bluetooth,
  Display, Sound, and more), and create events or reminders (with the normal
  approval prompt). Direct intents run without the local model, in English,
  Persian, and Finglish. Media keys on macOS need Accessibility permission;
  Settings → Computer Use shows the permission state.
- **Local model choice:** devices with 16 GB of RAM or more are offered
  `Qwen3-4B-Instruct-2507-4bit` (~2.3 GB) for better answers and clearer
  Persian/Finglish. Qwen 2.5 1.5B remains the fast default and fallback on
  smaller devices; Qwen 2.5 3B and Llama 3.2 3B stay in the model list. On a
  16 GB+ device with Qwen3 4B already downloaded, Persian and Finglish requests
  use it automatically even when a smaller model is selected. Live testing on
  this Mac (Apple M4, 16 GB, Debug build): with Qwen3 4B, simple Persian
  questions were answered correctly and cleanly (for example “پایتخت فرانسه
  پاریس است.”, “پایتخت آلمان، برلین است.”, “پایتخت ژاپن توکیو است.”) in about
  1.5–2 s warm, while 1.5B alone still gave malformed Persian. Open-ended 4B
  answers (jokes, explanations) are still sometimes weak or wrong and go
  through the guard/retry/fallback path. The 3B (~1.7 GB) and Qwen3 4B
  (~2.1 GB) models were downloaded into the local model cache for testing; the
  selected model preference was restored to 1.5B.
- **Relevant tools only:** `ToolSelector` sends only tools that match the
  request (weather, search, calendar, media, settings, computer use, and so on)
  to the model. Unknown/plugin tools are always included, and short follow-ups
  reuse the previous turn’s tools. This keeps local prompts shorter.
- **Language:** Settings → Language selects English (US) or فارسی for speech
  recognition. Replies follow each message’s language (English, Persian, or
  Finglish). Persian/Finglish requests use one short Persian system prompt
  (“فقط به زبان فارسی روان، طبیعی و کوتاه جواب بده.”), greedy decoding
  (temperature 0), top-p 0.85, repetition penalty 1.15, a 220-token cap, and
  only the current turn. Long Persian prompts and sampling caused local models
  (including Qwen3 4B) to drift or invent facts; older turns and summaries are
  not included. Replies are buffered and checked by `ReplyLanguageGuard`
  (rejects English, mixed or garbled script, CJK, emoji, markdown, list-style
  output, prompt leaks, repeated words, and long replies cut mid-sentence),
  retried once with a short focused prompt, then replaced with a clear Persian
  fallback. Common small talk, identity, time/date, simple arithmetic, and
  direct-command confirmations are answered deterministically in Persian.
  `LanguageDetector` treats a single strong Finglish marker (such as `salam`,
  `kojast`, `paytakht`, `faranse`, `mishe`) as Finglish; `SpeechTextCleaner`
  normalizes Arabic letter forms and diacritics to Persian. Live testing on
  this Mac (Apple M4, 16 GB, Debug build): 1.5B and 3B still gave unreliable
  open-ended Persian answers, while Qwen3 4B answered simple factual questions
  cleanly (for example “پایتخت فرانسه پاریس است.”). Repetition and factual
  errors are still possible with 4B on longer or open-ended questions; those
  replies are retried or replaced by the fallback. With 1.5B selected, Persian
  requests ran on the cached Qwen3 4B fallback while English still used 1.5B.
  If hybrid cloud is enabled, Persian/Finglish requests prefer cloud. Persian
  replies use an Apple Persian (`fa-IR`) system voice because the Kokoro neural
  voice is English-only; install a Persian voice in System Settings →
  Accessibility → Spoken Content → System Voice → Manage Voices. This test Mac
  had no Persian voice installed. The wake word stays English.
- **Memory and longer conversations:** `MemoryExtractor` saves on-device facts
  such as name, preferences, and “remember that…” statements. Settings → Memory
  lets you review, add, or delete them; saved facts are added to Steve’s
  instructions. Long conversations are compacted with an LLM summary (with a
  deterministic fallback) when history grows past the limit. Follow-up
  listening shows “Listening for your reply…”, and the prompt handles
  corrections like “no, I meant…”.
- **Voice download progress:** Customize shows download progress for the
  natural voice, the status line shows “Downloading natural voice… N%”, and a
  “Use System Voice Meanwhile” button switches to an Apple voice right away.
- **Computer Use guide:** Settings → Computer Use (Mac) shows numbered
  enablement steps, always-visible buttons to open the Screen Recording and
  Accessibility panes, and “Test Read Screen” to run the OCR tool and show the
  result.

The bundled CoreML wake-word model is the primary listener (see “Wake-word
model and production notes”). The speech-recognizer fallback still uses
`contextualStrings = ["Steve", "Hey Steve"]`, rejects “Steven”, and supports the
macOS speech barge-in described above. Computer Use and media-key control still
need Screen Recording and Accessibility permission granted by the user; those
permissions were not granted on this test Mac.

See `APP_STORE_CHECKLIST.md` for verified checks and the remaining release
steps.
