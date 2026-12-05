# Spec · Дизайн-система в коді (крок 1 MVP)

> 2026-12-05 · джерела: [05 · Дизайн v1](../05-design-review.md), [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), [ТЗ §9–§11](../03-design-brief.md).

**Мета:** кожен екран MVP складається з готових токенів і компонентів. У коді екранів немає жодного довільного кольору, шрифту чи відступу.

**Не входить:** самі екрани (крок 2+); компоненти переглядача й експорту (`PresetCard`, `FormatRow`, `LiveEstimate`, `ChecklistRow`, `Gizmo3D`, `MeasurePin`) — це крок 5 і v1.0; Mac-компаньйон.

## Архітектура

```mermaid
flowchart LR
  T["DesignTokens<br/>(LidarkaCore, Foundation-only)<br/>кольори light/dark/capture · відступи · радіуси · WCAG-контраст"] --> UI["LidarkaUI<br/>(окремий пакет, SwiftUI)<br/>Color/Font-мапінг · компоненти · галерея"]
  UI --> APP["Lidarka (app)<br/>екрани з кроку 2"]
  T -. тести на Linux .-> L[scripts/swift-linux.sh test]
  UI -. тести на симуляторі .-> M[remote-xcode run test]
```

- **`DesignTokens`** — новий портабельний target у `Packages/LidarkaCore`. Містить значення токенів як дані (sRGB), відступи й радіуси, а також функцію контрасту WCAG 2.x. Тестується на Linux. Пізніше його ж візьме Mac-компаньйон.
- **`LidarkaUI`** — новий пакет `Packages/LidarkaUI`. Мапить токени в SwiftUI (`Color`, `Font`, `ShapeStyle`), містить компоненти та галерею. Може бути лише для iOS, якщо так простіше (`UIColor(dynamicProvider:)`).
- **Додаток** підключає `LidarkaUI` через `project.yml`. Тести пакета входять у схему `Lidarka`.

## Токени

Значення беремо з PDF. Частину вже заміряно в [05 §Токени](../05-design-review.md); решту знімаємо так само: `pdftoppm -r 144` + `magick … -format '%[hex:p{x,y}]'`. Кожне значення документуємо з аркушем, звідки воно взяте.

| Група | Токени | Примітки |
|---|---|---|
| Фони | `bg.primary` · `bg.secondary` · `bg.elevated` · `bg.capture` | capture — завжди темний |
| Текст | `fg.primary` · `fg.secondary` · `fg.tertiary` · `fg.onAccent` | AA: ≥ 4.5:1 на своїх фонах |
| Акцент | `accent` · `accent.pressed` | монохром: `#171717` / `#F8F8F6`; синхронно з `AccentColor` в Assets |
| Лінії | `separator` · `stroke.subtle` | |
| Семантика | `state.warning` · `state.danger` · `state.success` · `state.info` | на базі системних; помаранчевий — з **темним** текстом |
| Покриття | `coverage.good` · `coverage.partial` · `coverage.none` | яскравість + патерн (none — штрихування), без червоного й зеленого |
| Осі | `axis.x` · `axis.y` · `axis.z` | системні red / green / blue; літери X / Y / Z обов'язкові |

**Теми:** Light, Dark, Capture. Capture завжди темна, з максимальним контрастом над камерою.
**Відступи:** база 4 pt; поля екрана 16 / 20 pt. **Радіуси:** картки 20–24 pt, кнопки — capsule.
**Типографіка:**
- системні text styles з Dynamic Type; заголовки — `largeTitle` bold, як «Скани»;
- числа — `monospacedDigit()`; технічні значення (трикутники, формати, версія пайплайна) — SF Mono;
- довільних кеглів немає.

## Компоненти

Кожен компонент має:
- варіанти й стани: default / pressed / disabled / loading;
- light, dark і capture, де це доречно;
- коректну роботу до AX5 (HUD — до XXXL);
- VoiceOver-мітки;
- `#Preview` і місце в галереї.

| Компонент | Аркуш PDF | Для екранів |
|---|---|---|
| Кнопки: `primary` (capsule, accent) · `secondary` · `destructive` (текст) · `circleIcon` (44 pt; glass-варіант над камерою) | 1, 2, 9, 16 | усі |
| `ScanButton` — плаваюча капсула «Сканувати» | 3 | S04 |
| `FilterChipBar` — горизонтальні чипи з лічильником («Усі · 24») | 3 | S04 |
| `ScanCard` + `StatusBadge` (обробляється N %, Максимум · Mac, тільки сирі дані — пунктир, помилка, імпорт, демо) + смужка прогресу | 3, 5 | S04, S27 |
| `Banner` (info / warning / success / danger; заголовок, підзаголовок, дія) | 5, 9 | S04, S27, S29 |
| `EmptyState` (ілюстрація + заголовок + текст + дія) | 5 | S04, S27 |
| `SkeletonCard` (без shimmer при Reduce Motion) | 5 | S04 |
| `InterruptState` — повноекранний і рядковий варіанти, плюс каталог `InterruptKind` з текстами | 9, 17 | S03, S29 |
| `StorageMeter` — сегменти + легенда; сирі дані заштриховані | 6, 16 | S05, S24 |
| `ProgressStages` — Кадри · Реконструкція · Текстури · Збереження; % і ETA | 12 | S15 |
| `DeviceCapabilityRow` — ✓ / «частково» / недоступно + пояснення | 1 | S02, S23 |
| `AccuracyBadge` — «±2 мм» + метод + info | 6, 13 | S05, S16 |
| `PillPicker` — сегментований вибір (Авто/Ручна, Текстура/Глина/Сітка/Точність) у світлому й capture-стилі | 8, 11, 13 | S09, S12, S16 |
| `FeedbackChip` (info glass / warning помаранчевий / blocking) і `HUDCounter` («Прохід 1 з 3», «84 / 200») | 8, 19 | S09, S12, S13 |
| `ProgressRing` — кільце з % моноширинними цифрами | 8, 9 | S09 |
| `ShutterButton` — idle / recording / processing / disabled | 7, 11 | S06, S09, S12 |
| Стиль груп списків (`insetGrouped` на токенах) | 6, 16 | S05, S23–S25 |

**Тексти `InterruptKind`** (en + uk) беремо з аркуша 17, з правкою 05 №1. Для охолодження: без таймера — «Продовжимо, щойно пристрій охолоне». Набір станів: дзвінок, нагрів (`serious`-банер і `critical`-пауза), низький заряд, мало місця, обробку перервано, файл пошкоджено, трекінг втрачено, камера зайнята, немає доступу до камери.

**Галерея** (`ComponentGallery` у `LidarkaUI`) показує всі компоненти й стани. У ній є перемикачі light / dark / capture і Dynamic Type аж до AX5. Відкривається з додатка через `App/Internal/ComponentGalleryScreen.swift` → меню внутрішніх інструментів у TestFlight-збірках.

## Локалізація і доступність

- Тексти компонентів лежать у String Catalog пакета: source `en`, переклад `uk`. Тест перевіряє, що кожен ключ має `uk`.
- Контраст перевіряють тести `DesignTokens` для кожної пари текст / фон у light, dark і capture: текст ≥ 4.5:1, UI-елементи ≥ 3:1.
- Reduce Motion вимикає анімації та shimmer. Reduce Transparency замінює glass суцільними підкладками.
- Тач-цілі ≥ 44 pt; основні дії в камері ≥ 56 pt.

## Перевірка й приймання

1. `scripts/swift-linux.sh test` зелений; тести `DesignTokens` проходять на Linux.
2. `bash scripts/remote-xcode/remote-xcode.sh run build` і `run test` — exit 0. Тести `LidarkaUI` рендерять кожну секцію галереї через `ImageRenderer` у light і dark, на розмірі за замовчуванням і на AX5: без крешу, ненульовий розмір.
3. Перевірка grep: у `Packages/LidarkaUI/Sources` немає `Color(red:`, `Color(hex`, `.font(.system(size:` поза модулем токенів.
4. Документація: [`docs/dev/design-system.md`](../dev/design-system.md) — токени з джерелом значення, таблиця компонентів → екрани, правила використання, як відкрити галерею.

## План

1. **`DesignTokens`, TDD на Linux.** Спершу тести, потім код:
   - `Contrast`: відомі пари (чорне/біле = 21:1, однакові = 1:1, `#767676` на білому ≈ 4.54:1);
   - матриця пар текст/фон і UI/фон для light, dark і capture → палітра (значення з PDF, решта виведена до AA);
   - сітка: кратність 4 pt, тач-цілі ≥ 44 / 56 pt, радіуси карток 20–24 pt.
2. **Каркас `LidarkaUI`.** `Package.swift` (лише iOS), мапінг токенів (`.token(_:)` як `ShapeStyle`, `Color`, `Typography`, `captureTheme()`), String Catalog (`en` → `uk`) і тест покриття `uk`.
3. **Компоненти в порядку залежностей:** кнопки → `StatusBadge` → `ScanCard` / `SkeletonCard` → `FilterChipBar` → `ScanButton` → `Banner` → `EmptyState` → `InterruptKind` / `InterruptState` → `StorageMeter` → `ProgressStages` → `DeviceCapabilityRow` → `AccuracyBadge` → `PillPicker` → `FeedbackChip` / `HUDCounter` → `ProgressRing` → `ShutterButton` → стиль груп списків. Кожен — з `#Preview` і секцією галереї.
4. **`ComponentGallery`** і тест рендеру: кожна секція × light / dark / capture × default / AX5. `ComponentGalleryScreen` у застосунку відкриває галерею.
5. **Інтеграція.** `project.yml`, [`docs/dev/design-system.md`](../dev/design-system.md), grep-перевірка (ще й тестом), Mac `run build` і `run test`.
