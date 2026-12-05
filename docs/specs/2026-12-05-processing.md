# Spec · Обробка на пристрої (крок 4 MVP)

> 2026-12-05 · джерела: [ТЗ](../03-design-brief.md) F2, S15, §13, [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) аркуші 3, 12, [спайк S1](../spikes/s1-object-capture.md) (API `PhotogrammetrySession`, фон), [структура застосунку](../dev/app-structure.md).

**Мета:** скан у статусі `processing` сам стає моделлю. Черга переживає вбивство застосунку, продовжує роботу у фоні там, де iOS це дозволяє, і чесно показує прогрес: екран S15, кільце в тулбарі бібліотеки, прогрес на картці, Live Activity системи, сповіщення.

**Не входить:** Mac-компаньйон («На Mac замість цього», «Спробувати на Mac» сховані), власна Live Activity (віджет-розширення: систему показує сама `BGContinuedProcessingTask`), дозйомка в той самий скан (контракту зйомки на це немає; «Доснімати» відкриває нову зйомку), deep link зі сповіщення.

## Контракт даних (без змін схеми)

| Стан маніфесту | Хто ставить | Значення для черги |
|---|---|---|
| `processing`, задачі немає | зйомка («Обробити»), «Переобробити», «Спробувати ще раз» | у черзі |
| `processing`, задача йде | черга | обробляється |
| `ready` + новий `ModelEntry` (`on-device`, `oc-reduced-ios<major>`) | черга | готово |
| `failed` + `failure.code` | черга | помилка, сирі дані цілі |
| `captured` (або `ready`, якщо модель уже була) | «Скасувати» | знято з черги |

Стан черги, якого немає в маніфесті (порядок FIFO, лічильники запусків і зупинок), — у журналі `Application Support/Processing/journal.json`. Журнал можна видалити: черга відновиться з маніфестів.

## Архітектура

```mermaid
flowchart LR
  subgraph Core["ScanCore (Linux + iOS)"]
    J["ProcessingJournal<br/>FIFO · запуски · відновлення після смерті"]
    P["ProcessingPolicy<br/>паузи · коди помилок"]
    E["ETAEstimator · ProcessingETA<br/>ProgressAnnouncements"]
    O["ScanLibrary+Processing<br/>готово · помилка · скасовано"]
    U["USDZArchive<br/>текстури з zip"]
  end
  subgraph App["App/Processing (iOS)"]
    R["ProcessingRunner<br/>@MainActor @Observable"]
    EN["ReconstructionEngine<br/>PhotogrammetrySession / Simulator"]
    BG["BackgroundProcessingHost<br/>BGContinuedProcessingTask"]
    N["ProcessingNotifier<br/>UserNotifications"]
    S["S15 ProcessingScreen<br/>кільце в тулбарі · картки"]
  end
  Core --> R
  R --> EN
  R --> BG
  R --> N
  R --> S
```

## Рішення

1. **Одна задача за раз, FIFO.** Порядок — момент, коли черга вперше побачила скан у `processing` (журнал). Реконструкція `.reduced` (єдиний рівень, який iOS документує), вхід `capture/images`, `checkpointDirectory = capture/checkpoint`, вихід `ScanBundle.newModelPath(.onDevice, "usdz")`. Для режиму «ділянка» `isObjectMaskingEnabled = false` (як у спайку).
2. **Відновлення.** Під час запуску журнал знає, яка задача йшла, коли застосунок помер. Вона стартує знову з checkpoint. Смерть на передньому плані тричі поспіль → `interrupted`; двічі з попередженням про пам'ять → `out-of-memory` (захист від циклу падінь). Смерть у фоні не рахується.
3. **Паузи.** Нагрів `critical` або режим енергозбереження: задача не стартує, а та, що йде, зупиняється на межі етапів (checkpoint зберігає зроблене). Енергозбереження можна обійти кнопкою «Продовжити все одно».
4. **Фон.** На кожен «прогін» черги — один `BGContinuedProcessingTask` (DTS радить одну задачу з прогресом на кілька робіт). Ідентифікатор `<bundle id>.processing.<UUID>`, handler реєструється перед кожним submit (повторна реєстрація того самого id вбиває застосунок). GPU — лише коли `BGTaskScheduler.supportedResources` його містить; відмова з GPU → ще одна спроба без нього. За даними DTS (2025) фоновий GPU є лише на iPad з M3+, не на iPhone, тож на iPhone обробка у фоні може стати на паузу: помилка у фоні без GPU — це пауза, а не провал; продовжуємо з checkpoint на передньому плані.
5. **Помилки.** Стабільні коди: `reconstruction-failed`, `not-enough-images`, `out-of-memory`, `interrupted`, `insufficient-storage`, `unsupported` (Simulator, пристрій без `PhotogrammetrySession`). Повідомлення системи — у `failure.message` дослівно.
6. **Успіх.** USDZ інспектується: трикутники й габарити (RealityKit, мм), найбільша текстура (zip-заголовки, `USDZArchive`). `ModelEntry(quality: .onDevice, pipelineVersion: "oc-reduced-ios<major>")`, `status = .ready`.
7. **UI.** S15 за аркушем 12: етапи Кадри · Реконструкція · Текстури · Збереження, %, ETA, «Скасувати»; помилка з людською причиною, «Доснімати» / «Спробувати ще раз» і «Сирі дані збережено — нічого не втрачено»; банер про фон (чесний: з фоновим GPU чи без). Бібліотека: кільце з кількістю скан(ів) у обробці → S15; живий % на картці.
8. **Сповіщення.** Дозвіл просимо один раз, коли стартує перша задача; не чекаємо на відповідь. «Модель готова» / «Не вдалося обробити» — лише коли застосунок не на передньому плані.
9. **Доступність.** VoiceOver оголошує зміну етапу і пороги 25/50/75 % не частіше, ніж раз на 15 с, і результат. Dynamic Type до AX5, Reduce Motion — без анімацій.

## План

1. `ScanCore`: журнал і FIFO, політика й коди, ETA й оголошення, переходи маніфесту, `USDZArchive` + тести на Linux.
2. `App/Processing`: протоколи рушія, інспектора, фону й сповіщень; реалізації для пристрою й Simulator; `ProcessingRunner`.
3. UI: S15, кільце в тулбарі, прогрес на картках (мінімальні правки в `App/Library`), рядки `en` / `uk`.
4. `project.yml`: `BGTaskSchedulerPermittedIdentifiers`, `App/Lidarka.entitlements` (GPU) через `CODE_SIGN_ENTITLEMENTS`.
5. Тести застосунку: runner з фейковим рушієм, чесна відмова `unsupported` у Simulator.
6. Документація: `docs/dev/processing.md`.
