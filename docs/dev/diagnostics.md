# Diagnostics: on-device journal and report for the developer

The owner tests TestFlight builds on an iPhone, while the developer works on Linux and does not have a device. Because of this, the app keeps an **on-device technical journal**: structured records of what happened and when, plus iOS crash and diagnostic reports (MetricKit). A report is generated with a **single tap** and leaves the phone only when the user explicitly shares it through the system Share sheet. A report containing raw data from a Quick LiDAR scan can be replayed on Linux.

## Overview

```mermaid
flowchart LR
  subgraph Phone["iPhone (Lidarka)"]
    CODE["app code<br/>Log.quickLidar.info(…)"] --> OSL["os.Logger<br/>com.dutchakdev.lidarka"]
    CODE -->|info and above| SINK["DiagnosticsSink<br/>serial queue, 1 s buffer"]
    SINK --> J["Library/Logs/journal/<br/>session-….jsonl"]
    MK["MetricKit"] --> MKD["Library/Logs/metrickit/<br/>diagnostic-….json · metric-….json"]
    J --> REP["Settings › Report for the developer"]
    MKD --> REP
    LAB["Internal › AI cleanup lab"] -->|run| AIL["capture/ai-lab/&lt;time&gt;/<br/>run.json · masks.bin · mesh.ply"]
    AIL --> SCAN
    SCAN["scan: capture/ + scan.json<br/>(only if enabled)"] -.-> REP
    REP -->|Share report| ZIP["Lidarka-report-….zip"]
    REP -->|Copy short report| TXT["text ≤ 16 KB"]
  end
  ZIP -->|AirDrop · messenger · Files| DEV["reports/ in the repo"]
  TXT -->|chat| DEV
  DEV --> READ["scripts/diag/report.cjs"]
  DEV --> REPLAY["scripts/diag/replay.sh<br/>lidarka-replay (CPU TSDF)"] --> PLY["replay-final.ply"]
  DEV --> AIREPLAY["scripts/diag/ai-lab.sh<br/>lidarka-cleanup --lab-run"] --> AIOUT["replay/kept.ply · dropped.ply · masks.png"]
```

## Where things live

| What | File |
|---|---|
| `Log` facade (categories, levels, `os.Logger`), `AppUptime` | `App/Diagnostics/Log.swift` |
| Journal writer: queue, buffer, early records, `Library/Logs` folders | `App/Diagnostics/DiagnosticsSink.swift` |
| Startup setup, session header, scene phases, memory, thermals, `BuildInfo` | `App/Diagnostics/AppDiagnostics.swift` |
| MetricKit | `App/Diagnostics/MetricKitReceiver.swift` |
| Quick LiDAR flight recorder | `App/Diagnostics/QuickLidarFlightRecorder.swift` (+ calls in `QuickLidarModel`, `QuickLidarPipeline`, `ARKitLidarSession`) |
| Object Capture and capture flow | `App/Diagnostics/CaptureLogging.swift` |
| ZIP and short report; screen | `App/Diagnostics/DeveloperReport.swift`, `App/Diagnostics/DeveloperReportScreen.swift` |
| Record, encoding, redaction, session files, rotation | `Packages/LidarkaCore/Sources/ScanCore/Diagnostics{Record,Journal,Report}.swift` |
| Pose-jump detector and post-jump pause, mesh statistics, replay | `Packages/LidarkaCore/Sources/FusionCore/{PoseJump,ReplayDiagnostics}.swift`, `Sources/lidarka-replay/` |
| Final surface extraction fields (`extract_*`) | `App/Diagnostics/QuickLidarExtractionFields.swift`, `FusionCore/FinalExtraction.swift` |
| Report reader, Linux replay | `scripts/diag/report.cjs`, `scripts/diag/replay.sh` |
| AI cleanup: `ai_run`, `ai_cancelled`, `ai_failed` events; run recording in internal builds | `App/AI/DeviceAICleanupEngine.swift` ([AI cleanup](ai-cleanup.md)) |
| AI cleanup lab: screen, `ai_lab_run` event, run recording | `App/Internal/ObjectCleanupLab.swift` |
| Lab run (`run.json` format, masks, mesh, `summaryLines`), mask contact sheet; the cleanup itself | `Packages/LidarkaCore/Sources/FusionCore/ObjectCleanupLabRun.swift`, `ObjectCleanupContactSheet.swift`; `ObjectCleanup.swift` |
| Replaying a lab run on Linux | `Sources/lidarka-cleanup/`, `scripts/diag/ai-lab.sh` |

## Journal

- **Where:** `Library/Logs/journal/` (excluded from iCloud and Finder backups). One file per launch: `session-<yyyyMMddTHHmmssZ>-<8 hex>.jsonl`; filenames sort chronologically, so rotation never reads file timestamps.
- **Limits:** ~10 MB total and at most 40 sessions; oldest files are deleted on launch. A single session is capped at 4 MB: after that, one `journal_full` record is written and logging stays quiet until the next launch.
- **What is written:** `info` and above go to the journal; `debug` goes only to `os.Logger`. Writes run on a dedicated `utility` queue, so the main thread and capture queues never wait. The buffer flushes 1 s after the first record, immediately on `fault`, when entering the background, on a memory warning, on termination, and after every `ql_summary`.
- **Hot loops** do not log per frame: `ql_tick` once per second, `ql_pose_jump` ≤ 3/s, `ql_tracking` ≤ 4/s, `oc_feedback` ≤ 1/s (dropped events are tracked in the `unlogged` counter).
- **Mac Console:** the same stream is visible in Console.app or via `log stream --predicate 'subsystem == "com.dutchakdev.lidarka"'`.

### Record

One JSON object per line, keys in this order, numbers rounded to 4 decimal places, `NaN`/`∞` → `null`:

```json
{"time":"2026-12-06T14:12:03.120Z","uptime":42.18,"level":"info","category":"quickLidar","event":"ql_tick","fields":{"blocks":5120,"block_cap":40000,"fuse_hz":29.8,"t":3,"tracking":"normal","tri":180000,"tri_cap":200000}}
```

| Field | Meaning |
|---|---|
| `time` | UTC, ISO 8601 with milliseconds |
| `uptime` | seconds since launch, monotonic clock (`ContinuousClock`, no boot time) |
| `level` | `info` · `notice` · `warning` · `error` · `fault` |
| `category` | `app` · `capture` · `quickLidar` · `objectCapture` · `fusion` · `processing` · `library` · `storage` · `export` · `import` · `support` · `viewer` · `ai` |
| `event` | stable snake_case name (table below) |
| `message` | short redacted text (may be omitted) |
| `fields` | flat key-value pairs: string, integer, float, bool |

The first record of a session is `session_start` (`notice`) with the session header: `app_version`, `build`, `commit`, `internal`, `ios`, `device` (`hw.machine`, e.g. `iPhone18,2`), `locale`, `low_power`, `thermal`, `free_disk_bytes`, `memory_bytes`, `session` (launch UUID), `launch` (launch count).

### Categories and events

| Category | Events |
|---|---|
| `app` | `session_start`, `app_phase`, `memory_warning`, `thermal_state`, `low_power`, `app_terminate`, `journal_full`, `metrickit_diagnostic`, `metrickit_metrics`, `report_made`, `report_handoff`, `report_failed`, `report_copied` |
| `capture` | `capture_open`, `capture_unavailable`, `capture_step` (`mode`, `step`, `shots`; `failed` → error, `no_room` → warning), `capture_pause`, `capture_resume`, `capture_bundle_failed`, `capture_hint` (hint: `issue`, `stalled`, `shots`; stalled shots → warning), `capture_hint_end`; the photo camera ([processing](processing.md#the-photo-camera)): `photo_lenses` (the cameras of the row: device, `depth`, `digital`), `photo_camera` (the one in use: `zoom`, `native`, `depth`, `width`), `photo_shot` (`exposure_ms`, `iso`, `depth`, `thing` — its share of the frame), `photo_lens_failed`, `photo_depth_unreadable`, `photo_camera_runtime`, `photo_camera_failed`, `photo_shot_failed` |
| `quickLidar` | screen: `ql_open`, `ql_kernels` (Metal kernels compiled, `compile_s`; once per process), `ql_hand_off`, `ql_detail`, `ql_limit` ("Limit"), `ql_no_room`, `ql_call`, `ql_thermal`, `ql_storage`, `ql_memory_warning` (memory warning before recording), `ql_camera_interrupted`, `ql_camera_interruption_ended`, `ql_camera_busy`, `ql_camera_failed`, `ql_tracking`; recording: `ql_record_start` (detail, `voxel_mm`, `block_cap`, `pool_mb`, `tri_cap`, `mem_mb`, `limit`; `scene_mesh` when recording ARKit mesh), `ql_tick`, `ql_pose_jump` (`translation_m`, `rotation_deg`, `dt_ms`, `tracking`, `n`, `holds` — fusion holds so far), `ql_memory_stop` (recording stopped due to memory: `reason` = `warning` — system warning, `threshold` — `os_proc_available_memory` < 300 MB; `mem_mb`, `blocks`, `frames`), `ql_scene_limit`, `ql_pause`, `ql_resume`, `ql_stop`, `ql_discard`, `ql_raw_write_failed`, `ql_bundle_failed`, `ql_record_failed`; finalization: `ql_finalize` (duration of each stage `geometry_s` · `accuracy_s` · `plan_s` · `bake_s` · `colour_s` · `fill_s` · `encode_s` · `write_s`, triangles `extracted_tri` → `final_tri` → `model_tri`; mirrors: `mirrors` — found, `mirror_removed_tri` — reflection triangles removed before simplification, `mirror_s` — seconds, already included in `geometry_s`; surface extraction under memory budget, [quick-lidar § Finalization memory](quick-lidar.md#finalization-memory): `extract_stride` — stride 1, 2, or 4, `extract_predicted_tri` — prediction at this stride vs actual `extracted_tri`, `extract_predicted_full_tri` — prediction at stride 1, `extract_budget_mb`, `extract_predicted_mb`, `extract_peak_mb` — peak extraction buffers, `extract_attempts` — > 1 if the prediction missed, `extract_truncated` — didn't fit even at stride 4; texture and accuracy — [below](#finalization-texture-and-accuracy-fields)), `ql_finalize_failed`; classified ARKit mesh (internal, [quick-lidar](quick-lidar.md#arkit-classified-mesh-internal-s-ai-3)): `ql_scene_mesh` (`anchors`, `retired`, `faces`, `vertices`, `classified` — anchors with classes, `size_mb`, `convert_s` — copy out of buffers, `write_s`), `ql_scene_mesh_failed`; summary: `ql_summary` |
| `objectCapture` | `oc_state`, `oc_failed` (genuine session failure, `error`; `failure` — kind), `oc_cancelled` (`info`: session confirms its own cancellation — user cancelled capture or closed the screen; older builds logged this as `oc_failed failure=cancelled` with `error`, and `scripts/diag/report.cjs` reads such records as `oc_cancelled`), `oc_feedback`, `oc_tracking`, `oc_shots` (every 25), `oc_pass_completed` |
| `processing` | `job_start`, `job_stage` (stage, `stage_s`), `job_end` (`completed` · `cancelled` · `failed`), `job_done`, `job_failed`, `job_resumed_after_launch`, `job_failed_after_launch`, `lidar_replay_finalize` ("Process again" for LiDAR; same stage, mirror, extraction, texture, and accuracy fields as `ql_finalize`; `held_frames` — recorded frames skipped as held after a pose jump); photos of an object ([processing](processing.md#an-object-from-photos)): `object_photos` (`photos` with a place, `outlined`, `left_out`, `supported`, `session_s`; `fitted`, `plain_share`, `fit_before` → `fit_after` — agreement with the outlines, `fit_s`), `object_photos_plain` (`reason`: one pass with the session's own masking), `object_photos_links` |
| `library` | `library_loaded` (count, sizes), `library_load_failed`, `captures_recovered` |
| `storage` | `storage_raw_deleted`, `storage_cache_cleared` (MB freed) |
| `export` | `export_written` (preset, formats, destination, seconds), `export_handoff`, `export_failed` |
| `import` | `import_start` (extension only), `import_done`, `import_failed` (stage, failure kind), `import_demo_failed` |
| `support` | `support_purchase` (`success` · `pending` · `cancelled` · `unverified` · `failed`), `support_restore`, `support_product_unavailable` |
| `viewer` | `viewer_loaded`, `viewer_missing`, `viewer_load_failed` |
| `ai` | AI cleanup ([ai-cleanup](ai-cleanup.md)): `ai_run` (below), `ai_cancelled` (info: user cancelled; `stage`, `total_s`), `ai_failed` (`stage`: `model` — original couldn't be read or is missing, `cleanup` — Vision or cleanup, `save` — version wasn't written; on `misaligned`, also `depth_agreement_mm`), `ai_bundle_failed` (internal build: run failed to write to `capture/ai-lab/`). AI cleanup lab (internal only): `ai_lab_run` (below), `ai_lab_failed` (`stage`: `model` — model couldn't be read, `cleanup` — run; on `misaligned`, also `depth_agreement_mm`), `ai_lab_bundle_failed` (run failed to write to `capture/ai-lab/`). AI space lab (S-AI-3): `ai_space_run` (below), `ai_space_failed`, `ai_space_bundle_failed` — same fields as `ai_lab_*` |

**`ql_tick`** (once per second during recording): `t`, `tracking` + `reason` (ARKit: `initializing`, `excessive_motion`, `insufficient_features`, `relocalizing`), `fuse_hz`, `preview_hz`, `blocks`/`block_cap`, `dropped`, `tri`/`tri_cap` (live mesh triangles vs capacity), `tri_wanted` (how many triangles the volume has at the current stride; larger than `tri` means the buffer is full and part of it is not shown), `tri_stride` (live mesh stride: 1, 2, or 4 voxels, [quick-lidar § Stride](quick-lidar.md#stride)), `fused`, `frames`, `keyframes`, `jumps`, `holds` and `hold_s` (fusion holds after pose jumps and their total seconds since recording start; emitted only after the first), `holding` (currently paused), `thermal`, `mem_mb`, `dist_m`, `paused`, `raw_write_failed`, `ar_hz` (camera frames reaching the pipeline over the last second: 60 when ARKit keeps up), `skipped` (frames dropped by the fusion queue since recording start because it was still busy with the previous frame); with ARKit mesh — `mesh_anchors`, `mesh_retired`, `mesh_faces`.

**`ql_summary`** (one per recording; `warning` if there were pose jumps, a full preview buffer, dropped blocks, thermal ≥ serious, memory stop, or failure): `outcome`, duration, frames, `blocks_max`/`block_cap`, `dropped`, `tri_max`/`tri_cap`, `preview_full_s` (seconds where preview was ≥ 98% of capacity or triangles did not fit), `tri_wanted_max`, `tri_stride_max` (coarsest stride during recording), `tracking_limited_s`, `jumps`, `jump_holds` and `jump_hold_s` (fusion holds after pose jumps, [quick-lidar § Pose jumps](quick-lidar.md#pose-jumps)), `memory_stop` (`warning` / `threshold` if recording stopped due to memory), `pauses`, `interruptions`, `thermal_max`, average and minimum fusion and preview rates (`preview_hz_avg`, target ≥ 10 Hz), `ar_hz_avg`/`ar_hz_min`, `skipped`, `mem_min_mb`; with ARKit mesh — `scene_mesh`, `mesh_anchors_max`, `mesh_faces_max`.

**`ai_run`** (one per "AI cleanup" run, even when nothing was saved): `scan`, `source` (pipeline of the original), `route` (`object` · `space`), `outcome` (`cut_out` · `cleaned` · `nothing_to_clean` · `nothing_found`), `keyframes`, `empty_keyframes`, `subject_share`, `looked_at` · `view_spread_deg` · `inside` (when an object was found), `tri`, `depth_agreement_mm`; object — `kept_tri`, `removed_share`; space — `space_outcome`, `person_tri`, `transient_tri`, `snapped`, `holes`, `floaters`, `with_people`; texture — `texture` (`rebuilt` · `dropped` · `none`), `texture_px` (side before → after), `texels_kept`, `texels_blanked`; `vision_s`, `cleanup_s`, `texture_s`, `total_s`, `saved`.

**`ai_lab_run`** (one per lab run, even when nothing was left): `scan` (UUID), `outcome` (`kept` · `no_instances` · `no_single_subject` · `target_not_segmented` · `voted_out`), `keyframes`, `empty_keyframes` (Vision found nothing), `with_instance`, `focus_source` / `target_source` (where the target came from: `limit_box` · `camera_rays` · `centre_hit` · `given_focus` · `consensus` · `point` · `none`), `focus_used` / `needed` (in how many frames the focus hit an instance and how many are required), `views_used`, `views_skipped`, `focus_skip_<reason>` and `skip_<reason>` (non-zero only: `no_instance`, `no_focus`, `focus_outside_image`, `no_instance_near_focus`, `seed_not_seen`, `seed_not_labelled`), `consensus_seeds` · `consensus_coverage` · `consensus_accepted` (when searching for a shared object), `tri`, `kept_tri`, `kept_m2`, `area_m2`, `people`, `vision_s`, `cleanup_s`, `total_s`, `saved`, `depth_agreement_mm`, `bundle` (run folder name). "AI cleanup" route (S-AI-2b, [rules](../spikes/s-ai-2-object-cleanup.md#routing-object-or-space)): `route` (`object` · `space` — what ran), `route_auto` (what the rules decided), `route_manual` (chosen manually), `subject_share` (fraction of frames with a single object), `looked_at` · `view_spread_deg` · `inside` (only when an object was found), `subject_m` (diagonal of kept geometry, m), `route_s`.

**`ai_space_run`** (one per AI space lab run, [spike S-AI-3](../spikes/s-ai-3-space-cleanup.md)): `scan`, `outcome` (`cleaned` · `no_structure` · `unchanged`), `labels` (`arkit` · `none`), `scene_mesh` (scan has an ARKit mesh), `label_coverage`, `keyframes`, `with_people`, `failed_keyframes`, `tri`, `planes`, `snapped`, `rms_before_mm` → `rms_after_mm` (on planes, area-weighted), `person_tri`, `transient_tri` (moving objects), `grown_tri`, `protected_tri`, `holes_filled`, `hole_m2`, `hole_skip_<reason>`, `floaters`, `removed_tri`, `removed_m2`, `kept_tri`, `added_tri`, `people`, `vision_s`, `cleanup_s`, `total_s`, `saved`, `depth_agreement_mm`, `vision_error`, `bundle`.

**Pose jump** (`PoseJumpDetector`, pure function in `FusionCore`): between adjacent frames, translation > max(5 cm, 1.5 m/s · Δt) or rotation > max(10°, 240°/s · Δt); gaps longer than 0.5 s are not judged (pause, tracking interruption).

### Finalization texture and accuracy fields

`ql_finalize` and `lidar_replay_finalize` ([quick-lidar § Texture](quick-lidar.md#texture), [§ Accuracy](quick-lidar.md#accuracy)):

| Field | Meaning |
|---|---|
| `keyframes` | keyframes scored (≤ 160) |
| `capture_kf`, `kf_dropped` | keyframes in capture; how many the recording budget replaced (their JPEGs are gone) |
| `kf_chosen`, `texture_kf` | frames chosen by greedy coverage; frames that actually produced a chart (decoded during baking) |
| `kf_budget_hit` | the texture budget (120 / 96) stopped selection even though other frames would still have added surface |
| `textured_tri`, `fallback_tri` | triangles with imagery: strict pass; fallback pass (very oblique or clipped by the frame edge) |
| `diffused_tri`, `neutral_tri` | without imagery: color diffused from neighbors; neutral grey (no textured neighbors) |
| `unseen_tri`, `unseen_share` | total without imagery (`diffused_tri` + `neutral_tri`) and their share of the model |
| `miss_outside_tri`, `miss_partial_tri`, `miss_oblique_tri`, `miss_occluded_tri`, `miss_budget_tri` | why the strict pass gave no imagery, one reason per triangle (summing to `fallback_tri` + `unseen_tri`): outside every frame or facing away; clipped by the edge; too oblique; occluded; seen by a frame the budget did not pick |
| `gain_kf`, `gain_min`, `gain_max`, `gain_clamped` | color ([quick-lidar § Color](quick-lidar.md#color-exposure-white-balance-seams)): frames whose gains were solved from overlaps (the rest stay 1); smallest and largest gain (any channel); frames clamped against the limit |
| `colour_samples`, `colour_outliers` | "frame — triangle" samples used for gains; how many the robust solver rejected (glare, occlusion, pose error) |
| `overlap_err_before`, `overlap_err_after` | mean \|Δ\| color of the same triangle across two frames, 0–255 levels: as shot → with gains |
| `seam_edges`, `seam_err_before`, `seam_err_gains`, `seam_err_after` | mesh edges where charts from different frames meet; mean \|Δ\| across the seam: as baked → with gains → in the finished atlas (both chart offsets and seam leveling) |
| `accuracy_mm`, `accuracy_px`, `accuracy_frames` | median \|model − LiDAR\|, mm; how many depth pixels and frames were compared. This measures agreement with the sensor, not tape-measure accuracy |

Journals from 0.12 and earlier only contain `keyframes` and `unseen_tri` (grey triangles in those builds). Color fields and `colour_s` appear in builds after 0.14; `report.cjs` prints them on a `colour:` line.

### What the journal never writes

- Scan or file names, file paths (replaced with `<path>` in messages), user-entered text (search queries, renames), camera frames or images, geolocation, email addresses (`<email>`), Apple ID or transaction identifiers.
- A scan is represented by its UUID only. System errors log domain and code (`NSCocoaErrorDomain 640`) without their localized text containing filenames; custom errors log redacted type and value.
- `os.Logger` receives the same string with `privacy: .public`: all values are non-personal by construction.

## MetricKit

`MetricKitReceiver` subscribes on launch. Diagnostics (crashes, hangs, CPU and disk-write exceptions) typically arrive on the next launch; metrics arrive once a day. Each payload is stored verbatim (`jsonRepresentation()`) in `Library/Logs/metrickit/diagnostic-<end>-<id>.json` or `metric-…`, up to 20 files and 2.5 MB of each kind, and logged as `metrickit_diagnostic` (`error` if it contains a crash or hang: `exception_type`, `signal`, `hang_s`) or `metrickit_metrics`.

## Report for the developer

Located at Settings › "Report for the developer" (the row right after "About", `ladybug` icon) and in the internal tools menu. This row is not in the v1 mockup: it is an intentional addition styled to match the rest of Settings.

The screen explains in plain language what is inside, what is left out, and that the report stays on the device until shared. Below that it shows the device, iOS version, app version, commit, **free space** (displayed before sending: reason `7D9E.1` in the privacy manifest), journal size, and counts of sessions and crash reports.

**"Share report"** → `Lidarka-report-<yyyyMMdd-HHmm>.zip` (local time) via the system Share sheet. Uncompressed ZIP, no ZIP64 (up to 4 GiB):

| Path | Contents | Limit |
|---|---|---|
| `report.json` | current header, sessions (records, warnings, errors), latest `ql_summary` and `ql_finalize`, MetricKit counts, ZIP contents, anything omitted (`skipped`), raw scan | — |
| `journal/*.jsonl` | journal sessions | 12 MB, newest first |
| `metrickit/*.json` | MetricKit payloads | 40 files, 5 MB |
| `scan/scan.json` | manifest of the selected scan, title replaced with `Scan`, failure text redacted | only with toggle |
| `scan/capture/**` | `lidar/` (depth, poses) first, then `ai-lab/` (AI cleanup lab runs, [below](#ai-cleanup-lab-replaying-a-run-on-linux)), then frames; excludes Object Capture `checkpoint/` | 3.5 GB |

The **"Add raw scan data"** toggle is off by default; underneath it sits a picker of scans with raw data and their sizes. The temporary ZIP is deleted as soon as the Share sheet closes.

**"Copy short report"** copies ≤ 16 KB of text to the clipboard: the header, latest `ql_summary`/`ql_finalize`, followed by warnings and errors from the newest session; any truncation is marked.

### How the owner sends a report

1. Reproduce the issue (or immediately after it occurs), open Settings › "Report for the developer".
2. Tap "Share report" → AirDrop, Telegram, Mail, or "Save to Files". For Quick LiDAR mesh issues, enable "Add raw scan data" and pick that scan (large file: AirDrop or Files works best).
3. For a quick question, tap "Copy short report" and paste it into chat.
4. After **AI cleanup lab**, enable "Add raw scan data" and pick the scan you ran it on: its runs live inside that scan's raw data (`capture/ai-lab/`).

The developer places the ZIP into `reports/` at the repository root (listed in `.gitignore`; reports are never committed).

### How the developer reads a report

```sh
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412.zip   # unpacks into reports/Lidarka-report-20261206-1412/
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412       # already unpacked
node scripts/diag/report.cjs <zip> --all                                # full timeline (default: last 200 lines)
```

Outputs: device and build; sessions; warnings and errors in chronological order (UTC, `+uptime`); each Quick LiDAR recording as a per-second `ql_tick` table (`step` column — live mesh stride, `hold` — fusion holds / their seconds, `*` — currently holding; `-` in older journals) with a `memory stop:` line, summary, and finalization (plus lines `mirrors: N found · M triangle(s) of reflections removed · s`, `extraction: stride 2 · predicted X → actual Y triangles (Z at stride 1) · budget … MB, predicted … MB · extractor peak … MB`, `texture: … keyframes used · … chosen of … scored (… in the capture, … replaced)` with triangle and miss-reason breakdowns, `accuracy: median |model − LiDAR| … mm`; for older journals — `texture: N keyframes · untextured M triangle(s) (…%)`); "Process again" (`lidar_replay_finalize`) with the same lines plus `held after pose jumps: N recorded frame(s) left out`; an **AI cleanup lab** section (`ai`-category events and every run in `scan/capture/ai-lab/`: device and build, `outcome`, focus source and how many frames it hit, skip reasons, consensus object, target, model vs LiDAR, and the `scripts/diag/ai-lab.sh` command for the latest run; if an event is present without a bundled run, a hint to resend the report with raw data); **anomalies** — pose jumps, post-jump fusion holds (count and seconds), memory stop (reason, remaining memory), final surface extracted at stride > 1 or truncated by budget, preview ≥ 98% capacity or `tri_wanted` > `tri` (how many did not fit), thermal serious/critical, memory < 400 MB, dropped blocks, non-normal tracking (with reasons), raw data write failures, over 20% of the model without imagery (including "Process again"), keyframe budgets (recording replaced keyframes; in older builds — no keyframes after the 120th, visible in `ql_tick`; texture budget stopped selection), `journal_full`, memory warnings; MetricKit — exception and signal names (`EXC_BAD_ACCESS / SIGSEGV`), reason, top frames of the crashing thread as `binary +offset`, hang durations. ZIP integrity is verified: CRC, no `..` or absolute paths. ZIPs repacked by Finder (deflate, nested folder) are also supported.

Stack frames are binary offsets; symbols come from the dSYM in the TestFlight archive (`uploadSymbols` is enabled, so the same crashes also appear in Xcode › Organizer).

### Replaying a scan on Linux

If the report contains `scan/capture`, `report.cjs` prints the command:

```sh
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412              # device parameters
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --voxel 0.02 # different voxel size
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --keep-mirrors                 # disable mirror filter
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --mirrors-ply /data/mirrors.ply # what the filter removed
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --no-pose-gate                 # fuse frames held after pose jumps too
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --untextured-ply /data/untextured.ply # what stayed untextured
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --every-frame                  # upper bound: every recorded frame as a keyframe
scripts/diag/replay.sh reports/Lidarka-report-20261206-1412 --pictures /data/pictures --views-ppm /data/views # color and seams on real frames (PPM in pictures/)
```

`replay.sh` runs `lidarka-replay` (release) in Docker via `scripts/swift-linux.sh` with the report folder mounted at `/data`. The CPU TSDF reference implementation (`FusionCore`, the same code as "Process again") fuses the recorded depth and poses, prints frame counts, duration, pose jumps between recorded frames (up to 20), how many frames were skipped as held after jumps (`held after jumps: N frames left out` — from live-fusion flags in format 2 or the same rule over recorded poses in format 1; `--no-pose-gate` fuses everything), blocks and dropped blocks, and for both the raw and final mesh — triangles, bounds, longest edge, triangles with an edge > 4 voxels, NaN/∞ vertices, and degenerate triangles; it writes `replay-raw.ply` and `replay-final.ply` alongside. Below the final mesh is an `extraction:` line: stride, triangles, prediction (from a sample of blocks), budget and cap, attempts, peak extraction buffers, `TRUNCATED`. The `mirrors:` line reports the mirror filter ([quick-lidar § Mirrors](quick-lidar.md#mirrors)): how many were found, how many walls were checked, how many triangles were removed. Underneath is one line per wall that has geometry behind it: normal, center, area, mirror plane location (cm in front of the wall, tilt), fraction of behind-wall evidence matching the reflection, and what was removed — or "the camera was behind it: not checked". `--keep-mirrors` disables the filter, and `--mirrors-ply <path in /data>` writes the removed triangles to a separate PLY. Look for long edges in the raw mesh (which matches the live mesh): in the final mesh, long edges come from simplifying flat areas. Also accepts a scan directory (`capture/`) or `capture/` itself. Exit codes: 0 — mesh produced, 1 — empty, 2 — invalid invocation.

Next is the `accuracy:` line — median |model − LiDAR| of the final mesh over 12 recorded frames, measured the same way as finalization ([quick-lidar § Accuracy](quick-lidar.md#accuracy)). Then the texture plan, as on device (`QuickLidarTexturing`): frames scored, chosen, and used (in capture and replaced), `BUDGET HIT`, charts, and atlas scale. Timings: plan; placeholder bake (flat images without JPEG decoding, so on-device is slower); color; diffusion. The `colour:` line shows frame gains and |Δ| on overlaps and seams before and after each step ([quick-lidar § Color](quick-lidar.md#color-exposure-white-balance-seams)); on flat placeholder images these numbers are meaningless. `--pictures <dir>` loads real frames: binary PPMs with the same names as the JPEGs (`kf-000001.ppm`), sized as decoded by the app. Linux has no JPEG decoder here, so convert first with `magick kf-000001.jpg -resize 1280x1280 <dir>/kf-000001.ppm`. `--no-colour` disables the color step (for comparison), `--atlas-ppm <file>` writes the finished atlas, and `--views-ppm <prefix>` renders the textured model from four recorded camera poses (`<prefix>-1.ppm`…, 640×480) to inspect seams. These files are private capture data: keep them local, never commit to git. Also prints the triangle breakdown (textured, fallback pass, diffused, neutral), untextured share by triangle count and by m², and strict-pass miss reasons. `--untextured-ply` writes untextured triangles to a separate PLY. `--every-frame` plans with every recorded frame as a keyframe (poses only, no budget; frames held after pose jumps are skipped, just as for accuracy), showing how much a capture with a frame at every position would have covered. Also accepts a scan directory (`capture/`) or `capture/` itself. Exit codes: 0 — mesh produced, 1 — empty, 2 — invalid invocation.

### AI cleanup lab: replaying a run on Linux

Every **AI cleanup lab** run ([spike S-AI-2](../spikes/s-ai-2-object-cleanup.md#on-device-lab)) saves everything needed for an exact replay into the scan's raw data, even when nothing is left:

| File in `capture/ai-lab/<yyyyMMddTHHmmssZ>/` | Contents |
|---|---|
| `run.json` | `format` 1; build and device; model (path inside scan, triangles); target (`automatic` · `limit_box` · `point`); all cleanup and Vision options; mask grid; stage timings; model vs LiDAR; full cleanup report (`report`: focus and its source, target, skip reasons, consensus object, `outcome`); per frame — index, keyframe (`images/kf-…jpg`), orientation, Vision instances, label, skip reason, focus pixel; lines shown by the lab; `route` (S-AI-2b): chosen route, automatic rules decision, whether manually selected, each check with its value and threshold, evidence (absent in runs before S-AI-2b) |
| `masks.bin` | uncompressed masks: per frame, `width × height` instance bytes (rows top-down), followed by the same number of bytes for people; dimensions are in `run.json` (`masks`) |
| `mesh.ply` | the exact mesh that was cleaned (binary PLY: positions and normals) |

In the "Report for the developer" ZIP, this folder is packed right after `lidar/` (when "Add raw scan data" is enabled for that scan). A 78-frame run takes ~9 MB: 256×192 masks with people are 7.7 MB, and a 60k-triangle mesh is ~1.5 MB.

```sh
node scripts/diag/report.cjs reports/Lidarka-report-20261206-1412.zip    # "AI cleanup lab" section and the command below
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1412               # latest run
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1412 20261206T141203Z --min-subject-share 0.4
```

`ai-lab.sh` accepts a report, a scan folder, or `capture/`, plus an optional run name (defaults to the latest). Remaining options are forwarded to `lidarka-cleanup --lab-run`: `--min-subject-share`, `--seed-share`, `--focus-search-radius`, `--keep-people`, `--no-depth`, `--tap x,y,z` (tap target in meters), `--route object|space` (manual route), `--out-dir /data/…`. It runs `lidarka-cleanup` (release) in Docker with the folder mounted at `/data` and prints:

- `on the device:` — the lines displayed by the lab;
- `replay (…)` — the same report recomputed from the exact same masks, mesh, options, and target: frames with an instance, focus (source, point, how many frames it hit and how many are required), focus skips by reason, consensus object, votes and skips, what remained, `outcome`;
- `the device had: … the same` (or `DIFFERENT`) — comparison with the phone;
- `route: object|space (automatic|manual …)` — "AI cleanup" route with one line per rule (✓/✗, value and threshold) and evidence; `the device had: route …` — comparison with the phone's route (if present in the run);
- one line per frame: instances, focus pixel → label or reason, final label or reason.

And writes into `<run>/replay/`: `kept.ply` and `dropped.ply` (kept and discarded geometry) and `masks.png` — a mask **contact sheet**, 8 frames per row:

| On the sheet | Meaning |
|---|---|
| grey | mesh depth in the frame |
| colors | Vision instances; the one voted for is brighter |
| red tint | people |
| yellow cross and dashed circle | focus and instance search radius; square on the edge — focus outside the frame |
| cyan cross | target (consensus object or tap) |
| border | green — frame voted, red — skipped, grey — no instances |
| corner tag | index and reason letter: `N` no instance, `B` no focus or behind camera, `X` focus outside frame, `F` no instance near focus, `U` target seed not visible, `L` seed not inside an instance |

Synthetic run without a phone (same format): `scripts/swift-linux.sh run -c release lidarka-cleanup --synthetic [--subject vase] [--scan object] --lab-run-out /data/<dir>` with `LK_SWIFT_DATA=<host dir>`. `--subject`: `ring_box` · `wallet` · `cup` · `figurine` (small, on a nightstand), `vase` (medium), `chair` · `sofa` (large, on the floor; sofa against a wall). `--scan`: `object` (typical scan of that object), `room` (panning around a room, `no_single_subject`; `--room` is an alias), `walk` (walking through a room), `pan` (panorama a few steps away from the object), `close` (close pass along the front side), `sweep` (sweeping past a vase). Also `--detail normal|high` or `--voxel <m>` (fusion step, defaulting to Quick LiDAR at that distance), `--spill <px>` ("bleeding" mask edges like Vision), `--scene-mesh` (scene mesh without fusion), `--route object|space`.

### AI space lab: replaying a run on Linux

**AI space lab** ([spike S-AI-3](../spikes/s-ai-3-space-cleanup.md#on-device-lab)) writes every run into `capture/ai-lab/<yyyyMMddTHHmmssZ>-space/`, alongside AI cleanup lab runs:

| File | Contents |
|---|---|
| `run.json` | `"tool": "space"`, `format` 1; build and device; model; all cleanup options (`cleanup`); class source (`labels`: `arkit` · `none`, ARKit mesh anchors and triangles); Vision (request, frames with people, failures, time); model vs LiDAR; full report (`report`: planes with RMS before and after, people, transient objects, holes with skip reasons, floaters, stage timings, `outcome`); per frame — keyframe, orientation, whether a person mask exists, person pixel count; lines shown by the lab |
| `people.bin` | uncompressed person masks: per frame, `width × height` bytes 0…255 (rows top-down, sensor orientation); zeros for frames without a mask |
| `mesh.ply` | the exact mesh that was cleaned |

The run does not copy the ARKit mesh: it already lives in `lidar/scene-mesh.*` for that scan. `ai-lab.sh` and `report.cjs` detect this run type via `tool`: the report prints it in five lines (labels, planes and RMS, removed geometry, holes, timing), and `ai-lab.sh` launches `lidarka-cleanup --lab-run` for space cleanup:

```sh
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1940 20261206T193832Z-space
scripts/diag/ai-lab.sh reports/Lidarka-report-20261206-1940 20261206T193832Z-space --no-labels   # simulate without ARKit mesh
```

Options: `--no-labels` (without ARKit classes, geometry only), `--no-depth` (without LiDAR), `--tolerance 0.015` (plane tolerance, m), `--out-dir /data/…`. Prints the device lines, replay report, `the device had: … the same` (or `DIFFERENT`), and one line per frame (person pixels). Writes into `<run>/replay/`: `cleaned.ply` (result), `removed.ply` (removed geometry), `filled.ply` (hole patches), and `labels.ply` (one point per triangle colored by ARKit class).

Synthetic room without a phone: `scripts/swift-linux.sh run -c release lidarka-cleanup --space --synthetic [--no-labels] [--walk-away] [--no-masks] --lab-run-out /data/<dir>` with `LK_SWIFT_DATA=<host dir>` — same run format, with scene, ARKit mesh, and replay.

## Build commit

`scripts/ci/common.sh` (`lk_load_commit`) exports `LK_COMMIT` = `git rev-parse --short=7 HEAD` before `xcodegen generate`; `project.yml` writes it to Info.plist as `LidarkaCommit`. The `build`, `test`, and `testflight` jobs log `commit …` and verify the key inside the built app (a mismatch is only a warning). A build made without these scripts (manual Xcode build) reports `unknown`. The commit is visible in the journal and report headers, on the report screen, and in "About" on internal builds (hidden in screenshot mode).

## Privacy

- App Privacy stays **Data Not Collected**: the app transmits nothing on its own; a report leaves the device only via the system Share sheet when the user chooses to share it ([app-store](../release/app-store.md#privacy)).
- Privacy manifest: free disk space in the journal and report uses `DiskSpace` `7D9E.1` (an additional reason alongside `E174.1` and `85F4.1`). File timestamps and system boot time are never read: rotation relies on filenames, and the monotonic clock uses `ContinuousClock`.
- The website privacy policy (`site/privacy/`, `site/uk/privacy/`) describes the journal and report.

## Tests

| What | Where | Command |
|---|---|---|
| Record encoding, timestamps, levels, redaction, journal rotation and limits | `ScanCoreTests/DiagnosticsJournalTests.swift` | `scripts/swift-linux.sh test` |
| ZIP plan (ordering, limits, raw scan opt-in, `ai-lab/` right after `lidar/`), `report.json`, short report and truncation | `ScanCoreTests/DiagnosticsReportTests.swift` | same |
| AI cleanup lab: target source and skip reasons, consensus object, room with no single subject, Vision mask on frame, saving and replaying a run, legacy options, contact sheet | `FusionCoreTests/ObjectCleanupSubjectTests.swift` | same |
| Pose-jump detector, mesh statistics, replay of a synthetic recording with a jump | `FusionCoreTests/PoseJumpTests.swift` | same |
| Mirror filter and its replay report | `FusionCoreTests/MirrorFilterTests.swift` | same |
| Commit, real ZIP (with/without scan, limits), short report, write queue, flight recorder → journal | `AppTests/DiagnosticsTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| Finalization mirror fields (`mirrors`, `mirror_removed_tri`, `mirror_s`), texture and accuracy fields, `.measured` for runner | `AppTests/LidarReplayEngineTests.swift` | same |
| Texture plan counts (`TextureStats`) reconcile; coverage-based budget | `FusionCoreTests/TextureAtlasTests.swift` | `scripts/swift-linux.sh test` |
| Model vs LiDAR accuracy, depth frame selection, median | `FusionCoreTests/LidarCaptureFormatTests.swift` | same |
| Report reader: ZIP (stored/deflate, CRC, unsafe paths), tables, anomalies (including untextured share and keyframe budgets, new fields and legacy journals), mirror/texture/accuracy lines, "Process again", MetricKit, AI cleanup lab (events, runs, replay command), CLI | `scripts/diag/report.test.cjs` | `node --test scripts/diag/*.test.cjs` |
