# Support the project: voluntary purchase

Lidarka is free for everyone without limits: every mode, every export, unlimited models, with no required subscriptions, sign-in, or ads. You can support the project with a **voluntary** one-time in-app purchase, "Support the project" (non-consumable, around $4.99), and it is the only way. As a thank-you, supporters see the **SUPPORTER ♥** badge and receive **early access to experimental features**: in 1.0 this is on-device **AI cleanup** ([ai-cleanup](ai-cleanup.md)), followed by whatever comes next. We don't sell features; we thank supporters with them ([For supporters](#for-supporters)). Supporters see the **"For supporters"** section: the "AI cleanup" switch, the roadmap, and "Suggest a feature" (an email to the developer from the user's own mail app). Whether AI cleanup is included in a build is controlled by the `ReleaseScope.aiProcessing` release switch (enabled in 1.0); without it, app copy does not mention AI cleanup. There is no custom networking code and no receipt server: StoreKit verifies the purchase on device.

Owner decisions from 2026-12-05 and 2026-12-06. Ed25519-signed support codes and Patreon were removed on 2026-12-06 ([what was removed](#what-was-removed-on-2026-12-06)).

## Where things live

| What | File |
|---|---|
| Product ID (`<bundle id>.supporter`), StoreKit 2: loading, purchase, `Transaction.updates`, entitlements, restore; `entry` and `unlocks(_:)` gate | `App/Support/SupportStore.swift` |
| `PremiumFeature` (gate) and `SupportEntry` (what and where to show), pure logic | `Packages/LidarkaCore/Sources/ScanCore/Premium.swift` |
| `SUPPORTER ♥` badge (`SupporterBadge`, in the header — `SupporterHeaderBadge`) | `App/Support/SupporterBadge.swift` |
| Library "…" menu (`LibraryMoreMenu`) and header badge | `App/Library/LibraryScreen.swift` |
| First section of Settings | `App/Settings/SettingsScreen.swift` (`SupportRow(…, showsBadge: true)`) |
| "Support the project" screen, rows in Settings and About | `App/Support/SupportScreen.swift` |
| "For supporters" section (`SupportersSection`), experimental feature toggles (`ExperimentalFeature.shipping(in:)` / `inThisBuild`), "Suggest a feature" email (`FeatureRequestMailer`) | `App/Support/SupportersSection.swift` |
| AI cleanup: who sees the action (`AICleanupAvailability`), screen, copy (`AIText`, only with `ReleaseScope.aiProcessing`); line that reads differently with AI (`ScopedText.supportersSee`) | `Packages/LidarkaCore/Sources/ScanCore/AICleanup.swift`, `App/AI/`, `App/Shared/ScopedText.swift` ([ai-cleanup](ai-cleanup.md)) |
| "Roadmap" screen and its data source | `App/Support/RoadmapScreen.swift`, `App/Support/Roadmap.json` |
| Email (`FeatureRequestMail`), roadmap parsing (`Roadmap`), section visibility (`SupportEntry.showsSupportersSection`), pure logic | `Packages/LidarkaCore/Sources/ScanCore/Supporters.swift` |
| Prompt banner in Library, launch counter (`AppSession`) | `App/Support/SupportPromptBanner.swift` |
| Copy (`en` → `uk`, table `Support`) | `App/Support/SupportL10n.swift`, `App/Support/Support.xcstrings` |
| Prompt rule (pure logic) | `Packages/LidarkaCore/Sources/ScanCore/SupportPrompt.swift` |
| Local StoreKit configuration (⌘R in Xcode, tests) | `App/Lidarka.storekit`; scheme `run.storeKitConfiguration` in `project.yml` |
| `AppSettings` keys | `support.prompt.*`, `app.launches`. The legacy `support.redeemedCode` key (v0.6–v0.7 support codes) is deleted at launch by `SupportStore.init` |

The product ID is derived from the bundle ID at runtime: the official build uses `com.dutchakdev.lidarka.supporter`. A fork with its own `LK_BUNDLE_ID` (`config/app-ids.local.conf`) automatically gets `<your id>.supporter` with no code changes. A fork only needs to create that product in its own App Store Connect and replace `productID` in `App/Lidarka.storekit`.

## States

`isSupporter` equals having the purchase in entitlements and nothing else. `hasPurchase` is always read from `Transaction.currentEntitlements`, which excludes refunded and revoked transactions.

```mermaid
stateDiagram-v2
  [*] --> Loading: start() at launch
  Loading --> Unavailable: no network / product not configured
  Unavailable --> Loading: "Try again" or opening the screen
  Loading --> Available: Product.products(for:)
  Available --> Purchasing: "Support · price"
  Purchasing --> Available: userCancelled
  Purchasing --> Failed: error or unverified
  Failed --> Purchasing: "Try again"
  Purchasing --> Pending: Ask to Buy
  Pending --> Supporter: approved (Transaction.updates)
  Purchasing --> Supporter: success, verified → finish()
  Available --> Supporter: "Restore purchases" (AppStore.sync) or external transaction (Transaction.updates)
  Supporter --> Available: refund / revocation (revocationDate)
  Supporter: SUPPORTER ♥ badge, "For supporters" section
```

- **The `Transaction.updates` listener** starts in `LidarkaApp.init`. It receives Ask to Buy approvals, purchases made on other devices, refunds, and revocations.
- **App Store Offer Codes are an owner-only option, not a promoted flow.** If the owner ever gifts someone an offer code for `com.dutchakdev.lidarka.supporter` (App Store Connect › In-App Purchases › Offer Codes) and the recipient redeems it in the App Store app, it behaves like any other purchase: it arrives via `Transaction.updates` or `currentEntitlements` and grants supporter status without any in-app code UI.
- **`finish()`** is called immediately for every transaction: there is nothing to deliver asynchronously. Unverified transactions are also finished, but do not grant supporter status.
- **Price** always comes from `Product.displayPrice` and is never hardcoded. The sole exception is screenshot mode in internal builds, where StoreKit is not called and the price comes from the fixture ([screenshots](screenshots.md#routes--lkscreenshotroute)).
- **Unavailable product** (offline, or product not yet created in App Store Connect) displays a calm "Support isn't available right now" message. The prompt banner does not appear in that state.

## For supporters

Owner decision from 2026-12-06, final positioning:

- **Lidarka is free for everyone without limits:** every mode, every export, unlimited models. No required subscriptions, sign-in, registration, or ads.
- **Support is a voluntary one-time purchase.** As a thank-you, supporters receive **early access to experimental features**:
  - **On-device AI**: runs locally on the Neural Engine, offline, uploads nothing, with no account or cloud. In 1.0 this is **"AI cleanup"**: "Cut out object" or "Clean up space" ([ai-cleanup](ai-cleanup.md)), subject to passing the iPhone threshold (gate G2); depth refinement (S-AI-1) is deferred ([product plan](../02-product-plan.md#on-device-ai));
  - future experimental features as they arrive, such as the desktop companion on the roadmap.
- **We don't sell features; we thank supporters with them.**
- "Support the project" is easy to find: the Library "…" menu and the first section of Settings. Supporters see the **SUPPORTER ♥** badge in the Library header, and instead of the purchase screen they get [the "For supporters" section](#the-for-supporters-section): experimental features, "Suggest a feature", and the roadmap.

**Copy rules** (App Store 2.3 Accurate Metadata and 3.1.1):

- Copy shipped with a build (in-app, App Store listing, IAP description) mentions only benefits that are actually present in that build.
- A build without AI cleanup (`ReleaseScope.aiProcessing` off) describes the purchase as supporting the project plus early access to experimental features once they arrive, **without naming any specific feature**, while supporters receive the badge, roadmap, and "Suggest a feature": `"Supporters see the roadmap and can suggest a feature."`
- A build with AI cleanup (1.0) mentions it too: `"Supporters get early access to AI cleanup, see the roadmap and can suggest a feature."` `ScopedText` selects between the two (`AIText` only exists when the switch is enabled), and `AppTests/ReleaseScopeTextTests` verifies both states. The phrase "unlocks nothing" was removed from the app, IAP description, App Store listing, and website on 2026-12-06: it was no longer true.
- Showing the roadmap is allowed, but never framed as something the purchase buys.

### Where support appears

| Location | Not yet a supporter | Supporter |
|---|---|---|
| Library, "…" menu | ♡ "Support the project", followed by appearance | ♥ "You support Lidarka ♥", followed by appearance |
| Library, header | nothing | **SUPPORTER ♥** capsule under "Scans"; tapping opens "For supporters" |
| Settings, first section | ♡ "Support the project", subtitle "A one-time, voluntary contribution. Every core feature stays free.", › | ♥ **SUPPORTER ♥** "Thank you for your support", › |
| "Support the project" screen | pitch, line "Supporters get early access to AI cleanup, see the roadmap and can suggest a feature." (without AI cleanup in the build — "Supporters see the roadmap…"), priced button, "Restore purchases", small print | "For supporters" section |
| Viewer, "AI cleanup" button | explanation, "Early access for supporters", "About support" (opens "Support the project"); nothing runs | runs AI cleanup; button is hidden if the "AI cleanup" switch is turned off ([ai-cleanup](ai-cleanup.md#visibility-and-when-it-cannot-run)) |
| About, last card | "Support the project" with the same detail line | "You support Lidarka ♥" |
| Prompt banner in Library | per the [prompt rule](#prompt-rule), unchanged | never |

**Why the "…" menu instead of a new icon.** Design sheet 3 had only two toolbar buttons: the queue ring and the sun (theme). The app already has more: queue ring, "Import", theme, gear, plus the wrench in internal builds. A fifth standalone icon would crowd the toolbar. So the sun became "…": "Support the project" is its first item, followed by theme (a submenu showing the current setting). The toolbar keeps the same button count as before, and switching appearance costs one extra tap.

**Badge.** *Owner decision 2026-12-06: `"SUPPORTER ♥"`, not `"PREMIUM"`.* A capsule styled like `"Maximum · Mac"` on scan cards: `accent` fill, `fgOnAccent` text, so it stays monochrome in both light and dark modes. The label `"SUPPORTER ♥"` is identical in both languages (`SupportL10n.sameInEveryLanguage`). VoiceOver reads `"Lidarka supporter, thank you"`, with hint `"Opens For supporters"`. The badge sits in the navigation bar subtitle: `.subtitle` for inline titles and `.largeSubtitle` for large titles (iOS 26). Because the bar height is fixed, the badge scales with Dynamic Type up to `xxxLarge` and then presents the Large Content Viewer like other bar items. Non-supporters never see the badge.

`SupportEntry` (`.offer` / `.supporter`, `showsBadge`) decides what to show, exposed via `SupportStore.entry`. Tests: `ScanCoreTests/PremiumTests.swift`, `AppTests/SupportStoreTests.swift` (`thePurchaseIsThePremiumGate`), `ScreenshotSupportOfferTests`.

### The "For supporters" section

*Owner decision 2026-12-06.* Supporters reach this screen from the header badge, the "…" menu, or the first section of Settings: it replaces the old "Thank you" state. Non-supporters see the purchase screen with one honest line describing what supporters get, naming no unshipped features.

```mermaid
flowchart TD
  S["“For supporters”"] --> T["Thank-you note and SUPPORTER ♥ badge"]
  S --> E["Experimental features<br/>one switch per feature in this build"]
  S --> M["Suggest a feature"]
  S --> R["Roadmap: Now · Next · Later"]
  M --> C{"Mail account configured?"}
  C -->|yes| MC["System mail composer<br/>MFMailComposeViewController"]
  C -->|no| MT{"mailto: opened?"}
  MT -->|yes| MA["Mail app"]
  MT -->|no| AD["Address lidarka@aws.ci<br/>and “Copy the address”"]
```

**Experimental features.** Every feature shipping in the current build gets its own toggle (`ExperimentalFeature.inThisBuild`, key `experimental.<case>`; default before first touch is `PremiumFeature.isOnByDefault`). A feature is active only when the user is a supporter, the toggle is on, and the feature is included in the build (`SupportStore.isActive(_:)`). In 1.0 there is one feature, **"AI cleanup"**: enabled by default until the supporter turns it off, with a one-line summary of what it does. `ExperimentalFeature.shipping(in:)` returns it only when `ReleaseScope.aiProcessing` is on; without it, the section displays a single calm line `"Experimental features will appear here"` and names no upcoming features.

**Suggest a feature.** Composes an email to **lidarka@aws.ci** with subject `"Lidarka: feature request"` / `"Lidarka: запит на функцію"`. Body: a short prompt, space to reply, and below a divider — app version and build, commit, and device model (`FeatureRequestMail.Footer`), and nothing else. The user sees and can edit the entire email before sending. The app itself sends nothing: the email goes out from the user's own mail app. If no Mail account is configured, it opens `mailto:` with the same content. If that fails too, the section shows the address and a `"Copy the address"` button.

Privacy: this is a voluntary email sent by the user, which qualifies as "optional disclosure" under Apple's App Privacy rules (infrequent, not a core feature, user chooses every time), so "Data Not Collected" still holds. Emails to lidarka@aws.ci are used only to reply; the same address serves as the privacy contact (privacy policy on the website and in [app-store.md](../release/app-store.md#privacy-policy-page-text)).

**Roadmap** (supporters only). Grouped into "Now / Next / Later" with no dates. The opening line explains that this is a plan, not a promise, and not what support buys. Content mirrors the [product plan](../02-product-plan.md): Now — 1.0 (MVP) and "AI cleanup, early access" (or "On-device AI, experimental" in builds without it); Next — Rooms, Measure, Mac companion; Later — AI tools for models (cleanup, completion).

Single source of truth: `App/Support/Roadmap.json`, with both languages side by side:

```json
{
  "now":   [ { "title": { "en": "…", "uk": "…" }, "detail": { "en": "…", "uk": "…" } } ],
  "next":  [ … ],
  "later": [ … ]
}
```

How to update the roadmap:

1. Edit `App/Support/Roadmap.json`: items appear in display order, each with `title` and `detail` in English and Ukrainian.
2. No dates: any year (1900–2099) in the text is a read error (`Roadmap.ReadError.hasADate`). An empty group or missing translation is also an error.
   An item gated by a release switch carries `"with": "aiProcessing"` (shown only when enabled) or `"without": "aiProcessing"` (only when disabled). An unknown switch name is a read error (`unknownSwitch`).
3. Update expectations in `AppTests/SupportersTests.swift` (`theBundledRoadmapReadsInBothLanguages`): the test checks item titles so the roadmap does not silently drift from the product plan.
4. Run `run test`: `theBundleCarriesTheRepositorysRoadmap` verifies that the app bundle ships this exact file.

Language selection follows the app language (`Bundle.main.preferredLocalizations`), falling back to English for any other locale.

### Gating an experimental feature

```swift
// Packages/LidarkaCore/Sources/ScanCore/Premium.swift
public enum PremiumFeature: String, CaseIterable, Sendable {
    case aiRefinement   // "AI cleanup" (App/AI, docs/dev/ai-cleanup.md); case name is the toggle key
}

// Inside an experimental feature (any screen under RootView):
@Environment(SupportStore.self) private var support
// …
if support.unlocks(.aiRefinement) { /* run cleanup */ } else { /* explain and open "Support the project" */ }
```

The viewer reads the gate through `AICleanupAvailability` (ScanCore, tested on Linux): `.hidden` (not in this release or toggle is off), `.earlyAccess` (not a supporter), `.unavailable(reason)`, `.ready`. How a feature integrates with it:

1. **Adding a new case to `PremiumFeature` (the next early-access experimental feature) requires an owner decision.** `onlyTheOnDeviceAIIsGated` will fail as a reminder to update P1 in the [product plan](../02-product-plan.md).
2. Add the feature to `ExperimentalFeature.inThisBuild` (`App/Support/SupportersSection.swift`) with its title (strings in `SupportL10n` and `Support.xcstrings`): its switch then appears in "For supporters" and the `"Experimental features will appear here"` placeholder disappears automatically. Update `aiCleanupIsTheExperimentalFeature` in `AppTests/SupportersTests.swift` at the same time.
3. The screen checks `support.isActive(.aiRefinement)` (supporter, switch on, feature in build), and uses `support.unlocks(.aiRefinement)` to decide whether to show the early-access explanation. `SupportStore` is `@Observable`, so purchasing, restoring, or refunding unlocks or locks the feature immediately.
4. A gated feature stays visible: it explains what it does and links to "Support the project". Regular core features are never hidden or restricted.
5. Test with StoreKit Test: locked before purchase, unlocked after purchase, locked again after a refund (like `thePurchaseIsThePremiumGate`).

### When AI cleanup ships

AI cleanup is included in the 1.0 build (`ReleaseScope.aiProcessing`, gate G2 in the [1.0 release plan](../release/1.0-plan.md)). If it does not pass the threshold on iPhone, flipping the switch off automatically reverts the app to the non-AI copy ([rules](#for-supporters)). Checklist (✅ — done in the repository, ☐ — still needed):

1. ✅ **Gate and toggle.** Feature is in `ExperimentalFeature.inThisBuild`; the viewer checks the gate via `AICleanupAvailability` ([steps](#gating-an-experimental-feature)). The purchase remains the same non-consumable `com.dutchakdev.lidarka.supporter`; no new product is needed.
2. ✅ **Existing supporters get the feature automatically.** Their purchase is a non-consumable entitlement in `Transaction.currentEntitlements`, so after updating the app it unlocks AI cleanup with zero migration. On a new device or after reinstalling, "Restore purchases" or automatic `currentEntitlements` sync restores access.
3. ✅ **Name and core framing.** `"AI cleanup"` / `"AI-обробка"` (referred to as `"On-device AI"` / `"AI на пристрої"` in the product plan and in the no-AI roadmap). Runs locally on the Neural Engine, offline, uploads nothing, with no account or cloud. It is a thank-you for supporters (early access to an experimental feature), not a paid feature.
4. **Copy updated in the same release, en and uk** (ready-to-use copy below):
   - ✅ "Support the project" screen: `supportersSee` with AI cleanup reads `"Supporters get early access to AI cleanup, see the roadmap and can suggest a feature."` (`AIText`, `ScopedText.supportersSee`). `pitch`, `smallPrint`, and `aboutDetail` were left as-is because they are accurate with or without AI cleanup (the 1.0 copy below is an alternative at the owner's discretion);
   - ✅ roadmap: `"AI cleanup, early access"` with `"with": "aiProcessing"`, older item `"On-device AI, experimental"` with `"without"`;
   - ✅ onboarding, second card: `"Every core feature works without paying, and Lidarka collects nothing."` (`App/Onboarding/OnboardingView.swift`, `App/Localizable.xcstrings`) — honest with or without AI cleanup, since early-access AI is not a core feature. Likewise `"The App Store didn't answer. Every core feature works without it."` (`SupportL10n.unavailableMessage`);
   - ✅ README support line; ✅ P1 in the [product plan](../02-product-plan.md) and this document;
   - ☐ website en and uk: home page (support line), support FAQ; HTML validation ([website](website.md));
   - ☐ App Store ([app-store.md](../release/app-store.md)): both with-AI and without-AI texts are ready; pick the variant after G2, fill any `<…>` in App Review notes (the action is `"AI cleanup"` in the viewer's bottom bar), and use the matching review screenshot if needed;
   - ☐ `App/Lidarka.storekit`: purchase Description matching App Store Connect (`Tip + early access to on-device AI`).
5. ✅ **Privacy does not change:** AI cleanup uses on-device Vision with no downloaded weights and no network calls. As long as processing stays on device, data never leaves the iPhone, and both "Data Not Collected" and the privacy manifest remain unchanged. If model weights are ever downloaded over the network, that becomes the app's first network request outside StoreKit: at that point, update `"apart from StoreKit the app makes no network requests"` in App Review notes, update `"the app has no servers"` in the privacy policy, check required-reason APIs, and clarify `"nothing is uploaded"` so it explicitly refers to user data rather than model weights.
6. ✅ **The SUPPORTER ♥ badge** stays as is.

#### Copy for 1.0

Use only in a release that actually includes AI cleanup (`ReleaseScope.aiProcessing`). All character limits have been verified.

**App Store description: paragraph replacing "FREE, FOR REAL" / "СПРАВДІ БЕЗКОШТОВНО"**

```text
FREE, FOR REAL
Every mode, every export, unlimited models: free for everyone. No subscription required, no sign-in, no ads. If Lidarka helps you, you can support the project with an optional one-time purchase. As a thank-you, supporters get early access to experimental features, starting with On-device AI: it runs on your iPhone's Neural Engine, works offline and uploads nothing. We don't sell features; we thank supporters with them. The source code is public on GitHub.
```

```text
СПРАВДІ БЕЗКОШТОВНО
Усі режими, увесь експорт, необмежена кількість моделей — безкоштовно для всіх. Без обов'язкових підписок, реєстрації й реклами. Якщо Lidarka вам допомагає, можна підтримати проєкт добровільною разовою покупкою. На знак подяки підтримувачі першими отримують експериментальні функції, і перша з них — AI на пристрої: працює на Neural Engine вашого iPhone, без інтернету, нічого не завантажує. Ми не продаємо функції, а дякуємо ними. Код застосунку публічний, на GitHub.
```

**In-App Purchase (IAP): Display Name ≤ 30, Description ≤ 45** (and in `App/Lidarka.storekit`)

| Locale | Display Name | Description |
|---|---|---|
| en | `Support Lidarka` (15, unchanged) | `Tip + early access to on-device AI` (34) |
| uk | `Підтримати Lidarka` (18, unchanged) | `Підтримка й ранній доступ до AI на пристрої` (43) |

**IAP Review notes**

```text
Optional support. Every regular feature is free. As a thank-you, supporters get early access to experimental features; in this version that is On-device AI, which runs entirely on the device.
```

**App Review notes, purchase paragraph** (fill in any `<…>` with where AI is triggered in the app)

```text
Lidarka is a free 3D scanner: every mode and every export is free, with no limits. There is one
optional non-consumable in-app purchase, "Support Lidarka" (the library's "…" menu › Support the
project, the first section of Settings, or About). As a thank-you it gives early access to
experimental features; in this version that is On-device AI, which runs on the device's Neural
Engine, offline, and uploads nothing. To review it: buy "Support Lidarka" with the sandbox account,
open any model and tap "AI cleanup" in the viewer's bottom bar. Without the purchase it explains
the feature and links to Support the project. It runs on Quick LiDAR scans made in the app (it
needs their LiDAR depth and keyframes), so on the demo model it says so in one line; to see it run,
make a Quick LiDAR scan of an object on a table and tap AI cleanup in its viewer. After the purchase,
Support the project becomes "For supporters": a switch for each experimental feature, the roadmap and
"Suggest a feature" (an email the person sends from their own mail app). Restore Purchases is on the
support screen. No sign-in; apart from StoreKit the app makes no network requests.
```

**"Support the project" screen, `pitch`**

```text
Lidarka is free for everyone, and it stays that way: every mode, every export, unlimited models. If Lidarka is useful to you, a one-time contribution helps the project grow. As a thank-you, you get early access to experimental features, starting with On-device AI: it runs on your iPhone's Neural Engine, offline, and nothing is uploaded.
```

```text
Lidarka безкоштовна для всіх і такою залишиться: усі режими, увесь експорт, необмежена кількість моделей. Якщо застосунок вам корисний, разова підтримка допоможе проєкту рости. На знак подяки ви першими отримуєте експериментальні функції, і перша з них — AI на пристрої: працює на Neural Engine вашого iPhone, без інтернету, нічого не завантажується.
```

`smallPrint` for 1.0: en `A one-time purchase. Every regular feature stays free; supporters get early access to experimental features.` · uk `"Разова покупка. Усі звичайні функції лишаються безкоштовними, а підтримувачі першими отримують експериментальні."`

## What was removed on 2026-12-06

Owner decision: support is in-app purchase only. Support codes and Patreon were removed completely, with no replacement code mechanism. On the same day the badge became `"SUPPORTER ♥"` and supporters received their own section (the last three rows below).

| What existed (v0.6–v0.7) | Status now |
|---|---|
| Support codes: Crockford base32 + Ed25519 signature, `SupportCode`, `SupportCodeVerifier`, `CrockfordBase32`, `SupportLink` (ScanCore) and their tests | deleted |
| Public key table `SupportCodeKeys`, CryptoKit verification, `RedeemedSupportCode` | deleted |
| Saved code in UserDefaults, key `support.redeemedCode` | deleted at launch by `SupportStore.init` (`retiredRedeemedCodeKey`); test `theRetiredSupporterCodeIsDeletedAtLaunch` |
| Deep link `lidarka://support/redeem?code=…` and `lidarka` URL scheme (`CFBundleURLTypes` in `project.yml`) | deleted: nothing else used the scheme |
| "Have a support code?", code field, "Redeem", and code error messages (9 strings in `Support.xcstrings`) | deleted |
| Code-issuing CLI `scripts/support/support-code.cjs`, its test, and `test-vector.json` | deleted |
| Patreon: website FAQ, privacy policy, README, product plan, App Review notes (3.1.3(b) paragraph) | removed everywhere |
| `"PREMIUM"` badge and VoiceOver `"Lidarka Premium, …"` | `"SUPPORTER ♥"` badge, VoiceOver `"Lidarka supporter, thank you"` |
| "Thank you" state on the support screen saying "Nothing changes in the app…" | "For supporters" section; line now reads `"Your contribution goes into what comes next."` |
| "Unlocks nothing" across app copy (`aboutDetail`, `smallPrint`), IAP description, App Store listing, website, and README | replaced with `"Every core feature stays free."` and `"Supporters see the roadmap and can suggest a feature."` |

The private signing key (`~/.config/lidarka/support-signing-1.pem`) and the issued-code log existed only on the owner's machine; the repository never contained them. They now unlock nothing and are no longer needed. Any previously issued codes have no effect in newer builds: supporter status comes strictly from the in-app purchase.

## Prompt rule

A non-blocking banner `"Enjoying Lidarka? Support the project"` with a `"Learn more"` button (opens the support screen) and an × dismiss button appears once in Library, only when **all** of the following hold:

1. there are at least **3 ready models captured on this device**. Demo and imported scans do not count (`origin == nil`, status `ready`, model file present);
2. this is **not the first launch** of the app (`app.launches > 1`), i.e., not the onboarding and first-scan session;
3. **no capture is active and the processing queue is not running**;
4. the product is loaded and the user is **not yet a supporter** (`canOffer`);
5. the user has **never purchased** (`support.prompt.supported`; even after a refund, the banner never returns);
6. the banner has **never been dismissed**, **or** it was dismissed once, at least **60 days** have passed since then, and there are **more own ready models** than at the time of dismissal.

Tapping × and tapping "Learn more" both count as dismissals. After the second dismissal, the banner never appears again. Stored keys: `support.prompt.dismissals`, `support.prompt.lastDismissedAt`, `support.prompt.readyModelsAtDismissal`, `support.prompt.supported`. Tests: `ScanCoreTests/SupportPromptTests.swift`.

## Testing

| What | Where | Command |
|---|---|---|
| Prompt rule; `PremiumFeature` gate and `SupportEntry` | `ScanCoreTests/SupportPromptTests.swift`, `PremiumTests.swift` | `scripts/swift-linux.sh test` |
| StoreKit Test (`SKTestSession` with `App/Lidarka.storekit`): purchase, cancel, failure and retry, Ask to Buy (approve / decline), refund, restore, offline, missing product, external purchase on next launch, supporter gate, legacy code cleanup | `AppTests/SupportStoreTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| `en`/`uk` strings, verbatim owner copy, `SUPPORTER ♥` identical in both languages, no forbidden `"open source"` / `"Apache"`, no support codes, Patreon, or `lidarka://` scheme | `AppTests/SupportStringsTests.swift` | same as above |
| Screenshot mode: offer and supporter state without StoreKit | `AppTests/ScreenshotFixtureTests.swift` | same as above |
| Supporters section: purchase-gated visibility, toggles, email (subject, prompt, footer — and nothing else; `mailto:` carrying the same email), roadmap parsing and error handling (empty group, missing translation, date) | `ScanCoreTests/SupportersTests.swift` | `scripts/swift-linux.sh test` |
| Same inside the app: section appears and disappears with purchase, build exposes one experimental feature — AI cleanup (`aiCleanupIsTheExperimentalFeature`; none when `aiProcessing` is off), email includes current build and device, bundled roadmap parses in en/uk and matches the repository file; section copy | `AppTests/SupportersTests.swift`, `SupportStoreTests` (`thePurchaseIsThePremiumGate`), `SupportStringsTests` (`supportersCopy`) | `bash scripts/remote-xcode/remote-xcode.sh run test` |

**Locally in Xcode.** The `Lidarka` scheme launches the app with `App/Lidarka.storekit` (`run.storeKitConfiguration`), so purchases work without App Store Connect. Transactions appear under Debug › StoreKit › Manage Transactions, where you can refund, delete, or approve/decline Ask to Buy.

**TestFlight (sandbox).** Purchases in TestFlight go through the App Store sandbox and charge no money. Things that can only be verified there:

- the product loads from App Store Connect (ID, price in local currency, localized name and description);
- real payment sheet, Apple Account sign-in, Face ID;
- `AppStore.sync()` against a real account;
- a purchase made on one device appears on another via `Transaction.updates`;
- refund in sandbox: `revocationDate` arrives through `Transaction.updates` and supporter status disappears. Check Apple's current documentation ("Testing refund requests") for how to trigger a sandbox refund; locally, Xcode › Manage Transactions or `SKTestSession.refundTransaction` tests the same path;
- Ask to Buy with a real Family Sharing group;
- `SUPPORTER ♥` badge and "For supporters" section after a real sandbox purchase and after "Restore purchases" on a second device;
- "Suggest a feature" on a real device: opens a pre-filled system mail sheet when a mail account is configured, or falls back to `mailto:` / the address with "Copy the address" when not (Simulator cannot send email).

## What must be configured in App Store Connect

1. **Paid Applications Agreement** signed and **banking and tax details** completed (Business). Without this, the product does not load even in sandbox.
2. **In-App Purchase → Non-Consumable** with Product ID `com.dutchakdev.lidarka.supporter` and a Reference Name such as `"Supporter (lifetime)"`.
3. **Price:** $4.99 (other countries priced automatically).
4. **Localizations** (Display Name ≤ 30, Description ≤ 45 characters): en — `"Support Lidarka"` / `"Support, roadmap and feature suggestions"`; uk — `"Підтримати Lidarka"` / `"Підтримка, родмап і пропозиції функцій"`. The same strings go in `Lidarka.storekit`; source table in [app-store.md](../release/app-store.md#in-app-purchase-support-the-project).
5. **Family Sharing** — disabled (matching `Lidarka.storekit`). Not mandatory, but simpler to explain.
6. **Review screenshot:** the "Support the project" screen showing the button and price, `iphone69-<locale>-light-support.png` from the `screens` task; **Review notes** from the table in `app-store.md`.
7. **The first IAP is submitted alongside an app version:** on the version page under "In-App Purchases and Subscriptions", attach the product so it goes into review with the build.
8. **App Privacy** stays "Data Not Collected": Apple processes the purchase, and the app transmits nothing off device. The "Suggest a feature" email is sent manually by the user from their own mail app whenever they choose: "optional disclosure" under Apple's rules ([details](#the-for-supporters-section)).

## App Review compliance

Reviewed on 2026-12-05 at https://developer.apple.com/app-store/review/guidelines/ (sections 2.3, 3.1.1, 3.1.1(a), 3.1.3, 3.2.2).

- **3.1.1:** "Apps may use in-app purchase currencies to enable customers to 'tip' the developer or digital content providers in the app." The purchase is fundamentally a tip with a thank-you: the `SUPPORTER ♥` badge and the "For supporters" section (roadmap, email to the developer), plus early access to AI cleanup in 1.0. Every core feature of the app works without it, and both the section and AI cleanup unlock exclusively through IAP, satisfying "If you want to unlock features or functionality within your app, … you must use in-app purchase" ([checklist](#when-ai-cleanup-ships)).
- **2.3 Accurate Metadata:** never describe features that are not in the app. AI cleanup copy therefore appears only in builds that include it (`ReleaseScope.aiProcessing`, `ReleaseScopeTextTests`).
- **3.1.1, restore:** "…you should make sure you have a restore mechanism for any restorable in-app purchases." The "Restore purchases" button (`AppStore.sync()` called only on tap) sits on the same screen.
- **3.1.3 (intro) and 3.1.1(a) (anti-steering):** the app contains zero mentions of or links to alternative payment methods in any country. None exist: support is IAP-only.
- **3.2.2(x):** never force users to take App Store actions "in order to access functionality". The prompt banner is dismissible, appears at most twice, and blocks nothing; the "…" menu and the first Settings section are standard non-blocking entries.

## Export compliance and privacy

- **`ITSAppUsesNonExemptEncryption = false` remains accurate.** After removing support codes, the app uses no cryptography of its own: CryptoKit is no longer imported, and StoreKit (the OS) verifies transactions. Per Apple's documentation ([Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations), reviewed 2026-12-05), `NO` applies when an app "only uses forms of encryption that are exempt from export compliance documentation requirements".
- **Privacy manifest** (`App/PrivacyInfo.xcprivacy`): StoreKit is not a required-reason API, and UserDefaults (`CA92.1`) is already declared; the comment referencing the saved code has been removed. No new data leaves the device, so "Data Not Collected" remains accurate. "Suggest a feature" contains no networking code: the system mail client (MessageUI or `mailto:`) composes and sends the email, and the user reviews its contents before sending.
