# Spec · Спайк S1: Object Capture на iPhone 18 Pro Max (iOS 27)

> 2026-12-05 · план продукту: [02 §11, S1](../02-product-plan.md). Тестовий пристрій: iPhone 18 Pro Max (`iPhone19,7`), iOS 27.3. Перша TestFlight-збірка показала на ньому тір **Full** і всі 4 режими.

**Мета:** до старту кроку 3 (зйомка об'єкта) знати, на що здатний Object Capture на нашому флагмані. Від відповідей залежать UX екранів S06–S11 і S15, рішення про Mac-компаньйон і бюджети з плану §8.

## Питання

| # | Питання | Як відповідаємо |
|---|---|---|
| Q1 | Чи стабільний `ObjectCaptureSession` на iOS 27? На iPhone 17 Pro з iOS 26.4–26.5 є відомі помилки `sensorFailed` / 4004 | 5+ зйомок без збою; кожен стан і кожна помилка — у журналі |
| Q2 | Які рівні деталізації `PhotogrammetrySession` приймає iOS 27 на пристрої? | спробувати кожен (`.preview`, `.reduced`, `.medium`, `.full`, `.raw` — що є в SDK) і записати: підтримується чи помилку |
| Q3 | Скільки триває реконструкція `.reduced` на A19 Pro? | час від запиту до файлу при ~100 і ~200 кадрах |
| Q4 | Що виходить на виході? | трикутники, текстури (кількість × роздільність), розмір USDZ, габарити в см; похибка масштабу відносно рулетки |
| Q5 | Скільки це коштує ресурсів? | пік `phys_footprint` при зйомці й реконструкції, зміни `thermalState` з часом, витрата батареї |
| Q6 | Режим «ділянка» (area) | чи доступний у SDK і чи працює так само (перевірити, якщо є в API) |
| Q7 | Фон (необов'язково) | що стається з реконструкцією, коли застосунок іде у фон. Чи можна `BGContinuedProcessingTask` **без нових entitlements**. Нові capability й entitlements у спайку **не додаємо**: це лишається відкритим питанням |

## Що будуємо — лабораторія (внутрішній інструмент)

- Екран `App/Lab/ObjectCaptureLabScreen.swift`. Відкривається з меню внутрішніх інструментів (`App/Internal`), видимий лише в Debug і TestFlight. Інтерфейс простий системний, англійською через `Text(verbatim:)`; дизайну не потребує.
- **Список запусків.** Для кожного запуску видно дату, режим, кадри, статус і час реконструкції. Звідси — «New capture» з вибором object / area.
- **Зйомка.** На весь екран `ObjectCaptureView` + мінімальний оверлей:
  - стан сесії, feedback, лічильник кадрів;
  - кнопки за станом (Continue → Start capture → Finish), а після проходу — новий прохід із переворотом / без, або завершення;
  - Cancel.
- **Запуск.** Реконструкція на вибраному рівні з прогресом і ETA. Поле «Ruler size, mm» — ручний замір найбільшого габариту рулеткою, з якого рахується похибка. Також Quick Look моделі та дії:
  - **Copy report** — компактний JSON у буфер, щоб власник вставив його в чат;
  - **Share** — USDZ і `report.json`;
  - **Delete**.
- **Дані запуску** — `Documents/Lab/<run-id>/`: `Images/`, `Checkpoint/`, моделі, `report.json`. Через `UIFileSharingEnabled` і `LSSupportsOpeningDocumentsInPlace` вони видні в «Файлах». Сирі кадри знадобляться спайку S6 (обробка на Mac).
- **Звіт** `report.json`:
  - пристрій, iOS, режим, конфігурація;
  - часові позначки станів;
  - кадри й проходи;
  - помилки дослівно;
  - кожна спроба реконструкції: рівень, результат або помилка, тривалість, вихідні метрики;
  - підсумок ресурсів: пік пам'яті, зміни нагріву, батарея на старті й фініші.

  Модель звіту й підсумовування метрик — чисті типи з unit-тестами в `AppTests`.
- **Info.plist:**
  - `NSCameraUsageDescription` (en + uk через `InfoPlist.xcstrings`; сенс: «камера й LiDAR для зйомки; кадри не залишають пристрій»);
  - ключі доступу до файлів.
- **Симулятор:** Object Capture тут не підтримується. Лабораторія це показує, і тести проходять.

## Приймання

1. `run build` і `run test` — exit 0. Unit-тести моделі звіту й метрик зелені.
2. Лабораторія відкривається з меню. На симуляторі вона показує стан «не підтримується», без крешу.
3. [`docs/spikes/s1-object-capture.md`](../spikes/s1-object-capture.md) містить:
   - питання;
   - як запустити;
   - **протокол для власника**: 3 предмети — чашка ~10 см, взуття, предмет із дрібними деталями; по 3 проходи з переворотом; реконструкція на кожному рівні; замір рулеткою; Copy report → чат;
   - порожню таблицю результатів, яку заповнюємо після TestFlight;
   - висновки.
4. TestFlight-збірку робить інтегратор після злиття з кроком 1, не виконавець.

## План

Заповнює виконавець перед реалізацією. API RealityKit / Object Capture перевіряє за актуальною документацією (Context7 / Apple), а не з пам'яті.

**Заповнено 2026-12-05.** API звірені за JSON-документацією Apple (`developer.apple.com/tutorials/data/documentation/realitykit/…`, `…/backgroundtasks/…`) і Context7 (`/websites/developer_apple_realitykit`, `/websites/developer_apple_realitykit_photogrammetrysession`). Деталі — у [документі спайку](../spikes/s1-object-capture.md#нотатки-щодо-api).

- **Чисте ядро лабораторії** (`App/Lab/Model/`, без RealityKit, тести в `AppTests` на симуляторі):
  - `LabReport` — схема `report.json`. Часова шкала зберігається як секунди від старту запуску, тож тривалості після decode не змінюються. Є компактна версія для чату (без шкали й семплів ресурсів) і позначка `interrupted` для запусків, які обірвав креш чи вбивство процесу;
  - метрики: тривалості станів, підсумок ресурсів (пік `phys_footprint`, мінімум `os_proc_available_memory`, час у кожному `thermalState`, батарея), похибка масштабу відносно рулетки;
  - `USDZInspector` читає zip-каталог USDZ і заголовки PNG/JPEG. Так виходять кількість, роздільність і розмір текстур без RealityKit.
- **Пристрій** (`#if !targetEnvironment(simulator)`, файли імпортують і RealityKit, і SwiftUI):
  - зйомка: `ObjectCaptureSession` + `ObjectCaptureView`; журнал із `stateUpdates`, `feedbackUpdates`, `numberOfShotsTakenUpdates`, `userCompletedScanPassUpdates`. `cameraTracking` береться спостереженням: `Tracking` не `Sendable`, тому `cameraTrackingUpdates` у Swift 6 перебрати не можна;
  - area: `startCapturing()` прямо зі стану `.ready` (freeform-зйомка, документована) і `hideObjectReticle(true)`; реконструкція з `isObjectMaskingEnabled = false`;
  - Q2: `Request.Detail` є `RawRepresentable`. В iOS-коді (SDK 27.2) компілюється лише `.reduced`: `.raw` документація відносить до iOS 17+, але компілятор його не бачить, а `.preview`, `.medium`, `.full` і `.custom` позначені лише для macOS. Тому лабораторія перебирає всі значення, які рантайм будує через `init(rawValue:)`, і пробує кожне. Звіт пишеться до старту спроби: якщо спроба крешне застосунок, у журналі вона лишиться як `interrupted`;
  - кожна спроба — окремий `PhotogrammetrySession` у неізольованій задачі (тип не `Sendable`). Назовні йдуть лише `Sendable`-події. Метрики моделі дають `Entity(contentsOf:)` (трикутники, габарити) і `USDZInspector`.
- **Q7** — лише спостереження: фази сцени й прогрес під час реконструкції пишуться в журнал. `BGContinuedProcessingTask` потребує ключа `BGTaskSchedulerPermittedIdentifiers`, а GPU у фоні — entitlement `com.apple.developer.background-tasks.continued-processing.gpu`. У спайку цього не вмикаємо, питання лишається відкритим.
- **Info.plist:** `NSCameraUsageDescription` (en + uk у `App/InfoPlist.xcstrings`), `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`. Нових entitlements і залежностей немає.
