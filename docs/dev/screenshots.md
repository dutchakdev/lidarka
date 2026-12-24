# Screenshots: fixture, routes, and the `screens` task

A single pipeline captures screenshots both for the App Store and for design review ([PDF](../../design/lidarka-design-v1.pdf), page map in [05 · Design v1](../05-design-review.md)). The app launches in **screenshot mode**: it seeds a fixed library and opens the requested screen directly. UI tests capture every screen in two languages and two appearances, on iPhone and iPad.

```mermaid
flowchart LR
  D["remote-xcode.sh run screens<br/>(Linux)"] -- push + ssh --> R["runner on Mac<br/>scripts/ci/screens.sh"]
  R --> B["build-for-testing<br/>scheme LidarkaScreenshots"]
  B --> I["test-without-building<br/>LK iPhone 18 Pro Max"]
  B --> P["test-without-building<br/>LK iPad Pro 13-inch"]
  I & P --> X["xcresulttool export attachments<br/>→ &lt;name&gt;.png, sizes.tsv"]
  X --> M[("~/lk-build/screens/&lt;run-id&gt;")]
  M -- "ssh fetch screens &lt;run-id&gt; (tar)" --> L[("build/screens/&lt;run-id&gt;/<br/>on Linux, git-ignored")]
```

## How to run

```sh
bash scripts/remote-xcode/remote-xcode.sh run screens          # from Linux: PNGs land in build/screens/<run-id>/
bash scripts/remote-xcode/remote-xcode.sh fetch <host> <run-id>  # fetch again (if the fetch failed)
bash scripts/ci/screens.sh                                       # directly on Mac: build/screens/<UTC>/
```

The job takes ~60 min on the build Mac (M2, 8 GB): 226 app launches at ~11 s each, plus building and booting the simulators. The `test` job does not run UI tests: they live exclusively in their own `LidarkaScreenshots` scheme. Dispatcher details are in [remote builds](remote-builds.md).

In Xcode: scheme **LidarkaScreenshots** → Test, or launch the app with arguments (Edit Scheme → Arguments):

```
-LKScreenshotFixture light        # or dark; without it, the app behaves normally
-LKScreenshotRoute viewer         # target screen (table below); without it — Library
-LKScreenshotSupporter yes        # supporter state (Patron + Hero): HERO ♥ badge, "For supporters"; without it — non-supporter
-LKScreenshotAI no                # 1.0 variant without AI cleanup (below); without it — as configured in the build
-AppleLanguages (uk) -AppleLocale uk_UA
```

### File names and counts

`<device>-<locale>-<appearance>-<screen>.png`, for example `ipad13-uk-dark-export.png`. Supporter shots carry the `-supporter` suffix: `iphone69-en-dark-library-supporter.png`; shots for the no-AI variant carry `-noai`: `iphone69-en-light-support-supporter-noai.png`.

| `<device>` | Simulator | Resolution | Shots |
|---|---|---|---|
| `iphone69` | LK iPhone 18 Pro Max | 1320 × 2868 | (17 screens + 4 supporter + 2 AI) × uk/en × light/dark = 92, plus 7 `-noai` × uk/en = 14: 106 total |
| `ipad13` | LK iPad Pro 13-inch (M5) | 2064 × 2752 | 106 |
| `ipad13-landscape` | same iPad in landscape | 2752 × 2064 | 23 (uk, light only, without `-noai`: for layout review) |

`screens.sh` checks each PNG's dimensions (from its header) and total count (AI shots are all-or-nothing: a build without AI cleanup skips them); `sizes.tsv` is written to the run folder. Any mismatch exits with code 1, while keeping the PNGs for inspection. The status bar is pinned: 9:41, full Wi-Fi and cellular bars, 100% battery.

## Routes (`-LKScreenshotRoute`)

| Route | Screen (PDF) | What is shown |
|---|---|---|
| `library` | S04 Library (pp. 3–5) | 8 scans: processing 42%, ready, "Raw data only", error, imported; processing banner |
| `details` | S05 Details (p. 6) | Details sheet for the ceramic vase over Library |
| `viewer` | S16 Viewer (p. 13) | ceramic vase, stationary (no turntable rotation) |
| `plan` | Plan (p. 19) | "Living room" from above, cut at 1.2 m |
| `scale` | S17 Edit (p. 14) | "Scale" on the ceramic vase with two points marked |
| `photos` | "3D from photos" | a dozen photos picked, ready to start |
| `camera` | Photo camera (after pp. 7–8) | the stand-in camera (`FixturePhotoCamera`): a dozen slots taken, "Step to the right" |
| `unsized` | S16 Viewer | a model from photos: "Size not set" and "Set size" |
| `export` | S20 Export (p. 15) | Export sheet over the ceramic vase viewer |
| `settings` | S23 Settings (p. 16) | |
| `about` | S25 About (p. 16) | |
| `support` | "Support the project" (from Settings) | offer for someone who hasn't supported yet: the four tiers (Patron, Supporter, Hero, Magnate) with their badges and price buttons, `"$0.99"` … / `"0,99 $"` …, and "Every tier gets the same thanks…". This is the review screenshot of every tier's in-app purchase in App Store Connect |
| `roadmap` | "Roadmap" (Settings › "For supporters") | only with `-LKScreenshotSupporter yes`: "Now / Next / Later" from `App/Support/Roadmap.json` |
| `processing` | S15 Processing queue (p. 12) | chess pawn at "Reconstruction", 42%, "~3 min" |
| `onboarding1`…`onboarding3` | S02 Onboarding (p. 1) | cards 1–3 |
| `limited` | S27 Limited mode (p. 5) | library on a device without LiDAR: demo vase and imported model |
| `ai` | "AI cleanup" in Viewer ([AI cleanup](ai-cleanup.md)) | "Blue sofa" viewer with the AI cleanup sheet; with `-LKScreenshotSupporter yes` — finished result: "Object cut out", what was removed, new version |
| `versions` | S05 Details, "Model versions" | Details for the sofa, scrolled to the model section: dimensions, "Matches LiDAR within ±6 mm", followed by "Model versions" — "Original" and "AI: object cut out" (current) |

**Supporter** (`-LKScreenshotSupporter yes`, `SupportStore.showScreenshotSupporter`) — the same routes for someone who supports the project with two tiers, Patron and then Hero (`ScreenshotFixture.supporterTiers`), so the badge reads **HERO ♥** and two tiers are marked theirs. The job captures six of them ([For supporters](support-purchase.md#for-supporters)):

| Shot | What is shown |
|---|---|
| `library-supporter` | **HERO ♥** badge under "Scans"; the UI test fails if the badge (identifier `support.badge`) is missing |
| `settings-supporter` | first section "HERO ♥ · Thank you for your support" |
| `support-supporter` | "For supporters" instead of the purchase screen (where tapping the badge leads): thank-you message with the HERO ♥ badge, the experimental features ("AI cleanup" switch; without AI — "Experimental features will appear here"), "Suggest a feature", "Roadmap", then "Support tiers": Patron and Hero "Yours", Supporter and Magnate with their prices, "Restore purchases"; the UI test fails if "Suggest a feature" is missing |
| `roadmap-supporter` | "Roadmap" |
| `ai-supporter` | AI cleanup sheet with a finished result; the UI test waits for "Object cut out" / "Предмет вирізано" for up to 60 s |
| `versions-supporter` | "Model versions" for the sofa; the UI test waits for "AI: object cut out" / "AI: вирізаний предмет" |

The first four are for design review. `ai-supporter` and `versions-supporter` go into the "with AI" App Store set: AI cleanup is early access for supporters, so it can only be shown in the supporter state. The rest of the store set uses the non-supporter state.

Capture screens (S06–S12) cannot be taken in the simulator: there is no camera or LiDAR. Those are verified on a real device ([capture](capture.md)).

The fixture suppresses the support prompt banner in Library (`support.prompt.dismissals` = 2) so it never appears in screenshots.

**The prices on `support` come from the fixture, not StoreKit.** UI tests launch the app through XCUITest, and `xcodebuild` does not pass a StoreKit configuration to the app under test: neither the scheme's `run.storeKitConfiguration` nor a test plan's `storeKitConfiguration`. Verified on 2026-12-06 (Xcode 27.2, iOS 27.2, clean iPad simulator): the shot showed "Support isn't available right now". The iPhone simulator happened to display a price only because configuration state from `SKTestSession` in the `test` job was left over — we do not rely on that. Therefore, in screenshot mode `SupportStore` does not call StoreKit at all (`showScreenshotOffer` instead of `start()`): the user is not yet a supporter, and the buttons display `ScreenshotFixture.tierPriceCents` (99, 499, 999 and 9900 cents, matching `App/Lidarka.storekit`), formatted the way StoreKit renders a USD price in the app's language: `"$4.99"` (en), `"4,99 $"` (uk). There are no underlying products, so tapping a button buys nothing. `ScreenshotSupportOfferTests` verifies that the prices match `Lidarka.storekit`. The UI test fails if any tier's price button (identifier `support.buy.<tier>`) does not appear on screen (waits up to 20 s).

## Two variants: with AI and without AI

Whether AI cleanup ships in 1.0 is decided by gate G2 ([1.0 release plan](../release/1.0-plan.md)), and screenshots for both variants are needed ahead of time. One `screens` run therefore captures both:

| Variant | How it is captured | Shots |
|---|---|---|
| as configured in the build (currently with AI) | no argument | all routes, uk/en, light/dark; `ai-supporter` and `versions-supporter` only when the build includes AI cleanup |
| without AI | `-LKScreenshotAI no`, suffix `-noai` | store and purchase set: `library`, `viewer`, `export`, `details`, `processing`, `support`, `support-supporter`; uk/en, light and portrait only |

`-LKScreenshotAI no` disables `ReleaseScope.aiProcessing` for that launch: `ReleaseScope.current` reads the process arguments (`screenshotVariant`), so every screen sees a no-AI build just as it would after flipping the release switch off. It only takes effect alongside `-LKScreenshotFixture` and only in Debug builds (`#if DEBUG` in ScanCore): in TestFlight and App Store builds the switch does not exist, and it can never turn AI on. `roadmap` is not part of the no-AI variant: even without AI cleanup, the roadmap still lists AI among upcoming plans (`"without": "aiProcessing"` in `App/Support/Roadmap.json`), which is intentional. The UI test fails if any `-noai` shot contains `"AI cleanup"` / `"AI-обробк"`, `"early access"` / `"ранній доступ"`, `"Neural Engine"`, or `"AI: "`.

## Fixture

Internal builds only: all code in `App/Internal` is wrapped in `#if DEBUG || LIDARKA_INTERNAL`. App Store builds strip `LIDARKA_INTERNAL`, so neither the launch arguments nor the fixture enter shipping binaries. Production code keeps only `AppStart` (where the app starts; defaults to Library) and `AppClock` (current time; pinned in screenshot mode). `SupportStore.showScreenshotOffer` lives in a production file, but under the same `#if`, and is called only by `ScreenshotFixture.launch` when `-LKScreenshotFixture` is passed.

| File | Responsibility |
|---|---|
| `App/Internal/ScreenshotFixture.swift` | launch arguments, routes → `AppStart`, settings, clock, support price |
| `App/Internal/FixtureLibrary.swift` | fixture scans, writing bundles, model and thumbnail cache |
| `App/Internal/FixtureRenderer.swift` | procedural objects (lathe bodies, boxes) and thumbnail rendering |
| `App/Internal/FixtureProcessing.swift` | processing queue with a "frozen" engine |
| `App/Internal/FixtureAICleanup.swift` | "Blue sofa" for the `ai` and `versions` routes: scan, AI version, and sheet result |
| `ScreenshotTests/ScreenshotTests.swift` | UI tests: launch, waiting for a stable frame, attachments |

**What is pinned on every launch:**
- **Library** — lives in a dedicated `tmp/ScreenshotFixture/Scans` folder that is wiped and recreated on each launch. The real library (`Documents/Scans`) is never read or modified.
- **Time:** "now" = December 5, 2026, 16:30 Kyiv time; time zone `Europe/Kyiv` for all formatters. Scan dates are computed relative to this instant.
- **Settings:** the UserDefaults domain is reset to defaults; appearance (light/dark) comes from the launch argument; onboarding is marked completed (except on onboarding routes); notification permission is not requested.
- **Toolbar:** no internal tools menu (wrench icon), matching an App Store build.
- **Support:** StoreKit is not called; shows the fixture offer prices (above) or, with `-LKScreenshotSupporter yes`, the supporter state (Patron + Hero); the support prompt banner is dismissed.
- **Device:** the simulator's real model and iOS version, but reporting LiDAR, Object Capture, and RoomPlan as available (simulators lack them), except on `limited`. RoomPlan opens nothing: Room mode is not in this release (`ReleaseScope`, [app structure](app-structure.md)), and the screenshots do not show it. Storage: 256 GB total, 118.4 GB free.
- **Processing:** the real `ProcessingRunner` with a stand-in engine that reaches 42% at "Reconstruction" and waits. Background capability matches real hardware: GPU on iPad, CPU-only on iPhone.
- **Tests:** font size L (`-UIPreferredContentSizeCategoryName`), portrait orientation (landscape runs in a separate pass on iPad; the simulator returns portrait pixels with EXIF rotation, so the test redraws the image into true 2752 × 2064 pixels); a shot is taken once two consecutive frames are identical (up to 10 s after each screen's minimum settle delay).

**Scans** (names are localized to the app language, newest first):

| Scan | Mode | State | What it shows |
|---|---|---|---|
| Chess pawn | Object | processing 42% | 186 frames, 2.1 GB; dotted point-cloud thumbnail |
| Ceramic vase | Object | ready | demo vase, textured, no "±N mm" (Object Capture does not measure it); target scan for Details, Viewer, and Export |
| Table lamp | Object | ready | 7 days ago |
| Living room | Quick LiDAR | ready | room mesh viewed from an upper corner, 640 MB depth; not a floor plan because Room mode is not in 1.0 |
| Ceramic bowl | Object | raw data only | 1.4 GB of frames |
| Mug | Object | error | "not enough frames" (24) |
| Garden table | Quick LiDAR | ready | 182 MB depth, "Matches LiDAR within ±8 mm" (the only scan in the base fixture with this value) |
| candlestick_brass | Object | imported | GLB, 7.2 MB |
| Blue sofa | Quick LiDAR | ready, current version is AI | only on the `ai` and `versions` routes, right after the chess pawn in Library: 64 frames, 236 MB depth, "Matches LiDAR within ±6 mm", versions "Original" and "AI: object cut out" (6 min ago) |

Frames are sparse files: sizes appear in gigabytes in the UI while taking almost no disk space. Models are real USDZ files (`USDZWriter`), and thumbnails are 720 px JPEGs rendered by `FixtureRenderer` (a simple Swift z-buffer rasterizer producing identical pixels on any Mac). The UI test passes a run token (`LK_SCREENSHOT_CACHE`), so models and thumbnails are generated once per job run rather than on every shot. No file dates are read for this, so screenshot mode adds no new required-reason APIs.

**The sofa is a real AI cleanup run, not a mocked result.** The scene is the same synthetic room used to test the cleanup itself (`SyntheticTabletop`, `.sofa`: a sofa against a wall, a table, and a room). The scan contains the scene triangles seen by 24 Quick LiDAR frames (`objectScan`); the AI version is `ObjectCleanup.clean` run on it using the route the app itself would pick (`AIProcessingKind.decide`: object). Only Vision is substituted (it is unavailable in the simulator): instance masks come directly from the scene. Consequently, the numbers shown in the sheet (`AICleanupSummary`: fraction removed, table, room) are the real numbers from that run. The sheet opens through the same path as in the app (the button in Viewer), and `AICleanupModel.showFinished` populates the finished state (internal builds only). Because the sheet covers half the screen, the sofa is orbited and raised above it just as a user would with touch gestures (`OrbitCamera.orbit`, `zoom`, `raise`). The texture is procedural blue fabric, and the thumbnail comes from `FixtureRenderer`. Without `-LKScreenshotSupporter yes`, the sheet shows the early-access state for supporters.

## How to add a screen

1. `ScreenshotFixture.Route`: add a new case (its name becomes the last component of the filename).
2. `ScreenshotFixture.start(for:)`: define how to reach it. If the screen is not opened via navigation, add a field to `AppStart` and read it where the screen is presented (as `details` and `export` do).
3. `ScreenshotTests`: add a `testX() { shoot(.x) }` method; if the screen needs extra time (loading, animation), specify `settle`.
4. `scripts/ci/screens.sh`: update the expected count (`expected`: +4 on iPhone, +5 on iPad). Capturing the same screen in the supporter state uses `shoot(.x, supporter: true)`, also +4 / +5. A screen in the store set also needs a no-AI capture: `shoot(.x, variant: .withoutAI)`, +2 / +2. A screen that does not exist without AI cleanup uses `try Self.requireAICleanup()` and goes into `expectedAI`.
5. Update the routes table above and, if the screen goes to the App Store, the [App Store set](../release/app-store.md#screenshots).
6. Add a route test in `AppTests/ScreenshotFixtureTests.swift`.

## App Store

| Set | Size (portrait) | Source |
|---|---|---|
| iPhone 6.9″ | 1320 × 2868 | `iphone69-*.png` |
| iPad 13″ | 2064 × 2752 | `ipad13-*.png` (not `ipad13-landscape`) |

App Store Connect scales smaller display sizes automatically. Which shots belong to each variant (with AI — unsuffixed shots, without AI — `-noai`) and their exact order are documented in the [App Store release guide](../release/app-store.md#screenshots). PNGs are never committed: `build/screens/` is git-ignored.

## README banner

The banner at the top of [README](../../README.md) (`.github/readme/hero-light.png`, `hero-dark.png`; GitHub picks one by the reader's theme) is made from the same `screens` run: the app icon plus the English iPhone 6.9″ library, viewer and export screens. The layout is `scripts/brand/readme-hero/hero.html` (brand tokens, as on the [website](website.md)).

```sh
bash scripts/brand/make-readme-hero.sh build/screens/<run-id>   # needs chromium and magick
```

Re-render after a design change that shows on those three screens. The light PNG (1920 × 960, 2:1, under 1 MB) also fits GitHub's social preview (Settings › General › Social preview, upload by hand).
