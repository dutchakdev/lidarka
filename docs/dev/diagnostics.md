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
    LAB["Internal › AI cleanup lab"] -->|прогін| AIL["capture/ai-lab/&lt;час&gt;/<br/>run.json · masks.bin · mesh.ply"]
    AIL --> SCAN
    SCAN["скан: capture/ + scan.json<br/>(лише якщо ввімкнено)"] -.-> REP
    REP -->|Поділитися звітом| ZIP["Lidarka-report-….zip"]
    REP -->|Скопіювати короткий звіт| TXT["текст ≤ 16 КБ"]
  end
  ZIP -->|AirDrop · месенджер · Файли| DEV["reports/ у репозиторії"]
  TXT -->|чат| DEV
  DEV --> READ["scripts/diag/report.cjs"]
  DEV --> REPLAY["scripts/diag/replay.sh<br/>lidarka-replay (CPU TSDF)"] --> PLY["replay-final.ply"]
  DEV --> AIREPLAY["scripts/diag/ai-lab.sh<br/>lidarka-cleanup --lab-run"] --> AIOUT["replay/kept.ply · dropped.ply · masks.png"]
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
| Детектор стрибків пози й пауза після них, статистика мешу, replay | `Packages/LidarkaCore/Sources/FusionCore/{PoseJump,ReplayDiagnostics}.swift`, `Sources/lidarka-replay/` |
| Поля витягу фінальної поверхні (`extract_*`) | `App/Diagnostics/QuickLidarExtractionFields.swift`, `FusionCore/FinalExtraction.swift` |
| Читач звіту, replay на Linux | `scripts/diag/report.cjs`, `scripts/diag/replay.sh` |
| AI-обробка: події `ai_run`, `ai_cancelled`, `ai_failed`; запис прогону у внутрішніх збірках | `App/AI/DeviceAICleanupEngine.swift` ([AI-обробка](ai-cleanup.md)) |
| AI cleanup lab: екран, подія `ai_lab_run`, запис прогону | `App/Internal/ObjectCleanupLab.swift` |
| Прогін лабораторії (формат `run.json`, маски, меш, `summaryLines`), контактний аркуш масок; саме очищення | `Packages/LidarkaCore/Sources/FusionCore/ObjectCleanupLabRun.swift`, `ObjectCleanupContactSheet.swift`; `ObjectCleanup.swift` |
| Повтор прогону на Linux | `Sources/lidarka-cleanup/`, `scripts/diag/ai-lab.sh` |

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
| `category` | `app` · `capture` · `quickLidar` · `objectCapture` · `fusion` · `processing` · `library` · `storage` · `export` · `import` · `support` · `viewer` · `ai` |
| `event` | стабільна назва snake_case (таблиця нижче) |
| `message` | короткий текст, відредагований (буває відсутній) |
| `fields` | плоскі ключ-значення: рядок, ціле, дробове, bool |

Перший запис сесії — `session_start` (`notice`) із заголовком: `app_version`, `build`, `commit`, `internal`, `ios`, `device` (`hw.machine`, напр. `iPhone18,2`), `locale`, `low_power`, `thermal`, `free_disk_bytes`, `memory_bytes`, `session` (UUID запуску), `launch` (номер запуску).

### Категорії й події

| Категорія | Події |
|---|---|
| `app` | `session_start`, `app_phase`, `memory_warning`, `thermal_state`, `low_power`, `app_terminate`, `journal_full`, `metrickit_diagnostic`, `metrickit_metrics`, `report_made`, `report_handoff`, `report_failed`, `report_copied` |
| `capture` | `capture_open`, `capture_unavailable`, `capture_step` (`mode`, `step`, `shots`; `failed` → error, `no_room` → warning), `capture_pause`, `capture_resume`, `capture_bundle_failed`, `capture_hint` (підказка: `issue`, `stalled`, `shots`; зупинка кадрів → warning), `capture_hint_end` |
| `quickLidar` | екран: `ql_open`, `ql_kernels` (ядра Metal скомпільовано, `compile_s`; раз на процес), `ql_hand_off`, `ql_detail`, `ql_limit` («Обмежити»), `ql_no_room`, `ql_call`, `ql_thermal`, `ql_storage`, `ql_memory_warning` (попередження про пам'ять до запису), `ql_camera_interrupted`, `ql_camera_interruption_ended`, `ql_camera_busy`, `ql_camera_failed`, `ql_tracking`; запис: `ql_record_start` (деталізація, `voxel_mm`, `block_cap`, `pool_mb`, `tri_cap`, `mem_mb`, `limit`; `scene_mesh`, коли пишеться сітка ARKit), `ql_tick`, `ql_pose_jump` (`translation_m`, `rotation_deg`, `dt_ms`, `tracking`, `n`, `holds` — пауз злиття досі), `ql_memory_stop` (запис зупинився через пам'ять: `reason` = `warning` — попередження системи, `threshold` — `os_proc_available_memory` < 300 МБ; `mem_mb`, `blocks`, `frames`), `ql_scene_limit`, `ql_pause`, `ql_resume`, `ql_stop`, `ql_discard`, `ql_raw_write_failed`, `ql_bundle_failed`, `ql_record_failed`; фіналізація: `ql_finalize` (тривалість кожного етапу `geometry_s` · `accuracy_s` · `plan_s` · `bake_s` · `colour_s` · `fill_s` · `encode_s` · `write_s`, трикутники `extracted_tri` → `final_tri` → `model_tri`; дзеркала: `mirrors` — знайдено, `mirror_removed_tri` — прибрано трикутників відображень до спрощення, `mirror_s` — секунди, вже в `geometry_s`; витяг поверхні під бюджет пам'яті, [quick-lidar § Пам'ять фіналізації](quick-lidar.md#память-фіналізації): `extract_stride` — крок 1, 2 чи 4, `extract_predicted_tri` — прогноз на цьому кроці проти фактичного `extracted_tri`, `extract_predicted_full_tri` — прогноз на кроці 1, `extract_budget_mb`, `extract_predicted_mb`, `extract_peak_mb` — буфери витягу на піку, `extract_attempts` — більше 1, якщо прогноз схибив, `extract_truncated` — не влізло й на кроці 4; текстура й точність — [нижче](#поля-текстури-й-точності-фіналізації)), `ql_finalize_failed`; класифікована сітка ARKit (internal, [quick-lidar](quick-lidar.md#класифікована-сітка-arkit-internal-s-ai-3)): `ql_scene_mesh` (`anchors`, `retired`, `faces`, `vertices`, `classified` — якорів із класами, `size_mb`, `convert_s` — копія з буферів, `write_s`), `ql_scene_mesh_failed`; підсумок: `ql_summary` |
| `objectCapture` | `oc_state`, `oc_failed` (справжній збій сесії, `error`; `failure` — вид), `oc_cancelled` (`info`: сесія підтверджує власне скасування — людина скасувала зйомку чи закрила екран; старі збірки писали це як `oc_failed failure=cancelled` з `error`, `scripts/diag/report.cjs` читає такі записи як `oc_cancelled`), `oc_feedback`, `oc_tracking`, `oc_shots` (кожні 25), `oc_pass_completed` |
| `processing` | `job_start`, `job_stage` (етап, `stage_s`), `job_end` (`completed` · `cancelled` · `failed`), `job_done`, `job_failed`, `job_resumed_after_launch`, `job_failed_after_launch`, `lidar_replay_finalize` («Обробити знову» для LiDAR; ті самі поля етапів, дзеркал, витягу, текстури й точності, що в `ql_finalize`; `held_frames` — записані кадри, пропущені як тримані після стрибка пози) |
| `library` | `library_loaded` (кількість, обсяги), `library_load_failed`, `captures_recovered` |
| `storage` | `storage_raw_deleted`, `storage_cache_cleared` (звільнено МБ) |
| `export` | `export_written` (пресет, формати, куди, секунди), `export_handoff`, `export_failed` |
| `import` | `import_start` (лише розширення), `import_done`, `import_failed` (етап, вид збою), `import_demo_failed` |
| `support` | `support_purchase` (`success` · `pending` · `cancelled` · `unverified` · `failed`), `support_restore`, `support_product_unavailable` |
| `viewer` | `viewer_loaded`, `viewer_missing`, `viewer_load_failed` |
| `ai` | AI-обробка ([ai-cleanup](ai-cleanup.md)): `ai_run` (нижче), `ai_cancelled` (info: людина скасувала; `stage`, `total_s`), `ai_failed` (`stage`: `model` — оригінал не прочитався або його немає, `cleanup` — Vision чи очищення, `save` — версія не записалась; при `misaligned` ще `depth_agreement_mm`), `ai_bundle_failed` (внутрішня збірка: прогін не записався в `capture/ai-lab/`). AI cleanup lab (лише internal): `ai_lab_run` (нижче), `ai_lab_failed` (`stage`: `model` — модель не прочиталась, `cleanup` — прогін; при `misaligned` ще `depth_agreement_mm`), `ai_lab_bundle_failed` (прогін не записався в `capture/ai-lab/`). AI space lab (S-AI-3): `ai_space_run` (нижче), `ai_space_failed`, `ai_space_bundle_failed` — поля як у `ai_lab_*` |

**`ql_tick`** (раз на секунду під час запису): `t`, `tracking` + `reason` (ARKit: `initializing`, `excessive_motion`, `insufficient_features`, `relocalizing`), `fuse_hz`, `preview_hz`, `blocks`/`block_cap`, `dropped`, `tri`/`tri_cap` (трикутники живого мешу проти місткості), `tri_wanted` (скільки їх має об'єм при поточному кроці; більше за `tri` — буфер повний і частину не показано), `tri_stride` (крок живого мешу: 1, 2 або 4 вокселі, [quick-lidar § Крок](quick-lidar.md#крок)), `fused`, `frames`, `keyframes`, `jumps`, `holds` і `hold_s` (паузи злиття після стрибків пози й їхні секунди від початку запису; лише після першої), `holding` (пауза зараз), `thermal`, `mem_mb`, `dist_m`, `paused`, `raw_write_failed`, `ar_hz` (кадри камери, що дійшли до конвеєра за останню секунду: 60, коли ARKit встигає), `skipped` (кадри, які черга злиття пропустила від початку запису, бо ще була зайнята попереднім); з сіткою ARKit — `mesh_anchors`, `mesh_retired`, `mesh_faces`.

**`ql_summary`** (один на запис; `warning`, якщо були стрибки, переповнений прев'ю, викинуті блоки, нагрів ≥ serious, зупинка через пам'ять або збій): `outcome`, тривалість, кадри, `blocks_max`/`block_cap`, `dropped`, `tri_max`/`tri_cap`, `preview_full_s` (секунд, коли прев'ю ≥ 98 % місткості або трикутники не влізли), `tri_wanted_max`, `tri_stride_max` (найгрубший крок за запис), `tracking_limited_s`, `jumps`, `jump_holds` і `jump_hold_s` (паузи злиття після стрибків пози, [quick-lidar § Стрибки пози](quick-lidar.md#стрибки-пози)), `memory_stop` (`warning` / `threshold`, якщо запис зупинився через пам'ять), `pauses`, `interruptions`, `thermal_max`, середня й мінімальна частота злиття і прев'ю (`preview_hz_avg`, ціль ≥ 10 Гц), `ar_hz_avg`/`ar_hz_min`, `skipped`, `mem_min_mb`; з сіткою ARKit — `scene_mesh`, `mesh_anchors_max`, `mesh_faces_max`.

**`ai_run`** (один на прогін «AI-обробки», і тоді, коли нічого не збережено): `scan`, `source` (конвеєр оригіналу), `route` (`object` · `space`), `outcome` (`cut_out` · `cleaned` · `nothing_to_clean` · `nothing_found`), `keyframes`, `empty_keyframes`, `subject_share`, `looked_at` · `view_spread_deg` · `inside` (коли предмет знайдено), `tri`, `depth_agreement_mm`; предмет — `kept_tri`, `removed_share`; простір — `space_outcome`, `person_tri`, `transient_tri`, `snapped`, `holes`, `floaters`, `with_people`; текстура — `texture` (`rebuilt` · `dropped` · `none`), `texture_px` (сторона до → після), `texels_kept`, `texels_blanked`; `vision_s`, `cleanup_s`, `texture_s`, `total_s`, `saved`.

**`ai_lab_run`** (один на прогін лабораторії, і тоді, коли нічого не лишилось): `scan` (UUID), `outcome` (`kept` · `no_instances` · `no_single_subject` · `target_not_segmented` · `voted_out`), `keyframes`, `empty_keyframes` (Vision нічого не знайшов), `with_instance`, `focus_source` / `target_source` (звідки ціль: `limit_box` · `camera_rays` · `centre_hit` · `given_focus` · `consensus` · `point` · `none`), `focus_used` / `needed` (у скількох кадрах фокус влучив в екземпляр і скільки треба), `views_used`, `views_skipped`, `focus_skip_<причина>` і `skip_<причина>` (лише ненульові: `no_instance`, `no_focus`, `focus_outside_image`, `no_instance_near_focus`, `seed_not_seen`, `seed_not_labelled`), `consensus_seeds` · `consensus_coverage` · `consensus_accepted` (якщо шукали спільний об'єкт), `tri`, `kept_tri`, `kept_m2`, `area_m2`, `people`, `vision_s`, `cleanup_s`, `total_s`, `saved`, `depth_agreement_mm`, `bundle` (ім'я теки прогону). Маршрут «AI-обробки» (S-AI-2b, [правила](../spikes/s-ai-2-object-cleanup.md#маршрут-предмет-чи-простір)): `route` (`object` · `space` — що виконано), `route_auto` (що сказали правила), `route_manual` (вибрано вручну), `subject_share` (частка кадрів з одним предметом), `looked_at` · `view_spread_deg` · `inside` (лише коли предмет знайдено), `subject_m` (діагональ лишеного, м), `route_s`.

**`ai_space_run`** (один на прогін AI space lab, [спайк S-AI-3](../spikes/s-ai-3-space-cleanup.md)): `scan`, `outcome` (`cleaned` · `no_structure` · `unchanged`), `labels` (`arkit` · `none`), `scene_mesh` (скан має сітку ARKit), `label_coverage`, `keyframes`, `with_people`, `failed_keyframes`, `tri`, `planes`, `snapped`, `rms_before_mm` → `rms_after_mm` (на площинах, зважено за площею), `person_tri`, `transient_tri` (те, що рухалось), `grown_tri`, `protected_tri`, `holes_filled`, `hole_m2`, `hole_skip_<причина>`, `floaters`, `removed_tri`, `removed_m2`, `kept_tri`, `added_tri`, `people`, `vision_s`, `cleanup_s`, `total_s`, `saved`, `depth_agreement_mm`, `vision_error`, `bundle`.

**Стрибок пози** (`PoseJumpDetector`, чиста функція в `FusionCore`): між сусідніми кадрами зсув > max(5 см, 1,5 м/с · Δt) або поворот > max(10°, 240°/с · Δt); проміжки довші за 0,5 с не судяться (пауза, перерва трекінгу).

### Поля текстури й точності фіналізації

`ql_finalize` і `lidar_replay_finalize` ([quick-lidar § Текстура](quick-lidar.md#текстура), [§ Точність](quick-lidar.md#точність)):

| Поле | Що це |
|---|---|
| `keyframes` | ключових кадрів оцінено (≤ 160) |
| `capture_kf`, `kf_dropped` | ключових кадрів у capture; скільки бюджет запису замінив (їхніх JPEG уже немає) |
| `kf_chosen`, `texture_kf` | кадрів обрано жадібним покриттям; кадрів, які справді дали чарт (їх декодує запікання) |
| `kf_budget_hit` | бюджет текстури (120 / 96) зупинив вибір, хоча інші кадри ще додали б поверхню |
| `textured_tri`, `fallback_tri` | трикутники з картинкою: строгий прохід; запасний (дуже навскіс або обрізані краєм кадру) |
| `diffused_tri`, `neutral_tri` | без картинки: колір від сусідів; нейтральний сірий (сусідів із текстурою немає) |
| `unseen_tri`, `unseen_share` | без картинки разом (`diffused_tri` + `neutral_tri`) і їхня частка моделі |
| `miss_outside_tri`, `miss_partial_tri`, `miss_oblique_tri`, `miss_occluded_tri`, `miss_budget_tri` | чому строгий прохід не дав картинки, одна причина на трикутник (у сумі — `fallback_tri` + `unseen_tri`): поза кожним кадром або спиною до нього; обрізаний краєм; надто навскіс; заслонений; бачив кадр, який бюджет не обрав |
| `gain_kf`, `gain_min`, `gain_max`, `gain_clamped` | колір ([quick-lidar § Колір](quick-lidar.md#колір-експозиція-баланс-білого-шви)): кадрів, чиє підсилення вирішили перекриття (решта — 1); найменше й найбільше підсилення (будь-який канал); кадрів, які вперлися в обмеження |
| `colour_samples`, `colour_outliers` | вибірок «кадр — трикутник» для підсилень; скільки робастний розв'язок відкинув (відблиски, заслони, похибки пози) |
| `overlap_err_before`, `overlap_err_after` | середня \|Δ\| кольору того самого трикутника у двох кадрах, рівні 0–255: як знято → з підсиленнями |
| `seam_edges`, `seam_err_before`, `seam_err_gains`, `seam_err_after` | ребер меша, де сходяться чарти різних кадрів; середня \|Δ\| поперек шва: як запечено → з підсиленнями → у готовому атласі (і зсуви чартів, і вирівнювання) |
| `accuracy_mm`, `accuracy_px`, `accuracy_frames` | медіана \|модель − LiDAR\|, мм; скільки пікселів і кадрів глибини порівняно. Це узгодженість із сенсором, не точність проти рулетки |

Журнали 0.12 і раніше мають лише `keyframes` і `unseen_tri` (там це сірі трикутники). Поля кольору й `colour_s` — у збірках після 0.14; `report.cjs` друкує їх рядком `colour:`.

### Чого журнал не пише ніколи

- Назв сканів і файлів, шляхів (у повідомленнях замінюються на `<path>`), тексту, який людина ввела (пошук, перейменування), кадрів і зображень, геолокації, email (`<email>`), ідентифікаторів Apple ID і транзакцій.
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
| `scan/capture/**` | `lidar/` (глибина, пози) першим, потім `ai-lab/` (прогони AI cleanup lab, [нижче](#ai-cleanup-lab-повтор-прогону-на-linux)), потім кадри; без `checkpoint/` Object Capture | 3,5 ГБ |

Перемикач **«Додати сирі дані скану»** вимкнений за замовчуванням; під ним — вибір скану з сирими даними й їхній обсяг. Тимчасовий ZIP видаляється, щойно меню «Поділитися» закриється.

**«Скопіювати короткий звіт»** кладе в буфер текст ≤ 16 КБ: заголовок, останні `ql_summary`/`ql_finalize`, потім попередження й помилки від найновішої сесії; обрізане позначено.

### Як власник надсилає звіт

1. Відтворити проблему (або одразу після неї) відкрити Налаштування › «Звіт для розробника».
2. «Поділитися звітом» → AirDrop, Telegram, Пошта чи «Зберегти у Файли». Для проблем меша Швидкого LiDAR — увімкнути «Додати сирі дані скану» і вибрати цей скан (великий файл: краще AirDrop або Файли).
3. Для швидкого питання — «Скопіювати короткий звіт» і вставити в чат.
4. Після **AI cleanup lab** — «Додати сирі дані скану» і вибрати той скан, на якому її запускали: її прогони лежать у його сирих даних (`capture/ai-lab/`).

Розробник кладе ZIP у `reports/` у корені репозиторію (тека в `.gitignore`, звіти ніколи не комітяться).

### Як розробник читає звіт

```sh
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412.zip   # розпакує в reports/Lidarka-report-20261206-1412/
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412       # уже розпакований
node scripts/diag/report.cjs <zip> --all                                # увесь таймлайн (типово — останні 200 рядків)
```

Виводить: пристрій і збірку; сесії; попередження й помилки за часом (UTC, `+uptime`); кожен запис Швидкого LiDAR як посекундну таблицю `ql_tick` (колонка `step` — крок живого мешу, `hold` — паузи злиття / їхні секунди, `*` — пауза зараз; `-` у старих журналах) з рядком `memory stop:`, підсумком і фіналізацією (і рядками `mirrors: N found · M triangle(s) of reflections removed · s` , `extraction: stride 2 · predicted X → actual Y triangles (Z at stride 1) · budget … MB, predicted … MB · extractor peak … MB`, `texture: … keyframes used · … chosen of … scored (… in the capture, … replaced)` з розкладом трикутників і причин, `accuracy: median |model − LiDAR| … mm`; для старих журналів — `texture: N keyframes · untextured M triangle(s) (…%)`); «Обробити знову» (`lidar_replay_finalize`) з тими самими рядками й `held after pose jumps: N recorded frame(s) left out`; секцію **AI cleanup lab** (події категорії `ai` і кожен прогін із `scan/capture/ai-lab/`: пристрій і збірка, `outcome`, звідки фокус і в скількох кадрах він влучив, причини пропусків, спільний об'єкт, ціль, модель проти LiDAR, і команда `scripts/diag/ai-lab.sh` для найновішого; якщо подія є, а прогону у звіті немає, — підказка надіслати звіт із сирими даними); **аномалії** — стрибки пози, паузи злиття після них (скільки й секунд), зупинка через пам'ять (причина, скільки лишалось), фінальна поверхня з кроком > 1 або обрізана через бюджет, прев'ю ≥ 98 % місткості або `tri_wanted` > `tri` (скільки не влізло), нагрів serious/critical, пам'ять < 400 МБ, викинуті блоки, трекінг не normal (з причинами), збої запису сирих даних, понад 20 % моделі без картинки (і для «Обробити знову»), бюджет ключових кадрів (запис замінював кадри; у старих збірках — жодного кадру після 120-го, видно з `ql_tick`; бюджет текстури зупинив вибір), `journal_full`, попередження про пам'ять; MetricKit — назви винятку й сигналу (`EXC_BAD_ACCESS / SIGSEGV`), причина, верхні кадри потоку збою як `binary +offset`, тривалість зависань. ZIP перевіряється: CRC, імена без `..` і абсолютних шляхів. ZIP, перепакований Finder (deflate, тека всередині), теж читається.

Кадри стеку — зміщення в бінарнику; символи дає dSYM з архіву TestFlight (`uploadSymbols` увімкнено, тож ті самі збої видно й в Xcode › Organizer).

### Відтворити скан на Linux

Якщо у звіті є `scan/capture`, `report.cjs` друкує команду:

```sh
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412              # параметри як на пристрої
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --voxel 0.02 # інший воксель
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --keep-mirrors                 # без фільтра дзеркал
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --mirrors-ply /data/mirrors.ply # що прибрав фільтр
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --no-pose-gate                 # злити й кадри, тримані після стрибків пози
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --untextured-ply /data/untextured.ply # що лишилось без картинки
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --every-frame                  # межа: кожен записаний кадр як ключовий
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --pictures /data/pictures --views-ppm /data/views # колір і шви на справжніх кадрах (PPM у pictures/)
```

`replay.sh` запускає `lidarka-replay` (release) у Docker через `scripts/swift-linux.sh` з текою звіту в `/data`. Еталон TSDF на CPU (`FusionCore`, той самий, що «Обробити знову») зливає записану глибину й пози, друкує кадри, тривалість, стрибки пози між записаними кадрами (до 20), скільки кадрів пропущено як тримані після стрибків (`held after jumps: N frames left out` — з міток живого злиття у форматі 2 або з того самого правила по записаних позах у форматі 1; `--no-pose-gate` зливає все), блоки й викинуті блоки, а для сирого і фінального мешу — трикутники, межі, найдовше ребро, трикутники з ребром > 4 вокселів, вершини NaN/∞, вироджені трикутники; пише `replay-raw.ply` і `replay-final.ply` поруч. Під фінальним мешем — рядок `extraction:`: крок, трикутники, прогноз (з кількох блоків вибірки), бюджет і стеля, спроби, пік буферів витягу, `TRUNCATED`. Рядок `mirrors:` — фільтр дзеркал ([quick-lidar § Дзеркала](quick-lidar.md#дзеркала)): скільки знайдено, скільки стін перевірено, скільки трикутників прибрано. Під ним — рядок на кожну стіну, за якою щось є: нормаль, центр, площа, де площина дзеркала (см перед стіною, нахил), яка частка доказів за стіною збіглася з відображенням, що прибрано. Або «the camera was behind it: not checked». `--keep-mirrors` вимикає фільтр, `--mirrors-ply <шлях у /data>` пише прибрані трикутники окремим PLY. Довгі ребра шукати в сирому меші (він такий, як живий): у фінальному їх дає спрощення пласких ділянок. Приймає також теку скану (`capture/`) або саму `capture/`. Код виходу: 0 — є меш, 1 — порожньо, 2 — неправильний виклик.

Далі рядок `accuracy:` — медіана |модель − LiDAR| фінального мешу по 12 записаних кадрах, як її міряє фіналізація ([quick-lidar § Точність](quick-lidar.md#точність)). Потім план текстури, як на пристрої (`QuickLidarTexturing`): скільки кадрів оцінено, обрано й використано (скільки в capture і скільки замінено), `BUDGET HIT`, чарти й масштаб атласу. Час: план; запікання-замінник (пласкі картинки, без декодування JPEG, тож на пристрої довше); колір; дифузія. Рядок `colour:` — підсилення кадрів і |Δ| на перекриттях і швах до й після кожного кроку ([quick-lidar § Колір](quick-lidar.md#колір-експозиція-баланс-білого-шви)); на пласких картинках вони нічого не кажуть. `--pictures <тека>` бере справжні кадри: двійкові PPM з тими самими іменами, що JPEG (`kf-000001.ppm`), розміром, як декодує застосунок. На Linux немає декодера JPEG, тож спершу `magick kf-000001.jpg -resize 1280x1280 <тека>/kf-000001.ppm`. `--no-colour` вимикає крок кольору (для порівняння), `--atlas-ppm <файл>` пише готовий атлас, `--views-ppm <префікс>` — рендери текстурованої моделі з чотирьох записаних поз камери (`<префікс>-1.ppm`…, 640×480), щоб роздивитися шви. Ці файли — приватні дані запису: лише локально, не в git. Розклад трикутників (з картинкою, запасний прохід, дифузія, нейтральні), частка без картинки в трикутниках і в м², причини строгого проходу. `--untextured-ply` пише трикутники без картинки окремим PLY. `--every-frame` планує з кожним записаним кадром як ключовим (лише пози, без бюджету; тримані після стрибків пози пропускаються, як і для точності): так видно, скільки дала б зйомка з кадром у кожній точці. Приймає також теку скану (`capture/`) або саму `capture/`. Код виходу: 0 — є меш, 1 — порожньо, 2 — неправильний виклик.

### AI cleanup lab: повтор прогону на Linux

Кожен прогін **AI cleanup lab** ([спайк S-AI-2](../spikes/s-ai-2-object-cleanup.md#лабораторія-на-пристрої)) записує все, що треба для точного повтору, у сирі дані скану, навіть коли нічого не лишилось:

| Файл у `capture/ai-lab/<yyyyMMddTHHmmssZ>/` | Що |
|---|---|
| `run.json` | `format` 1; збірка й пристрій; модель (шлях у скані, трикутники); ціль (`automatic` · `limit_box` · `point`); усі опції очищення й Vision; сітка масок; час кроків; модель проти LiDAR; повний звіт очищення (`report`: фокус і звідки він, ціль, причини пропусків, спільний об'єкт, `outcome`); на кожен кадр — індекс, ключовий кадр (`images/kf-…jpg`), орієнтація, екземпляри Vision, мітка, причина пропуску, піксель фокуса; рядки, які показала лабораторія; `route` (S-AI-2b): маршрут, що сказали правила, чи вибрано вручну, кожна перевірка зі значенням і порогом, докази (у прогонах до S-AI-2b поля немає) |
| `masks.bin` | маски без стиснення: на кадр `width × height` байтів екземплярів (рядки згори), за ними стільки ж — люди; розміри в `run.json` (`masks`) |
| `mesh.ply` | рівно той меш, який чистили (бінарний PLY: позиції й нормалі) |

У ZIP «Звіт для розробника» тека йде одразу після `lidar/` (з «Додати сирі дані скану» для цього скану). Прогін на 78 кадрів важить ~9 МБ: маски 256×192 з людьми — 7,7 МБ, меш на 60 тис. трикутників — ~1,5 МБ.

```sh
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412.zip    # секція «AI cleanup lab» і команда нижче
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1412               # найновіший прогін
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1412 20261206T141203Z --min-subject-share 0.4
```

`ai-lab.sh` приймає звіт, теку скану або `capture/`, і назву прогону (без неї — найновіший). Решта опцій ідуть у `lidarka-cleanup --lab-run`: `--min-subject-share`, `--seed-share`, `--focus-search-radius`, `--keep-people`, `--no-depth`, `--tap x,y,z` (ціль натиском у метрах), `--route object|space` (маршрут вручну), `--out-dir /data/…`. Запускає `lidarka-cleanup` (release) у Docker з текою в `/data` і друкує:

- `on the device:` — рядки, які показала лабораторія;
- `replay (…)` — той самий звіт заново з тими самими масками, мешем, опціями й ціллю: кадри з екземпляром, фокус (джерело, точка, у скількох кадрах влучив і скільки треба), пропуски фокуса за причинами, спільний об'єкт, голоси й пропуски, що лишилось, `outcome`;
- `the device had: … the same` (або `DIFFERENT`) — порівняння з телефоном;
- `route: object|space (automatic|manual …)` — маршрут «AI-обробки» з рядком на кожне правило (✓/✗, значення й поріг) і доказами; `the device had: route …` — порівняння з маршрутом телефона (якщо прогін його має);
- рядок на кожен кадр: екземпляри, піксель фокуса → мітка або причина, підсумкова мітка або причина.

І пише в `<прогін>/replay/`: `kept.ply` і `dropped.ply` (лишене й викинуте) та `masks.png` — **контактний аркуш** масок, 8 кадрів у ряд:

| На аркуші | Що |
|---|---|
| сірий | глибина мешу в кадрі |
| кольори | екземпляри Vision; той, за який голосували, яскравіше |
| червоний відтінок | люди |
| жовтий хрест і пунктирне коло | фокус і радіус пошуку екземпляра; квадрат на краю — фокус поза кадром |
| блакитний хрест | ціль (спільний об'єкт або натиск) |
| рамка | зелена — кадр голосував, червона — пропущений, сіра — екземплярів немає |
| у куті | індекс і літера причини: `N` немає екземпляра, `B` немає фокуса або він за камерою, `X` фокус поза кадром, `F` біля фокуса немає екземпляра, `U` зерно цілі не видно, `L` зерно не в екземплярі |

Синтетичний прогін без телефона (той самий формат): `scripts/swift-linux.sh run -c release lidarka-cleanup --synthetic [--subject vase] [--scan object] --lab-run-out /data/<тека>` з `LK_SWIFT_DATA=<тека на хості>`. `--subject`: `ring_box` · `wallet` · `cup` · `figurine` (малі, на тумбі), `vase` (середній), `chair` · `sofa` (великі, на підлозі; диван біля стіни). `--scan`: `object` (як сканують цей предмет), `room` (кімнату обвели поглядом, `no_single_subject`; `--room` — те саме), `walk` (пройшли кімнатою), `pan` (панорама за кілька кроків від предмета), `close` (уздовж передньої сторони впритул), `sweep` (повз вазу). Ще `--detail normal|high` або `--voxel <м>` (крок злиття, за замовчуванням — як у Швидкого LiDAR на цій відстані), `--spill <px>` («розлиті» краї масок, як у Vision), `--scene-mesh` (меш сцени без злиття), `--route object|space`.

### AI space lab: повтор прогону на Linux

**AI space lab** ([спайк S-AI-3](../spikes/s-ai-3-space-cleanup.md#лабораторія-на-пристрої)) пише кожен прогін у `capture/ai-lab/<yyyyMMddTHHmmssZ>-space/`, поруч із прогонами AI cleanup lab:

| Файл | Що |
|---|---|
| `run.json` | `"tool": "space"`, `format` 1; збірка й пристрій; модель; усі опції очищення (`cleanup`); звідки класи (`labels`: `arkit` · `none`, якорі й трикутники сітки ARKit); Vision (запит, кадрів з людьми, збої, час); модель проти LiDAR; повний звіт (`report`: площини з RMS до й після, люди, рухоме, дірки з причинами пропуску, сміття, час кроків, `outcome`); на кожен кадр — ключовий кадр, орієнтація, чи є маска людей, пікселі людей; рядки, які показала лабораторія |
| `people.bin` | маски людей без стиснення: на кадр `width × height` байтів 0…255 (рядки згори, орієнтація сенсора); нулі для кадру без маски |
| `mesh.ply` | рівно той меш, який чистили |

Сітку ARKit прогін не копіює: вона вже лежить у `lidar/scene-mesh.*` цього скану. `ai-lab.sh` і `report.cjs` розпізнають такий прогін за `tool`: звіт друкує його п'ятьма рядками (класи, площини й RMS, що прибрано, дірки, час), а `ai-lab.sh` запускає `lidarka-cleanup --lab-run` для простору:

```sh
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1940 20261206T193832Z-space
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1940 20261206T193832Z-space --no-labels   # як без сітки ARKit
```

Опції: `--no-labels` (без класів ARKit, лише геометрія), `--no-depth` (без LiDAR), `--tolerance 0.015` (допуск площин, м), `--out-dir /data/…`. Друкує рядки з телефона, звіт повтору, `the device had: … the same` (або `DIFFERENT`) і рядок на кожен кадр (пікселі людей). Пише в `<прогін>/replay/`: `cleaned.ply` (результат), `removed.ply` (прибране), `filled.ply` (латки дірок) і `labels.ply` (точка на трикутник, колір — клас ARKit).

Синтетична кімната без телефона: `scripts/swift-linux.sh run -c release lidarka-cleanup --space --synthetic [--no-labels] [--walk-away] [--no-masks] --lab-run-out /data/<тека>` з `LK_SWIFT_DATA=<тека на хості>` — той самий формат прогону, зі сценою, сіткою ARKit і повтором.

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
| План ZIP (порядок, ліміти, сирий скан лише за вибором, `ai-lab/` одразу після `lidar/`), `report.json`, короткий звіт і обрізання | `ScanCoreTests/DiagnosticsReportTests.swift` | те саме |
| AI cleanup lab: звідки ціль і причини пропусків, спільний об'єкт, кімната без одного об'єкта, маска Vision на кадрі, запис і повтор прогону, старі опції, контактний аркуш | `FusionCoreTests/ObjectCleanupSubjectTests.swift` | те саме |
| Детектор стрибків, статистика мешу, replay синтетичного запису зі стрибком | `FusionCoreTests/PoseJumpTests.swift` | те саме |
| Фільтр дзеркал і його звіт у replay | `FusionCoreTests/MirrorFilterTests.swift` | те саме |
| Коміт, справжній ZIP (з/без скану, ліміт), короткий звіт, черга запису, самописець → журнал | `AppTests/DiagnosticsTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Поля дзеркал у фіналізації (`mirrors`, `mirror_removed_tri`, `mirror_s`), поля текстури й точності, `.measured` для раннера | `AppTests/LidarReplayEngineTests.swift` | те саме |
| Числа плану текстури (`TextureStats`) сходяться; бюджет за покриттям | `FusionCoreTests/TextureAtlasTests.swift` | `scripts/swift-linux.sh test` |
| Точність моделі проти LiDAR, вибір кадрів глибини, медіана | `FusionCoreTests/LidarCaptureFormatTests.swift` | те саме |
| Читач звіту: ZIP (stored/deflate, CRC, небезпечні імена), таблиці, аномалії (зокрема частка без картинки й бюджети ключових кадрів, нові поля й старі журнали), рядки дзеркал, текстури й точності, «Обробити знову», MetricKit, AI cleanup lab (події, прогони, команда повтору), CLI | `scripts/diag/report.test.cjs` | `node --test scripts/diag/*.test.cjs` |
