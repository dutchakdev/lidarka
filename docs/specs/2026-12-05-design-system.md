# Spec · Design System in Code (MVP Step 1)

> 2026-12-05 · sources: [05 · Design v1](../05-design-review.md), [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), [Brief §9–§11](../03-design-brief.md).

**Goal:** every MVP screen is composed from ready-made tokens and components. Screen code contains zero ad-hoc colors, fonts, or spacing values.

**Out of scope:** the screens themselves (step 2+); viewer and export components (`PresetCard`, `FormatRow`, `LiveEstimate`, `ChecklistRow`, `Gizmo3D`, `MeasurePin`) — those belong to step 5 and v1.0; Mac companion.

## Architecture

```mermaid
flowchart LR
  T["DesignTokens<br/>(LidarkaCore, Foundation-only)<br/>light/dark/capture colors · spacing · radii · WCAG contrast"] --> UI["LidarkaUI<br/>(separate package, SwiftUI)<br/>Color/Font mapping · components · gallery"]
  UI --> APP["Lidarka (app)<br/>screens from step 2"]
  T -. Linux tests .-> L[scripts/swift-linux.sh test]
  UI -. Simulator tests .-> M[remote-xcode run test]
```

- **`DesignTokens`** — new portable target in `Packages/LidarkaCore`. Holds token values as data (sRGB), spacing and radii, plus a WCAG 2.x contrast function. Tested on Linux. The Mac companion will reuse it later.
- **`LidarkaUI`** — new package `Packages/LidarkaUI`. Maps tokens into SwiftUI (`Color`, `Font`, `ShapeStyle`) and contains the components and gallery. May be iOS-only if simpler (`UIColor(dynamicProvider:)`).
- **The app** links `LidarkaUI` via `project.yml`. The package tests are included in the `Lidarka` scheme.

## Tokens

Values are sampled from the PDF. Some are already measured in [05 §Tokens](../05-design-review.md); the rest are sampled the same way: `pdftoppm -r 144` + `magick … -format '%[hex:p{x,y}]'`. Every value is documented with the sheet it came from.

| Group | Tokens | Notes |
|---|---|---|
| Backgrounds | `bg.primary` · `bg.secondary` · `bg.elevated` · `bg.capture` | capture is always dark |
| Text | `fg.primary` · `fg.secondary` · `fg.tertiary` · `fg.onAccent` | AA: ≥ 4.5:1 on their respective backgrounds |
| Accent | `accent` · `accent.pressed` | monochrome: `#171717` / `#F8F8F6`; kept in sync with `AccentColor` in Assets |
| Lines | `separator` · `stroke.subtle` | |
| Semantic | `state.warning` · `state.danger` · `state.success` · `state.info` | based on system colors; orange uses **dark** text |
| Coverage | `coverage.good` · `coverage.partial` · `coverage.none` | luminance + pattern (none uses hatching), no red/green pair |
| Axes | `axis.x` · `axis.y` · `axis.z` | system red / green / blue; X / Y / Z letters required |

**Themes:** Light, Dark, Capture. Capture is always dark, with maximum contrast over the camera feed.
**Spacing:** 4 pt base; 16 / 20 pt screen margins. **Radii:** cards 20–24 pt, buttons are capsule-shaped.
**Typography:**
- system text styles with Dynamic Type; headings use bold `largeTitle`, as in "Scans";
- numbers use `monospacedDigit()`; technical values (triangles, formats, pipeline version) use SF Mono;
- no arbitrary point sizes.

## Components

Every component has:
- variants and states: default / pressed / disabled / loading;
- light, dark, and capture themes where appropriate;
- proper behavior up to AX5 (HUD up to XXXL);
- VoiceOver labels;
- `#Preview` and a slot in the gallery.

| Component | PDF Sheet | Used on Screens |
|---|---|---|
| Buttons: `primary` (capsule, accent) · `secondary` · `destructive` (text) · `circleIcon` (44 pt; glass variant over camera) | 1, 2, 9, 16 | all |
| `ScanButton` — floating "Scan" capsule | 3 | S04 |
| `FilterChipBar` — horizontal chips with counts ("All · 24") | 3 | S04 |
| `ScanCard` + `StatusBadge` (processing N%, Maximum · Mac, raw data only — dashed, error, imported, demo) + progress bar | 3, 5 | S04, S27 |
| `Banner` (info / warning / success / danger; title, subtitle, action) | 5, 9 | S04, S27, S29 |
| `EmptyState` (illustration + title + body + action) | 5 | S04, S27 |
| `SkeletonCard` (no shimmer with Reduce Motion) | 5 | S04 |
| `InterruptState` — full-screen and inline variants, plus `InterruptKind` catalog with copy | 9, 17 | S03, S29 |
| `StorageMeter` — segments + legend; raw data is hatched | 6, 16 | S05, S24 |
| `ProgressStages` — Frames · Reconstruction · Textures · Saving; % and ETA | 12 | S15 |
| `DeviceCapabilityRow` — ✓ / "partial" / unavailable + explanation | 1 | S02, S23 |
| `AccuracyBadge` — "±2 mm" + method + info | 6, 13 | S05, S16 |
| `PillPicker` — segmented picker (Auto/Manual, Texture/Clay/Wireframe/Accuracy) in light and capture styles | 8, 11, 13 | S09, S12, S16 |
| `FeedbackChip` (info glass / orange warning / blocking) and `HUDCounter` ("Pass 1 of 3", "84 / 200") | 8, 19 | S09, S12, S13 |
| `ProgressRing` — ring with monospaced percentage digits | 8, 9 | S09 |
| `ShutterButton` — idle / recording / processing / disabled | 7, 11 | S06, S09, S12 |
| Grouped list style (`insetGrouped` on tokens) | 6, 16 | S05, S23–S25 |

**`InterruptKind` copy** (en + uk) comes from sheet 17, with 05 edit #1. For thermal cooldown: no timer — "We'll continue once the device cools down". States included: phone call, thermal (`serious` banner and `critical` pause), low battery, low storage, processing interrupted, corrupted file, tracking lost, camera in use, no camera access.

**Gallery** (`ComponentGallery` in `LidarkaUI`) showcases every component and state. It includes light / dark / capture switches and Dynamic Type up to AX5. Opened from the app via `App/Internal/ComponentGalleryScreen.swift` → internal tools menu in TestFlight builds.

## Localization and Accessibility

- Component strings live in the package's String Catalog: source `en`, translated to `uk`. A test verifies that every key has a `uk` entry.
- Contrast is checked by `DesignTokens` tests for every text/background pair across light, dark, and capture: text ≥ 4.5:1, UI elements ≥ 3:1.
- Reduce Motion disables animations and shimmer. Reduce Transparency replaces glass with solid fills.
- Touch targets ≥ 44 pt; primary camera actions ≥ 56 pt.

## Verification and Acceptance

1. `scripts/swift-linux.sh test` is green; `DesignTokens` tests pass on Linux.
2. `bash scripts/remote-xcode/remote-xcode.sh run build` and `run test` exit 0. `LidarkaUI` tests render every gallery section through `ImageRenderer` in light and dark, at default size and AX5: no crash, non-zero size.
3. Grep check: `Packages/LidarkaUI/Sources` contains no `Color(red:`, `Color(hex`, or `.font(.system(size:` outside the tokens module.
4. Documentation: [`docs/dev/design-system.md`](../dev/design-system.md) — tokens with their value sources, component-to-screen table, usage rules, how to open the gallery.

## Plan

1. **`DesignTokens`, TDD on Linux.** Tests first, then code:
   - `Contrast`: known pairs (black/white = 21:1, identical = 1:1, `#767676` on white ≈ 4.54:1);
   - matrix of text/background and UI/background pairs for light, dark, and capture → palette (values from the PDF, remaining values derived to meet AA);
   - grid: 4 pt multiples, touch targets ≥ 44 / 56 pt, card radii 20–24 pt.
2. **`LidarkaUI` skeleton.** `Package.swift` (iOS only), token mapping (`.token(_:)` as `ShapeStyle`, `Color`, `Typography`, `captureTheme()`), String Catalog (`en` → `uk`), and `uk` coverage test.
3. **Components in dependency order:** buttons → `StatusBadge` → `ScanCard` / `SkeletonCard` → `FilterChipBar` → `ScanButton` → `Banner` → `EmptyState` → `InterruptKind` / `InterruptState` → `StorageMeter` → `ProgressStages` → `DeviceCapabilityRow` → `AccuracyBadge` → `PillPicker` → `FeedbackChip` / `HUDCounter` → `ProgressRing` → `ShutterButton` → grouped list style. Each with `#Preview` and a gallery section.
4. **`ComponentGallery`** and render test: every section × light / dark / capture × default / AX5. `ComponentGalleryScreen` in the app opens the gallery.
5. **Integration.** `project.yml`, [`docs/dev/design-system.md`](../dev/design-system.md), grep check (also enforced in tests), Mac `run build` and `run test`.
