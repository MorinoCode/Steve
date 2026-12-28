# Steve — Execution Plan (برنامه اجرایی)

این سند کارها را به taskهای کوچکتر تبدیل می‌کند.هدف: بازبینی کد، رفع اشکالات، بهبود UI/UX و-responsive بودن، و cobertura ۱۰۰٪ user flow. بخش‌هایی که نیاز به خرید دامنه یا ارائه‌دهنده ایمیل دارند، Sabr می‌کنیم (touch نمی‌شوند).

---

## چگونه این سند را اجرا کنیم

هر فاز شامل taskهای کوچک است. قبل از هر edit، فایل را vollständig بخوانید. پس از هر تغییر، تایپ‌چک و تست را اجرا کنید (verification loop).

```bash
# Package tests
for p in SteveCore SteveAI SteveTools SteveVoice SteveAvatar3D; do
  (cd "Packages/$p" && swift test)
done

# macOS build
xcodegen generate
xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build

# iOS Simulator build
xcodebuild -project Steve.xcodeproj -scheme Steve -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

---

## فاز ۱ — بازبینی کد و بهترین روش‌ها (Code Review)

### فاز ۱أ — امنیتی و جلوگیری از شکست (Security / Fail-closed)

| Task | توضیح | فایل |状態 |
|------|-------|------|-----|
| ۱.۱ | Scan دوباره برای `try!`, `as!`, `fatalError(`, `preconditionFailure(` در production sources | کلSources |pending |
| ۱.۲ | بررسی `pluginStates: [String: Bool]` برای race condition در `@MainActor` | `App/Services/AppServices.swift` |pending |
| ۱.۳ | تایید أبريل cloud endpoint rules (HTTPS, no credentials, no redirect) | `Packages/SteveAI/Sources/SteveAI/` |pending |
| ۱.۴ | تایید ActionApprovalCenter fail-closed (deny default, 30s timeout) | `App/Services/ActionApprovalCenter.swift` |pending |

### فاز ۱ب — مدیریت خطا (Error Handling)

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۱.۵ | پیدا کردن `try?` یا `guard let ... else { return }` بدون پیام کاربرمحور و اضافه کردن message | کلSources |pending |
| ۱.۶ | بررسی `catch {}` خالی در کدها | کلSources |pending |
| ۱.۷ | تایید stream task cancellation (`Task.isCancelled`) در AssistantViewModel | `Features/AssistantOverlay/AssistantViewModel.swift` |done (review) |

### فاز ۱ج — هم‌زمانی (Concurrency)

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۱.۸ | تایید `@MainActor` روی کلاس‌هایی که به UI می‌نویسند | AppServices, AssistantViewModel |done (review) |
| ۱.۹ | بررسی تولید writerهای async بدون MainActor | کلSources |pending |

### 승 ۱د — پایداری و تست (Testing)

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۱.۱۰ | اجرای تمام تست‌های پکیج و تایید pass | `Packages/*/Tests` |done (CI passed) |
| ۱.۱۱ | اجرا builds macOS + iOS Simulator بدون warning | `project.yml`, XcodeGen |done (CI passed) |

---

## فاز ۲ — بهبود UI و پاسخگویی (UI Review)

### فاز ۲أ — Layout & Responsive

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۲.۱ | بررسی Dynamic Type (حجم فونت scalable) در پیام‌ها و تنظیمات | `Features/` |pending |
| ۲.۲ | بررسی Reduced Motion (`accessibilityReduceMotion`) برای انیمیشن‌ها | `Features/` |pending |
| ۲.۳ | بررسی Layout در iPad Split View و orientiounهای مختلف | `RootView`, `AssistantView` |pending |
| ۲.۴ | تایید safe areaInsets در notch و home indicator | `AssistantView.makeMetrics` |done (review) |

### فاز ۲ب — Accessibility

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۲.۵ | اضافه کردن accessibilityLabel به دکمه‌های بدون label | `Features/` |pending |
| ۲.۶ | تایید VoiceOver-friendly بودن bakها (讼.info مخفی نباشدImportant) | `Features/AssistantOverlay/AssistantView.swift` |pending |

### فاز ۲ج — Animations

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۲.۷ | بررسی Reduced Motion برای انیمیشن‌های desktop companion | `Packages/SteveAvatar3D` |pending |
| ۲.۸ | تایید TimelineView 30fps waveform برای batre drain | `Features/AssistantOverlay/AssistantView.swift` |done (review) |

### 승 ۲د — Platform-specific

| Task | توضیح | فایل |وضعیت |
|------|-------|------|-----|
| ۲.۹ | بررسی macOS floating HUD در اندازه‌های پنل مختلف | `App/AppDelegate_macOS.swift` |pending |
| ۲.۱۰ | بررسی iOS Share Sheet در simulate & real device | `Extensions/SteveShare` |pending |

---

## فاز ۳ — تکمیل User Flow (100% coverage)

بر اساس `docs/user-flow.md`، هر مرحله را چک کنیم و اگر gap پیدا شد، اضافه کنیم.

| Task | توضیح | وضعیت |
|------|-------|-----|
| ۳.۱ | 비교 user-flow.md با کد فعلی — پیدا کردن gapها |pending |
| ۳.۲ | اگر gap پیدا شد، اضافه کردن کد یا وثیقه |pending |
| ۳.۳ | تایید همه ۱۱ مورد چک‌لیست final در user-flow.md |pending |

---

## فاز ۴ — Verify & Stop (تایید نهایی)

| Task | دستور | وضعیت |
|------|-------|-----|
| ۴.۱ | `swift test` در همه ۵ پکیج |pending |
| ۴.۲ | `xcodegen generate` + build macOS و iOS Simulator |pending |
| ۴.۳ | scansecurity دوباره (`rg 'try!'`, `'as!'`, `'fatalError('`) |pending |
| ۴.۴ | تایید لا وجود TODO با `[Production Asset]` در production |pending |

---

## أولویت‌بندی (Priority Order)

1. **فاز ۱** (کد و بهترین روش‌ها) — اجرا می‌شود اول.
2. **فاز ۲** (UI و responsive) —after فاز ۱.
3. **فاز ۳** (پوشش user flow) — after فاز ۲.
4. **فاز ۴** (verify & stop) — در پایان هر فاز و در پایان کل کار.

---

## ما Sabr می‌کنیم (Not in scope)

- خرید دامنه (domain purchase)
- تنظیم ارائه‌دهنده ایمیل (email provider)
- انتشار در App Store Connect (needs Apple Developer team)
- تست real-device برای Wake Word / 3D avatar (needs hardware)
