# App structure: modules, screens, data

How the Lidarka app is structured after MVP steps 2 (app shell) and 4 (on-device processing). Specs: [2026-12-05-app-shell](../specs/2026-12-05-app-shell.md), [2026-12-05-processing](../specs/2026-12-05-processing.md). Screens are built from the tokens and components of the [design system](design-system.md).

## Modules

```mermaid
flowchart LR
  subgraph Core["Packages/LidarkaCore (Linux + iOS)"]
    SC["ScanCore<br/>ScanBundle · ScanManifest · ScanLibrary · DeviceCapabilities<br/>ProcessingJournal · ProcessingPolicy"]
    MC["MeshCore"]
    FC["FusionCore<br/>TSDF · atlas · LiDAR raw data"]
    DT["DesignTokens"]
  end
  UI["Packages/LidarkaUI<br/>tokens in SwiftUI · components · gallery"]
  AI["Packages/LidarkaAI<br/>Vision: keyframe masks"]
  subgraph App["App/ (Lidarka, iOS)"]
    R["RootView"]
    L["Library/"]
    D["Details/"]
    O["Onboarding/"]
    S["Settings/"]
    SH["Shared/"]
    C["Capture/ · Capture/QuickLidar/"]
    P["Processing/ (queue, S15)"]
    V["Viewer/ · Edit/ · Export/ · Import/ · Model/"]
    AIA["AI/ (AI cleanup)"]
    I["Internal/ · Lab/ (internal builds only)"]
    DG["Diagnostics/ (log, report)"]
  end
  DT --> UI
  SC --> App
  MC --> FC
  FC --> App
  UI --> App
  FC --> AI
  AI --> App
```

| Folder | Contents |
|---|---|
| `Packages/LidarkaCore/Sources/ScanCore` | On-disk scan format (`ScanBundle`, `ScanManifest`) and `ScanLibrary`: listing, filtering, search, renaming, deletion, reprocessing, raw data cleanup, capture recovery. No Apple frameworks; tested on Linux |
| `Packages/LidarkaCore/Sources/ScanCore/Processing*.swift`, `USDZArchive.swift` | Processing queue logic: FIFO journal, pauses, error codes, ETA, manifest transitions, USDZ contents ([processing](processing.md)) |
| `App/RootView.swift`, `App/LidarkaApp.swift` | Root view: onboarding or library, appearance, `LibraryModel`, `ProcessingRunner`, `SupportStore`, and `DeviceProbe` in the environment; the queue tracks the library and foreground state |
| `App/Library/` | S04/S27: `LibraryScreen`, `LibraryModel`, thumbnails, rename and delete prompts |
| `App/Details/` | S05: `ScanDetailsSheet` (“Open model” opens the viewer), **Model versions** (`VersionsL10n` / `Versions.xcstrings` strings) |
| `App/Viewer/` | S16 `ModelViewerScreen` + `ViewerModel`, `ModelViewport` (RealityView, orbit camera, gestures), `SceneFactory` (entity, materials, lighting), S21 `ARQuickLook`, `ViewerL10n` / `Viewer.xcstrings` strings. Details in [viewer-export.md](viewer-export.md) |
| `App/Edit/` | S17: `EditScreen`, `EditModel` (edits and new model version), `EditOverlay` (X/Y/Z handles) |
| `App/AI/` | **AI cleanup** in the viewer: `AICleanupModel` (stages, cancellation, screen stays awake), `DeviceAICleanupEngine` (Vision → object or space → new version, log), `AICleanupSheet`, `AIText` / `AI.xcstrings` copy available only with `ReleaseScope.aiProcessing` ([ai-cleanup](ai-cleanup.md)) |
| `App/Export/` | S20: `ExportSheet`, `ExportModel`, `ExportPipeline` (files, ZIP, raw data, watertight copy for 3D printing), `FileHandoff` (share sheet, Files), `ExportL10n` / `Export.xcstrings` strings. Printing — [export-formats.md § Printing](export-formats.md#printing-watertight-model-printrepair) |
| `App/Import/` | S28: `ImportModel`, `ModelImporter` (file → bundle), progress and error cards |
| `App/Model/` | Model file → `TriangleMesh`: `ModelFileLoader` (all formats, ZIP), `ModelIOLoader` (USDZ / OBJ), `ImageCoding` (textures, thumbnails) |
| `App/Onboarding/` | S02: three cards, device capability rows |
| `App/Settings/` | S23 settings, S24 storage (`StorageModel`), S25 about, license and “Third-party licenses”, S26 tips |
| `App/CapabilitiesView.swift` | Settings › “Device capabilities” and mode / tier names |
| `App/Shared/` | `AppSettings` (keys), setting option values, formatting, disk locations, VoiceOver announcements; `ScopedText` — the single home for strings mentioning disabled release features (below); `IdleTimerGuard` — the single owner of `isIdleTimerDisabled` |
| `App/Preview/SampleLibrary.swift` | Sample library for `#Preview` and tests; `DEBUG` only |
| `App/Capture/` | Capture flow: Object Capture ([capture](capture.md)) and `QuickLidar/` — ARKit + Metal TSDF ([quick-lidar](quick-lidar.md)); contract is `CaptureFlowView(libraryRoot:onClose:)` |
| `Packages/LidarkaCore/Sources/FusionCore` | Depth fusion without Apple frameworks: reference TSDF, marching cubes, cleanup, texture atlas, LiDAR raw data format, camera export. Tested on Linux |
| `Packages/LidarkaAI` | On-device AI on top of Apple's built-in models (Vision), Apple platforms only: `ObjectSegmenter`, `PersonSegmenter`, `ObjectCleanupRunner` and `SpaceCleanupRunner` (both cancellable), `AICleanupRunner` — single Vision pass, routing, object or space cleanup, and room-free texture ([ai-cleanup](ai-cleanup.md)); the algorithms themselves (`ObjectCleanup`, `SpaceCleanup`, `CutOutTexture`) live in `FusionCore` |
| `App/Diagnostics/` | On-device log (`Log`, `DiagnosticsSink`), MetricKit, Quick LiDAR flight recorder, **Report for the developer** ([diagnostics](diagnostics.md)) |
| `Packages/LidarkaCore/Sources/ScanCore/Diagnostics*.swift`, `Sources/lidarka-replay` | Log format, rotation, ZIP plan and short report; LiDAR recording replay on Linux |
| `App/Photos/` | "3D from photos": the photo camera (`Camera/`), picking, copying, the draft, the queued scan ([processing](processing.md#from-photos)) |
| `App/Plan/` | "Plan": drawing of a model from three sides, PDF, PNG, DXF ([viewer-export](viewer-export.md#plan)) |
| `App/Processing/` | On-device processing queue (`ProcessingRunner`), `PhotogrammetrySession`, `BGContinuedProcessingTask`, notifications, S15, and toolbar ring ([processing](processing.md)) |

## Screens and navigation

```mermaid
flowchart TD
  Root{"onboarding.done?"} -->|no| ON["S02 Onboarding"]
  ON -->|Start / Skip| LIB
  Root -->|yes| LIB["S04 Library<br/>(S27 without LiDAR)"]
  LIB -->|tap: ready scan| VW["S16 Viewer"]
  VW --> ED["S17 Edit (full screen)"]
  VW --> PLN["Plan (top · front · side)"] --> ED
  VW --> EX["S20 Export (sheet)"]
  VW --> AR["S21 AR Quick Look"]
  LIB -->|Import · Open in Lidarka| IMP["S28 Import"] --> VW
  LIB -->|"+ › Model from photos"| PHO["3D from photos (sheet)"] --> PRC
  PHO -->|"Take photos"| PCA["Photo camera<br/>slots and hints"] --> PHO
  LIB -->|tap: other · long-press › Details| DET["S05 Details (sheet)"]
  LIB -->|Scan| CAP["CaptureFlowView<br/>(full screen)"]
  LIB -->|gear| SET["S23 Settings"]
  LIB -->|queue ring| PRC["S15 Processing"]
  PRC -->|Add shots| CAP
  LIB -->|Free up banner| STO
  SET --> STO["S24 Storage"]
  SET --> CAPS["Device capabilities"]
  SET --> TIPS["S26 Tips"]
  SET --> ABT["S25 About"] --> LIC["PolyForm Perimeter License"]
  SET --> REP["Report for the developer<br/>(ZIP · short report)"]
  ABT --> TPL["Third-party licenses"]
  SET -->|first section| SUP["Support the project<br/>(voluntary purchase)"]
  ABT --> SUP
  LIB -->|… › Support the project · tier badge · hint banner| SUP
  SUP -->|supporter| SFS["For supporters<br/>experimental features · note"]
  SFS --> RDM["Roadmap"]
  SET -->|Introduction| ON
  STO -->|Largest| DET
  DET -->|Open model| VW
```

- **One `NavigationStack`** in the library, path `[LibraryRoute]`. Settings and everything pushed from it use `NavigationLink(value: LibraryRoute.…)` in the same stack. The “Free up” banner appends `.storage` directly to the path.
- **Viewer** is `LibraryRoute.viewer(id)` in the same stack (system back button, edge swipe). Import and demo set the path to `[.viewer(id)]` upon completion.
- **Sheets:** details (`DetailsTarget`), “Compatible devices”, export. **Full screen:** capture, onboarding opened from Settings, editor.
- **Report for the developer** — `LibraryRoute.developerReport`, a row in Settings after **About** ([diagnostics](diagnostics.md#report-for-the-developer)).
- **Library toolbar:** queue ring (while processing), “+” (**Import a model** · **Model from photos**, on every device), “…” (`LibraryMoreMenu`: **Support the project**, followed by appearance — Automatic · Light · Dark; replacing the sun icon from sheet 3), and the gear icon. Supporters see the badge of their highest support tier (**HERO ♥** …) under the “Scans” title; tapping it opens **For supporters** ([support-purchase](support-purchase.md#for-supporters)).
- **Internal tools** (component gallery, Object Capture lab, developer report) — wrench menu in the library toolbar, Debug and TestFlight only (`LIDARKA_INTERNAL`); hidden in [screenshot mode](screenshots.md). App Store builds compile without them and fail if they are present ([releasing](releasing.md#app-store-build)).

## Release scope: `ReleaseScope`

The app never promises what is not in the release. `ScanCore.ReleaseScope.current` has three toggles: two are off in 1.0, and `aiProcessing` is on (gate G2, [1.0 plan](../release/1.0-plan.md)):

| Toggle | Off (1.0) | On |
|---|---|---|
| `roomMode` | No **Room** mode: `availability(.room)` is `.unavailable(.notInRelease)`, no row in “Device capabilities” or onboarding, onboarding does not promise a “floor plan” | RoomPlan decides, as before |
| `macApp` | Without Object Capture, **Object** and **Area** are `.unavailable(.noObjectCapture)` (“Object Capture unsupported”), no “Maximum on Mac” row, accuracy tooltip does not mention Mac | `.captureOnly`: “Capture here, process on Mac” |
| `aiProcessing` (on in 1.0) | No **AI cleanup**: no button, no toggle in **For supporters**, no early-access line; AI versions are named “Edited”; roadmap says “On-device AI, experimental” | Viewer button, toggle, “Supporters get early access to AI cleanup…” ([ai-cleanup](ai-cleanup.md)) |

Toggle-dependent copy lives exclusively in `App/Shared/ScopedText.swift`: it returns `nil` or an honest fallback when a toggle is off. `AppTests/ReleaseScopeTextTests` scans all String Catalogs plus app and `LidarkaUI` source code (excluding `App/Internal`, `App/Lab`, previews, and the gallery). Any string mentioning the Mac app, a floor plan, or “in development” must live in `ScopedText` and must not appear under `.current`; otherwise the test fails. AI cleanup strings live in `App/AI/AIText.swift` (an `AIText` value exists only with `aiProcessing` on) and `App/AI/AI.xcstrings`; the same test keeps them out of everywhere else. The “Rooms” filter chip in the library already appears only when room scans exist. The “±N mm” figure in details and the viewer is shown only when something actually measured it (below).

### Matches LiDAR

For Quick LiDAR, finalization writes `accuracyMillimetres` to the model: the median distance between the model and the recorded LiDAR depth frames ([quick-lidar](quick-lidar.md)). This measures agreement with the sensor, not accuracy checked against a tape measure: LiDAR itself has error. The app labels it accordingly:

| Where | How it reads |
|---|---|
| Details (S05) | row “Matches LiDAR” · “±4 mm median ⓘ”; ⓘ explains what it is and what it isn't |
| Viewer (S16), info chip | separate line “Matches LiDAR within ±4 mm” below triangles and file size |
| VoiceOver | “Matches LiDAR, ±4 mm, median” |

What the number represents is decided by `CaptureMode.accuracyMethod(of:)` (`App/Shared/ScanFormat.swift`): Quick LiDAR → `AccuracyBadge.Method.lidarAgreement`; `.max` quality (Mac app, not in 1.0) → `.lidarAndMac`, labeled “Accuracy”; on-device Object Capture → nothing, so no number is shown even if present in the manifest.
- **iPad:** same navigation and same screens; widths are detailed [below](#ipad).

## iPad

The design PDF has no iPad layouts, so iPad uses the same screens with constrained widths, without a sidebar or inspector. Both portrait and landscape are supported (iPhone is portrait only). Verified via [screenshots](screenshots.md): `ipad13-*` in portrait and `ipad13-landscape-*`.

**Rule:** every maximum width in `LayoutMetrics` is wider than the widest iPhone (440 pt), so applying `frame(maxWidth:)` with it affects only iPad. `LayoutMetricsTests` checks this, and iPhone screenshots before and after any change must match pixel-for-pixel.

| Element | Behavior on iPad | Where |
|---|---|---|
| Library grid (S04, S27) | As many cards ≥ `cardMinWidth` (240 pt) as fit, capped at `gridMaxColumns` (4): 11″ portrait — 3, 13″ and landscape — 4; at AX text sizes cards ≥ 360 pt (2–3) | `LibraryScreen.columns`, `LayoutMetrics.gridColumns` |
| Lists (S23–S25, storage, licenses, capabilities, tips) | Groups centered at `listMaxWidth` (640 pt), while the list scrolls across the full width | `groupedListStyle()` (`contentMargins` in regular width) |
| Details (S05), Export (S20), “Compatible devices” | System form sheet (~540 pt centered): content is already readable, no changes needed | Default `.sheet` |
| Full-width buttons | No wider than `readableWidth` (560 pt) | `LidarkaButtonStyle`, `.regular` size |
| Onboarding (S02), processing queue (S15) | Centered `readableWidth` column, including the “Processing continues in the background” banner | `OnboardingView`, `ProcessingScreen` |
| Viewer (S16), Edit (S17) | Full-screen model; info chip, “Reset view”, and bottom bar in a centered `readableWidth` column | `ModelViewerScreen.ready`, `EditScreen.editor` |
| Capture (S06–S12) | Full-screen camera, top row (×, “?”) pinned to the corners; banners, mode card, shutter row, and bottom controls in a `readableWidth` column; review and between passes in a `readableWidth` column | `CaptureCameraOverlays`, `QuickLidarScreen`, `CaptureReviewViews`, `InterruptState` |

**Capture cannot run in the Simulator** (no camera or LiDAR), so iPad landscape for capture is verified by code inspection only: overlays use `VStack` with `Spacer` and no fixed heights, and the ARKit preview follows the window's `interfaceOrientation`. Quick LiDAR thumbnails are rotated according to the keyframe pose rather than UI orientation, so a landscape scan still produces an upright card ([rule](quick-lidar.md#raw-data)). Must be verified on an iPad Pro.

## Data

Files are the source of truth. `ScanLibrary` caches nothing and reads directories fresh every time. `LibraryModel` (`@MainActor @Observable`) runs disk reads off the main thread and holds the result for screens.

```mermaid
sequenceDiagram
  participant App as LibraryScreen
  participant M as LibraryModel
  participant L as ScanLibrary
  participant FS as Documents/Scans
  App->>M: prepare() — first appearance
  M->>L: recoverInterruptedCaptures()
  L->>FS: capturing + frames → captured, failure = capture-interrupted<br/>capturing without frames → delete folder
  M->>L: load()
  L->>FS: reads *.scan/scan.json, computes usage() and frame count
  L-->>M: items (newest first) + unreadable
  M-->>App: phase = loaded → grid, chips, banners
  App->>App: Open the camera at launch → CaptureFlowView
  Note over App,M: capture onClose · return to foreground · return from Settings → refresh()
```

- **Mutations** (rename, delete, reprocess, delete raw data, “OK” on the recovery banner, **Make current**, **Restore original**, **Delete version**) go to `ScanLibrary`, after which the model reloads the library.
- **Model versions:** edits in the editor and AI cleanup append a new version (`<pipeline>+edit` · `+ai-object` · `+ai-space`) to `ScanManifest.models` and set it as current (`currentModel` in `scan.json`). The viewer, editor, and export use the current version (`LibraryScan.availableModel`), falling back to the newest highest-quality version if none is selected. The original cannot be deleted separately ([ai-cleanup](ai-cleanup.md#model-versions)).
- **Status → badge:** `capturing` / `captured` → “Raw data only”, `processing` → “Queued”, `failed` → “Error”. For `ready`, the badge depends on origin: `origin` = demo → “Demo”, imported → “Imported”, `max` model → “Maximum · Mac”, otherwise no badge.
- **Reprocess** sets `status = .processing` and clears `failure`. The queue picks up the scan ([processing](processing.md)). Disabled if no frames exist.
- **Processing queue** (`ProcessingRunner`) receives the scan list after every library reload and reloads the library after each manifest update it makes. A scan card being processed shows live %, and the toolbar shows a ring with the queued count.
- **Raw data** can be deleted only when a model file remains and the scan is not busy. “Older than 30 days” (S24) performs a dry run first: its count and byte total go into the confirmation dialog. Each scan is re-validated during deletion.
- **Low storage:** the banner appears when free space is < 2 GB (`volumeAvailableCapacityForImportantUsage`).
- **Unreadable manifest** (corrupted JSON, newer schema, mismatched id) does not break the list: the scan remains on disk and the library shows a banner with the count.

## Settings

Keys live in `App/Shared/AppSettings.swift`, option values in `App/Shared/SettingsOptions.swift`. Stored strings are a contract with capture and export and must not be changed (verified by `SettingsOptionsTests`).

| Key | Values | Written by | Read by |
|---|---|---|---|
| `onboarding.done` | `Bool` | Onboarding | `RootView` |
| `capture.auto` · `capture.shotHaptics` · `capture.coverageTones` | `Bool` | Settings | Capture |
| `launch.openCamera` | `Bool` | Settings | Library (once per launch) |
| `processing.quality` | `on-device` · `later` | Settings | Capture (S11) |
| `export.preset` | `print` · `ar-web` · `game` · `point-cloud` · `raw` | Settings | Export (S20) |
| `units` | `mm` · `cm` · `m` · `in` | Settings | Details, Export |
| `appearance` | `system` · `light` · `dark` | Appearance menu in Library | `RootView` |

## How to add a screen

1. **Route:** add a new case to `LibraryRoute` and a branch in `LibraryScreen.destination(_:)`. For modal screens, use `@State` and `.sheet` / `.fullScreenCover` at the call site.
2. **Appearance:** use only `LidarkaUI` tokens and components: `.token(.x)`, `Typography`, `Spacing`, `ControlMetrics`, `LayoutMetrics`. Lists use `.groupedListStyle()` + `.groupedListRow()` + `ListSectionHeader`. If a component is missing, add it to `LidarkaUI` (with `#Preview` and a gallery section) instead of drawing it inline in the screen.
3. **Data:** file logic goes in `ScanCore` (tested on Linux); screen state lives in a `@MainActor @Observable` model that reads disk off the main thread.
4. **Copy:** `Text("English source")`, with `uk` translations in `App/Localizable.xcstrings` (plurals use `one` / `few` / `many` / `other`). Scan names and other user data use `Text(verbatim:)`. `AppStringsTests` verifies every key is translated.
5. **Accessibility:** Dynamic Type up to AX5 (verify `#Preview` with `.dynamicTypeSize(.accessibility5)`), VoiceOver labels and actions, Reduce Motion — animations via `Motion` or `nil`.
6. **Preview and tests:** `#Preview` backed by `SampleLibrary.model()`; model tests in `AppTests/`.

## Tests

| What | Where | Command |
|---|---|---|
| `ScanLibrary`: listing, filtering, search, counts, storage, renaming, deletion, reprocessing, cleanup, recovery | `Packages/LidarkaCore/Tests/ScanCoreTests/ScanLibraryTests.swift` | `scripts/swift-linux.sh test` |
| `LibraryModel`, `StorageModel` on the sample library | `AppTests/LibraryModelTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Formatting, setting values, `en` / `uk` strings | `AppTests/AppShellTests.swift` | same |
| Processing queue: journal, pauses, codes, ETA, transitions (Linux) and `ProcessingRunner` with a fake engine (Simulator) | `ScanCoreTests/Processing*Tests.swift`, `AppTests/ProcessingRunnerTests.swift` | both commands above |
| Viewer, export, import, `Viewer` strings | `AppTests/ViewerExportTests.swift`, `AppTests/ViewerStringsTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Log, developer report, replay (Linux) and ZIP, write queue, flight recorder (Simulator) | `ScanCoreTests/Diagnostics*Tests.swift`, `FusionCoreTests/PoseJumpTests.swift`, `AppTests/DiagnosticsTests.swift` | both commands above; reader — `node --test scripts/diag/report.test.cjs` |
| Release scope: modes, catalog and source strings | `ScanCoreTests/DeviceCapabilitiesTests.swift`, `AppTests/ReleaseScopeTextTests.swift` | both commands above |
| Screen stays awake: reasons, queue, pause, background | `AppTests/IdleTimerGuardTests.swift`, `AppTests/ProcessingRunnerTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| AI cleanup and versions: availability, versions (Linux), room-free texture (Linux and Mac), cleanup model with a scripted engine, `AI` / `Versions` strings (Simulator) | `ScanCoreTests/ModelVersionsTests.swift`, `FusionCoreTests/CutOutTextureTests.swift`, `LidarkaAITests/AICleanupTextureTests.swift`, `AppTests/AICleanupTests.swift` | both commands above |

Heavy synthetic FusionCore tests (`.tags(.heavy)`) always run on Linux, and on Mac only with `run test --full` ([tests on Mac](remote-builds.md#tests-on-mac)).

## Not built yet

- **Processing:** adding more shots into the same scan (“Add shots” currently starts a new capture), custom Live Activity, deep link from notifications. See [processing](processing.md).
- **Mac companion** and **Room mode** — gated behind `ReleaseScope` ([above](#release-scope-releasescope)): “Process on Mac” actions are hidden, and no Mac or floor-plan strings appear in the UI. When either ships: flip the toggle, revise the copy in `ScopedText`, and run `ReleaseScopeTextTests`.
- **Library sorting and multi-select**, iPad sidebar / inspector. Limitations of the viewer, export, and import are documented in [viewer-export.md](viewer-export.md#limitations).
