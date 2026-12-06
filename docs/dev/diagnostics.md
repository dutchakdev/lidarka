# Діагностика: журнал на пристрої і звіт для розробника

Власник тестує збірки TestFlight на iPhone, розробник працює на Linux і пристрою не має. Тому застосунок веде **технічний журнал на пристрої**: структуровані записи про те, що й коли відбувалося, плюс звіти iOS про збої (MetricKit). Звіт формується **одним дотиком** і залишає телефон лише тоді, коли людина сама ним поділиться через системне меню «Поділитися». Звіт зі сирими даними скану Швидкого LiDAR можна відтворити на Linux.

## Огляд

```mermaid
flowchart LR
  subgraph Phone["iPhone (Lidarka)"]
    CODE["код застосунку<br/>Log.quickLidar.info(…)"] --> OSL["os.Logger<br/>com.dutchakdev.lidarka"]
    CODE -->|info і вище| SINK["DiagnosticsSink<br/>послідовна черга, буфер 1 с"]
    SINK --> J["Library/Logs/journal/<br/>session-….jsonl"]
    MK["MetricKit"] --> MKD["Library/Logs/metrickit/<br/>diagnostic-….json · metric-….json"]
    J --> REP["Налаштування › Звіт для розробника"]
    MKD --> REP
    SCAN["скан: capture/ + scan.json<br/>(лише якщо ввімкнено)"] -.-> REP
    REP -->|Поділитися звітом| ZIP["Lidarka-report-….zip"]
    REP -->|Скопіювати короткий звіт| TXT["текст ≤ 16 КБ"]
  end
  ZIP -->|AirDrop · месенджер · Файли| DEV["reports/ у репозиторії"]
  TXT -->|чат| DEV
  DEV --> READ["scripts/diag/report.cjs"]
  DEV --> REPLAY["scripts/diag/replay.sh<br/>lidarka-replay (CPU TSDF)"] --> PLY["replay-final.ply"]
```

## Де що лежить

| Що | Файл |
|---|---|
| Фасад `Log` (категорії, рівні, `os.Logger`), `AppUptime` | `App/Diagnostics/Log.swift` |
| Запис журналу: черга, буфер, ранні записи, теки `Library/Logs` | `App/Diagnostics/DiagnosticsSink.swift` |
| Старт при запуску, заголовок сесії, фази сцени, пам'ять, нагрів, `BuildInfo` | `App/Diagnostics/AppDiagnostics.swift` |
| MetricKit | `App/Diagnostics/MetricKitReceiver.swift` |
| Бортовий самописець Швидкого LiDAR | `App/Diagnostics/QuickLidarFlightRecorder.swift` (+ виклики в `QuickLidarModel`, `QuickLidarPipeline`, `ARKitLidarSession`) |
| Object Capture і флоу зйомки | `App/Diagnostics/CaptureLogging.swift` |
| ZIP і короткий звіт; екран | `App/Diagnostics/DeveloperReport.swift`, `App/Diagnostics/DeveloperReportScreen.swift` |
| Запис, кодування, редагування, файли сесій, ротація | `Packages/LidarkaCore/Sources/ScanCore/Diagnostics{Record,Journal,Report}.swift` |
| Детектор стрибків пози, статистика мешу, replay | `Packages/LidarkaCore/Sources/FusionCore/{PoseJump,ReplayDiagnostics}.swift`, `Sources/lidarka-replay/` |
| Читач звіту, replay на Linux | `scripts/diag/report.cjs`, `scripts/diag/replay.sh` |

## Журнал

- **Де:** `Library/Logs/journal/` (виключено з резервних копій iCloud і Finder). Один файл на запуск: `session-<yyyyMMddTHHmmssZ>-<8 hex>.jsonl`; імена сортуються за часом, тож ротація не читає дат файлів.
- **Ліміти:** разом ~10 МБ і не більше 40 сесій; найстаріші видаляються під час запуску. Одна сесія — до 4 МБ: далі один запис `journal_full` і тиша до наступного запуску.
- **Що пишеться:** у журнал — `info` і вище; `debug` іде лише в `os.Logger`. Запис — на власній черзі `utility`, головний потік і черги зйомки не чекають. Буфер скидається за 1 с після першого запису, одразу на `fault`, у фоні, на попередженні про пам'ять, на завершенні й після кожного `ql_summary`.
- **Гарячі цикли** не пишуть покадрово: `ql_tick` раз на секунду, `ql_pose_jump` ≤ 3/с, `ql_tracking` ≤ 4/с, `oc_feedback` ≤ 1/с (пропущене — лічильник `unlogged`).
- **Консоль Mac:** те саме видно в Console.app або `log stream --predicate 'subsystem == "com.dutchakdev.lidarka"'`.

### Запис

Один JSON на рядок, ключі в такому порядку, числа до 4 знаків, `NaN`/`∞` → `null`:

```json
{"time":"2026-12-06T14:12:03.120Z","uptime":42.18,"level":"info","category":"quickLidar","event":"ql_tick","fields":{"blocks":5120,"block_cap":40000,"fuse_hz":29.8,"t":3,"tracking":"normal","tri":180000,"tri_cap":200000}}
```

| Поле | Що |
|---|---|
| `time` | UTC, ISO 8601 з мілісекундами |
| `uptime` | секунди від запуску, монотонний годинник (`ContinuousClock`, без boot time) |
| `level` | `info` · `notice` · `warning` · `error` · `fault` |
| `category` | `app` · `capture` · `quickLidar` · `objectCapture` · `fusion` · `processing` · `library` · `storage` · `export` · `import` · `support` · `viewer` |
| `event` | стабільна назва snake_case (таблиця нижче) |
| `message` | короткий текст, відредагований (буває відсутній) |
| `fields` | плоскі ключ-значення: рядок, ціле, дробове, bool |

Перший запис сесії — `session_start` (`notice`) із заголовком: `app_version`, `build`, `commit`, `internal`, `ios`, `device` (`hw.machine`, напр. `iPhone18,2`), `locale`, `low_power`, `thermal`, `free_disk_bytes`, `memory_bytes`, `session` (UUID запуску), `launch` (номер запуску).

### Категорії й події

| Категорія | Події |
|---|---|
| `app` | `session_start`, `app_phase`, `memory_warning`, `thermal_state`, `low_power`, `app_terminate`, `journal_full`, `metrickit_diagnostic`, `metrickit_metrics`, `report_made`, `report_handoff`, `report_failed`, `report_copied` |
| `capture` | `capture_open`, `capture_unavailable`, `capture_step` (`mode`, `step`, `shots`; `failed` → error, `no_room` → warning), `capture_pause`, `capture_resume`, `capture_bundle_failed`, `capture_hint` (підказка: `issue`, `stalled`, `shots`; зупинка кадрів → warning), `capture_hint_end` |
| `quickLidar` | екран: `ql_open`, `ql_hand_off`, `ql_detail`, `ql_limit` («Обмежити»), `ql_no_room`, `ql_call`, `ql_thermal`, `ql_storage`, `ql_camera_interrupted`, `ql_camera_interruption_ended`, `ql_camera_busy`, `ql_camera_failed`, `ql_tracking`; запис: `ql_record_start` (деталізація, `voxel_mm`, `block_cap`, `pool_mb`, `tri_cap`, `mem_mb`, `limit`), `ql_tick`, `ql_pose_jump`, `ql_scene_limit`, `ql_pause`, `ql_resume`, `ql_stop`, `ql_discard`, `ql_raw_write_failed`, `ql_bundle_failed`, `ql_record_failed`; фіналізація: `ql_finalize` (тривалість кожного етапу `geometry_s` · `plan_s` · `bake_s` · `encode_s` · `write_s`, трикутники `extracted_tri` → `final_tri` → `model_tri`; дзеркала: `mirrors` — знайдено, `mirror_removed_tri` — прибрано трикутників відображень до спрощення, `mirror_s` — секунди, вже в `geometry_s`), `ql_finalize_failed`; підсумок: `ql_summary` |
| `objectCapture` | `oc_state`, `oc_failed`, `oc_feedback`, `oc_tracking`, `oc_shots` (кожні 25), `oc_pass_completed` |
| `processing` | `job_start`, `job_stage` (етап, `stage_s`), `job_end` (`completed` · `cancelled` · `failed`), `job_done`, `job_failed`, `job_resumed_after_launch`, `job_failed_after_launch`, `lidar_replay_finalize` («Обробити знову» для LiDAR; ті самі поля етапів і дзеркал, що в `ql_finalize`) |
| `library` | `library_loaded` (кількість, обсяги), `library_load_failed`, `captures_recovered` |
| `storage` | `storage_raw_deleted`, `storage_cache_cleared` (звільнено МБ) |
| `export` | `export_written` (пресет, формати, куди, секунди), `export_handoff`, `export_failed` |
| `import` | `import_start` (лише розширення), `import_done`, `import_failed` (етап, вид збою), `import_demo_failed` |
| `support` | `support_purchase` (`success` · `pending` · `cancelled` · `unverified` · `failed`), `support_restore`, `support_code` (`redeemed` або вид помилки), `support_product_unavailable` |
| `viewer` | `viewer_loaded`, `viewer_missing`, `viewer_load_failed` |

**`ql_tick`** (раз на секунду під час запису): `t`, `tracking` + `reason` (ARKit: `initializing`, `excessive_motion`, `insufficient_features`, `relocalizing`), `fuse_hz`, `preview_hz`, `blocks`/`block_cap`, `dropped`, `tri`/`tri_cap` (трикутники живого мешу проти місткості), `tri_wanted` (скільки їх має об'єм при поточному кроці; більше за `tri` — буфер повний і частину не показано), `tri_stride` (крок живого мешу: 1, 2 або 4 вокселі, [quick-lidar § Крок](quick-lidar.md#крок)), `fused`, `frames`, `keyframes`, `jumps`, `thermal`, `mem_mb`, `dist_m`, `paused`, `raw_write_failed`.

**`ql_summary`** (один на запис; `warning`, якщо були стрибки, переповнений прев'ю, викинуті блоки, нагрів ≥ serious або збій): `outcome`, тривалість, кадри, `blocks_max`/`block_cap`, `dropped`, `tri_max`/`tri_cap`, `preview_full_s` (секунд, коли прев'ю ≥ 98 % місткості або трикутники не влізли), `tri_wanted_max`, `tri_stride_max` (найгрубший крок за запис), `tracking_limited_s`, `jumps`, `pauses`, `interruptions`, `thermal_max`, середня й мінімальна частота злиття і прев'ю, `mem_min_mb`.

**Стрибок пози** (`PoseJumpDetector`, чиста функція в `FusionCore`): між сусідніми кадрами зсув > max(5 см, 1,5 м/с · Δt) або поворот > max(10°, 240°/с · Δt); проміжки довші за 0,5 с не судяться (пауза, перерва трекінгу).

### Чого журнал не пише ніколи

- Назв сканів і файлів, шляхів (у повідомленнях замінюються на `<path>`), тексту, який людина ввела (пошук, перейменування, код підтримки), кадрів і зображень, геолокації, email (`<email>`), ідентифікаторів Apple ID і транзакцій.
- Скан — лише UUID. Системні помилки — домен і код (`NSCocoaErrorDomain 640`), без їхнього тексту з іменами файлів; власні — тип і значення, відредаговані.
- `os.Logger` отримує той самий рядок із `privacy: .public`: усі значення неособисті за побудовою.

## MetricKit

`MetricKitReceiver` підписується при запуску. Діагностика (збої, зависання, CPU- і disk-write-винятки) приходить зазвичай під час наступного запуску, метрики — раз на добу. Кожен payload зберігається як є (`jsonRepresentation()`) у `Library/Logs/metrickit/diagnostic-<кінець>-<id>.json` або `metric-…`, до 20 файлів і 2,5 МБ кожного виду, і логується `metrickit_diagnostic` (`error`, якщо там збій або зависання: `exception_type`, `signal`, `hang_s`) чи `metrickit_metrics`.

## Звіт для розробника

Налаштування › «Звіт для розробника» (рядок одразу після «Про застосунок», іконка `ladybug`) і меню внутрішніх інструментів. У макеті v1 цього рядка немає: це свідоме доповнення в стилі решти налаштувань.

Екран простими словами каже, що всередині, чого там немає, і що звіт лишається на пристрої, доки ним не поділишся. Нижче — пристрій, iOS, версія, коміт, **вільне місце** (показується до відправлення: причина `7D9E.1` у privacy manifest), обсяг журналу, кількість сесій і звітів про збої.

**«Поділитися звітом»** → `Lidarka-report-<yyyyMMdd-HHmm>.zip` (локальний час) через системне меню. ZIP без стиснення, без ZIP64 (до 4 ГіБ):

| Шлях | Що | Ліміт |
|---|---|---|
| `report.json` | заголовок зараз, сесії (записи, попередження, помилки), останні `ql_summary` і `ql_finalize`, кількість MetricKit, зміст ZIP, що не влізло (`skipped`), сирий скан | — |
| `journal/*.jsonl` | сесії журналу | 12 МБ, найновіші першими |
| `metrickit/*.json` | payload-и MetricKit | 40 файлів, 5 МБ |
| `scan/scan.json` | маніфест вибраного скану, назва замінена на `Scan`, текст збою відредаговано | лише з перемикачем |
| `scan/capture/**` | `lidar/` (глибина, пози) першим, потім кадри; без `checkpoint/` Object Capture | 3,5 ГБ |

Перемикач **«Додати сирі дані скану»** вимкнений за замовчуванням; під ним — вибір скану з сирими даними й їхній обсяг. Тимчасовий ZIP видаляється, щойно меню «Поділитися» закриється.

**«Скопіювати короткий звіт»** кладе в буфер текст ≤ 16 КБ: заголовок, останні `ql_summary`/`ql_finalize`, потім попередження й помилки від найновішої сесії; обрізане позначено.

### Як власник надсилає звіт

1. Відтворити проблему (або одразу після неї) відкрити Налаштування › «Звіт для розробника».
2. «Поділитися звітом» → AirDrop, Telegram, Пошта чи «Зберегти у Файли». Для проблем меша Швидкого LiDAR — увімкнути «Додати сирі дані скану» і вибрати цей скан (великий файл: краще AirDrop або Файли).
3. Для швидкого питання — «Скопіювати короткий звіт» і вставити в чат.

Розробник кладе ZIP у `reports/` у корені репозиторію (тека в `.gitignore`, звіти ніколи не комітяться).

### Як розробник читає звіт

```sh
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412.zip   # розпакує в reports/Lidarka-report-20261206-1412/
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412       # уже розпакований
node scripts/diag/report.cjs <zip> --all                                # увесь таймлайн (типово — останні 200 рядків)
```

Виводить: пристрій і збірку; сесії; попередження й помилки за часом (UTC, `+uptime`); кожен запис Швидкого LiDAR як посекундну таблицю `ql_tick` (колонка `step` — крок живого мешу, `-` у старих журналах) з підсумком і фіналізацією (і рядком `mirrors: N found · M triangle(s) of reflections removed · s`); «Обробити знову» (`lidar_replay_finalize`) з тим самим рядком; **аномалії** — стрибки пози, прев'ю ≥ 98 % місткості або `tri_wanted` > `tri` (скільки не влізло), нагрів serious/critical, пам'ять < 400 МБ, викинуті блоки, трекінг не normal (з причинами), збої запису сирих даних, `journal_full`, попередження про пам'ять; MetricKit — назви винятку й сигналу (`EXC_BAD_ACCESS / SIGSEGV`), причина, верхні кадри потоку збою як `binary +offset`, тривалість зависань. ZIP перевіряється: CRC, імена без `..` і абсолютних шляхів. ZIP, перепакований Finder (deflate, тека всередині), теж читається.

Кадри стеку — зміщення в бінарнику; символи дає dSYM з архіву TestFlight (`uploadSymbols` увімкнено, тож ті самі збої видно й в Xcode › Organizer).

### Відтворити скан на Linux

Якщо у звіті є `scan/capture`, `report.cjs` друкує команду:

```sh
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412              # параметри як на пристрої
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --voxel 0.02 # інший воксель
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --keep-mirrors                 # без фільтра дзеркал
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --mirrors-ply /data/mirrors.ply # що прибрав фільтр
```

`replay.sh` запускає `lidarka-replay` (release) у Docker через `scripts/swift-linux.sh` з текою звіту в `/data`. Еталон TSDF на CPU (`FusionCore`, той самий, що «Обробити знову») зливає записану глибину й пози, друкує кадри, тривалість, стрибки пози (до 20), блоки й викинуті блоки, а для сирого і фінального мешу — трикутники, межі, найдовше ребро, трикутники з ребром > 4 вокселів, вершини NaN/∞, вироджені трикутники; пише `replay-raw.ply` і `replay-final.ply` поруч. Рядок `mirrors:` — фільтр дзеркал ([quick-lidar § Дзеркала](quick-lidar.md#дзеркала)): скільки знайдено, скільки стін перевірено, скільки трикутників прибрано. Під ним — рядок на кожну стіну, за якою щось є: нормаль, центр, площа, де площина дзеркала (см перед стіною, нахил), яка частка доказів за стіною збіглася з відображенням, що прибрано. Або «the camera was behind it: not checked». `--keep-mirrors` вимикає фільтр, `--mirrors-ply <шлях у /data>` пише прибрані трикутники окремим PLY. Довгі ребра шукати в сирому меші (він такий, як живий): у фінальному їх дає спрощення пласких ділянок. Приймає також теку скану (`capture/`) або саму `capture/`. Код виходу: 0 — є меш, 1 — порожньо, 2 — неправильний виклик.

## Коміт збірки

`scripts/ci/common.sh` (`lk_load_commit`) експортує `LK_COMMIT` = `git rev-parse --short=7 HEAD` перед `xcodegen generate`; `project.yml` записує його в Info.plist `LidarkaCommit`. Задачі `build`, `test`, `testflight` логують `commit …` і перевіряють ключ у зібраному застосунку (розбіжність — лише попередження). Збірка без цих скриптів (Xcode вручну) має `unknown`. Коміт видно в заголовку журналу і звіту, на екрані звіту та в «Про застосунок» внутрішніх збірок (не в режимі скріншотів).

## Приватність

- App Privacy лишається **Data Not Collected**: застосунок нічого не передає сам; звіт іде лише через системне меню «Поділитися», коли людина цього хоче ([app-store](../release/app-store.md#приватність)).
- Privacy manifest: вільне місце в журналі й звіті — `DiskSpace` `7D9E.1` (додаткова причина до `E174.1` і `85F4.1`). Дати файлів і boot time не читаються: ротація за іменами, годинник — `ContinuousClock`.
- Політика приватності сайту (`site/privacy/`, `site/uk/privacy/`) описує журнал і звіт.

## Тести

| Що | Де | Команда |
|---|---|---|
| Кодування запису, час, рівні, редагування, ротація й ліміти журналу | `ScanCoreTests/DiagnosticsJournalTests.swift` | `scripts/swift-linux.sh test` |
| План ZIP (порядок, ліміти, сирий скан лише за вибором), `report.json`, короткий звіт і обрізання | `ScanCoreTests/DiagnosticsReportTests.swift` | те саме |
| Детектор стрибків, статистика мешу, replay синтетичного запису зі стрибком | `FusionCoreTests/PoseJumpTests.swift` | те саме |
| Фільтр дзеркал і його звіт у replay | `FusionCoreTests/MirrorFilterTests.swift` | те саме |
| Коміт, справжній ZIP (з/без скану, ліміт), короткий звіт, черга запису, самописець → журнал | `AppTests/DiagnosticsTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Поля дзеркал у фіналізації (`mirrors`, `mirror_removed_tri`, `mirror_s`) | `AppTests/LidarReplayEngineTests.swift` | те саме |
| Читач звіту: ZIP (stored/deflate, CRC, небезпечні імена), таблиці, аномалії, рядок дзеркал, «Обробити знову», MetricKit, CLI | `scripts/diag/report.test.cjs` | `node --test scripts/diag/report.test.cjs` |
