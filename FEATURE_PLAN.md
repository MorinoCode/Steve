# Steve Feature Plan

Status: Phase 1 implemented. Phase 2 implemented (HomeKit on iOS/iPadOS only; the macOS SDK has no HomeKit framework). Phase 3 implemented for memory/summaries, reply length, and continuous conversation; vision mode and Persian voice guidance are implemented in the mission update below. Phases 4–5 are implemented in the mission update below with the noted platform limits.
Every phase follows the same rules: direct commands stay deterministic in
English, Persian, and Finglish; tools are macOS-only when they control the
desktop; new code lives in Swift packages with unit tests; each phase ends with
package tests, a macOS build, and an iOS Simulator build.

## Phase 1 — More control over Steve (implemented now)

- Motion and action commands for the macOS desktop companion:
  `jump`, `spin` (turn around), `dance`, `sit`, `stand`, `hide`, `come here`,
  `go to the window`, `bigger`, `smaller`.
  - Tool `steve_action` posts `.steveCompanionAction`.
  - `AvatarRigController` adds one-shot command animations (`jump`, `spin`,
    `dance`) and a held `sit` pose.
  - `bigger` / `smaller` change `AvatarConfig.scale` in `0.6...1.4`.
  - `come here` moves Steve to the screen center (summons him there if hidden).
  - `go to the window` places Steve inside the bottom-right area of the
    frontmost other app window, falling back to the bottom-right corner.
- Appearance commands: `glasses_on`, `glasses_off`, `black_shirt`,
  `blue_shirt`, `toggle_outfit`.
  - Tool `steve_look` posts `.steveCompanionAppearance`; `AppServices` updates
    and persists `AvatarConfig`.
- Desktop window size and opacity sliders in Settings → Steve Presence (macOS).
- Focus Mode toggle in Settings → Steve Presence (all platforms):
  - macOS: hides the desktop companion and blocks summon/move/action requests.
  - iOS/iPadOS and macOS: hides the in-app stage so only the chat is visible;
    wake word, shortcuts, and voice replies keep working.

## Phase 2 — More useful assistant

- Timer and alarm direct commands (implemented):
  - Tool `timer` (set_timer, set_alarm, list, cancel) backed by
    `TimerAlarmCenter`. Timers persist in UserDefaults, ring while Steve is
    running, and post `.steveTimerFired`; the app shows and speaks the alert.
  - Direct commands in English, Persian, and Finglish: "set a timer for 5
    minutes", "remind me in 3 minutes", "set an alarm for 7:30 am", "list
    timers", "cancel the timer", plus "تایمر ۵ دقیقه", "آلارم ساعت ۷ صبح",
    "تایمر رو لغو کن".
- Notes and task lists (implemented, local):
  - Tool `notes_tasks` (add_note, list_notes, delete_note, add_task,
    list_tasks, complete_task, delete_task) backed by `NotesTaskStore` in
    UserDefaults. Notes and tasks stay inside Steve on this device; no system
    permissions and no approval prompt. Dated reminders still use `calendar`.
- Email and message reading (implemented, macOS only):
  - Tool `inbox` (summarize_email, summarize_messages, suggest_reply) reads
    recent Mail through Apple Events (Automation permission) and recent
    Messages from the local chat database read-only (Full Disk Access).
  - Messages are summarized locally into one line each, and a short reply is
    suggested from simple rules. The tool never sends or changes anything.
  - Direct commands in English, Persian, and Finglish: "summarize my email",
    "check my messages", "suggest a reply to my last email", "خلاصه ایمیل‌هام
    رو بگو", "پیشنهاد جواب ایمیل آخر", "email ham ro kholase kon".
- Live information (implemented, online):
  - Tool `live_info` (rain, traffic, exchange_rate, stock_price). Rain comes
    from Open-Meteo with a clear alert flag; traffic and drive time use Apple
    Maps driving directions; currency rates use open.er-api.com; stock prices
    use Yahoo Finance.
  - Direct commands in English, Persian, and Finglish: "will it rain in Tehran
    tomorrow", "rain alert", "traffic from X to Y", "how much is 100 dollars in
    euros", "price of dollar", "stock price of Apple", "قیمت سهام اپل", "قیمت
    دلار", "ترافیک از تهران تا کرج", "gheymat dollar", "farda baran miad".
  - `live_info` is read-only and needs no approval. A city or origin can be
    given in the command; otherwise Steve asks for location access.
- Translation and unit conversion direct commands (implemented, on-device):
  - Tool `translate` with `OfflineTranslator` dictionary for common English and
    Persian words and short phrases; unknown text fails honestly.
  - Tool `unit_conversion` with `UnitConverter` for length, mass, temperature,
    volume, speed, time, and data units.
  - Direct commands in English, Persian, and Finglish: "translate hello to
    persian", "ترجمه کن سلام به انگلیسی", "convert 10 km to miles", "۱۰
    کیلومتر چند مایله".
- HomeKit control (implemented, iOS/iPadOS only; the macOS SDK has no HomeKit framework):
  - Tool `homekit` (list_devices, list_scenes, set_power, set_brightness,
    set_temperature, run_scene) lists and controls HomeKit lights,
    thermostats, and scenes through Apple Home. It needs the `homekit`
    entitlement, `NSHomeKitUsageDescription`, and Home access permission.
  - Direct commands in English, Persian, and Finglish: "turn on the living
    room light", "turn off all lights", "set the bedroom light to 30%",
    "set the thermostat to 22", "run the movie night scene", "چراغ پذیرایی
    رو روشن کن", "همه چراغ‌ها رو خاموش کن", "دمای اتاق رو ۲۲ درجه کن",
    "صحنه فیلم رو اجرا کن", "cheragh otagh ro roshan kon".

## Phase 3 — Better conversation

- Smarter memory and past conversation summaries (implemented, local):
  - `MemoryStore` in `SteveCore` keeps saved facts (`steve.memories`,
    shared with the existing Memory settings) and up to 50 short
    `ConversationSummary` records (`steve.conversationSummaries.v1`).
    `ConversationSummarizer` builds each summary and searchable user
    highlights deterministically on device; `AppServices.persistConversation`
    updates the current summary on every completed reply. Clearing the chat
    keeps the summary so past conversations stay recallable.
  - Tool `memory` (remember, recall, list_conversations, forget) searches
    facts and summaries with bilingual token matching (`MemoryRecall`).
  - Direct commands in English, Persian, and Finglish: "remember that I
    prefer tea", "یادت باشه که چای دوست دارم", "remember when I said I like
    tea", "what did I say about tea", "what do you remember about me",
    "summarize my past conversations", "خلاصه مکالمه‌های قبلی رو بگو",
    "forget that I like tea", "فراموش کن که…", "yadet hast goftam…",
    "kholase mokaleme haye ghabli". Recall phrases like "remember when I
    said…" are never saved as facts.
  - Settings shows past conversation summaries with delete and clear
    controls; Memory facts and summaries stay on device.
- Reply length commands (implemented):
  - Tool `conversation_prefs` (get_settings, set_reply_length,
    set_continuous_listening) backed by `AssistantPreferencesStore`.
  - Direct commands in English, Persian, and Finglish: "keep it short",
    "be brief", "explain more", "answer in detail", "more details", "normal
    replies", "کوتاه‌تر جواب بده", "خلاصه‌تر بگو", "بیشتر توضیح بده", "کامل‌تر
    توضیح بده", "جواب معمولی بده", "kutah tar javab bede", "bishtar tozih
    bede".
  - Modes adjust the English/Persian system prompt, Persian retry prompt, and
    token limits; the choice persists and is shown in Settings → Reply Length.
- Continuous conversation mode without the wake word until silence
  (implemented; iOS stays foreground-only):
  - After a reply finishes (and after barge-in stops speech), Steve listens
    for a follow-up without the wake word; staying quiet returns to the wake
    word. Existing wake word and follow-up behavior is preserved.
  - Direct commands in English, Persian, and Finglish: "keep listening",
    "continuous conversation on/off", "turn off continuous conversation",
    "keep listening after replies", "حالت مکالمه پیوسته رو روشن کن", "بعد از
    جواب گوش بده", "بعد از جواب گوش نده", "bad az javab goosh bede"; the
    Settings toggle stays in sync.
- Vision mode: queued (not implemented) — show Steve a card, text, or photo
  and get an explanation.
- Natural Persian voice: queued (not implemented) — evaluate a Persian neural
  voice or better voice selection and fallback guidance.

## Phase 4 — System integration

- More Siri / Shortcuts intents ("Tell Steve to…" for more actions).
- Richer widgets and Live Activities: last reply, active timer, weather.
- iPhone ↔ Mac conversation handoff through iCloud (SwiftData + CloudKit).
- Share sheet: send text, links, or pages to Steve from other apps.

## Phase 5 — Bigger differentiators

- Work companion mode: track tasks and follow up ("remind me to finish this
  task by tomorrow").
- Mini games with Steve: word guess, rock-paper-scissors, trivia.
- Language coach: English practice with corrections.
- More avatars / "Steve's friends" to pick from.
- Day / night look for Steve and the stage.

## Mission update — 12 ranked ideas

1. Persian first-class (implemented): Persian turns keep the last `min(historyLimit, 8)` turns as context. Common questions use deterministic local Persian fallbacks, and `PersianVoiceSupport` ranks installed Apple `fa-IR` voices (Siri Natural > Premium > Enhanced > compact) with an install guide in Settings and Customize. FluidAudio 0.18.7 has no Persian neural TTS model, so the best Apple `fa-IR` voice is used; install a Premium/Enhanced voice for the most natural sound.
2. Vision mode (implemented): the chat attaches a photo or screenshot (PhotosPicker on iOS, file importer and Mac clipboard on macOS) and chooses Explain, Summarize, Translate to Persian, or Ask. `VisionImageAnalyzer` reads OCR text and labels on device, and `ConversationManager.send(_:vision:)` sends only the extracted text/labels to the model with a deterministic local fallback.
3. Wake word and voice loop (implemented as a tuned fallback): the voice-activity-gated recognizer fallback and `VoiceInteractionTuning` timeouts/resume delay are wired into the voice loop. Superseded by the 2026-12-19 update: a trained CoreML wake-word model is now bundled, and speech recognition is only the fallback when the model is missing.
4. Automatic semantic memory (implemented): facts are extracted automatically with `MemoryFactSource.automatic` versus `.explicit`; relevant past summaries are injected into prompts by `MemoryRecall.relevantContext`; Settings supports edit, pin, delete, and clear; pinned facts are listed first in the system prompt.
5. Proactive assistant (implemented): morning/evening briefings compose weather, calendar, tasks, and optional inbox; follow-ups have due dates and completion; a scheduler delivers due items while idle, and local notifications are scheduled for open follow-ups and the next briefing.
6. History browse/search/resume (implemented): every conversation is saved in SwiftData with a searchable History sheet (search, resume, swipe/context delete). Clearing the chat keeps old sessions in History instead of deleting them.
7. Ingest from anywhere (implemented with platform limit): `SharedIngest` and the shared queue handle text, links, and images from the `steve://share` deep link, a Send to Steve App Intent, and the Mac menu/⇧⌘V “Send Clipboard to Steve”. Superseded by the 2026-12-19 update: a real iOS Share Sheet extension (`SteveShare`) is now included.
8. Shortcuts, Siri, widgets, Live Activity (implemented): new App Intents and App Shortcuts send text/links to Steve and run timer, note, and task requests; widgets show last reply, next timer, and weather on small/medium/large sizes; Live Activity carries an optional detail line (including the spoken reply preview).
9. Routines (implemented): create/list/run/delete routines in English, Persian, and Finglish; steps run in order through the same approval rules and report each step; if a step is denied the routine stops and reports what ran. Settings lists, runs, and deletes routines.
10. Cross-device sync (implemented with limits): `CrossDeviceSyncService` syncs memory facts, conversation summaries, reply preferences, continuous mode, and the active conversation id through iCloud key-value storage (entitlements updated). Superseded by the 2026-12-19 update: full transcripts now sync through the CloudKit private database when Sync with iCloud is on; live iCloud sync still needs a signed build with the iCloud capability.
11. Safer Mac computer use (implemented): a 5-minute `ComputerUseSession` can be started from the approval card or Settings, stopped at any time, and shows remaining time; `ComputerUseJournal` records recent actions with previews; the approval card shows request details and the journal is visible in Settings.
12. Fun and polish (implemented): English coach and games tools with direct commands, four friend avatar presets (`friendAva`, `friendLeo`, `friendMaya`, plus existing presets), and Automatic/Day/Night stage look applied to the chat stage, preview, and companion stage.

## Wake-word update — hard negatives and holdout evaluation (2026-12-20)

- **Hard-negative training:** the bundled `SteveWakeWord.mlmodel` is now a CreateML
  `MLSoundClassifier` (`.audioFeaturePrint` + `.multilayerPerceptron`, 50
  iterations) trained with 27 hard-negative phrases, including "Hey Steven",
  "Steven", "Stephen", "Hey Stephen", "Stefan", "Stevie", "Stephanie",
  "Stevens", "Sleeve", "Leave", and "Please", alongside general assistant
  commands. Training uses four natural macOS voices at two rates.
- **Threshold selection:** calibration uses five separate natural voices with
  varied accents (Daria, Geeta, Ioana, Laura, Melina) not used in training or
  holdout. The rule chooses the threshold with the highest calibration
  detection while keeping hard-negative and overall negative false positives at
  or below 1% on the pooled calibration voices; full ties keep the higher
  threshold. The selected threshold is **0.7**, with two consecutive windows
  required.
- **Separate holdout evaluation:** `scripts/wake-word/train_wake_word.sh` trains
  the model, selects the threshold, and evaluates on three unseen natural voices
  (Moira, Aman, Tessa) at 7 lead offsets with a 0.2 s window step. The generated
  report `App/Resources/MLModels/WAKE_WORD_EVALUATION.md` shows detection 58.7%
  of trials (86.1% of positive clips triggered at any offset), overall negative
  false positives 0.6% (hard negatives 0.9%, general negatives 0.0%), and "Hey
  Steven" false positives 0.0%, with per-voice calibration and holdout
  breakdowns plus a threshold sweep. Synthetic voices only; real-device human
  and noise testing is pending.

## Mission update — reliability, sharing, sync, vision, voice, Siri, release (2026-12-19)

1. **Trained wake word (implemented; real-voice validation pending):** a CoreML
   sound classifier (`SteveWakeWord.mlmodel`) is bundled in SteveVoice resources
   and compiled into the app. `WakeWordDetector` resamples microphone audio to
   16 kHz, keeps a rolling `[15600]`-sample window, requires two consecutive
   windows above the confidence threshold, requests microphone permission
   before capture, and falls back to on-device speech recognition only when the
   model is missing. Settings shows the active engine. The model was trained and
   checked with synthetic macOS voices only; human voices, accents, and noisy
   rooms are not validated.
2. **iOS Share Sheet (implemented; simulator handoff tested):** new `SteveShare`
   app extension (`com.apple.share-services`) accepts text, links, and images
   from any app, stores images in the shared App Group container, and queues
   `SharedIngestItem` values with source `shareSheet`; when Steve becomes active
   it processes every queued item in FIFO order, one turn at a time, after the
   previous answer finishes. The content loader lives in `SteveCore` and is
   covered by 6 unit tests for text, URL links, URL-only text, images, image
   priority, and empty input. `SteveUITests.testSharedTextLinkAndImageAreProcessedAfterOpening`
   stages all three item kinds together while Steve is closed, opens Steve,
   verifies all three appear in FIFO order in the transcript with an answer each,
   and checks that a relaunch does not process any item again. iOS does not
   permit a Share extension to open its containing app, so the sheet still asks
   the user to open Steve. It builds and
   embeds in the Simulator app; a real-device system Share Sheet flow is not yet
   exercised.
3. **Full transcript sync (implemented; live iCloud pending signed build):**
   CloudKit private-database `SteveConversation` records carry the transcript
   as a `CKAsset` plus deletion tombstones. `ConversationSyncMerger` uses
   newest-wins with deletions winning ties; `AppServices` uploads local changes
   and merges remote transcripts into SwiftData when Sync with iCloud is on.
   Settings shows transcript sync time and errors. Merge, upload, tombstone, and
   in-memory remote tests pass; live CloudKit needs a signed build and the
   `SteveConversation` record type in the container schema.
4. **Richer image understanding (implemented):** Vision now detects animals,
   counts faces, reads barcode/QR payloads, and builds a scene description in
   addition to OCR text and object labels. The `VisionTool`, summaries, prompts,
   and deterministic replies include these details; existing summaries keep
   their exact old form when no extras exist.
5. **Persian voice (implemented as guidance and preview):** FluidAudio 0.18.7
   still has no Persian neural TTS, so Settings → Persian Voice adds a Preview
   Voice button that speaks a sample with the best installed `fa-IR` Apple
   voice, alongside the install guidance for Premium/Enhanced voices.
6. **More Siri / Shortcuts actions (implemented):** new intents and App
   Shortcuts run a routine, add a reminder with an optional time phrase,
   remember a fact, and get the daily briefing. Free-form values are intent
   parameters; parser tests cover the exact prompt strings the intents enqueue.
7. **Release cleanup (implemented):** fixed Swift 6 actor-isolation and CoreML
   warnings in the app, Share extension, and voice package; default `swift test`
   passes for all five packages (a fresh scratch build of SteveAI also passes);
   iOS Simulator, macOS, and generic iOS device builds succeed with no warnings
   in app targets after the fixes; all 6 `SteveUITests` passed on the iPhone 17
   Pro Simulator.
