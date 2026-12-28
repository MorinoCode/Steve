# Steve — User Flow (جریان کار کاربر)

سند این فایل جریان کار کاربری (user flow) برنامه استیو را بر اساس کدهای موجود در مخزن توضیح می‌دهد. هر مرحله شامل ورودی، État، خروجی، و نکات بهترین روش (best practice) است.

---

## ۱. راه‌اندازی برنامه (App Launch)

| مرحله | توضیح | فایل کلیدی |
|------|--------|------------|
| ۱.۱ | `SteveApp` نقطه ورودی است. delegate iOS و macOS جداگانه دارند. | `App/SteveApp.swift` |
| ۱.۲ | `RootView` تصمیم می‌گیرد تاب اولیه کدام باشد (어시ستنت، کاستومایز، تنظیمات). در دیباگ می‌تواند از UserDefaults بخواند. | `App/RootView.swift` |
| ۱.۳ | `services.bootstrap()` اجرا می‌شود: وضعیت پلاگین‌ها، وب جستجو، کلید کلود، ویجت، بازیابی آخرین مکالمه، تنظیم سیک،cheduler proactive،振り返状態 wake word، و پردازش درخواست ورودی. | `App/Services/AppServices.swift` |
| ۱.۴ | اگر 온بوردینگ تکمیل نشده باشد، `OnboardingView` به صورت sheet ظاهر می‌شود. | `App/RootView.swift` |
| ۱.۵ |si深链 `steve://` پردازش می‌شود: prompt، گوش-дاری (startListening)، یا SharedIngest. | `App/RootView.swift` |

**بهترین روش:**aptiste است که bootstrap هم‌زمان (async) اجرا شود و UI به صورت reactív از طریق `@Environment(AppServices.self)` به‌روزرسانی شود. کد فعلی این را رعایت می‌کند.

---

## ۲. آنبوردینگ (Onboarding) — ۴ مرحله

`Features/Onboarding/OnboardingView.swift`

| مرحله | توضیح |액شن کاربر |
|------|--------|------------|
| ۲.۱ Welcome | معرفی استیو، ویژگی‌ها (پرسش و پاسخ، ساتر ۳D، حریم خصوصی). | دکمه Continue |
| ۲.۲ Permissions | درخواست Mikrophone، Speech Recognition. Wake Word توضیح داده می‌شود. مجوزهای دیگر (تقویم، مکان، ...) هنگام استفاده درخواست می‌شوند. | Allow Microphone / Allow Speech |
| ۲.۳ AI Engine | وضعیت موتورهای Apple Intelligence، MLX، Cloud. دکمه Refresh Status و دانلود مدل MLX. | Refresh / Download Local Model |
| ۲.۴ Ready | راهنمای استفاده (میک، تپ استیو، Wake Word، سیرت، کاستومایز، کلود اختیاری). | Get Started |

پس از اتمام، `services.completeOnboarding()` صدا زده می‌شود و `onboardingComplete = true` می‌شود.

**بهترین طریق:** مجوزها�ن پیوسته (just-in-time) درخواست می‌شوند، نه همه در一开始. این با دستورالgebra App Store سازگار است.

---

## ۳. جریان چت Assistant (مکالمه اصلی)

`Features/AssistantOverlay/AssistantView.swift` + `AssistantViewModel.swift`

### ۳.۱ ورودی کاربر

| نوع ورودی | توضیح | مسیر کد |
|----------|--------|---------|
| صدای Wake Word | "Steve" یا "Hey Steve" → detection WakeWordDetector → شروع گوش‌داری | `SteveVoice/WakeWordDetector.swift` |
| دکمه میکروفون | `assistant.toggleListening()` → `beginListening()` | `AssistantViewModel.swift` |
| متن تایپی | TextField در input bar → `submitDraft()` → `assistant.send(prompt:)` | `AssistantView.swift` |
| تصویر/اسکرین‌شات | PhotosPicker (iOS) یا FileImporter (macOS) →askodelectric → Vision analysis | `AssistantView.swift` |
| Share Sheet از برنامه‌های دیگر | متن، لینک، تصویر → hàng đợی FIFO → پردازش یکی یکی | `Extensions/SteveShare/` |
| Clipboard (macOS) | ⇧⌘V → متن یا تصویر → ingest | `App/AppDelegate_macOS.swift` |
| Deep Link `steve://` | prompt یا open request یا ingest item | `App/RootView.swift` |

### ۳.۲ حالت‌های جریان (Flow)

`AssistantViewModel.Flow`: idle → listening → thinking → speaking → (idle یا follow-up listening)

| حالت | توضیح | نمایش UI |
|-------|--------|---------|
| idle | منتظر ورودی. آواتار در حالت dormant یا idle. | status: "Tap the mic or type a message" |
| listening | میکروفون باز است. ascoltando. | status: "Listening…" + waveform |
| thinking | مدل در حال پردازش است. | status: "Thinking…" |
| speaking | TTS در حال پخش است. | status: "Speaking" + waveform + labbra حرکات آواتار |

### ۳.۳ جریان صوتی (Voice loop)

1. Wake word شناسایی شود یا کاربر میک را بزند → `startListening()`
2. `speechRecognizer.start()` → transcript ناقص (partial) و نهایی (final)
3. transcript نهایی → `send(prompt:)` → `beginTurn(...)`
4. `conversationManager.send(...)` → رویدادهای stream (assistantDelta, toolApprovalRequested, toolCallStarted, phase, completed/failed)
5. هنگام `completed` → `messages.append(message)` → `persistConversation` → `beginSpeaking(message.content)`
6. TTS speaks → amplitude به آواتار و Live Activity ارسال می‌شود
7. بعد از پایان حرف → اگر `continueConversation` فعال باشد → follow-up listening (7 ثانیه سکوت → idle)
9. در غیر این صورت → `finishFlow()` → idle

**بهترین روش:**
- تایم-ауٹ‌های صوتی از `VoiceInteractionTuning.default` Coming هستند (silence timeout, follow-up timeout, resume delay).
- Busting: wake word در حال صحبت همچنان فعال است (macOS) تا بارج-این (barge-in) امکان‌پذیر باشد ("Hey Steve, stop").
- خطای صوتی در حالت follow-up به حالت idle برمی‌گردد بدون نمایش خطا.

### ۳.۴ تایید اقدام (Action Approval)

`App/Services/ActionApprovalCenter.swift`

- مدل درخواست اقدام (تقویم، پیام، لینک باز کردن، Computer Use) → `ToolApprovalRequest`
- UI کارت تایید (Approval Card) با جزئیات دقیق ação → Allow / Deny
- تایم-ауٹ ۳۰ ثانیه → Deny خودکار
- اگر کاربر否 antwort دهد یا لغو کند →운드و-run نشده است (fail-closed)
- Computer Use: "Allow for 5 Minutes" → sessions ۵ دقیقهای، journal ثبت می‌شود

**بهترین روش:** پیش‌فرض امنیتی است (deny)، مدل نمی‌تواند خود تایید کند، و جزئیات ação از آرگومان ابزار ساخته می‌شود نه از توضیح مدل.

### ۳.۵ تاریخچه مکالمات (History)

`AssistantView.ConversationHistorySheet`

- جستجو در مکالمات گذشته
- بازیابی (resume) یک مکالمه قدیمی
- حذف با swipe یا context menu
- پاک کردن چت فعلی (`clearConversation`) → مکالمات قبلی در History باقی می‌ Mannند

**بهترین روش:** پاک کردن چت فعلی، تاریخچه را حذف نمی‌کند (tombstone نگهداری می‌شود).

---

## ۴. کاستومایز استUDIO (Customize)

`Features/CustomizationStudio/CustomizationStudioView.swift`

| بخش | توضیح |
|------|--------|
| پیش‌فرض‌ها (Presets) | friendAva, friendLeo, friendMaya و ... |
| ظاهر (Appearance) | ضخامت (HeadPreset)، Materials، رنگ کلیدی (primaryColor)، رنگ هاله (accentColor) |
| ظاهرステージ (Stage Look) | Day / Night / Automatic (شب ۷ تا صبح ۶) |
| لوازم جانبی (Accessories) | عینک strain، شلواروتک (turtleneck)، هاله |
| حرکت و لنگر (Motion & Anchor) | انرژی انیمیشن، scalable 0.6–1.4، شدت چمک،.Anchor edge |
| صدا (Voice) | Natural neural voice (Kokoro) / صداهای سیستمی / Pitch / Rate / دانلود اولیه ۲۴۰ مگابایت |
| صدا فارسی (Persian Voice) | بهترین صداهای fa-IR سیب‌ pendant، راهنمای نصب Premium/Enhanced |
| شخصیت (Persona) | Tone و دستورالعمل شخصی (custom persona prompt) |

**بهترین روش:** تغییرات زنده (live preview) اعمال می‌شوند و در SwiftData ذخیره می‌شوند.

---

## ۵. تنظیمات (Settings)

`Features/Settings/SettingsView.swift`

| بخش | توضیح |
|------|--------|
| موتور AI | Apple Intelligence → MLX → Cloud (BYOK) |
| تولید (Generation) | Temperature 0–1.5 |
| مدل MLX محلی | دانلود، بارگذاری، unload، پیشنهاد مدل بر اساس رم |
| کلود (BYOK) | Base URL، Model، API Key (Keychain)، https فقط |
| زبان صحبت | English / فارسی |
| صدا فارسی | وضعیت صداهای نصب شده، راهنمای نصب، پیش‌نمایش |
| طول پاسخ | کوتاه / معمولی / جامع |
| حافظه (Memory) | واقعات ذخیره شده، پین کردن، ویرایش، حذف |
| مکالمات گذشته | Zusammenfassungen، حذف |
| روتین‌ها (Routines) | ایجاد، اجرا، حذف |
| دستیار پیش보았다 (Proactive) | Briefings صبح/شب، follow-ups، اعلان‌ها |
| همگام‌سازی با iCloud | key-value + CloudKit transcript |
| حضور استیو (Steve Presence) | Focus Mode، اندازه و تاریکی دسکتاپ (macOS) |
| Wake Word | فعال/غیرفعال، keep listening after replies،otor engine |
| Computer Use (macOS) | Screen Recording، Accessibility، journal، ۵ دقیقه session |
| پلاگین‌ها | فعال/غیرفعال کردن ابزارها |
| امنیت اقدام (Action Safety) | تایید پیش از اجرا |
| حریم خصوصی | توضیحات پردازش داده‌ها |

---

## ۶. استیو دسکتاپ (macOS Desktop Companion)

`App/AppDelegate_macOS.swift` + `Packages/SteveAvatar3D`

|ريقة صدا زدن|توضیح|
|-----------|--------|
| نوار وضعیت (Status Item) | "Call Steve" / "Hide Steve" / "Show Floating Panel" / "Ask Steve…" / "Send Clipboard to Steve" |
| دکمه قFLD ⌘⇧C | فراخوانی استیو |
| دکمه قFLD ⌘⇧S | پنل شناور (Floating HUD) |
| دکمه قFLD ⌘⇧L | شروع گوش‌داری |
| دکمه قFLD ⌘⇧V | ارسال کلیپ‌بورد به استیو |

|حالت|توضیح|
|-----|--------|
| Entering | انیمیشن ورود تصادفی (glide, drop, pop, warp) |
| Idle | استیو در یک نقطه ثابت، فقط تنفس و چکشان |
| Moving | حرکت به مرکز یا گوشه یا نزدیک پنل برنامه دیگر |
| Exiting | انیمیشن خروج از proximate لبه صفحه |
| Hidden | پنهان است |

**کلیک روی استیو:** انیمیشن خروج و پنهان شدن.

**بهترین روش:** پنل borderless و nonactivating است (برنامه دیگر را فعال نمی‌کند). اجازه-first-mouse دارد.

---

## ۷. افزونه‌ها (Extensions)

| افزونه | پلتفرم | توضیح |
|--------|--------|--------|
| SteveShare | iOS | Share Sheet: متن، لینک، تصویر → hàng đợی FIFO |
| SteveAppIntents | iOS/macOS | App Intents و Shortcuts (اجرا routine, یادآوری, یادآوری فکت, بریفینگ) |
| SteveWidgets | iOS/macOS | ویجت‌های کوچک/موتور/بزرگ: آخرین پاسخ، تایمر، آب‌وهوا |
| SteveLiveActivity | iOS | Live Activity با پیش‌نمایش پاسخ spoken |
| SteveQuickAskControl | macOS | Control Center "Ask Steve" |

---

## ۸. همگام‌سازی چند‌دستگاهی (Cross-Device Sync)

- iCloud key-value: واقعات حافظه، Zusammenfassungen، ترجیح‌های پاسخ، حالت keep-listening، 대화 فعال
- CloudKit (私假 database):记载 مکالمات کامل (SteveConversation) با CKAsset و tombstone
- Newest-wins merge، حذف‌ها به عنوان tombstone نگهداری می‌شوند
- نیاز به Build امضا شده و قابلیت iCloud

---

## ۹. مسیر‌های 처리 درخواست (Tool Routing)

`SteveTools` ابزارهای داخلی: آب‌وهوا، 트ánsit، запуск برنامه، تنظیمات سیستم، کنترل رسانه، پیام/ایمیل، تقویم/یادآور، notes/tasks، حافظه، ترجمه، تبدیل واحد، اطلاعات زنده، جستجوی وب،ビュー، دستیار پیش보았다، مربی زبان، بازی‌ها، HomeKit (iOS), Inbox (macOS), Computer Use (macOS).

`ToolSelector` تنها ابزارهای مرتبط با درخواست را به مدل ارسال می‌کند. ابزارهای ناشناس/پلاگین همیشه شامل هستند. دنباله‌های کوتاه از ابزارهای Folgeی قبلی استفاده می‌کنند.

---

## ۱۰. نکات امنیتی و حریم خصوصی ( Privacy & Safety)

- کلود به صورت خاموش است؛ نیاز به hybrid mode + cloud fallback + کلید در Keychain.
- URLهای URLיין باید https:// باشند؛ http:// فقط localhost/شبکه خصوصی/.local.
- credentaリー، query string، مسیر تکرار `/chat/completions` رد می‌شوند.
- ریدایرکت‌ها مسدود می‌شوند. تغییر base URL کلید ذخیره شده را حذف می‌کند.
- اقدامات مدل (تقویم، پیام، لینک باز کردن) نیاز به Allow صریح دارند.
- صدا فقط متن به کلود فرستاده می‌شود، نه صداize ميكروفون.
- PrivacyInfo.xcprivacy: gevolgگیری یا جمع‌آوری داده‌ای ثبت نشده است.

---

## ۱۱. چک‌لیست final برای ۱۰۰٪ پوشش جریان کار

- [ ] راه‌اندازی و آنبوردینگ اولین اجرا
- [ ] بازیابی مکالمه بعد از 재시작
- [ ] ورودی صوتی (میک، Wake word، بارج-این)
- [ ] ورودی متنی
- [ ] ورودی تصویر (Vision) و ۴ حالت Explain/Summarize/Translate/Ask
- [ ] تایید اقدام (Allow/Deny/تایم-out)
- [ ] follow-up listening بعد از پاسخ
- [ ] تاریخچه: جستجو، بازیابی، حذف
- [ ] پاک کردن چت فعلی بدون حذف تاریخچه
- [ ] کاستومایز: preset، ظاهر، accessoires، صدا، شخصیت
- [ ] تنظیمات: AI، MLX، کلود، زبان، حافظه، روتین، proactive، sync، Wake word، پلاگین، امنیت
- [ ] دسکتاپ macOS: فراخوانی، حرکت، انیمیشن ورود/خروج، پنل شناور، نوار وضعیت
- [ ] Share Sheet iOS: FIFO پردازش multif-item
- [ ] ویجت‌ها و Live Activity
- [ ] همگام‌سازی iCloud (네eds sign-in)
- [ ] اعلان‌های proactive و follow-up
