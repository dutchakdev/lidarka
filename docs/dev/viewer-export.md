# Переглядач, редагування, експорт, AR, імпорт (крок 5 MVP)

Як працюють екрани S16 (переглядач), S17 (базове редагування), S20 (експорт), S21 (AR), S28 (імпорт) і S25 «Ліцензії бібліотек». Рішення й план описані в [спеці](../specs/2026-12-05-viewer-export.md). Формати файлів і пресети розібрані в [export-formats.md](export-formats.md), операції над мешем — у [mesh-editing.md](mesh-editing.md).

## Екрани

```mermaid
flowchart TD
  LIB["S04 / S27 Бібліотека"] -->|"tap: готовий скан · контекстне меню · Деталі › Відкрити модель"| V["S16 Переглядач<br/>(push у стеку бібліотеки)"]
  LIB -->|"Імпортувати (тулбар, S27) · «Відкрити в Lidarka»"| IMP["S28 Імпорт<br/>(картка прогресу в бібліотеці)"]
  LIB -->|"порожня бібліотека: Спробуй переглядач"| DEMO["демо-ваза"]
  IMP --> V
  DEMO --> V
  V -->|Редагувати| E["S17 Редагування<br/>(full screen)"]
  V -->|AR| AR["S21 AR Quick Look<br/>реальний розмір"]
  V -->|Експорт| X["S20 Експорт (sheet)"]
  V -->|"… › Деталі"| DET["S05 Деталі (sheet)"]
  E -->|"Готово: нова версія моделі"| V
  X -->|"Поділитися · N МБ"| SH["share sheet"]
  X -->|тека| FILES["«Файли»"]
  SET["S25 Про застосунок"] --> LIC["Ліцензії бібліотек"] --> MO["meshoptimizer · MIT"]
```

| Екран | Що вміє | Код |
|---|---|---|
| **S16 Переглядач** | orbit (1 палець), zoom (щипок), pan (2 пальці), подвійний дотик наводить на точку моделі (поза моделлю — скидає вид), кнопка «Скинути вид», turntable на старті (без нього з Reduce Motion). Режими «Текстура» / «Глина» / «Сітка», для хмари точок — «Кольори» / «Глина». Інфо-чип: розміри в одиницях користувача, а при дотику ще трикутники (або точки), розмір файлу й точність. Тулбар: «Редагувати», «AR», «Експорт». Заголовок — назва скану, підзаголовок — якість («Максимум · Mac», «Імпортовано · OBJ», «Демо», «змінено» після правки). Меню «…»: перейменувати, деталі, видалити | `App/Viewer/` |
| **S17 Редагування** | «Обрізати»: бокс із шістьма ручками X/Y/Z (тягнути або VoiceOver-adjustable ±5 %). «Підлога»: автовизначення (`FloorDetector`), висота зрізу повзунком, «Прибрати підлогу». «Масштаб»: вісь + новий розмір, інші сторони пропорційно. Undo / redo. «Готово» зберігає **нову** модель, оригінал лишається | `App/Edit/` |
| **S20 Експорт** | пресети з налаштування `export.preset`, «Розширено» (формат, деталізація з живим «N ▲ · M МБ», текстура 1K/2K/4K/Ориг., одиниці, вісь «вгору», центрування, ім'я файлу). «Поділитися · N МБ» (OBJ + MTL + текстура йдуть одним ZIP), тека → «Файли» (окремі файли). «Сирі дані» — ZIP кадрів із прогресом | `App/Export/` |
| **S21 AR** | AR Quick Look з `allowsContentScaling = false` (модель лише в реальному розмірі). Перед першим входом — підказка «Реальний розмір». Доступно для USDZ-мешів | `App/Viewer/ARQuickLook.swift` |
| **S28 Імпорт** | USDZ, OBJ (сам або ZIP з MTL і текстурами), GLB, PLY (меш або хмара точок), STL. Картка прогресу з форматом і кількістю текстур, картка помилки («формат не підтримується», «в архіві немає моделі», «поки не підтримується: Draco», «файл пошкоджено»). Після імпорту відкривається переглядач | `App/Import/` |
| **S25 Ліцензії** | Apache-2.0 Lidarka і повні тексти сторонніх ліцензій (`App/Settings/<name>-LICENSE.txt`) | `App/Settings/ThirdPartyLicensesScreen.swift` |

## Конвеєр

```mermaid
flowchart LR
  subgraph In["Файл"]
    U["USDZ скану / імпорту"]
    O["OBJ · ZIP"]
    G["GLB · PLY · STL"]
  end
  U -->|"Entity(contentsOf:)"| RK["RealityKit entity<br/>(оригінальні матеріали)"]
  U -->|"Model I/O (фоном)"| TM["TriangleMesh / PointCloud"]
  O -->|Model I/O| TM
  G -->|"читачі MeshCore"| TM
  TM -->|"SceneFactory: MeshDescriptor"| RK
  RK --> VP["ModelViewport<br/>RealityView · orbit-камера"]
  TM --> ED["EditModel<br/>MeshEdit + EditHistory"]
  ED -->|"USDZWriter → addModel"| NEW["models/&lt;якість&gt;-N.usdz<br/>pipelineVersion …+edit"]
  TM --> EX["ExportPipeline"]
  EX -->|"MeshExporter / USDZWriter"| F["файли"]
  F --> FH["FileHandoff<br/>share sheet · «Файли»"]
  U -->|"QLPreviewController"| ARQ["AR Quick Look"]
```

- **USDZ** відкривається двома шляхами одночасно. RealityKit показує його одразу з повною якістю матеріалів, а Model I/O фоном читає геометрію для інфо-чипа, подвійного дотику, редагування й експорту. Якщо `metersPerUnit` файлу не 1, RealityKit масштаб застосовує, а Model I/O — ні. Тому геометрія Model I/O підганяється коефіцієнтом `BoundingBox.uniformScale(to:)` під межі RealityKit.
- **Інші формати** спершу читаються в `TriangleMesh` / `PointCloud`, а з них `SceneFactory` будує entity. Текстура декодується поза головним потоком, до 4096 px.
- **Хмара точок** малюється маленькими тетраедрами (до 150 000 точок, решта проріджується meshoptimizer). Колір іде через текстуру-палітру, бо RealityKit не малює точки й вершинні кольори.

## Факти API, на яких це стоїть

| Що | Як | Чому так |
|---|---|---|
| Запис USDZ (правки, імпорт OBJ/GLB/STL, експорт) | `USDZWriter` у MeshCore: USDA-шар + текстура в stored ZIP, дані вирівняні на 64 байти | `Entity.write(to:)` пише лише `.reality`. `MDLAsset.canExportFileExtension("usdz")` на iOS повертає `false` (тест `modelIOCannotExportUSDZOnIOS`). USDKit є тільки з iOS 27, а мінімум — iOS 26 |
| Режим «Сітка» | `UnlitMaterial` з `triangleFillMode = .lines` (iOS 18+) | справжні ребра трикутників |
| Камера | `content.camera = .virtual` + власна entity з `PerspectiveCameraComponent` (вертикальний FOV 60°) | без AR RealityKit вимагає задати камеру; та сама проєкція (`OrbitProjection`) ставить ручки S17 точно на модель |
| Світло | key 2400 lux + fill 700 lux + IBL з згенерованого градієнта неба (`EnvironmentResource.generate(fromEquirectangular:)`), контактна тінь — площина з радіальною прозорістю | рівне студійне світло на темній сцені, без зовнішніх HDR-файлів |
| Подвійний дотик | промінь із `OrbitProjection.ray(through:)` + `MeshRaycast.nearestHit` (Möller–Trumbore на CPU) | працює однаково для всіх форматів, тести на Linux |
| AR у реальному розмірі | `ARQuickLookPreviewItem.allowsContentScaling = false` | заборона щипка в AR |
| Мініатюра імпорту | `QLThumbnailGenerator` на USDZ, накладено на фон `bg.capture` | той самий вигляд, що й у сканів |
| «Зберегти у Files» | `UIDocumentPickerViewController(forExporting:asCopy: true)` | точні імена файлів, кілька типів одразу |

## Формати

| Формат | Імпорт (S28) | Як зберігається в бандлі | Експорт (S20) |
|---|---|---|---|
| USDZ | Model I/O + RealityKit | копія як є, `models/imported.usdz` | `USDZWriter` |
| OBJ / ZIP | Model I/O; ZIP розпаковується (`ZipReader` + `Inflate`), MTL і текстури поруч | `USDZWriter` → `models/imported.usdz` | MeshCore; при «Поділитися» OBJ + MTL + текстура → `<ім'я>-obj.zip` |
| GLB | `GLBReader` (без Draco / meshopt-стиснення: картка «Поки не підтримується») | `USDZWriter` → `models/imported.usdz` | MeshCore |
| PLY | `PLYReader`: меш або хмара точок | меш → USDZ; хмара → `models/imported.ply` | MeshCore (хмара — лише PLY) |
| STL | `STLReader` | `USDZWriter` → `models/imported.usdz` | MeshCore (не для хмари) |
| 3MF | — | — | MeshCore |
| Сирі дані | — | — | ZIP `capture/images`, потоково (`ZipFileWriter`), поки без поз камер |

Імпортований скан отримує статус `ready`, режим `object`, якість `onDevice`, `pipelineVersion = import-<формат>` і необов'язкове поле маніфесту `origin` (`imported`: ім'я файлу, формат, розмір; `demo`). Старі збірки це поле ігнорують. У бібліотеці картка показує бейдж «Імпортовано» або «Демо».

«Відкрити в Lidarka» з «Файлів», Пошти чи AirDrop працює через `CFBundleDocumentTypes` у `project.yml` (USDZ, OBJ, GLB, PLY, STL, `LSHandlerRank = Alternate`). Типи GLB (`org.khronos.glb`) і 3MF (`org.3mf.3mf`) оголошені в `UTImportedTypeDeclarations`, бо система їх не знає.

## Редагування: нова версія, а не перезапис

```mermaid
sequenceDiagram
  participant U as Користувач
  participant E as EditModel
  participant H as EditHistory
  participant L as ScanLibrary
  U->>E: обрізка / підлога / масштаб
  E->>H: push(MeshEdit)
  E->>E: history.apply(to: source).compacted() — фоном
  U->>E: Скасувати дію / Повторити
  E->>H: undo() / redo() → перерахунок
  U->>E: Готово
  E->>E: USDZWriter.archive(результат)
  E->>L: addModel(to:moving:entry:)
  L-->>U: models/on-device-2.usdz, pipelineVersion on-device-1+edit
```

- Джерело ніколи не змінюється: кожна правка програється заново над оригінальним мешем.
- Зріз, після якого нічого не лишається, не застосовується: замість нього з'являється «Нічого не залишиться».
- Нова модель має ту саму якість, тож бібліотека й переглядач далі показують її як найновішу. Розміри й трикутники рахуються заново, точність множиться на масштаб. Суфікс `+edit` додається лише один раз.

## Рядки й доступність

- Усі тексти кроку 5 лежать в окремій таблиці String Catalog `Viewer` (`App/Viewer/Viewer.xcstrings`, source `en`, переклад `uk` з plural-формами), а код звертається до них через `ViewerL10n`. Новий рядок додавай у `ViewerL10n`, у `ViewerL10n.all` і в каталог, інакше впаде `ViewerStringsTests`.
- **VoiceOver:** в'юпорт — один елемент із підсумком («3D-модель „…“: розміри, режим»). Він adjustable (поворот на 30°) і має дії «Наблизити», «Віддалити», «Скинути вид». Ручки обрізки підписані («Лівий бік», …), озвучують розмір і теж adjustable. Прогрес імпорту позначено `updatesFrequently`, а збереження, імпорт і експорт оголошуються.
- **Dynamic Type:** панелі й аркуші перебудовуються до AX5. На розмірах AX тулбар переглядача і редактора (`ActionBar`) показує лише іконки, а підпис видно в Large Content Viewer.
- **Reduce Motion:** без turntable, без анімованого переходу камери.

## Тести

| Що | Де | Команда |
|---|---|---|
| Читачі, правки, підлога, USDZ, raycast, `uniformScale` | `Packages/LidarkaCore/Tests/MeshCoreTests/` | `scripts/swift-linux.sh test` |
| `ScanOrigin`, `addScan`, `addModel` | `Packages/LidarkaCore/Tests/ScanCoreTests/` | те саме |
| Конвеєр експорту на демо-вазі, сирі дані, Model I/O ↔ `USDZWriter`, імпорт STL і демо в тимчасову бібліотеку, мапінг помилок імпорту, запис правки, математика orbit-камери, тексти ліцензій | `AppTests/ViewerExportTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Каталог `Viewer`: en / uk, plural-форми, плейсхолдери | `AppTests/ViewerStringsTests.swift` | те саме |

## Обмеження

- **Немає в v1.0:** «Виміряти» (S18), «Друк» (S19), режим «Точність», «Зріз площиною» з гізмо обертання, «Вирівняти», масштаб за двома точками, undo трьома пальцями.
- **«Готово» завжди зберігає нову версію.** Кнопки «Перезаписати» немає: старі версії видаляються разом зі сканом.
- **AR** доступний лише для USDZ-мешів, а для хмари точок кнопка вимкнена.
- **ZIP** відкривається тільки з пікера. «Відкрити в Lidarka» для `.zip` не реєструється, бо інакше Lidarka з'явилася б для кожного архіву.
- **«Відкрити в Lidarka» під час онбордингу** ігнорується: імпорт приймає бібліотека.
- **GLB зі стисненням Draco / meshopt** не читається, про це повідомляє картка «Поки не підтримується».
- **USDZ пишеться текстовим USDA** (≈55 Б на трикутник). Для великих сканів варто зменшувати деталізацію.
- **Відкриті краї після зрізу** не закриваються, а USDZ односторонній (`doubleSided = 0`), тому отвір зсередини не видно.
- **Сирі дані** — це лише кадри. Пози камер для COLMAP / Nerfstudio зйомка поки не записує, і лист експорту прямо про це каже.
