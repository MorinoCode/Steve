# Steve — UI & Responsive Review Checklist (بررسی UI و پاسخگوییِ پاسخگوفر마자)

اولویت دوم این مرحله **بررسی UI و responsive بودن** است. این चек-лиست بر اساس کد SwiftUI فعلی نوشته شده است.

---

## ۱. Layout & Responsiveness ( چیدمان و پاسخگویی)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 1.1 | Dark theme `#0E0E0E` background + purple accent | ✅ | `SteveTheme.swift` |
| 1.2 | Adaptive layout by size class (`horizontalSizeClass`, `verticalSizeClass`) | ✅ | `AdaptiveLayoutMetrics` in AssistantView |
| 1.3 | iPad / Mac split view & window resizing handled | ⚠️ بررسی کنید | `GeometryReader` + `AdaptiveLayoutMetrics` |
| 1.4 | Safe area insets respected (notch, home indicator) | ✅ | `proxy.safeAreaInsets` in `makeMetrics` |
| 1.5 | Scrollable content with `ScrollViewReader` | ✅ | `transcriptSection` scroll to bottom |
| 1.6 | Mac `NavigationSplitView` sidebar width 180–240 | ✅ | `RootView` macOS branch |
| 1.7 | iOS `TabView` with 3 tabs | ✅ | `RootView` iOS branch |
| 1.8 | Customize studio max width 760 with centering | ✅ | `CustomizationStudioView` |
| 1.9 | Settings `Form` with grouped style on macOS | ✅ | `SettingsView` |
| 1.10 | Floating HUD size from `AdaptiveLayoutMetrics.floatingHUDSize` | ✅ | `FloatingAvatarPanel` |

**نیاز به بررسی:** real-device layout در iPad (Split View), iPhoneSE ( small screen), Mac windows با اندازه‌های مختلف.

---

## ۲. Components (کامپوننت‌های UI)

| # | کامپوننت | توضیح | وضعیت |
|---|----------|--------|--------|
| 2.1 | `SteveCard` | کارت با آیکون، عنوان، محتوای سفارشی، سایه pixels | ✅ |
| 2.2 | `PixelGridBackground` | کanvas-grid روی وراء panle‌ها | ✅ |
| 2.3 | `PixelChip` | چپ کوچک با border | ✅ |
| 2.4 | `WaveformView` | waveform ری‑acter به صدا، TimelineView ۳۰ فریم/ثانیه | ✅ |
| 2.5 | `MessageBubble` | چت بابل کاربر/استیو، کپی از منوی contextual | ✅ |
| 2.6 | `SpotlightStage` |_stage Großen»animated با آواتار، وضعیت، waveform | ✅ |
| 2.7 | `CompanionStageView` |_stage ثابت»در پایین چت (focus mode می‌تواند پنهان شود) | ✅ |
| 2.8 | `MiniAvatarView` | آواتار کوچک برای onboarding/ویجت | ✅ |
| 2.9 | `ApprovalCard` | جزئیات ação + Allow/Deny + "Allow for 5 Minutes" | ✅ |
| 2.10 | `ConversationHistorySheet` | لیست، جستجو، بازیابی، حذف با swipe/context menu | ✅ |

---

## ۳. Interaction States (وضعیت‌های تعامل)

| # | حالت | نمایش | وضعیت |
|---|------|--------|--------|
| 3.1 | Idle | آواتار در حالت dormant/idle، status "Tap the mic or type" | ✅ |
| 3.2 | Listening | میک فعال،波形، status "Listening…" | ✅ |
| 3.3 | Thinking | status "Thinking…" / "Looking at the image…" | ✅ |
| 3.4 | Speaking | status "Speaking"، میزةو،唇 حرکات آواتار | ✅ |
| 3.5 | Error | errorBanner با آیکون علامة هشدار | ✅ |
| 3.6 | Wake word error | wakeWordErrorBanner با دکمه "Open Privacy Settings" | ✅ |
| 3.7 | Approval pending | ApprovalCard می‌آید روی چت | ✅ |
| 3.8 | Downloading model/voice | ProgressView + "Try Download Again" / "Use System Voice Meanwhile" | ✅ |

---

## ۴. Accessibility (دسترسی‌پذیری)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 4.1 | accessibilityLabel و accessibilityIdentifier بر روی دکمه‌ها | ✅ | بیشتر کامپوننت‌ها. اضافه شده به FloatingAssistantContent (status, input) |
| 4.2 | accessibilityElement(children: .combine) برای barkها | ✅ | wakeWordErrorBanner, approvalCard |
| 4.3 | Dark mode + Contrast colors (text on panel) | ✅ | SteveTheme.colors |
| 4.4 | Monospaced font for labels | ✅ | SteveTheme.title/heading/label |
| 4.5 | Dynamic Type (حجم فونت قابل تغيير) | ⚠️ طرح پیش‌فرض | `.font(.body)` و `.footnote` mostly fixed. SteveTheme توابع فونت سایز ثابت دارند برای حفظ ظاهر پیکسلی. |
| 4.6 | VoiceOver-friendly (هدایتِ حیاتی مخفی نشده) | ✅ | `accessibilityHidden(true)` فقط روی أشياء زیbasازی (waveform, avatar, dock) |

---

## ۵. Animations & Motion (انیمیشن و حرکت)

| # | مورد | وضعیت | بررسی کنید در |
|---|------|--------|--------------|
| 5.1 | Avatar state transitions (idle ↔ listening ↔ thinking ↔ speaking) | ✅ | `showAvatar` / `setState` |
| 5.2 | Spotlight stage enter/exit `.scale` + `.opacity` | ✅ | `AssistantView` |
| 5.3 | macOS desktop companion entrance (glide/drop/pop/warp) | ✅ | `DesktopCompanionMotion` |
| 5.4 | Click-to-hide exit animation | ✅ | `DesktopCompanionController.hide()` |
| 5.5 | No wandering (stays at summoned spot) | ✅ | Currently stationary idle |
| 5.6 | Reduced motion support | ✅ | `@Environment(\.accessibilityReduceMotion)` اضافه شده به: SteveAvatarView, CompanionStageView, AnchorTransitionView, AssistantView (transitions, animations, WaveformView, scrollToBottom), OnboardingView (step transitions), WaveformView |
| 5.7 | TimelineView 30fps for waveform | ✅ | `WaveformView` |

---

## ۶. Platform-Specific UI ( UI مخصوص پلتفرم)

### iOS / iPadOS
| # | مورد | وضعیت |
|---|------|--------|
| 6.1 | TabView navigation | ✅ |
| 6.2 | PhotosPicker for images | ✅ |
| 6.3 | Share Sheet extension | ✅ |
| 6.4 | Live Activity + widgets | ✅ |
| 6.5 | Foreground-only wake word | ✅ |
| 6.6 | iPad Split View layout | ⚠️ بررسی کنید |

### macOS
| # | مورد | وضعیت |
|---|------|--------|
| 6.7 | Status item menu bar | ✅ |
| 6.8 | Floating HUD panel (borderless, nonactivating) | ✅ |
| 6.9 | Desktop companion panel (transparent, above windows) | ✅ |
| 6.10 | Keyboard shortcuts (⌘⇧C, ⌘⇧S, ⌘⇧L, ⌘⇧V) | ✅ |
| 6.11 | File importer for images | ✅ |
| 6.12 | Clipboard send (⇧⌘V) | ✅ |

---

## ۷. نیازمند اصلاح (UI Action Items)

### انجام شده در فاز ۲
1. **Reduced Motion:** `@Environment(\.accessibilityReduceMotion)` اضافه شده به تمام انیمیشن‌های SwiftUI (SteveAvatarView, CompanionStageView, AnchorTransitionView, AssistantView, OnboardingView, WaveformView).
2. **Accessibility Labelها:** اضافه شده به FloatingAssistantContent (status text, input field).
3. **withAnimationهای AssistantView:** scrollToBottom و transitionهای spotlightStage با reduceMotion المحافظت شده است.

### باقی‌مانده (نیاز به تست روی دستگاه واقعی)
1. **تست روی دستگاه واقعی:** iPhone, iPad, Mac — برای بررسی responsive layout و رندر 3D.
2. **iPad Layout:** چک کنید چت در Split View و orientations مختلف به درستی نمایش داده می‌شود.
3. **سקרین‌شات‌های App Store:** برای iPhone 6.9/6.5، iPad 13، و Mac آماده کنید (در حال حاضر فقط سکرین‌شات iPhone در `Screenshots/` وجود دارد).
4. **ScenKit 3D animations:** انیمیشن‌های SceneKit در `SteveCharacterSceneView` به Reduced Motion پاسخ نمی‌دهند (نیاز به بررسی `UIAccessibility.isReduceMotionEnabled` در سطح SceneKit).
