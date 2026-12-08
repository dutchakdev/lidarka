# Spike S2 · Metal TSDF on Device (Quick LiDAR)

> 2026-12-05 · spec: [2026-12-05-quick-lidar](../specs/2026-12-05-quick-lidar.md) · guide: [quick-lidar](../dev/quick-lidar.md) · product plan: §8 (budgets), §11 M0 (S2: "Metal TSDF on A12Z and A14 — ≥ 10 Hz, 1 m object mesh with ≤ 1 cm error").
> **Status:** the mode is built and verified on synthetic data in Simulator (Metal ↔ CPU parity, finalization, reprocessing). **Awaiting an on-device run** from the TestFlight build: iPhone 18 Pro Max (`iPhone19,7`). Plan S2 sets the lower bound at A12Z (iPad Pro 2020, Tier B) and A14 (iPhone 12 Pro, 6 GB): if those devices are available, use the same protocol.

Simulator has no ARKit depth, so everything below can only be observed on a physical device. Until the results table is filled in, update rates, finalization times, and dimensional accuracy remain unconfirmed.

## Questions

| # | Question | Target (Plan §8, Brief S12) | How we check |
|---|---|---|---|
| Q1 | How frequently does the live mesh update during recording? | ≥ 10 Hz | `mesh … Hz` in the diagnostic bar |
| Q2 | How many frames per second are fused? | 30 (15 under thermal throttling) | `fuse … Hz` |
| Q3 | How long does finalization take for a ~1 m object? | ≤ 5 s from "Stop" to Viewer | `last finalize … s` + stopwatch |
| Q4 | How accurate are the dimensions? | error ≤ 1 cm over 1 m (Plan §11, S2) | extents in "Scan details" vs. tape measure |
| Q5 | Does memory hold up for a large scene? | no crash on 6 GB; "Scene limit reached" instead of jetsam | 3–4 minute room scan, `blocks … %` |
| Q6 | How does the mode behave under thermal load? | banner at `.serious`, pause at `.critical`, no crash | 5+ minutes of recording |
| Q7 | Does relocalization work? | no duplicated mesh after losing tracking | cover camera with hand for 3 s, move away and return |
| Q8 | Is the "none" hatching visible? | hatching where a surface exists but no mesh yet | at the start of recording, near the edges of captured areas |
| Q9 | Tier B (iPad Pro 2020, A12Z) | mode available without switcher, ≥ 10 Hz | same steps if device is available |

Changes after the owner's 2026-12-06 report (iPhone, `preview_hz_avg` 8.4) — verify on device:

- **Q1.** The live mesh timer now runs at a fixed rate: previously it slept 0.1 s after completing work, resulting in 8.6–8.9 Hz. Metal kernels are now compiled when the screen opens rather than on each "Record". Same target: `preview_hz_avg` in `ql_summary` ≥ 10.
- **Q5.** Under memory pressure, recording stops automatically (`ql_memory_stop`), and the final mesh of a large scene extracts at a stride fitted to the memory budget (`extract_stride` in `ql_finalize`) ([quick-lidar § Finalization memory](../dev/quick-lidar.md#finalization-memory)).
- **Q7.** After a pose jump, fusion pauses until poses stabilize (≥ 3 steps and ≥ 0.5 s), displaying the "Hold still…" chip ([quick-lidar § Pose jumps](../dev/quick-lidar.md#pose-jumps)). There should be no duplicate geometry after relocalization. `jump_holds` / `jump_hold_s` in `ql_summary` show how many times and for how long fusion paused.

## How to Read the Numbers

In TestFlight and Debug builds (`LIDARKA_INTERNAL`), a diagnostic bar appears above the S12 buttons. It is omitted from App Store builds.

```
fuse 30 Hz · mesh 10 Hz · tri 312k / 400k
blocks 12345 / 150000 (8%) · frames 240 · kf 18
last finalize 3.4 s · 148211 tri · 18 kf
```

- `fuse` — frames fused over the last second. `mesh` — live mesh updates per second.
- `tri` — live mesh triangles / buffer capacity. `·2`, `·4` — stride: a large scene uses coarser cells (2 or 4 voxels per edge) so the whole scene fits ([stride](../dev/quick-lidar.md#stride)); stride 1 has no suffix. `FULL +212k` — buffer full, that many triangles are not visible live (at stride 1 or 2, for one update before stepping to a coarser stride; longer only at stride 4) (they are included in the final model; see [live mesh](../dev/quick-lidar.md#live-mesh)).
- `blocks` — occupied 8³ blocks / pool size (sized from available memory when "Record" is tapped). `frames` — depth frames in raw data. `kf` — keyframes for texturing.
- `last finalize` — time from "Stop" until the model is saved to Library, plus triangle and keyframe counts of the last finalization. Visible after returning to "Scan → Quick LiDAR", since tapping "Stop" opens Viewer immediately.

## Protocol

Before each run: battery > 50%, unplugged, room temperature, hold iPhone vertically. After each scan, log a row in the results table.

1. **~1 m object** (chair, armchair, or 60–100 cm box) on the floor in the middle of a room. "Scan" → "Quick LiDAR" → "Normal" → aim at the object from 1–1.5 m ("… m · good" chip) → "Limit" → "Record". Slowly walk around the object once, then again from slightly higher, ~60 s. Record `fuse` and `mesh` during capture (Q1, Q2). "Stop" → time how long it takes to reach Viewer with a stopwatch (Q3).
2. **Dimensions (Q4).** Measure height, width, and depth with a tape measure to the nearest millimeter. In Viewer → "Edit" → "Crop" to isolate the object, and "Floor" → "Done". Open "Scan details" and copy the extents (mm). Height is readable even without cropping: the floor is flat, so model height equals object height.
3. **Repeat on "High"** from 0.5–1 m for a smaller item (30–50 cm): `fuse`, `mesh`, finalization, dimensions.
4. **Room (Q5, Q6).** Without "Limit", "Normal" detail, walk the perimeter of a room for 3–4 min covering walls and furniture at two heights. Watch `blocks … %`, `tri` (at which minute `·2` and `·4` appear, whether `FULL` appears; there should be no flickering holes), the thermal banner, and the "Scene limit reached" chip. There should be no long thin streaks across the frame on the live mesh, even with `FULL`. Record when each appeared and whether the app crashed. "Stop" → finalization time.
5. **Tracking (Q7).** Mid-recording, cover the camera with your palm for 3 s: chip says "Go back to where you stopped". Move away, then return to where you stopped: the mesh should continue without a double.
6. **Hatching (Q8).** In the first few seconds of recording, look at surfaces not yet covered by the mesh: diagonal hatching should appear there. Attach a screenshot to the report.
7. **Reprocessing.** In Library, on the scan from step 1: "Reprocess". The model should appear, and its size should match step 2 within ~1 cm.
8. **Export.** "Export" → "Raw data" ("Frames + poses · COLMAP, Nerfstudio" card) → "Files". The ZIP must contain `images/`, `transforms.json`, `sparse/0/`, and `lidar/`.
9. **Tier B (Q9),** if an iPad Pro 2020 is available: "Scan" opens Quick LiDAR with no switcher; run steps 1–3.

If the app crashes, TestFlight will prompt to send a crash report: submit it and put the table row number in the comment.

## Results

Device / iOS / build: — · — · —

| # | Scene | Detail | `fuse`, Hz | `mesh`, Hz | Finalization, s (diagnostic / stopwatch) | Triangles | `kf` | Tape measure, mm (H × W × D) | Model, mm (H × W × D) | Error, mm | `blocks`, % | Thermal / crash | Notes |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | ~1 m object | Normal | | | | | | | | | | | |
| 2 | 30–50 cm object | High | | | | | | | | | | | |
| 3 | room | Normal | | | | | | — | — | — | | | |
| 4 | tracking (Q7) | Normal | | | — | — | — | — | — | — | — | | |
| 5 | reprocess step 1 | Normal | — | — | | | | | | | — | — | |
| 6 | Tier B | Normal | | | | | | | | | | | |

**Conclusions:** — (fill in after the run: whether §8 budgets are met, what to adjust in `QuickLidarPolicy`).
