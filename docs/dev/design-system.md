# Design system in code: `DesignTokens` + `LidarkaUI`

Lidarka screens are built solely from the tokens and components of this system. Screen code contains no ad-hoc colors, font sizes, or spacing: colors come from `ColorToken`, fonts from `Typography`, and spacing from `Spacing`. Spec: [2026-12-05-design-system](../specs/2026-12-05-design-system.md). Source of truth for values: [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) and [05 · Design v1](../05-design-review.md).

```mermaid
flowchart LR
  PDF["design/lidarka-design-v1.pdf<br/>sheets 1–19"] -->|"measured with: pdftoppm + magick"| T
  T["DesignTokens<br/>Packages/LidarkaCore · Foundation-only<br/>ColorToken · Theme · Contrast · Spacing · Radius · ControlMetrics · Elevation"]
  T --> UI["LidarkaUI<br/>Packages/LidarkaUI · iOS 26 · SwiftUI<br/>.token() · captureTheme() · Typography · components · ComponentGallery · String Catalog en/uk"]
  UI --> APP["Lidarka (app)<br/>screens · App/Internal/ComponentGalleryScreen"]
  T -. "scripts/swift-linux.sh test" .-> L["WCAG contrast, grid, radii"]
  UI -. "remote-xcode run test" .-> M["gallery render, uk coverage, AccentColor, grep"]
```

- **`DesignTokens`** — target in `Packages/LidarkaCore`. Token values as pure data (sRGB), plus metrics and WCAG 2.x contrast checks. Tested on Linux. Will later be shared with the Mac companion.
- **`LidarkaUI`** — package `Packages/LidarkaUI`, iOS only. Turns tokens into `ShapeStyle`/`Color`/`Font` and provides components, the gallery, and the String Catalog. It re-exports `DesignTokens`, so screens only need `import LidarkaUI`.

## Quick start

```swift
import LidarkaUI
import SwiftUI

struct ScansHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            Text("Scans").font(Typography.largeTitle)
                .foregroundStyle(.token(.fgPrimary))
            Text("248,316").font(Typography.mono).monospacedDigit()
                .foregroundStyle(.token(.fgSecondary))
            Button("Scan") {}.buttonStyle(.primary)
        }
        .padding(Spacing.screenMargin)
        .background(.token(.bgPrimary))
    }
}

// Camera and full-screen states: capture theme for the entire subtree.
CaptureScreen().captureTheme()
```

## Tokens

### Themes

| `Theme` | When | How it activates |
|---|---|---|
| `light` | system light | automatically from `colorScheme` |
| `dark` | system dark | automatically from `colorScheme` |
| `capture` | camera, HUD, full-screen interruptions; always dark | `.captureTheme()` on a subtree (also sets `colorScheme = .dark`) |

Components read the active theme from `EnvironmentValues.tokenTheme`.

### Colors

Values were sampled from the PDF using `pdftoppm -r 144` (1 pt of the 402 pt frame = 1.5 px), then `magick <page>.png -format '%[hex:p{x,y}]' info:` at the fill pixel. “Derived” means the mockup did not specify that exact value: it was picked as the nearest step passing WCAG AA in the `ContrastRequirement.all` matrix.

| Token | Light | Dark | Capture | Source |
|---|---|---|---|---|
| `bg.primary` | `#F8F8F6` | `#0F0F0F` | `#1A1A18` | sheets 3 / 4 / 2, 17 |
| `bg.secondary` | `#EFF0EB` | `#171717` | `#3D3D3B` | sheets 3 / 4 / 8 (pill track) |
| `bg.elevated` | `#FFFFFF` | `#1F1F1D` | `#30302E` | sheets 3 / 4 / 9 (secondary button) |
| `bg.capture` | `#1A1A18` | `#1A1A18` | `#1A1A18` | sheets 2, 17: camera and interruption backdrop |
| `fg.primary` | `#171717` | `#F8F8F6` | `#FFFFFF` | sheets 1, 3, 16 / 4 / 8, 9, 17 |
| `fg.secondary` | `#61615F` | `#A3A49F` | `#C4C4C2` | sheets 1, 3, 16 / 4 / 17 |
| `fg.tertiary` | `#6B6B68` | `#8A8B86` | `#A9A9A7` | light and dark derived (AA on `bg.secondary`); capture — sheet 9 |
| `fg.onAccent` | `#FFFFFF` | `#171717` | `#171717` | sheets 1, 3 / 4 / 9 |
| `fg.onWarning` | `#171717` | `#171717` | `#171717` | sheets 8, 19: dark text on orange |
| `accent` | `#171717` | `#F8F8F6` | `#FFFFFF` | sheets 1, 3 / 4 / 2, 9; light and dark = `AccentColor` |
| `accent.pressed` | `#3A3A38` | `#D6D6D3` | `#D6D6D3` | derived: stepped toward surface |
| `separator` | `#E7E7E7` | `#393937` | `#474745` | sheets 12, 16 / 4 (progress track) / derived |
| `stroke.subtle` | `#D3D4CE` | `#4A4A47` | `#575852` | sheet 16 (cache segment) / derived / sheet 8 (glass chip) |
| `state.warning` | `#C33607` | `#F2980E` | `#F2980E` | sheets 17 / 8 / 8 |
| `state.warning.fill` | `#F2980E` | `#F2980E` | `#F2980E` | sheets 8, 19: “Slow down” chip |
| `state.danger` | `#C90618` | `#F34942` | `#FC423B` | sheets 3, 17 / 4 / 9 |
| `state.success` | `#171717` | `#F8F8F6` | `#FFFFFF` | monochrome (brand) |
| `state.info` | `#171717` | `#F8F8F6` | `#FFFFFF` | monochrome (brand) |
| `coverage.good` | `#EFEFEF` | = | = | sheet 11, “captured” legend |
| `coverage.partial` | `#959691` | = | = | sheet 11, “partial” |
| `coverage.none` | `#A5A6A0` | = | = | sheet 11, “missing” (hatched) |
| `axis.x` | `#D70015` | `#EE4A41` | `#EE4A41` | dark/capture — sheet 14; light — system red with increased contrast |
| `axis.y` | `#248A3D` | `#2FD159` | `#2FD159` | same, green |
| `axis.z` | `#0040DD` | `#0985FE` | `#0985FE` | same, blue |

**Contrast.** `PaletteTests` evaluates `ContrastRequirement.all`: 109 pairs across three themes. Text must meet ≥ 4.5:1; UI elements and icons ≥ 3:1. The matrix defines where each token may be used:

| Token | Text (≥ 4.5) on | UI/icons only (≥ 3) on |
|---|---|---|
| `fg.primary` / `secondary` / `tertiary` | `bg.primary`, `bg.secondary`, `bg.elevated`; in capture also `bg.capture` | — |
| `fg.onAccent` | `accent`, `accent.pressed` | — |
| `fg.onWarning` | `state.warning.fill` | — |
| `accent` | — | all surfaces |
| `state.*` | light/dark: `bg.primary`, `bg.elevated`; capture: `bg.primary`, `bg.capture` | light/dark: `bg.secondary`; capture: `bg.secondary`, `bg.elevated` |
| `coverage.*` | — | `bg.capture` (capture theme) |
| `axis.*` | — | `bg.primary`, `bg.elevated` |

Adding a new token or a new foreground/background pair requires adding a row to `ContrastRequirement.all` before using it in UI.

### Spacing, radii, metrics

| Group | Tokens | Values, pt | Source |
|---|---|---|---|
| `Spacing` | `x1` · `x2` · `x3` · `x4` · `x5` · `x6` · `x8` · `x10` · `x12` | 4 · 8 · 12 · 16 · 20 · 24 · 32 · 40 · 48 | 4 pt grid (spec §10.3) |
| | `screenMargin` · `screenMarginWide` · `screenMarginPad` | 16 · 20 · 24 | sheet 3; spec |
| | `cardPadding` · `gridGap` | 12 · 12 | sheet 3 |
| `Radius` | `card` · `panel` · `thumbnail` · `swatch` | 20 · 28 · 14 · 3 | sheets 3 (≈ 21) · 9 · 12 · legends |
| `ControlMetrics` | `touchTarget` · `captureTouchTarget` | 44 · 56 | HIG; spec §10.3 |
| | `circleIcon` · `buttonHeight` · `compactHeight` · `scanButtonHeight` | 44 · 52 · 32 (44 pt touch target) · 64 | sheets 2, 3, 9 · 1 · 3, 5 · 3 |
| | `shutter` · `progressRing` · `progressRingSmall` | 80 · 76 · 36 | sheets 7 · 8 · 3 |
| | `heroIcon` · `illustration` | 72 · 120 | sheets 2, 17 · 5 |
| | `progressBar` · `storageBar` · `ringStroke` | 4 · 12 · 4 | sheets 3, 12 · 16 · 8 |
| | `hatchSpacing` · `hatchLineWidth` | 4 · 1.5 | sheets 6, 11, 16 |
| `Elevation` | `raised` · `floating` | black 8% r8 y2 · 18% r16 y6 | sheet 3 (sun button · “Scan”) |

Buttons, chips, and badges use `Capsule`, so they have no corner radius token. Values are typed as `Double`; SwiftUI bridges them to `CGFloat` automatically.

### Typography and motion

| `Typography` | Text style | Where |
|---|---|---|
| `largeTitle` | `.largeTitle` bold | screen titles (“Scans”, sheet 3) |
| `title2`, `title3` | bold | section headers, empty states, and interruptions (sheets 5, 17) |
| `headline` | `.headline` | card titles, buttons |
| `body`, `callout`, `subheadline` | system | body copy |
| `subheadlineEmphasized` | `.subheadline` semibold | chips, banner titles, segments |
| `footnote`, `footnoteEmphasized` | `.footnote` / semibold | card metadata / badges |
| `caption`, `captionEmphasized` | `.caption` / semibold | stage captions, legends |
| `mono`, `monoFootnote` | SF Mono, `.body` / `.footnote` | technical figures: triangle counts, formats, pipeline version (sheet 6) |

Numbers always use `.monospacedDigit()`. Animations use `Motion.standard` (`.smooth`), `Motion.snappy`, or `Motion.shimmer`. Under Reduce Motion, pass `nil` instead of an animation.

## Components → screens

| Component (API) | PDF sheet | Screens |
|---|---|---|
| `LidarkaButtonStyle`: `.primary` · `.secondary` (`size: .compact`, `isLoading:`) · `.destructive` · `.text` · `.circleIcon` (glass over camera) | 1, 2, 9, 16 | all |
| `ScanButton(.scan / .importModels)` — floating capsule | 3 | S04 |
| `FilterChipBar(selection:chips:)` + `FilterChip(id:title:count:)` | 3 | S04 |
| `ScanCard(title:meta:status:progress:preview:)` + `StatusBadge` + `SkeletonCard` | 3, 5 | S04, S27 |
| `Banner(.info / .warning / .success / .danger, title:message:…, onClose:)` — shows × (“Close”) when `onClose` is provided | 5, 9 | S04, S27, S29, **Support the project** |
| `EmptyState(title:message:illustration:actions:)`, `LidarDotsIllustration` | 5 | S04, S27 |
| `InterruptState(_ kind:, style: .fullScreen / .row, …)` + `InterruptKind` catalog | 2, 9, 17 | S03, S29 |
| `StorageMeter(segments:capacity:legend:)` — raw data is hatched (`HatchPattern`) | 6, 16 | S05, S24 |
| `ProgressStages(stage:progress:remaining:)` | 12 | S15 |
| `DeviceCapabilityRow(title:systemImage:status:explanation:)` | 1 | S02, S23 |
| `AccuracyBadge(millimeters:method:onInfo:)`; `method: .lidarAgreement` — “±4 mm median”, VoiceOver “Matches LiDAR” | 6, 13 | S05, S16 |
| `PillPicker(selection:options:)` — in standard and capture themes | 8, 11, 13 | S09, S12, S16 |
| `FeedbackChip(.info / .warning / .blocking, …)` + `HUDCounter(.pass / .frames / .elapsed)` | 8, 19 | S09, S12, S13 |
| `ProgressRing(_ fraction:diameter:label:)` | 8, 9 | S09 |
| `ShutterButton(.idle / .recording / .processing / .disabled, action:)` | 7, 11 | S06, S09, S12 |
| `.groupedListStyle()` · `.groupedListRow()` · `ListSectionHeader` | 6, 16 | S05, S23–S25 |
| `ActionBar` + `ActionBarItem` (glass action bar, AX: icons only + Large Content Viewer) · `glassPanel(in:)` | 13, 14 | S16, S17 |
| `AxisBadge(_ axis:filled:)` — axis color always paired with X / Y / Z (`ModelAxis`); white letter on fill, dark (`fg.onAccent`) on light-green Y | 14 | S17 |
| `ChoiceChips(selection:chips:monospaced:)` + `ChoiceChip` | 14, 15 | S17, S20 |
| `PresetCard(title:detail:systemImage:isSelected:style:action:)` — `.tile` for 2 × 2 grid, `.row` full width (“Raw data”) · `ProgressBar(value:)` | 15, 17 | S20, S28 |

Every component has a `#Preview` and a section in the gallery (`GallerySection`, 20 sections).

## Usage rules

1. **Always specify colors through tokens.** For `foregroundStyle`/`background`/`fill`, use `.token(.x)`. APIs that require a concrete `Color` (`tint`, `listRowSeparatorTint`) take `Color.token(.x)`. That helper only responds to light/dark and cannot see `captureTheme()`, so inside a capture subtree use `Color(.x, theme: tokenTheme)` from `@Environment(\.tokenTheme)`. Literals `Color(red:`, `Color(hex`, and `.font(.system(size:` are allowed only inside `Sources/LidarkaUI/Tokens/`, enforced by a test.
2. **Camera, HUD, and full-screen interruptions always use the capture theme.** Apply `.captureTheme()` at the root of the subtree; `InterruptState(style: .fullScreen)` applies it itself. Floating controls over the camera use glass: `circleIcon` and `FeedbackChip(.info)`. Under Reduce Transparency, glass falls back to solid capture `bg.elevated`.
3. **States.** `state.warning` and `state.danger` are valid for text only on `bg.primary`/`bg.elevated` (in capture, on `bg.capture`), and on `bg.secondary` only for icons. The orange fill `state.warning.fill` is always paired with `fg.onWarning`. `success` and `info` are monochrome and distinguished by their SF Symbol rather than color.
4. **Coverage and raw data.** Distinguished by luminance and pattern, with no red/green encoding. `coverage.none` and the raw data segment are rendered with `HatchPattern`.
5. **Axes.** An axis color is always paired with the letter X / Y / Z.
6. **Touch targets** ≥ 44 pt; primary camera controls ≥ 56 pt. `compact` buttons and chips draw at 32 pt tall but maintain a 44 pt hit area.
7. **Dynamic Type.** Components scale up to AX5. At accessibility sizes they reflow: banners stack vertically, `ProgressStages` switches to a list, and the `StorageMeter` legend wraps. HUD controls (`FeedbackChip`, `HUDCounter`, `circleIcon`) cap at XXXL and show Large Content Viewer for larger sizes.
8. **Reduce Motion** disables shimmer in `SkeletonCard` and press springs. **VoiceOver:** `ProgressStages` and `ProgressRing` expose a single combined label with value, and the `StorageMeter` bar and legend rows are grouped into distinct accessibility elements. A loading button announces “Loading”.
9. **Copy.** Component-owned strings (badges, stages, `InterruptKind` copy) live in `Sources/LidarkaUI/Resources/Localizable.xcstrings`: source `en`, `uk` translation. Code accesses them through `L10n`. Screen copy is passed into components as `Text` from the app's catalog. Any new key must be added simultaneously to `L10n` (and `L10n.all`) and the catalog with `uk`, or `LocalizationTests` fails. The catalog does not use the `manual` state: Xcode 27 generates symbols for manual keys and fails on keys like `%lld%%`.
10. **Cooling down without a timer.** iOS reports only the current thermal state, not a forecast, so `thermalCritical` has no button and no time promise (“We'll continue once the device cools down.”).

## Gallery

`ComponentGallery` displays every component and state. At the top are a **Light / Dark / Capture** theme picker and a Dynamic Type slider from xSmall to **AX5**. Pressed, loading, and disabled states are interactive on live buttons.

- **In the app** (Debug and TestFlight builds, `LIDARKA_INTERNAL` flag): on the home screen, open the wrench menu in the toolbar (`wrench.and.screwdriver`, “Internal tools”) and pick **Components**. Screen: `App/Internal/ComponentGalleryScreen.swift`. Not present in App Store builds.
- **In Xcode:** `#Preview` in `Packages/LidarkaUI/Sources/LidarkaUI/Gallery/ComponentGallery.swift` or any individual component's preview.

## Checks

| What | Command | Where |
|---|---|---|
| Contrast across 109 pairs, grid, radii, touch targets (`DesignTokensTests`) | `scripts/swift-linux.sh test` | Linux; also macOS in `run test` |
| Render of every gallery section × light/dark/capture × default/AX5, layout growth at AX5, catalog `uk` coverage, `AccentColor` = `accent`, `.token()` per theme, forbidden literals | `bash scripts/remote-xcode/remote-xcode.sh run test` | Simulator on the build Mac |
| App build with the package | `bash scripts/remote-xcode/remote-xcode.sh run build` | build Mac |
| Manual grep (allowed only in `Tokens/`) | `grep -rnF -e "Color(red:" -e "Color(hex" -e ".font(.system(size:" Packages/LidarkaUI/Sources` | anywhere |

`AccentColor` in `App/Assets.xcassets` must be updated together with the `accent` token; a test checks them to within 0.002.

## Deviations from the spec

- **`state.success` and `state.info` are monochrome**, rather than system-colored. The brand reserves color strictly for warnings, danger, and axes (05 · Design v1).
- **Additional tokens.** `fg.onWarning` and `state.warning.fill` are needed because orange text on a light background fails AA, so the fill and text colors are split. Metrics are named `ControlMetrics` to avoid colliding with `SwiftUI.ControlSize`.
- **Additional `.text` button style.** A borderless text button used for secondary interruption actions (“Go to library”, sheet 2). Naming it `.plain` would collide with the system style.
- **Light-mode axes** use system colors with increased contrast. Standard system green achieves only 2.1:1 on `bg.primary` (3:1 required), and red has barely 3.3:1 headroom.
