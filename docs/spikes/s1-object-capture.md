# Спайк S1 · Object Capture на iPhone 18 Pro Max (iOS 27)

> 2026-12-05 · spec: [2026-12-05-spike-s1-object-capture](../specs/2026-12-05-spike-s1-object-capture.md) · план продукту: [02 §8, §10, §11](../02-product-plan.md).
> **Статус:** лабораторія в застосунку готова. Чекаємо прогону на пристрої з TestFlight-збірки: iPhone 18 Pro Max (`iPhone19,7`), iOS 27.3.

Від відповідей залежать UX екранів S06–S11 і S15, рішення про Mac-компаньйон і бюджети з §8 плану.

## Питання

| # | Питання | Що дає лабораторія |
|---|---|---|
| Q1 | Чи стабільний `ObjectCaptureSession` на iOS 27? На iPhone 17 Pro з iOS 26.4–26.5 є помилки `sensorFailed` / 4004 | журнал кожного стану, feedback, трекінгу й проходу; помилка дослівно (`String(describing:)`, домен, код, опис) |
| Q2 | Які рівні деталізації `PhotogrammetrySession` приймає iOS 27 на пристрої? | спроба на кожному рівні, який будує рантайм; результат: `completed`, `rejected` (відмова одразу) або `failed` / `interrupted` з помилкою |
| Q3 | Скільки триває `.reduced` на A19 Pro при ~100 і ~200 кадрах? | час від запиту до файлу, окремо імпорт кадрів, стадії обробки, перший ETA від сесії |
| Q4 | Що виходить на виході? | трикутники, текстури (кількість × роздільність), розмір USDZ, габарити в мм, похибка відносно рулетки |
| Q5 | Скільки це коштує ресурсів? | пік `phys_footprint`, мінімальний запас до jetsam, час у кожному `thermalState`, батарея на старті й фініші, попередження про пам'ять |
| Q6 | Режим «ділянка» (area) | окрема зйомка без рамки: `startCapturing()` прямо зі стану `.ready` |
| Q7 | Фон (необов'язково) | фази застосунку й прогрес під час реконструкції пишуться в журнал. `BGContinuedProcessingTask` не вмикаємо (див. [нотатки](#нотатки-щодо-api)) |

## Як відкрити лабораторію

1. Встанови TestFlight-збірку. Внутрішні інструменти є в Debug і TestFlight, в App Store їх немає.
2. Головний екран → іконка з ключем (wrench) угорі праворуч → **Object Capture lab**.
3. Секція **This device** показує модель, iOS, підтримку Object Capture і `PhotogrammetrySession`, ліміти кадрів і список рівнів деталізації, які знайшов рантайм.
4. **+** → **New object capture** або **New area capture**.

На симуляторі (і на пристрої без Object Capture) лабораторія показує стан «Object Capture is not supported on this device» з причиною. Кнопки зйомки там немає.

```mermaid
flowchart LR
  L["Lab: список запусків"] -->|+ object / area| C["Зйомка<br/>ObjectCaptureView + оверлей"]
  C -->|completed| R["Запуск: реконструкція,<br/>рулетка, звіт"]
  C -->|Cancel| L
  C -->|failed| E["помилка дослівно → Close"] --> R
  R -->|Reconstruct · рівень / every level| P["прогрес · стадія · ETA"] --> R
  R -->|Copy report| CH["чат"]
  R -->|Share| F["USDZ + report.json"]
```

**Кнопки зйомки за станом сесії:**

| Стан | Object | Area |
|---|---|---|
| `ready` | **Continue** (`startDetecting()`) | **Start capture** (`startCapturing()`, без рамки) |
| `detecting` | **Reset box** · **Start capture** | — |
| `capturing` | **Finish**; коли прохід завершено — ще **New pass, flipped** (`beginNewScanPassAfterFlip()`) і **New pass** (`beginNewScanPass()`) | **Finish** |
| `finishing` | «Saving…» | «Saving…» |
| `failed` | помилка дослівно + **Close** | те саме |

**Cancel** угорі ліворуч скасовує сесію в будь-який момент. Поки лабораторія знімає чи реконструює, екран не гасне.

## Що пише кожен запуск

Тека `Documents/Lab/<run-id>/`. Її видно у «Файлах»: **На iPhone › Lidarka › Lab**. `run-id` — це місцевий час і режим, наприклад `20261205-153012-object`.

| Шлях | Що там |
|---|---|
| `Images/` | кадри HEIC від `ObjectCaptureSession`. Знадобляться спайку S6 (обробка на Mac), тож запуски не видаляємо |
| `Checkpoint/` | checkpoint зйомки; реконструкція бере його, якщо ввімкнено «Use the capture's checkpoint» |
| `Models/<level>-<n>.usdz` | модель кожної успішної спроби |
| `report.json` | звіт: пишеться під час роботи (не рідше ніж раз на 5 с) і перед кожною спробою |

### `report.json` (схема `lidarka.lab.s1`, версія 1)

Усі часи — секунди від створення запуску (`t`, два знаки після коми). Поля з позначкою *похідне* перераховуються при кожному збереженні.

| Поле | Зміст |
|---|---|
| `runID`, `createdAt`, `label`, `notes`, `mode` | запуск і що знімали |
| `app`, `device` | версія й білд; модель, iOS, тір, `objectCaptureSupported`, `photogrammetrySupported`, `captureMaximumImages`, `reconstructionMaximumImages`, `reconstructionMaximumImageDimension`, `detailLevels` |
| `capture` | `configuration`, `outcome`, `startedT`/`finishedT`, `shotsTaken`, `passes[]` (`index`, `flipped`, кадри на початку й наприкінці, `completedT`), `imagesOnDisk`, `imagesBytes`, `checkpointBytes`, `error`; *похідне*: `durationSeconds`, `stateSeconds`, `resources` |
| `reconstructions[]` | спроба: `level`, `levelRawValue`, `configuration`, `outcome`, `requestedT`, `inputCompleteT`, `finishedT`, `fraction`, `etaSeconds`, `stages[]`, `progress[]`, `warnings`, `error`, `output` (`fileBytes`, `triangles`, `meshParts`, `extentsMM`, `textures[]`, `layers`, `inspectionErrors`); *похідне*: `durationSeconds`, `ingestSeconds`, `firstEstimateSeconds`, `stageSeconds`, `resources`, `scale` |
| `rulerMM` | найбільший габарит рулеткою, мм |
| `events[]` | шкала подій: `state`, `feedback`, `tracking`, `pass`, `action`, `scene`, `thermal`, `memory`, `reconstruction` |
| `errors[]` | усі помилки дослівно: `context`, `description`, `localizedDescription`, `domain`, `code` |
| `resourceSamples[]` | раз на секунду під час роботи: `footprintMB`, `availableMB`, `thermal`, `batteryPercent`, `phase` |
| `resources` | *похідне*: пік пам'яті та коли, мінімальний запас, `thermalSeconds`, `thermalChanges`, `maxThermal`, батарея |

`outcome` приймає значення `pending` · `running` · `completed` · `failed` · `rejected` (сесія чи `process(requests:)` відмовили одразу) · `cancelled` · `interrupted`. Останнє означає, що процес завершився посеред роботи: креш, jetsam або закриття з перемикача. Таку позначку ставить наступний запуск застосунку.

**Copy report** кладе в буфер компактний однорядковий JSON. Це той самий звіт без `events`, `resourceSamples` і `progress`, а підсумки, стадії, виходи й помилки в ньому лишаються. **Share** віддає `report.json` і всі USDZ.

## Протокол для власника

**Підготовка (один раз):**
1. Заряд ≥ 80 %, режим енергозбереження вимкнено, телефон без чохла, що гріє.
2. Розсіяне світло без різких тіней. Фон матовий, з фактурою (дерево, тканина), не глянець.
3. Рулетка або лінійка.
4. Три предмети:
   - **A** — чашка ~10 см;
   - **B** — взуття;
   - **C** — предмет із дрібними деталями (фігурка, рослина, механізм).

**Для кожного предмета (A, B, C):**
1. Лабораторія → **+** → **New object capture**. Перший раз дозволь камеру.
2. Постав предмет у центр кадру → **Continue**. Підправ рамку, щоб вона охоплювала предмет → **Start capture**.
3. **Прохід 1:** повільно обійди предмет по колу, тримаючи його в кадрі, доки кільце не заповниться. Коли з'являться кнопки проходу → **New pass, flipped**.
4. Поклади предмет на бік → **прохід 2** → **New pass, flipped**.
5. Поклади на інший бік → **прохід 3** → **Finish**. Якщо з'явиться `objectNotFlippable`, далі знімай без перевороту (**New pass**) і запиши це в Notes.
6. **Кадри:** для A ціль ~100, для B ~200 (лічильник угорі праворуч). Якщо ліміт кадрів менший за 200, просто дойди до ліміту: це теж відповідь.
7. Дочекайся «Saving…»: відкриється екран запуску.
8. **Label:** напр. `A cup 10 cm`.
9. **Ruler size, mm:** найбільший габарит рулеткою.
10. **Reconstruct at every level.** Не виходь із застосунку. Довгий рівень можна скасувати (**Cancel reconstruction**) і записати це в Notes.
11. **Quick Look** кожної моделі. Враження (дно, дрібні деталі, текстура) запиши в **Notes**.
12. **Copy report** → встав у чат.

**Додатково:**
- **Ділянка (Q6):** **+** → **New area capture** → **Start capture**. Зніми фрагмент стіни, стовбур або клумбу → **Finish** → **Reconstruct · reduced** → **Copy report**.
- **Стабільність (Q1):** разом треба ≥ 5 зйомок. Повтори A ще двічі. Якщо зйомка впала (`sensorFailed`, 4004 тощо) → **Close** → **Copy report**.
- **Фон (Q7, один раз):** під час **Reconstruct · reduced** для A натисни Home на ~60 с, потім повернись. Подивись, чи реконструкція продовжилась, впала чи зависла → **Copy report**.
- **Креш:** якщо застосунок закрився сам, відкрий його знову → лабораторія → запуск (статус `interrupted`) → **Copy report**.
- Запуски не видаляй: їхні `Images/` піде в S6.

## Результати

Заповнюємо з копій звітів після прогону.

**Рівні деталізації (Q2)**

| Рівень | `rawValue` | iOS 27.3 на A19 Pro | Помилка дослівно |
|---|---|---|---|
| | | | |

**Запуски (Q1, Q3–Q6)**

| # | Предмет | Режим | Кадри / проходи | Рівень | Результат | Імпорт / всього, хв | Перший ETA | Трикутники | Текстури | USDZ, МБ | Габарит, мм: модель / рулетка / похибка | Пік пам'яті, МБ | Нагрів (max) | Батарея, % | Примітки |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | A чашка | object | | | | | | | | | | | | | |
| 2 | B взуття | object | | | | | | | | | | | | | |
| 3 | C деталі | object | | | | | | | | | | | | | |
| 4 | ділянка | area | | | | | | | | | | | | | |
| 5 | A повтор | object | | | | | | | | | | | | | |
| 6 | A повтор | object | | | | | | | | | | | | | |

**Фон (Q7):**

## Нотатки щодо API

Звірено 2026-12-05 за JSON-документацією Apple (`https://developer.apple.com/tutorials/data/documentation/realitykit/<symbol>.json`, `…/backgroundtasks/…`) і Context7 (`/websites/developer_apple_realitykit`, `/websites/developer_apple_realitykit_photogrammetrysession`). Збірку перевірено з Xcode 27.2 (iOS SDK 27.2).

**`ObjectCaptureSession`** (iOS 17+, `@MainActor`, `Observable`, `Sendable`):
- `start(imagesDirectory:configuration:)` — один раз на сесію. Тека кадрів має бути порожньою або відсутньою, `checkpointDirectory` теж; інакше стан `.failed`.
- Керування: `startDetecting() -> Bool`, `resetDetection() -> Bool`, `startCapturing()`, `beginNewScanPass()`, `beginNewScanPassAfterFlip()`, `finish()`, `cancel()`.
- Що читаємо: `numberOfShotsTaken`, `userCompletedScanPass`, `maximumNumberOfInputImages` (сесія зупиняє зйомку на цьому ліміті, якщо `isOverCaptureEnabled` вимкнено; у лабораторії вимкнено).
- `CaptureState`: `initializing`, `ready`, `detecting`, `capturing`, `finishing`, `completed`, `failed(Error)`.
- `ObjectCaptureSession.Error`: `cancelled`, `directoryNotEmpty`, `insufficientStorage`, `sensorFailed`, `trackingFailed`.
- `Feedback`: `environmentLowLight`, `environmentTooDark`, `movingTooFast`, `objectNotDetected`, `objectNotFlippable`, `objectTooClose`, `objectTooFar`, `outOfFieldOfView`, `overCapturing`.
- Потоки `stateUpdates`, `feedbackUpdates`, `numberOfShotsTakenUpdates`, `userCompletedScanPassUpdates`.
- **Swift 6:** `cameraTrackingUpdates` перебрати не можна, бо `Tracking` не `Sendable` (помилка компіляції). Трекінг лабораторія бере зі спостереження за `cameraTracking`.
- Тип видно лише там, де імпортовані і RealityKit, і SwiftUI (cross-import overlay).

**Ділянка (area).** Окремого API-перемикача немає. Документація `startCapturing()` описує це як freeform-зйомку: виклик прямо зі стану `.ready` переводить сесію в `.capturing` без рамки. `ObjectCaptureView.hideObjectReticle(_:)` (iOS 18+) ховає приціл. Для реконструкції ділянки лабораторія вимикає `isObjectMaskingEnabled`. Є й `ObjectCapturePointCloudView` (iOS 17+) для огляду хмари точок між проходами; у лабораторії не використовується.

**`PhotogrammetrySession`** (iOS 17+, **не** `Sendable`; `Output` — `Sendable`):
- `init(input:configuration:)`, `process(requests:)` (кидає помилку, якщо запит невалідний), `outputs` (AsyncSequence), `cancel()`, `isSupported`, `limits` (`maximumNumberOfInputImages`, `maximumInputImageDimension`).
- `Output`: `inputComplete`, `requestProgress`, `requestProgressInfo` (`ProgressInfo.estimatedRemainingTime`, `processingStage`: `preProcessing`, `imageAlignment`, `pointCloudGeneration`, `meshGeneration`, `textureMapping`, `optimization`), `requestComplete`, `requestError`, `invalidSample`, `skippedSample`, `automaticDownsampling`, `stitchingIncomplete`, `processingComplete`, `processingCancelled`.
- `Configuration`: `checkpointDirectory`, `isObjectMaskingEnabled`, `featureSensitivity`, `sampleOrdering`, `ignoreBoundingBox`. `customDetailSpecification` і `meshPrimitive` — лише macOS.

**Рівні деталізації (`Request.Detail`, `RawRepresentable`).**
- Документація: «On iOS, only one detail level – `.reduced` – is currently supported».
- Метадані доступності: `.preview`, `.medium`, `.full`, `.custom` — лише macOS / Mac Catalyst. `.raw` — нібито з iOS 17.
- **Сюрприз SDK 27.2:** `.raw` в iOS-коді не компілюється («type `Detail?` has no member `raw`»). Для iOS-коду лишається тільки `.reduced`.
- Тому лабораторія будує рівні з raw-значень (`Detail(rawValue:)` для 0…15 і назв) і пробує кожен, який повернув рантайм. Список видно в **This device › Detail levels** і в `device.detailLevels`.
- Орієнтири Apple за трикутниками: `.preview` < 25k, `.reduced` < 50k, `.medium` < 100k, `.full` < 250k, `.raw` < 30M.
- Орієнтири за текстурами: 1K / 2K / 4K / 8K / 8K × до 16.

**Метрики моделі.**
- `Entity(contentsOf:withName:)` (async, iOS 18+), `ModelComponent.mesh.contents.models[].parts[].triangleIndices` (`MeshBuffer.count`), `visualBounds(recursive:relativeTo:excludeInactive:).extents` (метри → мм).
- Текстури лабораторія читає сама: USDZ — це zip без стиснення, тож роздільність береться із заголовків PNG/JPEG (`USDZInspector`).

**Ресурси.**
- `task_info(TASK_VM_INFO).phys_footprint` через `task_self_trap()`: глобальна `mach_task_self_` у Swift 6 не concurrency-safe.
- `os_proc_available_memory()`, `ProcessInfo.thermalState`, `UIDevice.batteryLevel`, `UIApplication.didReceiveMemoryWarningNotification`.

**Фон (Q7).**
- `BGContinuedProcessingTask` / `BGContinuedProcessingTaskRequest` (iOS 26+) стартує з переднього плану за дією людини й показує Live Activity.
- Ідентифікатор має бути в `BGTaskSchedulerPermittedIdentifiers` (Info.plist). Обробник реєструється до кінця запуску застосунку; повторна реєстрація того самого ідентифікатора вбиває застосунок.
- GPU у фоні потребує `requiredResources = .gpu` і entitlement `com.apple.developer.background-tasks.continued-processing.gpu` (capability «Background GPU Access»).
- `PhotogrammetrySession` працює на GPU, тож без нової capability фонова реконструкція навряд чи можлива. У спайку її не додаємо: протокол лише фіксує, що стається з реконструкцією у фоні.

## Відкриті питання й ризики прогону

- **Рівні з raw-значень.** iOS може відмовити (`rejected`), впасти з помилкою або вбити процес. Звіт пишеться до старту спроби, тож креш лишиться в журналі як `interrupted`.
- **`.raw` чи `.full` на телефоні** можуть іти дуже довго або впертися в jetsam. Скасування допустиме, але запиши це в Notes.
- **Ліміт кадрів.** Якщо `maximumNumberOfInputImages` < 200, частину Q3 «~200 кадрів на пристрої» закриває ліміт. Решта — S6 (Mac, `isOverCaptureEnabled`).
- **Одиниці й габарит.** Габарити рахуються в метрах, як RealityKit завантажує USDZ. Помилка в ×10 чи ×100 означала б іншу одиницю в USD, тож рулетка це покаже. Рамка вирівняна по осях моделі, тому рулеткою міряй той самий найбільший габарит.
- **`sensorFailed` / 4004** — ловимо дослівно з доменом і кодом. Повторюємо, щоб відрізнити випадковість від системної помилки.
- **Фон без capability** — очікуємо зупинку або помилку GPU. Підтвердити на пристрої.

## Висновки

Заповнюємо після TestFlight-прогону:
- Q1 —
- Q2 —
- Q3 —
- Q4 —
- Q5 —
- Q6 —
- Q7 —
