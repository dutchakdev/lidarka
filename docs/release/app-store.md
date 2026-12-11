# App Store release

Everything required to ship Lidarka on the App Store: listing copy, App Store Connect (ASC) questionnaire answers, App Review notes, and the submission checklist. Builds and versioning are documented in [releasing](../dev/releasing.md); this document covers everything entered in ASC. The release plan with tracks and gates G1/G2 is in [1.0-plan](1.0-plan.md).

**Single source of truth for the listing — `config/app-store/`**: `config/app-store/listing.json` (short fields, URLs, categories, age rating questionnaire, pricing, in-app purchase, screenshot order) and companion text files (descriptions, App Review notes). Copy lives only there; this document explains the rationale without duplicating it. The [`listing`](#syncing-with-asc-the-listing-task) task syncs it into ASC.

**Public beta before the release — [TestFlight public beta](testflight-beta.md):** Guideline 2.2 keeps betas off the App Store, so the beta of 1.0 is TestFlight external testing with a public link. Its texts live in `config/app-store/testflight.json`; the `beta` task (`run beta plan | apply`, then `run beta submit <N>` with the owner's OK) syncs them and submits one App Store candidate build for Beta App Review.

```mermaid
flowchart LR
  C["run testflight --appstore --check<br/>App Store path without upload"] --> R["release.sh major --appstore<br/>v1.0.0 + tag + VALID build"]
  R --> T["device testing<br/>protocol, G1 and G2"]
  L["run listing apply<br/>listing, questionnaires, IAP, screenshots"] --> M
  T --> M["ASC manually: App Privacy, agreement,<br/>App Review contact, build, IAP on version"]
  M --> S["Submit for Review<br/>(manual, owner)"]
  S --> P["Manual release<br/>after approval"]
```

Only the owner submits and releases, in the ASC web UI. Repository scripts never submit anything for App Review; only the `listing` and `beta` tasks change metadata, and strictly for the fields defined in `config/app-store/`. The one submission a script makes is Beta App Review for TestFlight (`run beta submit <N>`), run only with the owner's OK ([TestFlight public beta](testflight-beta.md)).

## Syncing with ASC: the `listing` task

```mermaid
flowchart LR
  F["config/app-store/<br/>listing.json + *.txt"] --> P["run listing plan<br/>diff only (GET requests only)"]
  SC["screens run<br/>~/lk-build/screens/run-id"] --> P
  P --> A["run listing apply<br/>ASC = repository"]
  A --> P2["run listing plan<br/>0 change(s)"]
  A -. never .-> X["Submit, Release,<br/>build, TestFlight"]
```

```sh
bash scripts/remote-xcode/remote-xcode.sh run listing plan                 # show what would change; writes nothing
bash scripts/remote-xcode/remote-xcode.sh run listing apply                # sync to ASC; a second run changes nothing
bash scripts/remote-xcode/remote-xcode.sh run listing plan --variant noai --screens 20261207T203528Z-10379363
node scripts/ci/asc-listing.cjs check [--variant ai|noai] [--screens build/screens/<run-id>]   # Linux: ASC limits, offline
node --test scripts/ci/asc-listing.test.cjs                                # same + plan/apply against a fake ASC
```

- **Where:** on the build Mac, because the ASC API key lives only there (`~/.appstoreconnect/lidarka.env`); `scripts/ci/listing.sh` loads it the same way `testflight.sh` does and masks it in all output. The script is `scripts/ci/asc-listing.cjs` (zero-dependency Node, JWT client `asc.cjs`; retries 429/5xx/network errors up to 6 times, retrying POST only on 429).
- **Variant:** `--variant ai|noai`, defaulting to whatever the code enables (`ReleaseScope.current.aiProcessing`). One variant applies across all fields.
- **Screenshots:** `--screens <run-id>` points to a `screens` run still stored on that Mac (the last three are retained); if omitted, uses the latest run in `build/screens/` of this checkout. Image dimensions and `sizes.tsv` are verified. A set is modified only when file MD5 checksums differ from ASC's `sourceFileChecksum`: matching shots stay, stale ones are deleted, new ones are uploaded (reserve → PUT chunks → commit with MD5), and the script waits for `COMPLETE` before setting the order. iPhone 6.9″ uses `APP_IPHONE_67` (the API has no separate `APP_IPHONE_69`; this slot accepts 1320 × 2868, verified 2026-12-08), and iPad 13″ uses `APP_IPAD_PRO_3GEN_129`.
- **`plan`** is read-only (it refuses any non-GET request itself) and prints `= …` (matches) or `~ would …` (change), ending with `asc-listing: OK: plan, variant …: N change(s) to make`. **`apply`** applies those changes and ends with `OK: apply …: N change(s) made; nothing submitted`. Running `plan` right after `apply` must report `0 change(s)`.
- **What it sets:** Content Rights; App Information — categories, Name, Subtitle, and Privacy Policy URL per locale (`uk` uses `…/uk/privacy/`), age rating questionnaire answers; version (creates one if no editable version exists: iOS, `version` from `listing.json`, Manual release) — Copyright, Description, Keywords, Promotional Text, Support and Marketing URLs, App Review notes, and "Sign-in required: No"; Free pricing and availability across all territories — **only if not already configured**; the four support tiers `com.dutchakdev.lidarka.patron`, `.supporter`, `.hero`, `.magnate` (each created if missing): Reference Name, review note, Family Sharing off, Display Name and Description per locale, the USA price point whose customer price is the listing's (Apple equivalents elsewhere), all territories, review screenshot. A plan for a tier that does not exist yet checks its price point through one that does (every non-consumable has the same points) and stops with the nearest points when there is none; iPhone 6.9″ and iPad 13″ screenshots per locale in the exact order from `listing.json`.
- **What it never does:** Submit for Review, Release, attach a build, touch TestFlight, delete the app, versions, builds, locales, or purchases, or write App Review contact details (name, phone, email — these are not and will not be stored in the repository). Everything left for the owner, including actions unsupported by the API, is printed as `asc-listing: owner: …` lines.
- **Version string is `1.0.0`**, not `1.0`: ASC only accepts a build whose `CFBundleShortVersionString` matches the version string, and `release.sh major` produces `1.0.0`. The script renames the auto-created `"1.0"` version on a fresh app record while it is in Prepare for Submission.

## Two variants: with AI and without AI

Whether "AI cleanup" ships in 1.0 is decided by gate G2 ([Product Plan, §6](../02-product-plan.md#6-scope-mvp--v2)) after running the iPhone test protocol. Every AI-dependent piece of copy therefore has two variants. Pick **one** variant across all fields, matching the build submitted for review (App Review 2.3: describe only what is in the app).

| Field | Without AI (default fallback) | With AI |
|---|---|---|
| Promotional text | [without AI](#listing) | [with AI](#listing) |
| Description | [base text](#description-4000) | base + [AI replacements](#with-ai-description-changes) |
| Screenshots | [5 shots](#screenshots), files `…-noai.png` | [7 shots](#screenshots): the same 5 unsuffixed + `ai-supporter`, `versions-supporter` |
| In-app purchase: Description, Review notes, review screenshot | [table](#in-app-purchases-the-support-tiers), "without AI" | "with AI" |
| App Review notes | [`review-notes-noai.txt`](#app-review-notes) | [`review-notes-ai.txt`](#app-review-notes) |
| App: support screen, roadmap | as-is without AI | copy from [support-purchase](../dev/support-purchase.md#copy-for-10) in the same release |

## Listing

Locales: **English (U.S.)** is primary because `developmentLanguage: en`; **Ukrainian** (`uk`). Texts live in `config/app-store/listing.json` › `locales`; ASC limits are checked by `asc-listing.test.cjs` (and `asc-listing.cjs check`) for both variants.

| Field (ASC limit) | Location | Notes |
|---|---|---|
| Name (30 chars) | `locales.<l>.name` | — |
| Subtitle (30) | `locales.<l>.subtitle` | — |
| Promotional text (170) | `locales.<l>.promotionalText.noai` / `.ai` | differs by variant |
| Keywords (**100 bytes**) | `locales.<l>.keywords` | ASC counts UTF-8 bytes: Cyrillic is 2 bytes per letter |
| Description (4000) | `config/app-store/<l>/description-noai.txt` / `description-ai.txt` | [below](#description-4000) |
| Privacy Policy, Support, Marketing URL | `locales.<l>.privacyPolicyUrl`, `supportUrl`, `marketingUrl` | `uk` uses `/uk/…` website pages |

**Ukrainian Keywords were trimmed to 96 bytes** (2026-12-08): the original list was 95 characters, which came to 151 bytes and would have been rejected by ASC. The least essential terms were removed: `"сканування"` (`"скан"` is already present and `"сканер"` is in Name), `"об'єкт"`, and `"хмара точок"`. To adjust the selection, edit `listing.json`; the test rejects anything over 100 bytes.

"Rooms" in the promotional text refers to Quick LiDAR (a room mesh), not Room mode with a floor plan. Words already in Name are not repeated in Keywords because the App Store indexes them automatically. Keywords only mention features shipping in this release; `"room"`, `"floor plan"`, and `"measure"` will be added when Room mode and measurements ship.

**Categories:** primary — **Graphics & Design**, secondary — **Utilities**. Graphics & Design is less crowded than Photo & Video and is where 3D tools live. **Price:** Free, all territories; one voluntary purchase below. **Age rating:** [questionnaire](#age-rating) → **4+**.

**What's New:** ASC does not display this field for the first version. Starting with 1.0.1, write a brief user-facing summary in `en` and `uk`.

### Description (4000)

Update the description with every release that adds a scan mode. The base text (`description-noai.txt`) matches 1.0 without AI: Object, Area, Quick LiDAR, on-device processing, viewer, basic editing, export, AR, and import. Wording was verified against the 2026-12-07 build: "every core feature is free" (not "everything"), "Matches LiDAR within ±N mm" (not "accuracy"), "source on GitHub" (not "open source"), and background processing described honestly for iPhone and iPad. The automated test rejects `"open source"`, `"Apache"`, `"all features"`, and unfilled `<…>` placeholders anywhere in the listing.

`"±4 mm"` is a format example, not a guarantee: the app computes the figure individually per scan. The line "The source code is on GitHub" has been accurate since the repository became public on 2026-12-07.

#### With AI: description changes

Used only when "AI cleanup" is included in the submitted build (G2 passed). `description-ai.txt` is the same base text with two additions: the "FREE, FOR REAL" / "СПРАВДІ БЕЗКОШТОВНО" paragraph explains early access for supporters to on-device AI (Neural Engine, offline, uploads nothing; "we don't sell features; we thank supporters with them"), and "VIEW, EDIT, EXPORT" / "ПЕРЕГЛЯД, РЕДАГУВАННЯ, ЕКСПОРТ" adds a line after cropping describing AI cleanup (object: keeps the object without the table, room, or hands; room: removes people and fills small holes; saved as a new version while the original stays). Whenever you edit one description file, check whether the other needs the same edit.

## Screenshots

| Set | Size (portrait) | Required |
|---|---|---|
| iPhone 6.9″ | 1320 × 2868 | yes |
| iPad 13″ | 2064 × 2752 | yes, because `TARGETED_DEVICE_FAMILY` = iPhone + iPad |

ASC scales smaller displays down from these sets.

**Pipeline:** `bash scripts/remote-xcode/remote-xcode.sh run screens` captures every screen of the fixture library on iPhone 18 Pro Max and iPad Pro 13″ simulators in `uk` and `en`, light and dark modes, writing verified PNGs into `build/screens/<run-id>/` ([screenshots](../dev/screenshots.md)). **One run captures both variants:** unsuffixed files match the build as-is (with AI while `ReleaseScope.aiProcessing` is on), and `-noai` files capture the same build with AI cleanup switched off (a screenshot-mode-only launch argument, [how it works](../dev/screenshots.md#two-variants-with-ai-and-without-ai)). No re-shoot is needed after the G2 decision.

**Final set**, identical for iPhone 6.9″ (`iphone69-…`) and iPad 13″ (`ipad13-…`, not `ipad13-landscape`), per ASC locale (`en` → English (U.S.), `uk` → Ukrainian), light appearance, in this order:

| # | Without AI | With AI | What is shown |
|---|---|---|---|
| 1 | `<d>-<l>-light-library-noai.png` | `<d>-<l>-light-library.png` | 8 scans: Object, Quick LiDAR (living room, garden table), raw data, error, imported GLB; processing banner |
| 2 | `<d>-<l>-light-viewer-noai.png` | `<d>-<l>-light-viewer.png` | textured ceramic vase, dimensions, AR and Export within reach; with AI, also the AI cleanup button with early-access mark |
| 3 | — | `<d>-<l>-light-ai-supporter.png` | AI cleanup sheet over the "Blue sofa" viewer: "Object cut out" / "Предмет вирізано", what was removed (percentage, table and room), new version, original kept |
| 4 | `<d>-<l>-light-export-noai.png` | `<d>-<l>-light-export.png` | presets "3D printing / AR and web / Game / Raw data", formats |
| 5 | `<d>-<l>-light-details-noai.png` | `<d>-<l>-light-details.png` | dimensions, triangles, texture, disk usage |
| 6 | — | `<d>-<l>-light-versions-supporter.png` | sofa "Details", "Model versions": "Original" and "AI: object cut out" (current) |
| 7 | `<d>-<l>-light-processing-noai.png` | `<d>-<l>-light-processing.png` | queue: chess pawn at "Reconstruction", 42%, "~3 min" |

`<d>` is `iphone69` or `ipad13`, `<l>` is `en` or `uk`. This exact order is stored in `listing.json` › `screenshots.shots`, and the `listing` task uploads them in this order. Shots 1, 4, 5, and 7 are pixel-identical between variants (verified 2026-12-07); only Viewer (the AI cleanup button) and the purchase screen differ. Totals: without AI — 5 shots × 2 devices × 2 locales = 20 files; with AI — 7 × 2 × 2 = 28 files. The `listing` task uploads them (ASC › version › Previews and Screenshots: iPhone 6.9″ Display and iPad 13″ Display, per locale).

**Verified absent from the screenshots in fixture code:** Room mode (zero scans with `mode: .room`, so no "Room" filter chip; Living room and Blue sofa are Quick LiDAR), Mac processing (no `.max` models, so no "Maximum · Mac" or "LiDAR + Mac"), internal tools (wrench menu disabled in screenshot mode via `InternalTools.showsMenu`), and any accuracy claims other than "Matches LiDAR within ±N mm". Shots 1, 2, 4, 5, and 7 show the non-supporter state (no `SUPPORTER ♥` badge). Shots 3 and 6 use the supporter state because AI cleanup is supporter early access; the badge is not visible on those screens. On `-noai` shots, the UI test fails if any mention of AI cleanup or early access appears. Dark shots (`-dark-`) exist only for the with-AI variant and are equally valid, provided one appearance is used across the whole set.

Live capture with the coverage ring (S09) cannot be captured in Simulator (no camera or LiDAR). If desired, take it manually on a physical device at the exact same resolution.

## In-app purchases: the support tiers

Four voluntary non-consumables, and they are the only way to support the project (owner decision 2026-12-11). Every core feature is free for everyone: every mode, every export, unlimited models (principle P1 in the [product plan](../02-product-plan.md)). **Every tier gives exactly the same thanks:** supporter status, the "For supporters" section (roadmap, "Suggest a feature"), plus early access to AI cleanup in the with-AI variant; the only difference is the badge, which names the highest tier owned. We don't sell features, we thank supporters with them. Copy shipping with a build mentions only benefits present in that build ([rules](../dev/support-purchase.md#for-supporters)).

| Tier | Product ID | USA price | Display Name en / uk | Badge |
|---|---|---|---|---|
| Patron | `<bundle id>.patron` | 0.99 | Patron / Патрон | `PATRON ♥` |
| Supporter | `<bundle id>.supporter` (the existing product, Ready to Submit) | 4.99 | Supporter / Підтримувач | `SUPPORTER ♥` |
| Hero | `<bundle id>.hero` | 9.99 | Hero / Герой | `HERO ♥` |
| Magnate | `<bundle id>.magnate` | 99.00 | Magnate / Магнат | `MAGNATE ♥` |

All purchase fields live in `listing.json` › `inAppPurchases`: the shared ones at its top, the per-tier ones in `products` (cheapest first). The `listing` task creates and populates each in ASC.

| ASC field | Location | Value |
|---|---|---|
| Type | `type` | **Non-Consumable** (one-time, lifetime, restorable across devices), every tier |
| Product ID | `products[].productId` | `<bundle id>.<tier>`; `problems()` checks it against `config/app-ids.conf`, the test against `App/Lidarka.storekit` |
| Reference Name | `products[].referenceName` | internal name in ASC: `<Tier> (lifetime)` |
| Price | `priceTerritory`, `products[].customerPrice` | the USA price point with exactly this customer price; other countries auto-priced by Apple. Prices must rise tier by tier |
| Display Name (30) | `products[].name.<l>` | the tier's name; identical in both variants |
| Description (45) | `description.<l>.noai` / `.ai` | the same for every tier; with AI — mentions early access to on-device AI |
| Family Sharing | `familySharable` | off: support is from an individual (once enabled, ASC does not allow turning it off) |
| Availability | `allTerritories` | all territories including new ones |
| Review screenshot | `reviewScreenshot.noai` / `.ai` | `iphone69-en-light-support[-noai].png` (1320 × 2868) from the `screens` run, the same for every tier: it shows all four |
| Review notes | `reviewNote.noai` / `.ai` | in English, for the reviewer; the same for every tier: four tiers, the same thanks |

`App/Lidarka.storekit` (local StoreKit config for tests and Xcode) holds the four products with the Display Name and Description for the code's active variant — currently "with AI". If G2 decides "without AI", update `description` in `App/Lidarka.storekit` to `description.<l>.noai` from `listing.json` in the same commit that disables `ReleaseScope.aiProcessing`; `asc-listing.test.cjs` checks StoreKit against the code's variant (ids, names, prices, order), and `ScreenshotSupportOfferTests.theStoreKitProductsAreTheAppStoreConnectOnes` checks the Product IDs.

**Review screenshot** is produced by the same `screens` task as the store screenshots: route `support`, files `<device>-<locale>-<appearance>-support[-noai].png` in `build/screens/<run-id>/`. It shows the non-supporter state: the four tiers with their names, badges and price buttons (`$0.99` … `$99.00` / `0,99 $` … `99,00 $`), the line that every tier gets the same thanks, `"Restore purchases"`; with AI, also the line about early access to on-device AI (omitted in `-noai`). ASC accepts a single non-localized review screenshot per IAP, so every tier gets `iphone69-en-light-support.png` (with AI) or `iphone69-en-light-support-noai.png` (without AI). The `pitch` above the tiers is identical in both variants and mentions `"AI tools to clean up and complete models"` as a development direction rather than a purchased entitlement; alternative copy is at the owner's discretion ([copy for 1.0](../dev/support-purchase.md#copy-for-10)). The prices on the shot come from the fixture rather than StoreKit because UI tests launch without a StoreKit configuration ([why](../dev/screenshots.md#routes--lkscreenshotroute)). They match the table above; if you change a price, update `ScreenshotFixture.tierPriceCents`, `App/Lidarka.storekit` and `listing.json` (`ScreenshotSupportOfferTests` and `asc-listing.test.cjs` verify they match).

**Required before the first sale:**
- In ASC › Business, sign the **Paid Applications Agreement** and complete banking and tax information. Without this, the IAP cannot be sold and may not load in sandbox.
- The first IAP must go into review **together with an app version**: attach the product under "In-App Purchases" on the version page. The owner does this at submission time: the API only attaches it via a review submission, and our script never submits for review.

## Privacy

- **App Privacy (nutrition label): "Data Not Collected".** The app has no custom networking code, analytics, crash reporter, or third-party SDKs (`AppReviewTests.theAppMakesNoNetworkRequestsOfItsOwn` scans shipped code for `URLSession`, `Network`, `WKWebView`, etc.). Data leaves the device only through user-initiated system flows: Apple processes purchases via StoreKit and the app verifies them locally; "Suggest a feature" opens an email in the user's own mail app (MessageUI or `mailto:`); Export, Share, and "Report for the developer" use the system share sheet to whichever destination the user chooses; external links open in Safari. Crash reports that a user opts to share with developers are collected by Apple, not the app, so they are not declared on the nutrition label. On-device AI (with-AI variant) runs on Vision and the Neural Engine without downloading weights, so the label is unchanged.
- **Privacy manifest:** `App/PrivacyInfo.xcprivacy`. Tracking: no; collected data: none. `AppReviewTests.thePrivacyManifestMatchesTheCode` verifies that every category is declared if and only if the code calls its APIs.

  | Category | Reason | Where in code |
  |---|---|---|
  | UserDefaults | `CA92.1` | settings (`@AppStorage`), support prompt state, processing notifications |
  | Disk space | `E174.1` | capture checks available space before writing frames (`CaptureMonitors`) |
  | | `85F4.1` | "Low storage" banner and Settings › Storage (`LibraryLocation`) |
  | | `7D9E.1` | technical log and "Report for the developer", reviewed and sent manually by the user |
  | File timestamp, System boot time, Active keyboards | — | unused (file size is read via `fileSizeKey`, elapsed time via `ContinuousClock`) |

  Any new call to a required-reason API must declare its reason in the same commit, or the test fails.
- **Export compliance:** `ITSAppUsesNonExemptEncryption = false` in Info.plist (`project.yml`). The app performs no encryption beyond what iOS provides, so ASC skips the export compliance questionnaire. `testflight.sh` checks this key in both the archive and the `.ipa`.
- **Privacy Policy URL** (required): **`<base>/privacy/`** (`<base>` is defined in [website](../dev/website.md#base-url)). Source pages are `site/privacy/index.html` (and `site/uk/privacy/`), matching the text below; update them together.
- **Support URL** (required): **`<base>/support/`** (FAQ: compatible devices, scan storage, export, reporting issues). **Marketing URL** (optional): `<base>/`.
- **Both URLs are hosted on GitHub Pages of the public repository** (since 2026-12-07). The site deploys from `main` whenever `site/` changes. ASC and App Review check these URLs, so verify both load before submitting.

### Privacy Policy (page text)

```text
Lidarka — Privacy Policy

Lidarka does not collect, store or share any personal data. There are no accounts, no analytics,
no advertising and no tracking, and the app has no servers.

Your scans, photos and models are stored on your device, in the app's container (visible in the
Files app). They leave the device only when you export, share or AirDrop them yourself.

The camera and the LiDAR scanner are used only while you scan. Their frames are processed on the
device.

Lidarka keeps a technical log on your device: what the app did and when, errors, the scanner's
numbers (tracking, speed, memory, heat, free space) and the crash and hang reports iOS gives the
app. It holds no scan names, file names, photos, location or anything you type. The log never
leaves the device by itself. Only if you open Settings > Report for the developer and share the
report (through the system share sheet, to whomever you choose) does it leave, and then it is used
only to find and fix the problem you reported. If you also add a scan's raw data to that report,
it includes that scan's frames and depth.

The optional support purchases (Patron, Supporter, Hero, Magnate) are processed by Apple. We don't
receive your payment details or your identity; the app checks the purchases on your device only.

If you email us at lidarka@aws.ci (for example with "Suggest a feature" in the app, which opens an
email in your own mail app with the app's version, build and your device model filled in), we see
only what you send and use it only to reply to you. The app itself sends nothing.

If you contact us on GitHub, we see only what you send, and use it only to answer you. GitHub issues
are public: please don't post anything private there.

Contact: lidarka@aws.ci (also for privacy questions), or GitHub issues,
https://github.com/dutchakdev/lidarka/issues
```

On-device AI does not change this policy: Vision runs locally and uploads nothing. If downloaded model weights are ever introduced, update the `"the app has no servers"` sentence ([checklist](../dev/support-purchase.md#when-ai-cleanup-ships)).

## Age rating

ASC questionnaire (App Information › Age Rating); identical answers for both variants:

| Question | Answer |
|---|---|
| Parental Controls, Age Assurance (In-App Controls) | No |
| Unrestricted Web Access | No: no embedded browser; links open in Safari |
| User-Generated Content | No: scans are private and invisible to anyone else in the app |
| Messaging and Chat | No |
| Advertising | No |
| Violence, horror, nudity and sexual content, profanity, alcohol/tobacco/drugs, gambling and contests, medical/treatment topics, mature themes | None / No |
| Loot boxes | No |

Result: **4+**. In `listing.json` › `ageRating`, these answers are stored as two API attribute lists: `none` (frequency `"NONE"`) and `no` (`false`). The API also asks questions not listed separately in the table — weapons (`gunsOrOtherWeapons`), health (`healthOrWellnessTopics`), social networking, location sharing, dating — all of which are likewise None / No for Lidarka. If ASC introduces a new question later, the script refuses to guess and prints `owner: age rating: "<attribute>" is not answered`.

## Accessibility Nutrition Labels

Optional, and not populated by the `listing` task because none of the rows below have been completely verified on a real device yet. Claim a capability only once every core workflow (capture, processing, viewer, export, settings) works end-to-end with it. What the repository can verify versus what requires testing on hardware:

| Feature | Verified in repository | Status |
|---|---|---|
| Dark Interface | every screen has a dark screenshot in `screens`; dark palette passes WCAG AA (`PaletteTests`) | verified in repo; owner reviews dark shots |
| Sufficient Contrast | `PaletteTests`: every text/background pair, state, and button passes WCAG AA in light, dark, and capture themes | tokens verified; owner checks capture overlays over camera preview |
| Larger Text | `screens` shots at size L; components render at AX5 (`GalleryRenderTests`); badge and bars use Large Content Viewer | **owner verifies on device** at AX sizes |
| VoiceOver | labels and hints on buttons and cards (`accessibilityLabel`/`Hint`), capture status announcements | **owner verifies on device**: capture with VoiceOver |
| Reduced Motion | capture, viewer, and progress rings respect `accessibilityReduceMotion` | **owner verifies on device** |
| Voice Control, Differentiate Without Color Alone | not tested | **owner verifies on device** |
| Captions, Audio Descriptions | the app contains no video or audio | do not claim |

## App Review notes

The "Notes" field in App Review Information (in English): `config/app-store/review-notes-noai.txt` and `review-notes-ai.txt`; Sign-in required: **No** (`review.demoAccountRequired`). Paragraphs are single unwrapped lines without hard line breaks because ASC renders newlines verbatim. Contact information (name, phone, email) is filled in by the owner directly in ASC; it is never stored in the repository and not written by the `listing` task.

- **Without AI:** explains the optional purchase and what supporters receive (badge, "For supporters": roadmap and "Suggest a feature" via their own mail app), that everything works without it and no network calls occur outside StoreKit; non-LiDAR devices and limited mode; "Ceramic vase" demo via "Try the viewer"; how to scan on a LiDAR device.
- **With AI:** opens with early access to AI cleanup and how to test it (sandbox purchase → a Quick LiDAR scan with raw data in Viewer → **AI cleanup** → **Start**; demo and imported models lack camera frames, [ai-cleanup](../dev/ai-cleanup.md#visibility-and-when-it-cannot-run)); the rest matches the no-AI notes. The notes reference a **screen recording** in App Review Information's Attachment field, which the owner attaches (O4 in the [plan](1.0-plan.md)) so a reviewer without a LiDAR device can verify the supporter flow (sandbox purchase → scan → "AI cleanup" → new version → reverting to original).

## Submission checklist

### Repository (R3) — done

- [x] **App Store build path works on Mac without uploading.** `run testflight --appstore --check` on 2026-12-07, build Mac, commit `24458e5`: archive without `LIDARKA_INTERNAL`, `internal tools in Lidarka: none (0 of 8 markers)`, `.ipa` signed with Apple Distribution, `get-task-allow: false`, `OK: … nothing uploaded`. The first run caught a verification bug where the string `"Lidarka AI cleanup lab"` in FusionCore rejected **every** App Store build; fixed ([releases and versions](../dev/releasing.md#checking-without-uploading)).
- [x] **`en`/`uk` copy verified against 1.0 scope:** listing above; in-app copy says "every core feature" instead of "everything" (onboarding, support screen), limited mode names import, viewer, editing, export, and AR; roadmap names real formats. Covered by `AppReviewTests.noLineOverPromises` and `ReleaseScopeTextTests`.
- [x] **Without LiDAR:** banner explaining why, "Compatible devices", mode rows showing "Needs LiDAR"; procedural "Ceramic vase" demo built by MeshCore (takes no app-bundle space, scan ≈ 2 MB) offered in an empty library on every device. Verified by `AppReviewTests` (demo is small, re-opens, exports to every format).
- [x] **Privacy:** manifest matches code, zero custom networking code, export encryption is `false` in both the archive and `.ipa`.
- [x] **Screenshots:** both variant sets and routes above, captured together by `screens` (with AI adds `ai-supporter` and `versions-supporter`); no Room mode, Mac processing, internal tools, or accuracy figures other than "Matches LiDAR within ±N mm". `App/Lidarka.storekit` carries the with-AI purchase copy and the ASC Product ID.

### The `listing` task — ASC from the repository

Everything synced by `run listing apply` ([above](#syncing-with-asc-the-listing-task)) and the live ASC state are tracked under [ASC status](#asc-status). Re-run after any change to `config/app-store/`, the variant, or a new `screens` run; `run listing plan` must report `0 change(s)`.

### Owner — in order

Steps that stay manual because the API does not support them or they are owner decisions:

1. ✅ **O3 · Repository and website are public** (2026-12-07): `github.com/dutchakdev/lidarka`, `<base>/privacy/`, and `<base>/support/` resolve cleanly.
2. **ASC › Business:** Paid Applications Agreement signed; banking and tax details active. Web UI only; without this, the purchase cannot be sold and will not pass review.
3. **ASC › App Privacy:** Data Not Collected → **Publish**. The App Privacy questionnaire is not exposed via the API.
4. **O1 · iPhone test protocol** on a TestFlight build with R1–R3 → **G1** (core flows) and **G2** (AI threshold) → decide "with AI" vs "without AI". Switching to "without AI" in code is one line: `aiProcessing: false` in `ReleaseScope.current` (`Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift`), together with the two tests pinning it (`DeviceCapabilitiesTests`, `ReleaseScopeTextTests`) and the purchase `description` in `App/Lidarka.storekit`; then run `run listing apply` (it picks up the variant from code and uses the `-noai` shots from the same `screens` run). Test the purchase in TestFlight (sandbox) and limited mode on a non-LiDAR device (or in Simulator).
5. **Release candidate:** on the release commit, run `bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check` → `OK`; then `bash scripts/release/release.sh major --appstore` → `v1.0.0`, build `VALID`, tag `build/<N>`. **Public beta** of that candidate (optional, before or alongside review): `run beta apply`, then `run beta submit <N> --dry-run` and, with the owner's OK, `run beta submit <N>` ([TestFlight public beta](testflight-beta.md)).
6. **ASC › version 1.0.0:**
   - **Build** — specifically the candidate build tagged `build/<N>`, never a TestFlight build with internal tools (the `listing` task does not attach builds);
   - **In-App Purchases** → attach the four tiers, Patron, Supporter, Hero and Magnate (the first IAPs go to review alongside the version);
   - ✅ **App Review Information** → contact details (completed 2026-12-08; not stored in the repository);
   - if shipping with AI — **Attachment**: screen recording of AI cleanup (O4), as promised in the review notes.
7. **Accessibility Nutrition Labels** (optional): claim only what has been verified on device ([table](#accessibility-nutrition-labels)).
8. Run `run listing plan` → `0 change(s)`; visually inspect the version page in ASC (screenshots and copy in both locales).
9. **Submit for Review**, then **Release** after approval (Manual release is already configured).

## ASC status

As of 2026-12-11, **with-AI** variant, screenshots from `screens` run `20261211T193911Z-11933006` (the four support tiers): `run listing apply` created Patron, Hero and Magnate and updated the texts; the follow-up `run listing plan` leaves 3 changes the API is refused (below). The App Store build is `1.0.0 (202612112120)`, tag `build/202612112120`.

| Area | Status |
|---|---|
| App Information | Name, Subtitle, Privacy Policy URL — `en-US` and `uk` (`uk` added); Graphics & Design + Utilities; Content Rights: no third-party content; age rating questionnaire — 25 answers None / No |
| Version | `1.0.0` (renamed from auto-created `"1.0"`), Prepare for Submission, Manual release, © 2026 Roman Dutchak; Description, Keywords, Promotional Text, Support and Marketing URLs — `en-US` and `uk`; App Review notes ("with AI"), Sign-in required: No |
| Pricing and availability | Free; 172 territories plus new ones: **excluding China mainland** (requires ICP filing and Security Assessment unavailable to us), **Russia, and Belarus** (owner decision); configured 2026-12-08 in web UI. Mac (Apple silicon) and Apple Vision Pro **disabled**: without LiDAR they only offer viewing, and we do not test on them |
| In-app purchases (four tiers) | Non-Consumable, Family Sharing off, all territories, `en-US` and `uk`, review screenshot `iphone69-en-light-support.png`: Patron `.patron` $0.99, Supporter `.supporter` $4.99 (Ready to Submit since 2026-12-07), Hero `.hero` $9.99, Magnate `.magnate` $99.00. The API may not rename `.supporter` ("Support Lidarka" → "Supporter", uk "Підтримати Lidarka" → "Підтримувач") or replace its review screenshot in its state (HTTP 409): owner steps in the web UI |
| Screenshots | 7 per locale: iPhone 6.9″ (`APP_IPHONE_67`) and iPad 13″ (`APP_IPAD_PRO_3GEN_129`), `en-US` and `uk`, all `COMPLETE` |
| App Privacy | **Data Not Collected**, published 2026-12-08 (in web UI) |
| App Review Information | owner contact (name, phone, `lidarka@aws.ci`) saved 2026-12-08 in web UI; not in the repository |
| Business (2026-12-11) | Paid Apps Agreement **Active**, bank **Active**, W-8BEN **Active** (US–Ukraine treaty Art. 12(2), 10%); DSA: trader (sole proprietor / FOP), **In Review** at Apple for the 27 EU countries |
| Remaining (owner only) | on the 1.0.0 page: Build `1.0.0 (202612112120)`, the four purchases, Submit for Review; then Release. The `.supporter` purchase's name and review screenshot in the web UI (the API is refused). The AI screen recording is not attached: the review notes offer it on request |

`APP_IPHONE_DUO` (iPhone Duo) is not required for 1.0: per [Apple's screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), those screenshots become mandatory in April 2027 for apps built with the iOS 27.1+ SDK. The API already recognizes the type, while `screens` does not capture frames for it yet — add them before moving to the newer SDK.
