# Spec · Quick LiDAR (MVP Step 6)

> 2026-12-05 · sources: [Brief](../03-design-brief.md) S12, [product plan](../02-product-plan.md) §4 (modes), §5 (Tier B), §7.4, §8 (budgets), §11 M0 (S2), [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) sheet 11 (S12), sheet 7 (S06 mode switcher), sheet 15 ("Raw data" card). Developer guide: [quick-lidar](../dev/quick-lidar.md). On-device verification: [Spike S2](../spikes/s2-metal-tsdf.md).

**Goal:** the user picks "Quick LiDAR", walks around a scene, and watches the live mesh grow at least 10 times per second. After tapping "Stop", within ~5 s (for a ~1 m object) they get a textured model. The model is stored in the scan bundle, the scan is ready in Library, and Viewer, Export, and AR open it immediately. The mode works on every LiDAR device, including Tier B (iPad Pro 2020), where it replaces "Object". Memory stays within the budget of 6 GB devices.

**Out of scope:** Mac processing, adjustable "Limit" bounding box with handles (fixed 2 m cube only), live vertex colors, pause button on S12 (pauses come only from interruptions), adding shots to a finished scan, wireframe overlay on the live mesh, LiDAR depth for Object and Area modes.

## Decisions

1. **Portable core, GPU mirrors the core.** TSDF, marching cubes, cleanup, texture atlas, raw data format, and policy (`QuickLidarPolicy`) live in `Packages/LidarkaCore/Sources/FusionCore`. Foundation-only, tested on Linux. The CPU version (`TSDFVolume`) is the reference implementation: Metal kernels (`FusionShaders`) are verified against it in Simulator on the same frames. ARKit, Metal, and SwiftUI live only in the app (`App/Capture/QuickLidar`).
2. **Voxel hashing.** 8×8×8 voxel blocks. The block hash map (`VoxelBlockMap`) is managed on the CPU, while voxels (`half2`: TSDF and weight) live in a shared Metal buffer. SDF is projective, sampled from the nearest pixel. Weights: ARKit high confidence = 1, medium = 0.5, low discarded. Maximum weight = 64. Trailing band = 2 voxels with falloff so corners do not bloat.
3. **Voxel size** is chosen on "Record" from the detail level and center-frame distance: "Normal" — 1 / 1.5 / 2 cm (≤ 1 m / ≤ 2 m / farther), "High" — 0.5 / 0.75 / 1 cm. It cannot change during recording, so the detail picker is locked.
4. **Memory.** The block pool takes ¼ of `os_proc_available_memory`, clamped to at most 384 MB and at least 16 MB. On a 6 GB device that is ~150k–190k blocks. At 95% capacity the HUD shows "Scene limit reached". New regions that no longer fit are not fused, while everything already captured stays intact.
5. **Live mesh.** Marching cubes on the GPU every 0.1 s (every 0.2 s under thermal throttling) writes two parts into RealityKit `LowLevelMesh`. "Captured" — all 8 corners of the cube have weight ≥ 12 (~0.5 s of steady viewing). "Partial" — the rest. Cap: 400k triangles. "None" — ARView post-process hatching wherever LiDAR sees a surface at 0.3–3 m but no mesh exists yet.
6. **Rates.** ARKit delivers 60 fps. At most 30 fps go to fusion (15 under thermal throttling). At most 10 fps are written to raw data, and only frames where the camera moved ≥ 1 cm or rotated ≥ 1°. Texture keyframes: ≥ 0.35 s and ≥ 8 cm / 10° from every previous keyframe, only during slow motion, cap 120.
7. **Finalization** ("Stop"): marching cubes with weight ≥ 1 → remove debris (components < 60 triangles or < 0.2% of the largest) → decimate to 150k ("Normal") or 300k ("High") triangles → normals → 2048² / 4096² atlas from ≤ 48 keyframes → `USDZWriter` from MeshCore → `models/on-device.usdz`. During decimation, **boundary edges are not locked**: distant floor consists of small open fragments, and with locked boundaries the simplifier "ate" the object itself (see test `anObjectOnAWideFloorSurvivesTheBudget`).
8. **Raw data is preserved** in `capture/` in a documented format. From it, "Reprocess" (`LidarReplayEngine`, CPU) rebuilds the model from scratch, and "Raw data" in Export outputs a ZIP for COLMAP and Nerfstudio.
9. **"Limit"** places a 2 m cube around the center-of-frame point. It constrains new fusion, the live mesh, and the final model, and is saved in `session.json` so reprocessing produces the same result.
10. **Tracking.** `sessionShouldAttemptRelocalization = true`. While tracking is `limited`, frames are not fused and the chip reads "Go back to where you stopped". Fast movement triggers the "Slow down" chip (> 0.6 m/s or > 70°/s, smoothed).
11. **Modes and tiers.** S06 switcher: "Object · Quick LiDAR · Area". Switching engines (Object Capture ↔ ARKit) closes one camera and opens the other (`CaptureEngine`, hand-off), deleting the empty bundle from the other engine. Tier B (LiDAR without Object Capture) sees only "Quick LiDAR", with no switcher. The mode is unavailable in Simulator.

## Data

```
<UUID>.scan/
  manifest.json                 mode = quickLidar
  thumbnail.jpg                 fourth keyframe (same as Object Capture), 512 px
  models/on-device.usdz         ModelEntry(on-device, pipelineVersion "lidar-tsdf-1")
  capture/images/kf-000001.jpg  keyframes, JPEG, full camera resolution, sensor orientation
  capture/lidar/session.json    LidarSessionInfo: format version, dimensions, voxel, detail, box
  capture/lidar/frames.jsonl    one line per recorded frame: timestamp, pose, intrinsics, depth.bin offset, keyframe
  capture/lidar/depth.bin       UInt16 mm depth + UInt8 confidence, 256×192 per frame
```

Field-by-field format details are documented in [quick-lidar § Raw data](../dev/quick-lidar.md#raw-data). Appending lines and binary records is crash-safe: the reader skips any truncated tail.

| Moment | `status` | Bundle contents |
|---|---|---|
| "Record" | `capturing` | `manifest.json`, `capture/` |
| recording active | `capturing` | frames and keyframes are appended |
| "Stop", model written | `ready` | `models/on-device.usdz`, thumbnail, `capture` (frames = keyframes, duration) |
| "Stop", model failed, raw data exists | `captured` + `failure` | raw data; "Process" from Library |
| nothing fused, canceled, X before "Record" | — | bundle deleted |

## States

```mermaid
stateDiagram-v2
  [*] --> starting: ARKit session
  starting --> ready: first depth frame
  ready --> recording: "Record" (bundle created, pool allocated)
  ready --> failed: free space < 300 MB (noRoom)
  recording --> recording: pause (call · background · critical thermal · camera in use)
  recording --> finalizing: "Stop" / camera failure
  finalizing --> closed: model written → Viewer
  finalizing --> failed: model failed (finalize) / nothing fused (camera)
  ready --> closed: X · other mode (hand-off)
  recording --> closed: cancel with confirmation
  failed --> closed
```

## Failure Codes

| Code / state | When | What happens to the bundle |
|---|---|---|
| `quick-lidar-finalize-failed` (`failure.code` in manifest) | finalization threw an error, raw data exists | `captured`, "Process" from Library |
| `QuickLidarFailure.camera` | ARKit session failed before "Record"; or nothing was fused after "Stop" | bundle deleted |
| `QuickLidarFailure.noRoom` | free space < 300 MB on "Record" | no bundle created |
| `invalidImages` (reprocessing engine) | `capture/lidar` has no frames or nothing fused | scan remains with queue error |

## Plan (Done)

1. FusionCore: TSDF reference, marching cubes, cleanup, atlas, raw data format, reprocessing, camera export, policy — tested on Linux.
2. ScanCore: `quickLidar` mode in availability and manifest transitions (`finishQuickLidarCapture`).
3. App: Metal kernels and live mesh, ARKit camera, S12 pipeline and model, model writer, queue reprocessing, screen, hand-off, "Raw data" with poses.
4. App tests: Metal ↔ CPU parity, model with fake camera, reprocessing, screen rendering, queue routing, export.
5. Documentation: this file, [quick-lidar](../dev/quick-lidar.md), [Spike S2](../spikes/s2-metal-tsdf.md), [capture](../dev/capture.md).
