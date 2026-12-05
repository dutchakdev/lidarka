# 02 · План продукту і технічна стратегія

> Назва — **Lidarka** (рішення 2026-12-05, [04 · Назва](04-naming.md)). Станом на 2026-12-05. База: [01 · Конкурентний аналіз](01-competitive-analysis.md).

## 1. Бачення

**Найкращий безкоштовний 3D-сканер для iPhone та iPad.** Повністю open source, усе на пристрої, без акаунтів і реклами. Знімаєш і отримуєш придатний файл: для друку, AR, гри чи CAD.

Ми не конкуруємо ціною, бо в нас вона нульова. Конкуруємо **якістю результату, швидкістю, довірою і повагою до даних**.

## 2. Принципи (незмінні)

| # | Принцип | Що це означає на практиці |
|---|---|---|
| P1 | **100% безкоштовно** | Ні IAP, ні підписок, ні реклами, ні водяних знаків, ні лімітів на скани чи експорт. |
| P2 | **Open source** | Код під Apache-2.0, залежності лише permissive (MIT/BSD/Apache). Збірка з вихідного коду однією командою. |
| P3 | **Local-first, privacy-first** | Обробка на пристрої (або на власному Mac користувача). Без акаунта, без аналітики, у App Store мітка «Data Not Collected». |
| P4 | **Швидкість і ефективність** | Native Swift 6 + Metal + Neural Engine. Бюджети продуктивності закріплені в CI (див. §8). |
| P5 | **Максимальне покриття LiDAR-пристроїв** | Від iPad Pro 2020 та iPhone 12 Pro до найновіших. Де системний API недоступний — власний пайплайн. |
| P6 | **Скан не губиться ніколи** | Сирі дані зберігаються й переобробляються. Повний експорт проєкту. Відкриті формати. |
| P7 | **Чесність** | Показуємо реальну точність (±мм), позначаємо обмеження режимів, не перебільшуємо. |
| P8 | **Native iOS** | Liquid Glass, SF Symbols, Dynamic Type, VoiceOver, Shortcuts. Виглядає й поводиться як застосунок від Apple. |

## 3. Користувачі та сценарії

| Персона | Що сканує | Що потрібно на виході | Пріоритет |
|---|---|---|---|
| **Мейкер / 3D-друк** | запчастини, кріплення, фігурки, репліки | watertight STL/3MF, правильний масштаб у мм, пласка основа | **P0** |
| **Продавець / малий бізнес** | товари для сайту чи маркетплейсу | USDZ/GLB для AR і веб, чистий фон, легкий файл | **P0** |
| **Колекціонер / спадщина / освіта** | статуетки, артефакти, рослини, скам'янілості | текстурований меш, архівний формат, нотатки | P1 |
| **DIY / ремонт** | кімнати, меблі, ніші | план, розміри, OBJ/USDZ кімнати | P1 |
| **Креатор / геймдев / VFX** | реквізит, поверхні, сцени | GLB/FBX-сумісний меш, splat, сирі дані для desktop | P1 |
| **Дослідник / ентузіаст** | будь-що | сирі RGB-D + пози (COLMAP/Nerfstudio) | P2 |

**Головний JTBD (north star):** *«Я поклав предмет на стіл і за 5 хвилин маю модель, яку можна надрукувати або показати в AR у правильному масштабі»*.

## 4. Режими сканування

| Режим | Для чого | Технологія | Обробка |
|---|---|---|---|
| **Об'єкт** (головний) | предмети 5 см – 1 м | RealityKit Object Capture: керована зйомка, проходи з перевертанням для дна, LiDAR-масштаб | на пристрої `.reduced` → опційно Mac `.full/.raw` |
| **Швидкий LiDAR** | великі об'єкти, меблі, люди, авто, сцени; **fallback для всіх LiDAR-пристроїв** | власний Metal-пайплайн: ARKit depth + пози → TSDF-фьюжн → меш → текстура з ключових кадрів | на пристрої, у реальному часі |
| **Ділянка** (Area) | рельєф, стовбури, стіни, фрагменти поверхні | Object Capture area mode (без bbox) | як Об'єкт |
| **Приміщення** | кімнати, квартира, план | RoomPlan (параметрика) + паралельний LiDAR-меш і кадри в тій самій `ARSession` | на пристрої |
| **Splat** (v2) | фотореалістичні сцени для перегляду й шерингу | кадри + пози → тренування 3DGS (Metal) | на пристрої або на Mac |
| **TrueDepth** (later) | обличчя, дрібні предмети зблизька | фронтальна камера глибини | на пристрої |

```mermaid
flowchart LR
    U([Користувач]) --> M{Що сканую?}
    M -->|Предмет до 1 м| OBJ[Об'єкт]
    M -->|Велике / людина / сцена| LID[Швидкий LiDAR]
    M -->|Поверхня / рельєф| AREA[Ділянка]
    M -->|Кімната / квартира| ROOM[Приміщення]
    OBJ --> Q1{Якість}
    Q1 -->|Швидко| DEV[На пристрої]
    Q1 -->|Максимум| MAC[Mac-компаньйон]
    LID --> DEV
    AREA --> Q1
    ROOM --> DEV
```

## 5. Матриця пристроїв (тіри)

Усе LiDAR-залізо підтримує iOS/iPadOS 26: iPhone 12 Pro+ і iPad Pro 2020+. iOS 27 зберіг список iPhone від iOS 26. iPadOS 27 відрізав iPad на A12/A12X; чи лишився A12Z (iPad Pro 2020), джерела розходяться — перевірити. **Мінімальна версія — iOS 26**, вона покриває 100% LiDAR-пристроїв. Фічі iOS 27 вмикаємо через `#available`.

| Тір | Пристрої | Чип / GPU | Що доступно |
|---|---|---|---|
| **A — повний** | iPhone 12 Pro … 18 Pro (усі Pro/Pro Max); iPad Pro 2021 (M1) … M5 | A14+ / Apple7+ | усі режими; Object Capture на пристрої; на iOS 27 — RealityKit-рендер splats |
| **B — LiDAR без Object Capture** | iPad Pro 11″ 2 gen і 12.9″ 4 gen (2020) | A12Z / Apple5 | Швидкий LiDAR, Приміщення (перевірити у спайку); **Об'єкт — лише зйомка** (фото + глибина) → обробка на Mac; splats через MetalSplatter |
| **C — без LiDAR** | інші iPhone/iPad (застосунок встановиться: в App Store немає ключа, який обмежує встановлення пристроями з LiDAR) | — | **Обмежений режим:** бібліотека, перегляд, імпорт, експорт, AR Quick Look, прийом сканів через AirDrop. v2: Photo/Splat-режим |
| **Mac-компаньйон** | Mac з Apple Silicon, macOS 26+ | M1+ | обробка `.full/.raw/.custom` (до 16K текстур, quad-mesh), тренування splats (msplat), пакетна обробка |

**Бюджет пам'яті рахуємо під найслабший пристрій — 6 ГБ RAM** (iPhone 12–14 Pro, iPad Pro 2020). Використовуємо entitlement `increased-memory-limit`.

## 6. Обсяг робіт: MVP → v2

### MVP — «Об'єкт зроблений ідеально» (публічна TestFlight-бета)
- **Бібліотека:** сітка сканів, пошук, сортування, розмір на диску, Files-інтеграція.
- **Об'єкт:** повний гайдований флоу з проходами, перевертанням, підказками, маскуванням фону.
- **Швидкий LiDAR:** реалтайм-меш з текстурою — і як режим, і як fallback для Тіру B.
- **Обробка:** черга, прогрес, продовження у фоні (`BGContinuedProcessingTask` + Live Activity), checkpoints, переобробка.
- **Переглядач:** орбіта, режими відображення (текстура / matcap / сітка), розміри bbox, AR Quick Look.
- **Базове редагування:** crop-box, зріз площиною, прибрати підлогу, вирівняти до землі, масштаб за еталоном, перейменування.
- **Експорт:** USDZ · OBJ (+MTL+текстури) · STL · GLB · PLY. Пресети «Друк / AR-Веб / Гра / Сирі дані».
- **Сирий пакет:** зображення + глибина + пози (COLMAP / Nerfstudio `transforms.json`).
- **Онбординг**, перевірка пристрою, обмежений режим для Тіру C.
- **Вбудована демо-модель** (≤ 2 МБ): щоб одразу спробувати переглядач і експорт, у тому числі на пристроях без LiDAR і під час App Review.
- **Локалізація** UK + EN. **Доступність:** VoiceOver, Dynamic Type, гаптика.

### v1.0 — App Store
- **Приміщення:** RoomPlan + текстурований меш, план поверху (PNG/PDF/DXF), розміри.
- **Ділянка:** area mode.
- **Print Prep:** watertight (manifold), пласка основа, товщина стінок, масштаб у мм, **3MF**, «Відкрити в Bambu Studio / PrusaSlicer» через share sheet.
- **Вимірювання:** точка–точка, bbox, площа; **звіт точності** (±мм за впевненістю LiDAR і контрольним заміром).
- **Mac-компаньйон** (macOS, той самий репозиторій): спарювання через Bonjour та Network.framework, передача зйомки, `.full/.raw`-обробка, повернення моделі на телефон.
- **Shortcuts / App Intents**, Control Center control «Новий скан», Spotlight.

### v1.x
- Експорт FBX (дослідити permissive writer; Autodesk FBX SDK має пропрієтарну ліцензію) і LAS/E57 для point cloud.
- Бекап і синхронізація бібліотеки через iCloud Drive (контейнер застосунку, без власного сервера).
- Детекція відблисків і підказки («матуйте поверхню / змініть світло»).
- Quick Look Thumbnail / Preview extension: прев'ю `.scan`, PLY, GLB, SPZ прямо у Files.
- Action button / Camera Control як «Новий скан» або затвор (дослідити API).
- Пакетна обробка на Mac, черга з кількох пристроїв.

### v2
- **Splat-режим:** тренування 3DGS на пристрої (Metal; дослідження PocketGS показує ~4 хв на iPhone 15) і на Mac. Експорт SPZ / PLY / glTF `KHR_gaussian_splatting`.
- **Гібрид:** splat + меш з одного проходу.
- **Photo-режим для Тіру C** (iPhone без LiDAR): масштаб за еталоном.
- **TrueDepth-режим.**
- visionOS-переглядач (той самий RealityKit-код).

### Свідомо поза обсягом
Хмара і власний бекенд · акаунти · соцмережа / фід · генеративне AI-3D (мета — фіксувати реальність, а не вигадувати) · AEC-формати рівня IFC/RVT (принаймні до v2).

## 7. Архітектура

### 7.1 Модулі (Swift Package, локальні пакети в одному репозиторії)

`ScanCore` і `MeshCore` портабельні: лише Foundation і C/C++, збираються й тестуються на Linux (§9.2). Решта модулів — шари на Apple-фреймворках.

```mermaid
flowchart TB
    subgraph Apps
        IOS["iOS/iPadOS app<br/>SwiftUI"]
        MAC["macOS Companion<br/>SwiftUI"]
        EXT["Widgets · Live Activity · App Intents"]
    end
    subgraph Features
        CO["CaptureObject<br/>ObjectCaptureSession"]
        CL["CaptureLiDAR<br/>ARKit + Metal TSDF"]
        CR["CaptureRoom<br/>RoomPlan"]
        VW["Viewer<br/>RealityKit / MetalSplatter"]
        ED["Editor · PrintPrep · Measure"]
    end
    subgraph Core
        RC["Reconstruction<br/>job queue · checkpoints · BG tasks"]
        MK["MeshCore — portable, Linux<br/>C++ interop: meshoptimizer · manifold · xatlas<br/>writers: PLY · STL · OBJ · 3MF · GLB · COLMAP"]
        EX["ExportKit — Apple<br/>USDZ via USDKit / ModelIO · share · Files"]
        SK["ScanCore — portable, Linux<br/>domain · ScanBundle · scan.json schema"]
        CK["CompanionKit<br/>Bonjour · TLS P2P"]
        DS["DesignSystem<br/>tokens · components"]
    end
    IOS --> CO & CL & CR & VW & ED
    MAC --> RC & VW & CK
    EXT --> SK
    CO & CL & CR --> RC --> SK
    ED --> MK --> SK
    VW --> SK
    IOS --> EX & CK & DS
    EX --> MK
```

### 7.2 Пайплайн даних

```mermaid
flowchart LR
    subgraph Capture
        C1["Об'єкт / Ділянка<br/>HEIC + LiDAR depth + пози"]
        C2["Швидкий LiDAR<br/>depth 256x192 + keyframes"]
        C3["Приміщення<br/>RoomPlan + меш + keyframes"]
    end
    subgraph Bundle["ScanBundle — папка в Files"]
        RAW["raw/ — кадри, глибина, пози, intrinsics"]
        MOD["models/ — model.usdz, LODs"]
        META["scan.json — метадані, точність, версія пайплайну"]
    end
    subgraph Process
        P1["On-device<br/>PhotogrammetrySession .reduced"]
        P2["On-device<br/>Metal TSDF → Marching Cubes → texture bake"]
        P3["Mac Companion<br/>.full / .raw / .custom · splat training"]
    end
    C1 --> RAW --> P1 --> MOD
    C2 --> P2 --> MOD
    C2 --> RAW
    C3 --> MOD
    RAW -.->|переобробка| P3 -.-> MOD
    MOD --> EXP["Export: USDZ · OBJ · STL · 3MF · GLB · PLY · COLMAP"]
```

**ScanBundle** — самодостатня папка `<uuid>.scan/` у `Documents/`, яку видно у Files. У ній:
- `scan.json` — схема з версією, щоб скан можна було переобробити новішим пайплайном;
- `raw/` — HEIC з вбудованою глибиною, `poses.json`, intrinsics і distortion (iOS 26);
- `models/` — канонічний USDZ і LOD-и;
- `thumb.heic`.

Сирі дані займають багато місця. Тому в Налаштуваннях буде перемикач «зберігати сирі дані» (за замовчуванням: так, із показом розміру), а для старих сканів — «звільнити місце».

### 7.3 Ключові технічні рішення

| Рішення | Вибір | Чому |
|---|---|---|
| Мова / UI | Swift 6 (strict concurrency), SwiftUI, Observation | швидкість розробки, безпечна конкурентність, native look |
| Рендер | RealityKit (меш і splats на iOS 27) + MetalSplatter (splats на iOS 26 / Тір B) | системний рендер з PBR і AR Quick Look |
| Фьюжн LiDAR | власні Metal compute shaders (TSDF voxel hashing, marching cubes) | працює на всіх LiDAR-пристроях (A12Z+), реалтайм |
| Сегментація фону | Vision foreground instance mask (Neural Engine) + маски Object Capture | точне відокремлення предмета без ручного кропу |
| Меш-операції | C++ через Swift–C++ interop: **meshoptimizer** (MIT), **manifold** (Apache-2.0), **xatlas** (MIT) | швидко, permissive-ліцензії |
| Експорт | USDZ (USDKit на iOS 27, інакше RealityKit/ModelIO) в `ExportKit`. PLY / STL / OBJ / 3MF / GLB (cgltf, MIT) — власні writers у портабельному `MeshCore` | без GPL, повний контроль, тести writers на Linux |
| Фонова обробка | `BGContinuedProcessingTask` (iOS 26) + checkpoints | користувач може вийти із застосунку, не втрачаючи прогресу |
| Mac-компаньйон | Network.framework (Bonjour + TLS з PIN-спарюванням), `PhotogrammetrySession` на macOS | безкоштовна максимальна якість, приватно, без хмари |
| Сховище | файли + `scan.json`, індекс бібліотеки в SwiftData (кеш, перебудовується з файлів) | файли — джерело правди; індекс можна загубити без втрати даних |
| Портабельне ядро | `ScanCore`, `MeshCore` — лише Foundation + C/C++, збирається на Linux | TDD на omarchy без Mac (§9.2) |
| Проєкт Xcode | XcodeGen (`project.yml`) | текстовий конфіг, зручний для агентів, без конфліктів у pbxproj |
| Тести | Swift Testing; golden-file тести експорту; сирі бандли як регресійні фікстури; перф-тести в CI | якість і швидкість як контракт |

**Не беремо:** CGAL (GPL), OpenSplat (AGPL), INRIA 3DGS (некомерційна ліцензія), ваги Apple SHARP (лише для досліджень). Додатково перевірити: модулі libigl, xatlas.

### 7.4 «Максимум із заліза»

Призначення кожного обчислювального блоку:
- **GPU (Metal):** TSDF-фьюжн, marching cubes, texture bake, мапа покриття, детекція відблисків і розмиття в реальному часі, рендер.
- **Neural Engine (Vision / Core ML):** маска предмета, класифікація якості кадру.
- **CPU (P-cores):** меш-операції C++, кодування експорту.

Як керуємо ресурсами:
- **Нагрів:** слухаємо `ProcessInfo.thermalState`. При `.serious` знижуємо частоту фьюжну та якість прев'ю; при `.critical` ставимо зйомку на паузу із поясненням.
- **Пам'ять:** стримінг кадрів на диск. Жодних повних наборів кадрів у RAM. Читаємо `os_proc_available_memory()`.
- **Дисплей:** ProMotion 120 Гц у переглядачі, 60 Гц під час зйомки, щоб звільнити GPU під фьюжн.

## 8. Бюджети продуктивності та якості (цілі, перевіряються в CI і на девайс-лабі)

| Метрика | Ціль |
|---|---|
| Холодний старт → готова камера | ≤ 1.0 с (iPhone 12 Pro) |
| UI зйомки | стабільні 60 fps; затримка підказки ≤ 100 мс |
| Швидкий LiDAR: оновлення мешу | ≥ 10 Гц; фіналізація з текстурою ≤ 5 с для об'єкта 1 м |
| Об'єкт `.reduced` (~100 кадрів) | ≤ 5 хв на A17 Pro (уточнити в спайку S1) |
| Відкриття моделі в переглядачі | ≤ 500 мс |
| Експорт STL / GLB (50k трикутників) | ≤ 2 с |
| Розмір застосунку | ≤ 50 МБ |
| Crash-free сесії | ≥ 99.5% (TestFlight + MetricKit opt-in) |
| Точність масштабу (Об'єкт, 10–50 см) | похибка ≤ 1% / ±2 мм на тестовому наборі |

Аналітики немає, тому джерела зворотного зв'язку такі: TestFlight feedback, MetricKit (лише з дозволу користувача, без контенту), GitHub Issues, відгуки в App Store.

## 9. Open source, поширення та інфраструктура розробки

### 9.1 Open source
- **Ліцензія коду — Apache-2.0** ✅ *(рішення 2026-12-05)*. Вона містить патентний грант і сумісна з App Store. GPL з умовами App Store конфліктує (прецедент VLC, 2011).
- **Бренд (назва, іконка, лого) не ліцензується разом із кодом.** Окрема trademark-політика, щоб форки не публікувались в App Store під нашим ім'ям (так роблять Firefox, Signal).
- **Публічний репозиторій GitHub:** `README`, `CONTRIBUTING`, `CODE_OF_CONDUCT`, `SECURITY`, шаблони issue/PR, `docs/` (користувацька дока + цей план).
- **Фінансування:** у застосунку — нічого. Посилання на GitHub Sponsors лише в README і на сайті: донат у застосунку потребує IAP, а це суперечить P1.
- **Публікація** — через наявний акаунт Apple Developer ✅.

### 9.2 Інфраструктура розробки — за схемою nailsmade-app ✅

Працюємо так само, як nailsmade-app (`~/dev/hellogel/nailsmade-app`, README → «Development server and remote builds»):
- **Розробка — на omarchy (Linux).** Там лежать репозиторій і worktrees, працюють Paseo-агенти, ганяються тести портабельного ядра, ведеться документація.
- **Усе, що потребує Xcode, робить Mac mini.** Задачу на нього відправляє диспетчер через SSH.
- **Ключ App Store Connect зберігається лише на Mac.** На omarchy і в репозиторії його немає.

```mermaid
flowchart LR
  subgraph omarchy["omarchy (Linux) — основний dev-сервер"]
    A[Paseo-агенти · worktrees] --> T["swift test — портабельне ядро<br/>ScanCore · MeshCore · writers"]
    A --> D[remote-xcode диспетчер]
  end
  D -- "ssh: probe · git push коміту · run" --> MM["mac-mini<br/>M2 · 8 ГБ · macOS 27.2.1 · Xcode 27.2"]
  D -. fallback .-> MB[macbook-m1]
  MM --> SIM["build + test<br/>симулятори iOS 26.5 / 27.2"]
  MM --> TF[(TestFlight)]
  TF --> DEV["фізичні LiDAR-пристрої<br/>нижня межа + флагман"]
  GH["GitHub Actions — для контриб'юторів<br/>macOS: build/test · Linux: ядро"] -.-> PR[(Pull requests)]
```

**Як адаптуємо схему під нативний Swift:**

| Елемент | nailsmade-app (Expo) | Lidarka (native) |
|---|---|---|
| Диспетчер | `apps/mobile/scripts/remote-ios.sh` | `scripts/remote-xcode/remote-xcode.sh` — та сама модель: `probe` / `choose` / `run` / `stop`, брудне дерево відхиляється, коміт доставляється через `git push` по SSH, лог у `build/remote/` |
| На Mac | forced-command entry + LaunchAgent runner у консольній сесії, `~/nm-build` | той самий підхід, **окремий** корінь `~/lk-build`, окремий build-ключ і LaunchAgent `com.dutchakdev.lidarka.build`; локи без Perl (`flock(1)` на omarchy, `flock(2)` через Bun FFI на Mac). Деталі — [remote-builds](dev/remote-builds.md) |
| Проєкт Xcode | Expo prebuild генерує `ios/` | **XcodeGen** (`project.yml` у репо, MIT) генерує `.xcodeproj` на Mac. Агенти на Linux редагують текстовий YAML, без конфліктів у `pbxproj` |
| Задачі | `testflight-*`, `sim-build`, `e2e-ios`, `visual-ios` | `build` (iOS + macOS-компаньйон), `test` (unit + UI snapshot на симуляторах), `testflight` (archive → export → upload, номер білда резервується під lock), пізніше `device-perf` (через `devicectl`, коли пристрій спарено з Mac) |
| Підпис | cloud-managed через ASC API key | так само |
| Тулчейн | Xcode 27.2 закріплений, `mise.toml` | Xcode 27.2 закріплений у `config/xcode-version`; на Mac — XcodeGen, Node і Bun (Homebrew); на omarchy — Swift 6.4.2 у Docker, та сама версія, що в Xcode |

**Портабельне ядро на Linux** — головна зміна архітектури під цю схему. Пакети, що залежать лише від Foundation і C/C++ бібліотек, збираються й тестуються на omarchy без Mac: `scripts/swift-linux.sh test` (Docker `swift:6.4.2`; офіційний Linux-тулчейн через mise на Arch не запускається через відсутні системні бібліотеки):
- `ScanCore`: формат ScanBundle, схема `scan.json`, міграції;
- `MeshCore`: Swift–C++ interop з meshoptimizer, manifold, xatlas, а також writers PLY / STL / OBJ / 3MF / GLB (через cgltf).

Шари на Apple-фреймворках (RealityKit, ARKit, Metal, USD) живуть в окремих пакетах і тестуються лише на Mac. TDD для більшої частини геометрії та експорту проходить без Mac — швидко і паралельно.

**Обмеження й нотатки:**
- **Mac mini має 8 ГБ RAM.** Цього достатньо для збірки і симуляторів, але для тестів Mac-компаньйона (`.full/.raw` реконструкція) може бракувати: перевірити в спайку S6, за потреби ганяти на macbook-m1.
- **Mac mini спільний з nailsmade-app.** Lock кожного проєкту окремий, тому одночасні збірки конкурують за CPU і пам'ять. Вибір хоста вже враховує load і memory pressure. Якщо заважатиме — один спільний Mac-lock на обидва проєкти.
- **Симулятор не має камери й LiDAR.** Зйомку і реконструкцію перевіряємо **лише на фізичних пристроях** через TestFlight (internal group). Сирі ScanBundle з реальних пристроїв стають фікстурами для регресійних тестів обробки на Mac.
- **Конфігурація хостів** (імена, шлях до ключа) зберігається в git-ignored локальному файлі або env. Репозиторій публічний, тож інфраструктурних деталей у ньому немає.
- **Шлях для контриб'юторів:** звичайний Xcode локально + GitHub Actions (macOS-runner для build/test, Linux-runner для ядра; для публічних репозиторіїв безкоштовно).

## 10. Ризики

| Ризик | Ймов. | Вплив | Мітигація |
|---|---|---|---|
| Object Capture падає на iPhone 17 Pro (iOS 26.4–26.5, `sensorFailed`/4004) | сер. | вис. | Спайк S1 на iOS 27. Fallback на Швидкий LiDAR + «обробити на Mac». Feedback в Apple. |
| На iOS лише `.reduced` (<50k трикутників, 2K текстури) | факт | сер. | Mac-компаньйон для `.full/.raw`. Чесна підказка в UI. Для друку дрібних предметів 50k зазвичай достатньо, перевірити у спайку. |
| Регресії RoomPlan (−4–6″ на iOS 26.4) | сер. | сер. | Калібрування за контрольним заміром. Показ похибки. Перевірка на кожній мінорній iOS. |
| Нагрів і пам'ять на 6 ГБ пристроях | вис. | сер. | Стримінг на диск, адаптивна якість, бюджети в CI. |
| Розмір сирих даних (сотні МБ на скан) | вис. | сер. | Прозорий показ розміру, «звільнити місце», HEIC. |
| Фонова обробка перервана (kill зі switcher) | сер. | сер. | Checkpoints, автоматичне відновлення при наступному запуску. |
| Тір B (A12Z): продуктивність TSDF | сер. | низ. | Спайк S2. Адаптивний розмір вокселя. |
| App Review: застосунок на пристроях без LiDAR | низ. | вис. | Повноцінний обмежений режим (переглядач/імпорт/експорт), чесна панель «можливості пристрою». |
| Ресурс розробки OSS (bus factor) | сер. | вис. | Модульність, документація, «good first issue», CI як контракт. |

## 11. Дорожня карта

Оцінка для команди з 1–2 iOS-розробників і дизайнера. Уточнюємо після спайків.

```mermaid
flowchart LR
    M0["M0 · Фундамент і спайки<br/>~3 тиж"] --> D0["Дизайн: концепт,<br/>система, ключові флоу<br/>паралельно з M0"]
    M0 --> M1["M1 · MVP<br/>~10 тиж<br/>TestFlight beta"]
    D0 --> M1
    M1 --> M2["M2 · v1.0 App Store<br/>~8 тиж<br/>Приміщення · Print Prep · Mac"]
    M2 --> M3["v1.x<br/>iCloud · FBX/E57 · відблиски"]
    M3 --> M4["v2<br/>Splats · Photo-режим · TrueDepth"]
```

### M0 — спайки (технічні відповіді до старту MVP)

| # | Спайк | Критерій успіху |
|---|---|---|
| S0 | Інфраструктура: git-репо, XcodeGen-каркас, диспетчер `remote-xcode` + встановлення на mac-mini, Swift на omarchy, перший TestFlight-білд | `run testflight` з omarchy доходить до TestFlight; тести ядра проходять на omarchy. **Статус:** каркас, ядро, диспетчер (`probe`/`run build`/`run test`/`stop`, встановлено на mac-mini) — ✅; `run testflight` доходить до перевірки запису — чекає запису «Lidarka» в App Store Connect |
| S1 | Object Capture на iPhone 17/18 Pro з iOS 27 + замір часу `.reduced` на A14 / A17 / A19 | працює стабільно; час відомий |
| S2 | Metal TSDF-фьюжн на A12Z і A14 | ≥ 10 Гц, меш об'єкта 1 м з похибкою ≤ 1 см |
| S3 | Ланцюжок експорту USDZ → OBJ / STL / GLB / PLY / 3MF; manifold на мешах Object Capture | валідні файли відкриваються в Blender, PrusaSlicer, Bambu Studio |
| S4 | Пам'ять: 200 кадрів зйомки на 6 ГБ пристрої | без jetsam, пік < 60% доступної |
| S5 | Splats: RealityKit `GaussianSplatComponent` (iOS 27) vs MetalSplatter | fps і ліміт кількості splats на A14 / A17 |
| S6 | Mac-компаньйон: P2P-передача 500 МБ, `.full` на M1 | передача ≤ 60 с по Wi-Fi, стабільне відновлення |

### Процес

Великі фічі йдуть ланцюжком: **spec → план → реалізація (subagent-driven) → ревʼю → завершення гілки**.

## 12. Рішення

| # | Питання | Статус |
|---|---|---|
| D1 | Фінальна назва і бренд | ✅ **Lidarka**; бренд — монохром із мотивом LiDAR-точок ([дизайн v1](05-design-review.md)); лишилось: запис в App Store Connect, пошук торгових марок, домен |
| D2 | Ліцензія | ✅ **Apache-2.0** + trademark-політика для бренду |
| D3 | Акаунт розробника | ✅ є, публікуємо з наявного |
| D4 | Mac-компаньйон | **v1.0**, бо це головний якісний диференціатор без хмари (рекомендація) |
| D5 | Мови на старті | **UK + EN**, далі спільнота через String Catalogs (рекомендація) |
| D6 | Обсяг MVP | Об'єкт + Швидкий LiDAR + експорт; Приміщення — у v1.0 (рекомендація) |
| D7 | Збірка й реліз | ✅ схема nailsmade-app: omarchy + диспетчер → **mac-mini** (fallback macbook-m1) → TestFlight |
| D8 | Тестові LiDAR-пристрої | ✅ флагман: **iPhone 18 Pro Max**. ⚠ Пристрою нижньої межі (iPhone 12 Pro / iPad Pro 2020) немає: тіри B і 6 ГБ-бюджет пам'яті не перевірені — дістати вживаний до публічної бети |
| D9 | Перед відкриттям репозиторію | внутрішні деталі інфраструктури з §9.2 (хости, характеристики, посилання на внутрішні проєкти) винести в приватну нотатку; у публічному репо лишити загальний опис і шлях для контриб'юторів |
