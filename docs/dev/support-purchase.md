# Support the project: voluntary support tiers

Lidarka is free for everyone without limits: every mode, every export, unlimited models, with no required subscriptions, sign-in, or ads. You can support the project with a **voluntary** one-time in-app purchase in one of **four support tiers** (non-consumables, [tiers](#support-tiers)): **Patron** $0.99, **Supporter** $4.99, **Hero** $9.99, **Magnate** $99, and that is the only way. **Every tier gives exactly the same thanks**; the only difference is the badge, which names the highest tier the person owns (`PATRON ♥`, `SUPPORTER ♥`, `HERO ♥`, `MAGNATE ♥`). As a thank-you, supporters see the badge and receive **early access to experimental features**: in 1.0 this is on-device **AI cleanup** ([ai-cleanup](ai-cleanup.md)), followed by whatever comes next. We don't sell features; we thank supporters with them ([For supporters](#for-supporters)). Supporters see the **"For supporters"** section: the "AI cleanup" switch, the roadmap, and "Suggest a feature" (an email to the developer from the user's own mail app). Whether AI cleanup is included in a build is controlled by the `ReleaseScope.aiProcessing` release switch (enabled in 1.0); without it, app copy does not mention AI cleanup. There is no custom networking code and no receipt server: StoreKit verifies the purchase on device.

Owner decisions from 2026-12-05, 2026-12-06 and 2026-12-11 (four tiers in place of the single purchase, in 1.0). Ed25519-signed support codes and Patreon were removed on 2026-12-06 ([what was removed](#what-was-removed-on-2026-12-06)).

## Support tiers

*Owner decision 2026-12-11.* Four non-consumables instead of one purchase. The principle stays: we don't sell features, we thank supporters with them, so every tier is the same gate (`PremiumFeature.isUnlocked(isSupporter:)`) and gets the same thanks: supporter status, the "For supporters" section with the roadmap and "Suggest a feature", and early access to experimental features (AI cleanup in 1.0).

| Tier (`SupportTier`) | Product ID | USA price | en | uk | Badge |
|---|---|---|---|---|---|
| `patron` | `<bundle id>.patron` | $0.99 | Patron | Патрон | `PATRON ♥` |
| `supporter` | `<bundle id>.supporter` (the product already in App Store Connect) | $4.99 | Supporter | Підтримувач | `SUPPORTER ♥` |
| `hero` | `<bundle id>.hero` | $9.99 | Hero | Герой | `HERO ♥` |
| `magnate` | `<bundle id>.magnate` | $99.00 | Magnate | Магнат | `MAGNATE ♥` |

- **Owning several is allowed.** A person moves up by buying a higher tier; the lower one stays theirs. The badge shows the highest owned (`SupportTier.highest(of:)`, `SupportEntry.supporter(tier)`).
- **A tier already owned is not offered again**: its row reads "Yours" / "Ваш" instead of a price.
- **Restore Purchases restores every tier**; **a refund or revocation takes back only that tier** (the others stay in `Transaction.currentEntitlements`).
- **Family Sharing stays off** for every tier.
- The badge text is the same in every language and lives in code (`SupportTier.badge`), not in the string catalog; VoiceOver reads it per tier ("Lidarka hero, thank you" / "Герой Lidarka, дякуємо").
- Prices always come from StoreKit (`Product.displayPrice`); a tier App Store Connect doesn't have yet is simply left out of the offer.

```mermaid
flowchart LR
  P["Patron $0.99"] --> S["Supporter status<br/>(the same for every tier)"]
  U["Supporter $4.99"] --> S
  H["Hero $9.99"] --> S
  M["Magnate $99"] --> S
  S --> B["Badge: the highest tier owned"]
  S --> F["For supporters: roadmap, Suggest a feature,<br/>experimental features (AI cleanup)"]
```

## Where things live

| What | File |
|---|---|
| Product IDs (`SupportProduct`, `<bundle id>.<tier>`), StoreKit 2: loading the four tiers, purchase of one, `Transaction.updates`, entitlements (`ownedTiers`), restore; `entry` and `unlocks(_:)` gate | `App/Support/SupportStore.swift` |
| `SupportTier` (the four tiers, order, product IDs, badge text), `PremiumFeature` (gate) and `SupportEntry` (what and where to show, the badge's tier), pure logic | `Packages/LidarkaCore/Sources/ScanCore/Premium.swift` |
| The tier rows (`SupportTiers`, `SupportTierRow`), status banners (`SupportStatus`), "Restore purchases" (`RestorePurchasesButton`) — shared by the support screen and "For supporters" | `App/Support/SupportTiers.swift` |
| Tier badge (`SupporterBadge(tier:)`, in the header — `SupporterHeaderBadge`) | `App/Support/SupporterBadge.swift` |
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

The product IDs are derived from the bundle ID at runtime: the official build uses `com.dutchakdev.lidarka.patron`, `.supporter`, `.hero` and `.magnate`. A fork with its own `LK_BUNDLE_ID` (`config/app-ids.local.conf`) automatically gets `<your id>.<tier>` with no code changes. A fork only needs to create those products in its own App Store Connect and replace the `productID`s in `App/Lidarka.storekit` (and in `config/app-store/listing.json` if it uses the listing task).

## States

`isSupporter` equals owning any tier in the entitlements and nothing else. `ownedTiers` is always read from `Transaction.currentEntitlements`, which excludes refunded and revoked transactions; `highestTier` names the badge. `offer` is `.available([TierOffer])` with the tiers that loaded (cheapest first), `.unavailable` when none did.

```mermaid
stateDiagram-v2
  [*] --> Loading: start() at launch
  Loading --> Unavailable: no network / product not configured
  Unavailable --> Loading: "Try again" or opening the screen
  Loading --> Available: Product.products(for: four ids)
  Available --> Purchasing: a tier's price button
  Purchasing --> Available: userCancelled
  Purchasing --> Failed: error or unverified
  Failed --> Purchasing: "Try again"
  Purchasing --> Pending: Ask to Buy
  Pending --> Supporter: approved (Transaction.updates)
  Purchasing --> Supporter: success, verified → finish()
  Available --> Supporter: "Restore purchases" (AppStore.sync) or external transaction (Transaction.updates)
  Supporter --> Purchasing: a higher tier's price button
  Supporter --> Available: refund / revocation of the last tier owned
  Supporter: badge of the highest tier, "For supporters" section
```

- **The `Transaction.updates` listener** starts in `LidarkaApp.init`. It receives Ask to Buy approvals, purchases made on other devices, refunds, and revocations.
- **App Store Offer Codes are an owner-only option, not a promoted flow.** If the owner ever gifts someone an offer code for a tier (e.g. `com.dutchakdev.lidarka.supporter`) (App Store Connect › In-App Purchases › Offer Codes) and the recipient redeems it in the App Store app, it behaves like any other purchase: it arrives via `Transaction.updates` or `currentEntitlements` and grants supporter status without any in-app code UI.
- **`finish()`** is called immediately for every transaction: there is nothing to deliver asynchronously. Unverified transactions are also finished, but do not grant supporter status.
- **"Restore purchases"** calls `AppStore.sync()` (only on tap), finishes whatever it brought that is still unfinished, then reads the entitlements: every tier the Apple Account bought comes back.
- **Prices** always come from `Product.displayPrice` and are never hardcoded. The sole exception is screenshot mode in internal builds, where StoreKit is not called and the price comes from the fixture ([screenshots](screenshots.md#routes--lkscreenshotroute)).
- **Unavailable products** (offline, or no tier created in App Store Connect yet) display a calm "Support isn't available right now" message. The prompt banner does not appear in that state. A single missing tier is left out; the others are offered.

## For supporters

Owner decision from 2026-12-06, final positioning:

- **Lidarka is free for everyone without limits:** every mode, every export, unlimited models. No required subscriptions, sign-in, registration, or ads.
- **Support is a voluntary one-time purchase in one of four tiers** with the same thanks ([tiers](#support-tiers)). As a thank-you, supporters receive **early access to experimental features**:
  - **On-device AI**: runs locally on the Neural Engine, offline, uploads nothing, with no account or cloud. In 1.0 this is **"AI cleanup"**: "Cut out object" or "Clean up space" ([ai-cleanup](ai-cleanup.md)), subject to passing the iPhone threshold (gate G2); depth refinement (S-AI-1) is deferred ([product plan](../02-product-plan.md#on-device-ai));
  - future experimental features as they arrive, such as the desktop companion on the roadmap.
- **We don't sell features; we thank supporters with them.**
- "Support the project" is easy to find: the Library "…" menu and the first section of Settings. Supporters see the badge of their highest tier in the Library header, and instead of the purchase screen they get [the "For supporters" section](#the-for-supporters-section): experimental features, "Suggest a feature", the roadmap, and the tiers again (owned ones marked) to move up.

**Copy rules** (App Store 2.3 Accurate Metadata and 3.1.1):

- Copy shipped with a build (in-app, App Store listing, IAP description) mentions only benefits that are actually present in that build.
- A build without AI cleanup (`ReleaseScope.aiProcessing` off) describes the purchase as supporting the project plus early access to experimental features once they arrive, **without naming any specific feature**, while supporters receive the badge, roadmap, and "Suggest a feature": `"Supporters see the roadmap and can suggest a feature."`
- A build with AI cleanup (1.0) mentions it too: `"Supporters get early access to AI cleanup, see the roadmap and can suggest a feature."` `ScopedText` selects between the two (`AIText` only exists when the switch is enabled), and `AppTests/ReleaseScopeTextTests` verifies both states. The phrase "unlocks nothing" was removed from the app, IAP description, App Store listing, and website on 2026-12-06: it was no longer true.
- Showing the roadmap is allowed, but never framed as something the purchase buys.

### Where support appears

| Location | Not yet a supporter | Supporter |
|---|---|---|
| Library, "…" menu | ♡ "Support the project", followed by appearance | ♥ "You support Lidarka ♥", followed by appearance |
| Library, header | nothing | badge of the highest tier (**HERO ♥**) under "Scans"; tapping opens "For supporters" |
| Settings, first section | ♡ "Support the project", subtitle "A one-time, voluntary contribution. Every core feature stays free.", › | ♥ **HERO ♥** "Thank you for your support", › |
| "Support the project" screen | pitch, line "Supporters get early access to AI cleanup, see the roadmap and can suggest a feature." (without AI cleanup in the build — "Supporters see the roadmap…"), "Support tiers": four rows (name, badge, price button), "Every tier gets the same thanks. Your badge shows the highest tier you have.", "Restore purchases", small print | "For supporters" section |
| Viewer, "AI cleanup" button | explanation, "Early access for supporters", "About support" (opens "Support the project"); nothing runs | runs AI cleanup; button is hidden if the "AI cleanup" switch is turned off ([ai-cleanup](ai-cleanup.md#visibility-and-when-it-cannot-run)) |
| About, last card | "Support the project" with the same detail line | "You support Lidarka ♥" |
| Prompt banner in Library | per the [prompt rule](#prompt-rule), unchanged | never |

**Why the "…" menu instead of a new icon.** Design sheet 3 had only two toolbar buttons: the queue ring and the sun (theme). The app already has more: queue ring, "Import", theme, gear, plus the wrench in internal builds. A fifth standalone icon would crowd the toolbar. So the sun became "…": "Support the project" is its first item, followed by theme (a submenu showing the current setting). The toolbar keeps the same button count as before, and switching appearance costs one extra tap.

**Badge.** *Owner decisions 2026-12-06: `"SUPPORTER ♥"`, not `"PREMIUM"`; 2026-12-11: the name of the highest tier owned.* A capsule styled like `"Maximum · Mac"` on scan cards: `accent` fill, `fgOnAccent` text, so it stays monochrome in both light and dark modes. The label (`SupportTier.badge`: `"PATRON ♥"`, `"SUPPORTER ♥"`, `"HERO ♥"`, `"MAGNATE ♥"`) is identical in both languages and is not in the string catalog. VoiceOver reads the tier, e.g. `"Lidarka hero, thank you"` / `"Герой Lidarka, дякуємо"`, with hint `"Opens For supporters"`; UI tests find the header badge by its identifier `support.badge`. The badge sits in the navigation bar subtitle: `.subtitle` for inline titles and `.largeSubtitle` for large titles (iOS 26). Because the bar height is fixed, the badge scales with Dynamic Type up to `xxxLarge` and then presents the Large Content Viewer like other bar items. Non-supporters never see the badge.

`SupportEntry` (`.offer` / `.supporter(SupportTier)`, `tier`, `showsBadge`) decides what to show, exposed via `SupportStore.entry`. Tests: `ScanCoreTests/PremiumTests.swift`, `AppTests/SupportStoreTests.swift` (`thePurchaseIsThePremiumGate`, `eachTierMakesASupporterAndAHigherOneNamesTheBadge`), `ScreenshotSupportOfferTests`.

**The support screen's tiers.** One shared explanation (the card: pitch and what supporters get), then "Support tiers": an elevated card with one row per tier — the tier's name (`Typography.headline`) with its badge beneath, and the price from StoreKit as a compact secondary button (identifier `support.buy.<tier>`); an owned tier shows ✓ "Yours" instead. At the accessibility text sizes the row stacks. VoiceOver reads a row as one button, `"Hero, $9.99"`, or an owned one as `"Hero, Yours"`. Below: "Every tier gets the same thanks. Your badge shows the highest tier you have.", the status banners (Ask to Buy waiting, a failed purchase with "Try again" for that tier, restore results), "Restore purchases", the small print. While a purchase, a restore or an Ask to Buy approval is pending, the price buttons are disabled.

### The "For supporters" section

*Owner decision 2026-12-06.* Supporters reach this screen from the header badge, the "…" menu, or the first section of Settings: it replaces the old "Thank you" state. Non-supporters see the purchase screen with one honest line describing what supporters get, naming no unshipped features.

```mermaid
flowchart TD
  S["“For supporters”"] --> T["Thank-you note and the highest tier's badge"]
  S --> E["Experimental features<br/>one switch per feature in this build"]
  S --> M["Suggest a feature"]
  S --> R["Roadmap: Now · Next · Later"]
  S --> V["Support tiers: owned ✓, the others to buy<br/>Restore purchases"]
  M --> C{"Mail account configured?"}
  C -->|yes| MC["System mail composer<br/>MFMailComposeViewController"]
  C -->|no| MT{"mailto: opened?"}
  MT -->|yes| MA["Mail app"]
  MT -->|no| AD["Address lidarka@aws.ci<br/>and “Copy the address”"]
```

**Support tiers.** The same rows as on the support screen, as list rows: owned tiers marked "Yours", the others with their price, so a supporter can move up (the badge changes, the thanks stay the same); then "Restore purchases" and the line that every tier gets the same thanks.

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

1. ✅ **Gate and toggle.** Feature is in `ExperimentalFeature.inThisBuild`; the viewer checks the gate via `AICleanupAvailability` ([steps](#gating-an-experimental-feature)). Every tier opens it; `com.dutchakdev.lidarka.supporter` stays one of them.
2. ✅ **Existing supporters get the feature automatically.** Their purchase (any tier) is a non-consumable entitlement in `Transaction.currentEntitlements`, so after updating the app it unlocks AI cleanup with zero migration. On a new device or after reinstalling, "Restore purchases" or automatic `currentEntitlements` sync restores access.
3. ✅ **Name and core framing.** `"AI cleanup"` / `"AI-обробка"` (referred to as `"On-device AI"` / `"AI на пристрої"` in the product plan and in the no-AI roadmap). Runs locally on the Neural Engine, offline, uploads nothing, with no account or cloud. It is a thank-you for supporters (early access to an experimental feature), not a paid feature.
4. **Copy updated in the same release, en and uk** (ready-to-use copy below):
   - ✅ "Support the project" screen: `supportersSee` with AI cleanup reads `"Supporters get early access to AI cleanup, see the roadmap and can suggest a feature."` (`AIText`, `ScopedText.supportersSee`). `pitch`, `smallPrint`, and `aboutDetail` were left as-is because they are accurate with or without AI cleanup (the 1.0 copy below is an alternative at the owner's discretion);
   - ✅ roadmap: `"AI cleanup, early access"` with `"with": "aiProcessing"`, older item `"On-device AI, experimental"` with `"without"`;
   - ✅ onboarding, second card: `"Every core feature works without paying, and Lidarka collects nothing."` (`App/Onboarding/OnboardingView.swift`, `App/Localizable.xcstrings`) — honest with or without AI cleanup, since early-access AI is not a core feature. Likewise `"The App Store didn't answer. Every core feature works without it."` (`SupportL10n.unavailableMessage`);
   - ✅ README support line; ✅ P1 in the [product plan](../02-product-plan.md) and this document;
   - ☐ website en and uk: home page (support line), support FAQ; HTML validation ([website](website.md));
   - ☐ App Store ([app-store.md](../release/app-store.md)): both with-AI and without-AI texts are ready; pick the variant after G2, fill any `<…>` in App Review notes (the action is `"AI cleanup"` in the viewer's bottom bar), and use the matching review screenshot if needed;
   - ✅ `App/Lidarka.storekit`: the four tiers' Description matching App Store Connect (`Tip + early access to on-device AI`).
5. ✅ **Privacy does not change:** AI cleanup uses on-device Vision with no downloaded weights and no network calls. As long as processing stays on device, data never leaves the iPhone, and both "Data Not Collected" and the privacy manifest remain unchanged. If model weights are ever downloaded over the network, that becomes the app's first network request outside StoreKit: at that point, update `"apart from StoreKit the app makes no network requests"` in App Review notes, update `"the app has no servers"` in the privacy policy, check required-reason APIs, and clarify `"nothing is uploaded"` so it explicitly refers to user data rather than model weights.
6. ✅ **The badge** stays as is, with the name of the highest tier owned (2026-12-11).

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

**In-App Purchases (IAP): Display Name ≤ 30, Description ≤ 45** (and in `App/Lidarka.storekit`). The Display Name is the tier's name ([tiers](#support-tiers)); the Description is the same for every tier:

| Locale | Description |
|---|---|
| en | `Tip + early access to on-device AI` (34) |
| uk | `Підтримка й ранній доступ до AI на пристрої` (43) |

**IAP Review notes:** the same for every tier, in `config/app-store/listing.json` › `inAppPurchases.reviewNote` (four tiers, the same thanks, the badge is the only difference).

**App Review notes:** `config/app-store/review-notes-ai.txt` (with AI) and `review-notes-noai.txt`; they describe the four tiers and where AI cleanup runs.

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
| Prompt rule; `PremiumFeature` gate, `SupportEntry`, `SupportTier` (order, product IDs, badges, highest owned) | `ScanCoreTests/SupportPromptTests.swift`, `PremiumTests.swift` | `scripts/swift-linux.sh test` |
| StoreKit Test (`SKTestSession` with `App/Lidarka.storekit`): the four tiers load with prices, purchase, a higher tier on top (badge), an owned tier not bought again, cancel, failure and retry, Ask to Buy (approve / decline), refund of one tier keeps the others, restore, offline, missing products, a missing tier left out, external purchase on next launch, supporter gate, legacy code cleanup | `AppTests/SupportStoreTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| `en`/`uk` strings, verbatim owner copy, tier names and badges, no forbidden `"open source"` / `"Apache"`, no support codes, Patreon, or `lidarka://` scheme | `AppTests/SupportStringsTests.swift` | same as above |
| Screenshot mode: the four tiers' offer and the supporter state (Patron + Hero → `HERO ♥`) without StoreKit, prices matching `Lidarka.storekit` | `AppTests/ScreenshotFixtureTests.swift` | same as above |
| App Store listing: the four tiers in `listing.json` match `Lidarka.storekit` (ids, names, prices, order); plan / apply / idempotence against a fake ASC; a plan for missing tiers checks their price points | `scripts/ci/asc-listing.test.cjs` | `node --test scripts/ci/*.test.cjs` |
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
- the tier badge and "For supporters" section after a real sandbox purchase, after buying a higher tier, and after "Restore purchases" on a second device (every tier restored);
- "Suggest a feature" on a real device: opens a pre-filled system mail sheet when a mail account is configured, or falls back to `mailto:` / the address with "Copy the address" when not (Simulator cannot send email).

## What must be configured in App Store Connect

1. **Paid Applications Agreement** signed and **banking and tax details** completed (Business). Without this, the product does not load even in sandbox.
2. **Four In-App Purchases → Non-Consumable**, Product IDs `com.dutchakdev.lidarka.patron`, `.supporter` (exists), `.hero`, `.magnate`, Reference Names `"<Tier> (lifetime)"`. `run listing apply` creates the missing ones and fills all of them from `config/app-store/listing.json`.
3. **Prices (USA):** $0.99, $4.99, $9.99, $99.00 (other countries priced automatically).
4. **Localizations** (Display Name ≤ 30, Description ≤ 45 characters): the tier's name in en / uk ([tiers](#support-tiers)); the Description is the same for every tier. The same strings go in `Lidarka.storekit`; source table in [app-store.md](../release/app-store.md#in-app-purchases-the-support-tiers).
5. **Family Sharing** — disabled for every tier (matching `Lidarka.storekit`). Not mandatory, but simpler to explain.
6. **Review screenshot:** the "Support the project" screen with the four tiers and their prices, `iphone69-en-light-support.png` from the `screens` task, the same for every tier; **Review notes** from `listing.json`.
7. **The first IAPs are submitted alongside an app version:** on the version page under "In-App Purchases and Subscriptions", attach the four products so they go into review with the build.
8. **App Privacy** stays "Data Not Collected": Apple processes the purchase, and the app transmits nothing off device. The "Suggest a feature" email is sent manually by the user from their own mail app whenever they choose: "optional disclosure" under Apple's rules ([details](#the-for-supporters-section)).

## App Review compliance

Reviewed on 2026-12-05 at https://developer.apple.com/app-store/review/guidelines/ (sections 2.3, 3.1.1, 3.1.1(a), 3.1.3, 3.2.2).

- **3.1.1:** "Apps may use in-app purchase currencies to enable customers to 'tip' the developer or digital content providers in the app." Each tier is fundamentally a tip of a different size with the same thank-you: the tier badge and the "For supporters" section (roadmap, email to the developer), plus early access to AI cleanup in 1.0. Every core feature of the app works without it, and both the section and AI cleanup unlock exclusively through IAP, satisfying "If you want to unlock features or functionality within your app, … you must use in-app purchase" ([checklist](#when-ai-cleanup-ships)).
- **2.3 Accurate Metadata:** never describe features that are not in the app. AI cleanup copy therefore appears only in builds that include it (`ReleaseScope.aiProcessing`, `ReleaseScopeTextTests`).
- **3.1.1, restore:** "…you should make sure you have a restore mechanism for any restorable in-app purchases." The "Restore purchases" button (`AppStore.sync()` called only on tap) sits on the same screen.
- **3.1.3 (intro) and 3.1.1(a) (anti-steering):** the app contains zero mentions of or links to alternative payment methods in any country. None exist: support is IAP-only.
- **3.2.2(x):** never force users to take App Store actions "in order to access functionality". The prompt banner is dismissible, appears at most twice, and blocks nothing; the "…" menu and the first Settings section are standard non-blocking entries.

## Export compliance and privacy

- **`ITSAppUsesNonExemptEncryption = false` remains accurate.** After removing support codes, the app uses no cryptography of its own: CryptoKit is no longer imported, and StoreKit (the OS) verifies transactions. Per Apple's documentation ([Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations), reviewed 2026-12-05), `NO` applies when an app "only uses forms of encryption that are exempt from export compliance documentation requirements".
- **Privacy manifest** (`App/PrivacyInfo.xcprivacy`): StoreKit is not a required-reason API, and UserDefaults (`CA92.1`) is already declared; the comment referencing the saved code has been removed. No new data leaves the device, so "Data Not Collected" remains accurate. "Suggest a feature" contains no networking code: the system mail client (MessageUI or `mailto:`) composes and sends the email, and the user reviews its contents before sending.
