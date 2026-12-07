# Структура застосунку: модулі, екрани, дані

Як влаштований застосунок Lidarka після кроків 2 (каркас) і 4 (обробка на пристрої) MVP. Спеки: [2026-12-05-app-shell](../specs/2026-12-05-app-shell.md), [2026-12-05-processing](../specs/2026-12-05-processing.md). Екрани збираються з токенів і компонентів [дизайн-системи](design-system.md).

## Модулі

```mermaid
flowchart LR
  subgraph Core["Packages/LidarkaCore (Linux + iOS)"]
    SC["ScanCore<br/>ScanBundle · ScanManifest · ScanLibrary · DeviceCapabilities<br/>ProcessingJournal · ProcessingPolicy"]
    MC["MeshCore"]
    FC["FusionCore<br/>TSDF · атлас · сирі дані LiDAR"]
    DT["DesignTokens"]
  end
  UI["Packages/LidarkaUI<br/>токени у SwiftUI · компоненти · галерея"]
  AI["Packages/LidarkaAI<br/>Vision: маски ключових кадрів"]
  subgraph App["App/ (Lidarka, iOS)"]
    R["RootView"]
    L["Library/"]
    D["Details/"]
    O["Onboarding/"]
    S["Settings/"]
    SH["Shared/"]
    C["Capture/ · Capture/QuickLidar/"]
    P["Processing/ (черга, S15)"]
    V["Viewer/ · Edit/ · Export/ · Import/ · Model/"]
    AIA["AI/ (AI-обробка)"]
    I["Internal/ · Lab/ (лише internal-збірки)"]
    DG["Diagnostics/ (журнал, звіт)"]
  end
  DT --> UI
  SC --> App
  MC --> FC
  FC --> App
  UI --> App
  FC --> AI
  AI --> App
```

| Тека | Що там |
|---|---|
| `Packages/LidarkaCore/Sources/ScanCore` | формат скану на диску (`ScanBundle`, `ScanManifest`) і `ScanLibrary`: список, фільтр, пошук, перейменування, видалення, переобробка, очищення сирих даних, відновлення зйомки. Без Apple-фреймворків, тести на Linux |
| `Packages/LidarkaCore/Sources/ScanCore/Processing*.swift`, `USDZArchive.swift` | логіка черги обробки: журнал FIFO, паузи, коди помилок, ETA, переходи маніфесту, вміст USDZ ([processing](processing.md)) |
| `App/RootView.swift`, `App/LidarkaApp.swift` | корінь: онбординг або бібліотека, тема, `LibraryModel`, `ProcessingRunner`, `SupportStore` і `DeviceProbe` в environment; черга стежить за бібліотекою й за переднім планом |
| `App/Library/` | S04/S27: `LibraryScreen`, `LibraryModel`, мініатюри, промпти перейменування й видалення |
| `App/Details/` | S05: `ScanDetailsSheet` («Відкрити модель» веде в переглядач), «Версії моделі» (рядки `VersionsL10n` / `Versions.xcstrings`) |
| `App/Viewer/` | S16 `ModelViewerScreen` + `ViewerModel`, `ModelViewport` (RealityView, orbit-камера, жести), `SceneFactory` (entity, матеріали, світло), S21 `ARQuickLook`, рядки `ViewerL10n` / `Viewer.xcstrings`. Деталі — [viewer-export.md](viewer-export.md) |
| `App/Edit/` | S17: `EditScreen`, `EditModel` (правки й нова версія моделі), `EditOverlay` (ручки X/Y/Z) |
| `App/AI/` | «AI-обробка» в переглядачі: `AICleanupModel` (етапи, скасування, екран не гасне), `DeviceAICleanupEngine` (Vision → предмет або простір → нова версія, журнал), `AICleanupSheet`, тексти `AIText` / `AI.xcstrings` лише з `ReleaseScope.aiProcessing` ([ai-cleanup](ai-cleanup.md)) |
| `App/Export/` | S20: `ExportSheet`, `ExportModel`, `ExportPipeline` (файли, ZIP, сирі дані), `FileHandoff` (share sheet, «Файли») |
| `App/Import/` | S28: `ImportModel`, `ModelImporter` (файл → бандл), картки прогресу й помилки |
| `App/Model/` | файл моделі → `TriangleMesh`: `ModelFileLoader` (усі формати, ZIP), `ModelIOLoader` (USDZ / OBJ), `ImageCoding` (текстури, мініатюри) |
| `App/Onboarding/` | S02: три картки, рядки можливостей пристрою |
| `App/Settings/` | S23 налаштування, S24 сховище (`StorageModel`), S25 про застосунок, ліцензія й «Ліцензії бібліотек», S26 поради |
| `App/CapabilitiesView.swift` | Налаштування › «Можливості пристрою» і назви режимів / рівнів |
| `App/Shared/` | `AppSettings` (ключі), значення налаштувань, форматування, місця на диску, оголошення VoiceOver; `ScopedText` — єдине місце для рядків про вимкнені частини релізу (нижче); `IdleTimerGuard` — єдиний власник `isIdleTimerDisabled` |
| `App/Preview/SampleLibrary.swift` | зразкова бібліотека для `#Preview` і тестів; лише `DEBUG` |
| `App/Capture/` | флоу зйомки: Object Capture ([capture](capture.md)) і `QuickLidar/` — ARKit + Metal TSDF ([quick-lidar](quick-lidar.md)); контракт — `CaptureFlowView(libraryRoot:onClose:)` |
| `Packages/LidarkaCore/Sources/FusionCore` | злиття глибини без Apple-фреймворків: TSDF-еталон, marching cubes, очищення, текстурний атлас, формат сирих даних LiDAR, експорт камер. Тести на Linux |
| `Packages/LidarkaAI` | AI на пристрої поверх вбудованих моделей Apple (Vision), лише Apple-платформи: `ObjectSegmenter`, `PersonSegmenter`, `ObjectCleanupRunner` і `SpaceCleanupRunner` (обидва скасовуються), `AICleanupRunner` — один прохід Vision, маршрут, предмет або простір і текстура без зайвого ([ai-cleanup](ai-cleanup.md)); самі алгоритми — `ObjectCleanup`, `SpaceCleanup`, `CutOutTexture` у `FusionCore` |
| `App/Diagnostics/` | журнал на пристрої (`Log`, `DiagnosticsSink`), MetricKit, бортовий самописець Швидкого LiDAR, «Звіт для розробника» ([diagnostics](diagnostics.md)) |
| `Packages/LidarkaCore/Sources/ScanCore/Diagnostics*.swift`, `Sources/lidarka-replay` | формат журналу, ротація, план ZIP і короткий звіт; replay запису LiDAR на Linux |
| `App/Processing/` | черга обробки на пристрої (`ProcessingRunner`), `PhotogrammetrySession`, `BGContinuedProcessingTask`, сповіщення, S15 і кільце в тулбарі ([processing](processing.md)) |

## Екрани й навігація

```mermaid
flowchart TD
  Root{"onboarding.done?"} -->|ні| ON["S02 Онбординг"]
  ON -->|Почати / Пропустити| LIB
  Root -->|так| LIB["S04 Бібліотека<br/>(S27 без LiDAR)"]
  LIB -->|tap: готовий скан| VW["S16 Переглядач"]
  VW --> ED["S17 Редагування (full screen)"]
  VW --> EX["S20 Експорт (sheet)"]
  VW --> AR["S21 AR Quick Look"]
  LIB -->|Імпортувати · «Відкрити в Lidarka»| IMP["S28 Імпорт"] --> VW
  LIB -->|tap: інший · long-press › Деталі| DET["S05 Деталі (sheet)"]
  LIB -->|Сканувати| CAP["CaptureFlowView<br/>(full screen)"]
  LIB -->|шестерня| SET["S23 Налаштування"]
  LIB -->|кільце черги| PRC["S15 Обробка"]
  PRC -->|Доснімати| CAP
  LIB -->|банер «Звільнити»| STO
  SET --> STO["S24 Сховище"]
  SET --> CAPS["Можливості пристрою"]
  SET --> TIPS["S26 Поради"]
  SET --> ABT["S25 Про застосунок"] --> LIC["Ліцензія PolyForm Perimeter"]
  SET --> REP["Звіт для розробника<br/>(ZIP · короткий звіт)"]
  ABT --> TPL["Ліцензії бібліотек"]
  SET -->|перша секція| SUP["Підтримати проєкт<br/>(добровільна покупка)"]
  ABT --> SUP
  LIB -->|«…» › Підтримати проєкт · бейдж SUPPORTER ♥ · банер-підказка| SUP
  SUP -->|підтримувач| SFS["Для підтримувачів<br/>експериментальні функції · лист"]
  SFS --> RDM["Родмап"]
  SET -->|Знайомство| ON
  STO -->|Найбільші| DET
  DET -->|Відкрити модель| VW
```

- **Один `NavigationStack`** у бібліотеці, шлях — `[LibraryRoute]`. Налаштування й усе, що з них відкривається, — це `NavigationLink(value: LibraryRoute.…)` у тому ж стеку. Банер «Звільнити» додає `.storage` у шлях напряму.
- **Переглядач** — `LibraryRoute.viewer(id)` у тому ж стеку (системна кнопка «назад», свайп). Імпорт і демо після завершення ставлять шлях `[.viewer(id)]`.
- **Sheets:** деталі (`DetailsTarget`), «Сумісні пристрої», експорт. **Full screen:** зйомка, онбординг із Налаштувань, редагування.
- **«Звіт для розробника»** — `LibraryRoute.developerReport`, рядок у Налаштуваннях після «Про застосунок» ([diagnostics](diagnostics.md#звіт-для-розробника)).
- **Тулбар бібліотеки:** кільце черги (коли йде обробка), «Імпортувати», «…» (`LibraryMoreMenu`: «Підтримати проєкт», далі тема — Автоматично · Світла · Темна; замість сонця з аркуша 3) і шестерня. Підтримувач бачить під назвою «Скани» бейдж **SUPPORTER ♥**; тап відкриває «Для підтримувачів» ([support-purchase](support-purchase.md#для-підтримувачів)).
- **Внутрішні інструменти** (галерея компонентів, лабораторія Object Capture, звіт для розробника) — меню з ключем у тулбарі бібліотеки, лише в Debug і TestFlight (`LIDARKA_INTERNAL`); у [режимі скріншотів](screenshots.md) його немає. Білд для App Store збирається без них і падає, якщо вони там є ([релізи](releasing.md#збірка-для-app-store)).

## Обсяг релізу: `ReleaseScope`

Застосунок не обіцяє того, чого в релізі немає. `ScanCore.ReleaseScope.current` має три перемикачі: два вимкнені в 1.0, `aiProcessing` увімкнено (гейт G2, [план 1.0](../release/1.0-plan.md)):

| Перемикач | Вимкнено (1.0) | Увімкнено |
|---|---|---|
| `roomMode` | режиму «Приміщення» немає: `availability(.room)` — `.unavailable(.notInRelease)`, рядка в «Можливостях пристрою» й онбордингу немає, онбординг не обіцяє «план поверху» | RoomPlan вирішує, як раніше |
| `macApp` | без Object Capture «Об'єкт» і «Ділянка» — `.unavailable(.noObjectCapture)` («Object Capture не підтримується»), рядка «Максимум на Mac» немає, підказка точності не згадує Mac | `.captureOnly`: «знімати тут, обробляти на Mac» |
| `aiProcessing` (у 1.0 увімкнено) | «AI-обробки» немає: ні кнопки, ні перемикача в «Для підтримувачів», ні рядка про ранній доступ; AI-версії звуться «Змінена»; родмап каже «AI на пристрої, експериментально» | кнопка в переглядачі, перемикач, «Підтримувачі отримують ранній доступ до AI-обробки…» ([ai-cleanup](ai-cleanup.md)) |

Тексти, що залежать від перемикачів, живуть лише в `App/Shared/ScopedText.swift`: повертають `nil` або чесну версію, коли перемикач вимкнено. Тест `AppTests/ReleaseScopeTextTests` проходить усі String Catalogs і код застосунку та `LidarkaUI` (без `App/Internal`, `App/Lab`, прев'ю й галереї). Рядок, що згадує застосунок для Mac, план поверху чи «в розробці», має бути в `ScopedText` і не з'являтись із `.current`; інакше тест падає. Рядки AI-обробки живуть у `App/AI/AIText.swift` (значення `AIText` існує лише з `aiProcessing`) і `App/AI/AI.xcstrings`; той самий тест не пускає їх деінде. Фільтр «Кімнати» в бібліотеці й так з'являється лише тоді, коли є скани кімнат. Число «±N мм» у деталях і переглядачі показується лише тоді, коли його щось виміряло (нижче).

### Відповідність LiDAR

Для швидкого LiDAR фіналізація пише в модель `accuracyMillimetres`: медіану відстані між моделлю й записаними кадрами глибини LiDAR ([quick-lidar](quick-lidar.md)). Це збіг із сенсором, а не точність, звірена з рулеткою: сам LiDAR теж помиляється. Тому застосунок так це й називає:

| Де | Як читається |
|---|---|
| Деталі (S05) | рядок «Відповідність LiDAR» · «±4 мм медіана ⓘ»; ⓘ пояснює, що це і чим не є |
| Переглядач (S16), інфо-чип | окремий рядок «Відповідність LiDAR ±4 мм» під трикутниками й розміром файлу |
| VoiceOver | «Відповідність LiDAR, ±4 мм, медіана» |

Що означає число, вирішує `CaptureMode.accuracyMethod(of:)` (`App/Shared/ScanFormat.swift`): швидкий LiDAR → `AccuracyBadge.Method.lidarAgreement`; якість `.max` (застосунок для Mac, не в 1.0) → `.lidarAndMac`, тоді «Точність»; Object Capture на пристрої → нічого, число не показується, навіть якщо воно є в маніфесті.
- **iPad:** та сама навігація, екрани ті самі; ширини — [нижче](#ipad).

## iPad

PDF iPad-макетів не має, тож iPad — це ті самі екрани з обмеженими ширинами, без sidebar та inspector. Портрет і ландшафт (iPhone — лише портрет). Перевіряємо [скріншотами](screenshots.md): `ipad13-*` у портреті й `ipad13-landscape-*`.

**Правило:** кожна максимальна ширина (`LayoutMetrics`) більша за найширший iPhone (440 pt), тож `frame(maxWidth:)` з нею змінює лише iPad. Це перевіряє `LayoutMetricsTests`, а iPhone-скріншоти до й після зміни мають збігатися піксель у піксель.

| Що | Як на iPad | Де |
|---|---|---|
| Сітка бібліотеки (S04, S27) | стільки карток ≥ `cardMinWidth` (240 pt), скільки влазить, але не більше `gridMaxColumns` (4): 11″ портрет — 3, 13″ і ландшафт — 4; на AX-розмірах тексту картки ≥ 360 pt (2–3) | `LibraryScreen.columns`, `LayoutMetrics.gridColumns` |
| Списки (S23–S25, сховище, ліцензії, можливості, поради) | групи `listMaxWidth` (640 pt) по центру, список гортається на всю ширину | `groupedListStyle()` (`contentMargins` у regular-ширині) |
| Деталі (S05), експорт (S20), «Сумісні пристрої» | системний form sheet (~540 pt по центру): вміст уже читабельний, змін не треба | `.sheet` за замовчуванням |
| Кнопки на всю ширину | не ширші за `readableWidth` (560 pt) | `LidarkaButtonStyle`, розмір `.regular` |
| Онбординг (S02), черга обробки (S15) | колонка `readableWidth` по центру, разом із банером «Обробка триває у фоні» | `OnboardingView`, `ProcessingScreen` |
| Переглядач (S16), редагування (S17) | модель на весь екран; чип, «скинути вид» і нижня панель — колонка `readableWidth` по центру | `ModelViewerScreen.ready`, `EditScreen.editor` |
| Зйомка (S06–S12) | камера на весь екран, верхній ряд (×, «?») по кутах; банери, картка режиму, ряд шатера й нижні контроли — колонка `readableWidth`; огляд і між проходами — колонка `readableWidth` | `CaptureCameraOverlays`, `QuickLidarScreen`, `CaptureReviewViews`, `InterruptState` |

**Зйомка в симуляторі не знімається** (немає камери й LiDAR), тож для неї iPad-ландшафт перевірено лише кодом: оверлеї — `VStack` зі `Spacer`, без фіксованих висот, ARKit-прев'ю бере `interfaceOrientation` вікна. Мініатюра Швидкого LiDAR повертається за позою ключового кадру, а не за інтерфейсом, тож ландшафтний скан дає рівну картку ([правило](quick-lidar.md#сирі-дані)). Перевірити на iPad Pro.

## Дані

Файли — джерело правди. `ScanLibrary` нічого не кешує і щоразу читає теки заново. `LibraryModel` (`@MainActor @Observable`) запускає читання поза головним потоком і тримає результат для екранів.

```mermaid
sequenceDiagram
  participant App as LibraryScreen
  participant M as LibraryModel
  participant L as ScanLibrary
  participant FS as Documents/Scans
  App->>M: prepare() — перша поява
  M->>L: recoverInterruptedCaptures()
  L->>FS: capturing + кадри → captured, failure = capture-interrupted<br/>capturing без кадрів → видалити теку
  M->>L: load()
  L->>FS: читає *.scan/scan.json, рахує usage() і кадри
  L-->>M: items (новіші першими) + unreadable
  M-->>App: phase = loaded → сітка, чипи, банери
  App->>App: «Одразу камера при запуску» → CaptureFlowView
  Note over App,M: onClose зйомки · повернення на передній план · повернення з Налаштувань → refresh()
```

- **Зміни** (перейменування, видалення, переобробка, видалення сирих даних, «OK» на банері відновлення, «Зробити поточною», «Повернути оригінал», «Видалити версію») йдуть у `ScanLibrary`, після чого модель перечитує бібліотеку.
- **Версії моделі:** правка в редакторі й AI-обробка додають у `ScanManifest.models` нову версію (`<конвеєр>+edit` · `+ai-object` · `+ai-space`) і роблять її поточною (`currentModel` у `scan.json`). Переглядач, редактор і експорт беруть поточну (`LibraryScan.availableModel`); без вибору — найновішу найкращої якості. Оригінал не видаляється окремо ([ai-cleanup](ai-cleanup.md#версії-моделі)).
- **Статус → бейдж:** `capturing` / `captured` → «Тільки сирі дані», `processing` → «У черзі», `failed` → «Помилка». Для `ready` бейдж залежить від походження: `origin` = demo → «Демо», imported → «Імпортовано», модель `max` → «Максимум · Mac», інакше бейджа немає.
- **Переобробити** ставить `status = .processing` і знімає `failure`. Обробку підхоплює черга ([processing](processing.md)). Без кадрів дія недоступна.
- **Черга обробки** (`ProcessingRunner`) отримує список сканів після кожного перечитування бібліотеки, а після кожної своєї зміни маніфестів перечитує бібліотеку. Картка скану в обробці показує живий %, тулбар — кільце з кількістю сканів у черзі.
- **Сирі дані** можна видалити, лише коли файл моделі лишається, а скан не зайнятий. «Старші за 30 днів» (S24) спершу рахує dry run: кількість і байти йдуть у текст підтвердження. Під час видалення кожен скан перевіряється ще раз.
- **Мало місця:** банер з'являється, коли вільно < 2 ГБ (`volumeAvailableCapacityForImportantUsage`).
- **Нечитабельний маніфест** (битий JSON, новіша схема, чужий id) не валить список: скан лишається на диску, бібліотека показує банер із кількістю.

## Налаштування

Ключі — `App/Shared/AppSettings.swift`, значення — `App/Shared/SettingsOptions.swift`. Збережені рядки — контракт зі зйомкою й експортом, змінювати їх не можна (це перевіряє тест `SettingsOptionsTests`).

| Ключ | Значення | Пише | Читає |
|---|---|---|---|
| `onboarding.done` | `Bool` | онбординг | `RootView` |
| `capture.auto` · `capture.shotHaptics` · `capture.coverageTones` | `Bool` | Налаштування | зйомка |
| `launch.openCamera` | `Bool` | Налаштування | бібліотека (раз за запуск) |
| `processing.quality` | `on-device` · `later` | Налаштування | зйомка (S11) |
| `export.preset` | `print` · `ar-web` · `game` · `point-cloud` · `raw` | Налаштування | експорт (S20) |
| `units` | `mm` · `cm` · `m` · `in` | Налаштування | деталі, експорт |
| `appearance` | `system` · `light` · `dark` | меню теми в бібліотеці | `RootView` |

## Як додати екран

1. **Маршрут:** новий case у `LibraryRoute` і рядок у `LibraryScreen.destination(_:)`. Для модального екрана — `@State` і `.sheet` / `.fullScreenCover` там, звідки він відкривається.
2. **Вигляд** — лише з токенів і компонентів `LidarkaUI`: `.token(.x)`, `Typography`, `Spacing`, `ControlMetrics`, `LayoutMetrics`. Списки — `.groupedListStyle()` + `.groupedListRow()` + `ListSectionHeader`. Бракує компонента — додай його в `LidarkaUI` (з `#Preview` і секцією галереї), не малюй у екрані.
3. **Дані:** логіка над файлами — у `ScanCore` (тест на Linux), стан екрана — `@MainActor @Observable` модель, яка читає диск поза головним потоком.
4. **Тексти:** `Text("English source")`, переклад `uk` — у `App/Localizable.xcstrings` (кількості — plural-варіанти `one` / `few` / `many` / `other`). Назви сканів і інші дані користувача — `Text(verbatim:)`. Тест `AppStringsTests` перевіряє, що кожен ключ перекладено.
5. **Доступність:** Dynamic Type до AX5 (перевір `#Preview` з `.dynamicTypeSize(.accessibility5)`), VoiceOver-мітки й дії, Reduce Motion — анімації через `Motion` або `nil`.
6. **Preview і тести:** `#Preview` на `SampleLibrary.model()`; модель — тест у `AppTests/`.

## Тести

| Що | Де | Команда |
|---|---|---|
| `ScanLibrary`: список, фільтр, пошук, лічильники, сховище, перейменування, видалення, переобробка, очищення, відновлення | `Packages/LidarkaCore/Tests/ScanCoreTests/ScanLibraryTests.swift` | `scripts/swift-linux.sh test` |
| `LibraryModel`, `StorageModel` на зразковій бібліотеці | `AppTests/LibraryModelTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Форматування, значення налаштувань, рядки `en` / `uk` | `AppTests/AppShellTests.swift` | те саме |
| Черга обробки: журнал, паузи, коди, ETA, переходи (Linux) і `ProcessingRunner` з фейковим рушієм (Simulator) | `ScanCoreTests/Processing*Tests.swift`, `AppTests/ProcessingRunnerTests.swift` | обидві команди вище |
| Переглядач, експорт, імпорт, рядки `Viewer` | `AppTests/ViewerExportTests.swift`, `AppTests/ViewerStringsTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Журнал, звіт для розробника, replay (Linux) і ZIP, черга запису, самописець (Simulator) | `ScanCoreTests/Diagnostics*Tests.swift`, `FusionCoreTests/PoseJumpTests.swift`, `AppTests/DiagnosticsTests.swift` | обидві команди вище; читач — `node --test scripts/diag/report.test.cjs` |
| Обсяг релізу: режими, рядки каталогів і коду | `ScanCoreTests/DeviceCapabilitiesTests.swift`, `AppTests/ReleaseScopeTextTests.swift` | обидві команди вище |
| Екран не гасне: причини, черга, пауза, фон | `AppTests/IdleTimerGuardTests.swift`, `AppTests/ProcessingRunnerTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| AI-обробка й версії: доступ, версії (Linux), текстура без кімнати (Linux і Mac), модель обробки зі скриптовим рушієм, рядки `AI` / `Versions` (Simulator) | `ScanCoreTests/ModelVersionsTests.swift`, `FusionCoreTests/CutOutTextureTests.swift`, `LidarkaAITests/AICleanupTextureTests.swift`, `AppTests/AICleanupTests.swift` | обидві команди вище |

Важкі синтетичні тести FusionCore (`.tags(.heavy)`) Linux проганяє завжди, а Mac — лише з `run test --full` ([тести на Mac](remote-builds.md#тести-на-mac)).

## Ще не зроблено

- **Обробка:** дозйомка в той самий скан (зараз «Доснімати» відкриває нову зйомку), власна Live Activity, deep link зі сповіщення. Див. [processing](processing.md).
- **Mac-компаньйон** і **режим «Приміщення»** — за `ReleaseScope` ([вище](#обсяг-релізу-releasescope)): дії «Обробити на Mac» сховані, рядків про Mac і план поверху в інтерфейсі немає. Коли щось із цього з'явиться: увімкнути перемикач, переглянути тексти в `ScopedText` і прогнати `ReleaseScopeTextTests`.
- **Посилання в «Про застосунок»** («Код на GitHub», контриб'ютори, повідомити про проблему) з'являться, щойно буде публічний репозиторій: досить задати URL в `AboutScreen.Links.current`. «Підтримати проєкт» уже є: це добровільна покупка ([support-purchase](support-purchase.md)).
- **Сортування й multi-select** бібліотеки, iPad sidebar / inspector. Обмеження переглядача, експорту й імпорту описані в [viewer-export.md](viewer-export.md#обмеження).
