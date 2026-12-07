# Дизайн-система в коді: `DesignTokens` + `LidarkaUI`

Екрани Lidarka збираються лише з токенів і компонентів цієї системи. У коді екрана немає довільних кольорів, кеглів і відступів: колір береться з `ColorToken`, шрифт з `Typography`, відступ з `Spacing`. Спека: [2026-12-05-design-system](../specs/2026-12-05-design-system.md). Джерело значень: [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) і [05 · Дизайн v1](../05-design-review.md).

```mermaid
flowchart LR
  PDF["design/lidarka-design-v1.pdf<br/>аркуші 1–19"] -->|"заміри: pdftoppm + magick"| T
  T["DesignTokens<br/>Packages/LidarkaCore · Foundation-only<br/>ColorToken · Theme · Contrast · Spacing · Radius · ControlMetrics · Elevation"]
  T --> UI["LidarkaUI<br/>Packages/LidarkaUI · iOS 26 · SwiftUI<br/>.token() · captureTheme() · Typography · компоненти · ComponentGallery · String Catalog en/uk"]
  UI --> APP["Lidarka (app)<br/>екрани · App/Internal/ComponentGalleryScreen"]
  T -. "scripts/swift-linux.sh test" .-> L["контраст WCAG, сітка, радіуси"]
  UI -. "remote-xcode run test" .-> M["рендер галереї, uk-покриття, AccentColor, grep"]
```

- **`DesignTokens`** — target у `Packages/LidarkaCore`. Значення токенів як дані (sRGB), а також метрики й контраст WCAG 2.x. Тестується на Linux. Згодом знадобиться Mac-компаньйону.
- **`LidarkaUI`** — пакет `Packages/LidarkaUI`, лише iOS. Перетворює токени на `ShapeStyle`/`Color`/`Font` і містить компоненти, галерею та String Catalog. Він реекспортує `DesignTokens`, тож екранам досить `import LidarkaUI`.

## Швидкий старт

```swift
import LidarkaUI
import SwiftUI

struct ScansHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            Text("Скани").font(Typography.largeTitle)
                .foregroundStyle(.token(.fgPrimary))
            Text("248 316").font(Typography.mono).monospacedDigit()
                .foregroundStyle(.token(.fgSecondary))
            Button("Сканувати") {}.buttonStyle(.primary)
        }
        .padding(Spacing.screenMargin)
        .background(.token(.bgPrimary))
    }
}

// Камера й повноекранні стани: тема capture для всього піддерева.
CaptureScreen().captureTheme()
```

## Токени

### Теми

| `Theme` | Коли | Як вмикається |
|---|---|---|
| `light` | системна світла | автоматично з `colorScheme` |
| `dark` | системна темна | автоматично з `colorScheme` |
| `capture` | камера, HUD, повноекранні переривання; завжди темна | `.captureTheme()` на піддереві (заодно ставить `colorScheme = .dark`) |

Поточну тему компоненти читають з `EnvironmentValues.tokenTheme`.

### Кольори

Значення знято з PDF так: `pdftoppm -r 144` (1 pt кадру 402 pt = 1.5 px), потім `magick <page>.png -format '%[hex:p{x,y}]' info:` у точці заливки. «Виведено» означає, що в макеті такого значення немає: його підібрано до найближчого кроку, який проходить WCAG AA у матриці `ContrastRequirement.all`.

| Токен | Light | Dark | Capture | Джерело |
|---|---|---|---|---|
| `bg.primary` | `#F8F8F6` | `#0F0F0F` | `#1A1A18` | арк. 3 / 4 / 2, 17 |
| `bg.secondary` | `#EFF0EB` | `#171717` | `#3D3D3B` | арк. 3 / 4 / 8 (доріжка pill) |
| `bg.elevated` | `#FFFFFF` | `#1F1F1D` | `#30302E` | арк. 3 / 4 / 9 (secondary-кнопка) |
| `bg.capture` | `#1A1A18` | `#1A1A18` | `#1A1A18` | арк. 2, 17: підкладка камери й переривань |
| `fg.primary` | `#171717` | `#F8F8F6` | `#FFFFFF` | арк. 1, 3, 16 / 4 / 8, 9, 17 |
| `fg.secondary` | `#61615F` | `#A3A49F` | `#C4C4C2` | арк. 1, 3, 16 / 4 / 17 |
| `fg.tertiary` | `#6B6B68` | `#8A8B86` | `#A9A9A7` | light і dark виведено (AA на `bg.secondary`); capture — арк. 9 |
| `fg.onAccent` | `#FFFFFF` | `#171717` | `#171717` | арк. 1, 3 / 4 / 9 |
| `fg.onWarning` | `#171717` | `#171717` | `#171717` | арк. 8, 19: темний текст на помаранчевому |
| `accent` | `#171717` | `#F8F8F6` | `#FFFFFF` | арк. 1, 3 / 4 / 2, 9; light і dark = `AccentColor` |
| `accent.pressed` | `#3A3A38` | `#D6D6D3` | `#D6D6D3` | виведено: крок до поверхні |
| `separator` | `#E7E7E7` | `#393937` | `#474745` | арк. 12, 16 / 4 (доріжка прогресу) / виведено |
| `stroke.subtle` | `#D3D4CE` | `#4A4A47` | `#575852` | арк. 16 (сегмент кешу) / виведено / арк. 8 (glass-чип) |
| `state.warning` | `#C33607` | `#F2980E` | `#F2980E` | арк. 17 / 8 / 8 |
| `state.warning.fill` | `#F2980E` | `#F2980E` | `#F2980E` | арк. 8, 19: чип «Повільніше» |
| `state.danger` | `#C90618` | `#F34942` | `#FC423B` | арк. 3, 17 / 4 / 9 |
| `state.success` | `#171717` | `#F8F8F6` | `#FFFFFF` | монохром (бренд) |
| `state.info` | `#171717` | `#F8F8F6` | `#FFFFFF` | монохром (бренд) |
| `coverage.good` | `#EFEFEF` | = | = | арк. 11, легенда «знято» |
| `coverage.partial` | `#959691` | = | = | арк. 11, «частково» |
| `coverage.none` | `#A5A6A0` | = | = | арк. 11, «немає» (штрихування) |
| `axis.x` | `#D70015` | `#EE4A41` | `#EE4A41` | dark/capture — арк. 14; light — системний red зі збільшеним контрастом |
| `axis.y` | `#248A3D` | `#2FD159` | `#2FD159` | те саме, green |
| `axis.z` | `#0040DD` | `#0985FE` | `#0985FE` | те саме, blue |

**Контраст.** Тест `PaletteTests` проганяє `ContrastRequirement.all`: 109 пар у трьох темах. Текст має бути ≥ 4.5:1, UI-елементи й іконки ≥ 3:1. Матриця визначає, де токен можна застосовувати:

| Токен | Текст (≥ 4.5) на | Лише UI/іконки (≥ 3) на |
|---|---|---|
| `fg.primary` / `secondary` / `tertiary` | `bg.primary`, `bg.secondary`, `bg.elevated`; у capture ще й `bg.capture` | — |
| `fg.onAccent` | `accent`, `accent.pressed` | — |
| `fg.onWarning` | `state.warning.fill` | — |
| `accent` | — | усі поверхні |
| `state.*` | light/dark: `bg.primary`, `bg.elevated`; capture: `bg.primary`, `bg.capture` | light/dark: `bg.secondary`; capture: `bg.secondary`, `bg.elevated` |
| `coverage.*` | — | `bg.capture` (тема capture) |
| `axis.*` | — | `bg.primary`, `bg.elevated` |

Новий токен або нова пара фон/текст означає новий рядок у `ContrastRequirement.all`, а лише потім використання в UI.

### Відступи, радіуси, розміри

| Група | Токени | Значення, pt | Джерело |
|---|---|---|---|
| `Spacing` | `x1` · `x2` · `x3` · `x4` · `x5` · `x6` · `x8` · `x10` · `x12` | 4 · 8 · 12 · 16 · 20 · 24 · 32 · 40 · 48 | сітка 4 pt (ТЗ §10.3) |
| | `screenMargin` · `screenMarginWide` · `screenMarginPad` | 16 · 20 · 24 | арк. 3; ТЗ |
| | `cardPadding` · `gridGap` | 12 · 12 | арк. 3 |
| `Radius` | `card` · `panel` · `thumbnail` · `swatch` | 20 · 28 · 14 · 3 | арк. 3 (≈ 21) · 9 · 12 · легенди |
| `ControlMetrics` | `touchTarget` · `captureTouchTarget` | 44 · 56 | HIG; ТЗ §10.3 |
| | `circleIcon` · `buttonHeight` · `compactHeight` · `scanButtonHeight` | 44 · 52 · 32 (тач-зона 44) · 64 | арк. 2, 3, 9 · 1 · 3, 5 · 3 |
| | `shutter` · `progressRing` · `progressRingSmall` | 80 · 76 · 36 | арк. 7 · 8 · 3 |
| | `heroIcon` · `illustration` | 72 · 120 | арк. 2, 17 · 5 |
| | `progressBar` · `storageBar` · `ringStroke` | 4 · 12 · 4 | арк. 3, 12 · 16 · 8 |
| | `hatchSpacing` · `hatchLineWidth` | 4 · 1.5 | арк. 6, 11, 16 |
| `Elevation` | `raised` · `floating` | чорний 8 % r8 y2 · 18 % r16 y6 | арк. 3 (кнопка-сонце · «Сканувати») |

Кнопки, чипи й бейджі мають форму `Capsule`, тому радіуса для них немає. Значення типу `Double`: SwiftUI сам перетворює їх на `CGFloat`.

### Типографіка й рух

| `Typography` | Text style | Де |
|---|---|---|
| `largeTitle` | `.largeTitle` bold | заголовки екранів («Скани», арк. 3) |
| `title2`, `title3` | bold | заголовки секцій, порожніх станів і переривань (арк. 5, 17) |
| `headline` | `.headline` | назви карток, кнопки |
| `body`, `callout`, `subheadline` | системні | тексти |
| `subheadlineEmphasized` | `.subheadline` semibold | чипи, заголовки банерів, сегменти |
| `footnote`, `footnoteEmphasized` | `.footnote` / semibold | мета карток / бейджі |
| `caption`, `captionEmphasized` | `.caption` / semibold | підписи етапів, легенди |
| `mono`, `monoFootnote` | SF Mono, `.body` / `.footnote` | технічні значення: трикутники, формати, версія пайплайна (арк. 6) |

Числа завжди пишемо з `.monospacedDigit()`. Анімації беруть `Motion.standard` (`.smooth`), `Motion.snappy` або `Motion.shimmer`. Під Reduce Motion замість анімації передаємо `nil`.

## Компоненти → екрани

| Компонент (API) | Аркуш PDF | Екрани |
|---|---|---|
| `LidarkaButtonStyle`: `.primary` · `.secondary` (`size: .compact`, `isLoading:`) · `.destructive` · `.text` · `.circleIcon` (glass над камерою) | 1, 2, 9, 16 | усі |
| `ScanButton(.scan / .importModels)` — плаваюча капсула | 3 | S04 |
| `FilterChipBar(selection:chips:)` + `FilterChip(id:title:count:)` | 3 | S04 |
| `ScanCard(title:meta:status:progress:preview:)` + `StatusBadge` + `SkeletonCard` | 3, 5 | S04, S27 |
| `Banner(.info / .warning / .success / .danger, title:message:…, onClose:)` — з `onClose` має × («Закрити») | 5, 9 | S04, S27, S29, «Підтримати проєкт» |
| `EmptyState(title:message:illustration:actions:)`, `LidarDotsIllustration` | 5 | S04, S27 |
| `InterruptState(_ kind:, style: .fullScreen / .row, …)` + каталог `InterruptKind` | 2, 9, 17 | S03, S29 |
| `StorageMeter(segments:capacity:legend:)` — сирі дані заштриховані (`HatchPattern`) | 6, 16 | S05, S24 |
| `ProgressStages(stage:progress:remaining:)` | 12 | S15 |
| `DeviceCapabilityRow(title:systemImage:status:explanation:)` | 1 | S02, S23 |
| `AccuracyBadge(millimeters:method:onInfo:)`; `method: .lidarAgreement` — «±4 мм медіана», VoiceOver «Відповідність LiDAR» | 6, 13 | S05, S16 |
| `PillPicker(selection:options:)` — у звичайній і capture-темі | 8, 11, 13 | S09, S12, S16 |
| `FeedbackChip(.info / .warning / .blocking, …)` + `HUDCounter(.pass / .frames / .elapsed)` | 8, 19 | S09, S12, S13 |
| `ProgressRing(_ fraction:diameter:label:)` | 8, 9 | S09 |
| `ShutterButton(.idle / .recording / .processing / .disabled, action:)` | 7, 11 | S06, S09, S12 |
| `.groupedListStyle()` · `.groupedListRow()` · `ListSectionHeader` | 6, 16 | S05, S23–S25 |
| `ActionBar` + `ActionBarItem` (glass-панель дій, AX: лише іконки + Large Content Viewer) · `glassPanel(in:)` | 13, 14 | S16, S17 |
| `AxisBadge(_ axis:filled:)` — колір осі завжди з літерою X / Y / Z (`ModelAxis`); на заливці літера біла, на світло-зеленій Y — темна (`fg.onAccent`) | 14 | S17 |
| `ChoiceChips(selection:chips:monospaced:)` + `ChoiceChip` | 14, 15 | S17, S20 |
| `PresetCard(title:detail:systemImage:isSelected:style:action:)` — `.tile` для сітки 2 × 2, `.row` на всю ширину («Сирі дані») · `ProgressBar(value:)` | 15, 17 | S20, S28 |

Кожен компонент має `#Preview` і секцію в галереї (`GallerySection`, 20 секцій).

## Правила використання

1. **Колір задаємо лише через токен.** Для `foregroundStyle`/`background`/`fill` пишемо `.token(.x)`. API, що приймають саме `Color` (`tint`, `listRowSeparatorTint`), отримують `Color.token(.x)`. Він враховує лише light/dark і не бачить `captureTheme()`, тому в capture-піддереві беремо `Color(.x, theme: tokenTheme)` з `@Environment(\.tokenTheme)`. Літерали `Color(red:`, `Color(hex`, `.font(.system(size:` дозволені тільки в `Sources/LidarkaUI/Tokens/`, і це перевіряє тест.
2. **Камера, HUD і повноекранні переривання завжди йдуть у темі capture.** На корені піддерева ставимо `.captureTheme()`, а `InterruptState(style: .fullScreen)` робить це сам. Плаваючі контроли над камерою використовують glass: `circleIcon` і `FeedbackChip(.info)`. Під Reduce Transparency glass замінюється суцільним capture-`bg.elevated`.
3. **Стани.** `state.warning` і `state.danger` придатні для тексту лише на `bg.primary`/`bg.elevated` (у capture — на `bg.capture`), а на `bg.secondary` лише для іконок. Помаранчева заливка `state.warning.fill` завжди йде з `fg.onWarning`. `success` і `info` монохромні, і їх розрізняє символ (SF Symbol), а не колір.
4. **Покриття й сирі дані.** Розрізняються яскравістю та патерном, без червоного й зеленого. `coverage.none` і сегмент сирих даних малюються через `HatchPattern`.
5. **Осі.** Колір осі завжди йде разом із літерою X / Y / Z.
6. **Тач-цілі** ≥ 44 pt, основні дії в камері ≥ 56 pt. `compact`-кнопки й чипи малюються висотою 32 pt, але тач-зону мають 44 pt.
7. **Dynamic Type.** Компоненти працюють аж до AX5. На великих розмірах вони перебудовуються: банер стає вертикальним, `ProgressStages` переходить на список, легенда `StorageMeter` переноситься. HUD (`FeedbackChip`, `HUDCounter`, `circleIcon`) обмежено XXXL, а для більших розмірів показується Large Content Viewer.
8. **Reduce Motion** вимикає shimmer у `SkeletonCard` і пружини натискання. **VoiceOver:** `ProgressStages` і `ProgressRing` віддають одну мітку зі значенням, а смуга й рядки легенди `StorageMeter` об'єднані в окремі елементи. Стан loading кнопки озвучується як «Завантаження».
9. **Тексти.** Копірайт компонентів (бейджі, етапи, тексти `InterruptKind`) зберігається в `Sources/LidarkaUI/Resources/Localizable.xcstrings`: source `en`, переклад `uk`. Код звертається до нього через `L10n`. Тексти екранів компоненти приймають як `Text`, і вони лежать у каталозі застосунку. Новий ключ додаємо одночасно в `L10n` (і в `L10n.all`) та в каталог з `uk`, інакше впаде `LocalizationTests`. Каталог не має стану `manual`: Xcode 27 генерує символи для manual-ключів і падає на ключах на кшталт `%lld%%`.
10. **Охолодження без таймера.** iOS віддає лише стан нагріву, а не прогноз, тому `thermalCritical` не має кнопки й обіцянки часу («Продовжимо, щойно пристрій охолоне»).

## Галерея

`ComponentGallery` показує всі компоненти й стани. Угорі є перемикач **Light / Dark / Capture** і повзунок Dynamic Type від xSmall до **AX5**. Натискання, loading і disabled видно на живих кнопках.

- **У застосунку** (Debug і TestFlight-збірки, прапорець `LIDARKA_INTERNAL`): на головному екрані відкрийте меню-ключ у тулбарі (`wrench.and.screwdriver`, «Internal tools») і виберіть **Components**. Екран: `App/Internal/ComponentGalleryScreen.swift`. У App Store-збірках меню немає.
- **У Xcode:** `#Preview` у `Packages/LidarkaUI/Sources/LidarkaUI/Gallery/ComponentGallery.swift` або preview окремого компонента.

## Перевірки

| Що | Команда | Де |
|---|---|---|
| Контраст 109 пар, сітка, радіуси, тач-цілі (`DesignTokensTests`) | `scripts/swift-linux.sh test` | Linux; також macOS у `run test` |
| Рендер кожної секції галереї × light/dark/capture × default/AX5, ріст макета на AX5, `uk`-покриття каталогу, `AccentColor` = `accent`, `.token()` за темою, заборонені літерали | `bash scripts/remote-xcode/remote-xcode.sh run test` | симулятор на build-Mac |
| Збірка застосунку з пакетом | `bash scripts/remote-xcode/remote-xcode.sh run build` | build-Mac |
| Grep вручну (дозволено лише в `Tokens/`) | `grep -rnF -e "Color(red:" -e "Color(hex" -e ".font(.system(size:" Packages/LidarkaUI/Sources` | будь-де |

`AccentColor` в `App/Assets.xcassets` змінюється лише разом із токеном `accent`, і тест звіряє їх з точністю 0.002.

## Відхилення від спеки

- **`state.success` і `state.info` монохромні**, а не «на базі системних». Бренд залишає колір лише для попередження, небезпеки й осей (05 · Дизайн v1).
- **Додаткові токени.** `fg.onWarning` і `state.warning.fill` потрібні, бо помаранчевий як текст на світлому фоні не проходить AA, тому заливка й текстовий колір розведені. Метрики названо `ControlMetrics`, щоб не конфліктувати зі `SwiftUI.ControlSize`.
- **Додатковий стиль кнопки `.text`.** Це текстова кнопка без підкладки, яку використовує друга дія переривань («До бібліотеки», арк. 2). Назва `.plain` конфліктувала б із системним стилем.
- **Осі в light** використовують системні кольори зі збільшеним контрастом. Звичайний системний green дає лише 2.1:1 на `bg.primary` (потрібно 3:1), а red має запас усього 3.3:1.
