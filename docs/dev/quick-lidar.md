# Quick LiDAR (`App/Capture/QuickLidar`, `FusionCore`)

Mode S12: a live mesh from LiDAR depth, a textured model a few seconds after “Stop”, and raw data for reprocessing and export. Decisions and contract are in spec [2026-12-05-quick-lidar](../specs/2026-12-05-quick-lidar.md). Design: sheet 11 of [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf). The mode switcher, pauses, and scan bundle are shared with the rest of capture: [capture](capture.md). On-device verification protocol: [spike S2](../spikes/s2-metal-tsdf.md).

## Pipeline

```mermaid
flowchart LR
  subgraph Device["ARKit (device)"]
    AR["ARKitLidarSession<br/>sceneDepth 256×192 + confidence<br/>pose · intrinsics · camera frame"]
  end
  subgraph Worker["QuickLidarPipeline (serial queue, newest frame)"]
    M["motion · distance · focus<br/>(chips)"]
    G["PoseJumpGate<br/>pause after a pose jump"]
    F["fusion ≤ 30 Hz<br/>(15 under heat)"]
    K["KeyframeSelector<br/>→ capture/images/kf-*.jpg"]
    W["DepthRecordingThrottle ≤ 10 Hz<br/>→ LidarCaptureWriter"]
  end
  subgraph GPU["Metal"]
    E["MetalFusionEngine<br/>integrate: TSDF in half2 pool"]
    P["extractPreview: marching cubes<br/>every 0.1 s, stride 1 · 2 · 4"]
  end
  AR --> M --> G --> F --> E
  M --> K
  M --> W
  E --> P --> L["QuickLidarPreview<br/>LowLevelMesh: captured · partly"]
  AR -.-> H["CoverageHatch<br/>post-process: missing"]
  E -->|"“Stop”: field()"| FIN["QuickLidarModelWriter<br/>MC with stride under memory budget → cleanup →<br/>mirrors → simplification → accuracy →<br/>atlas from keyframes → color → diffusion → USDZWriter"]
  FIN --> U[("models/on-device.usdz")]
  W --> RAW[("capture/lidar")]
  K --> IMG[("capture/images")]
  RAW --> REP["LidarReplayEngine<br/>“Reprocess”, CPU"] --> FIN
  RAW --> EXP["“Raw data”<br/>COLMAP · Nerfstudio"]
  IMG --> EXP
```

Frames arrive from ARKit on its own queue. The pipeline holds a single slot: if fusion falls behind, intermediate frames are dropped rather than queued. HUD figures (distance, scene size, block count, rates) are published once every 0.1 s of frame time and sent to the main actor. On top of them, the model (`QuickLidarModel`) drives steps, pauses, chips, and the bundle.

## Live mesh

Every 0.1 s (`QuickLidarModel.startTicker`), `extractPreview` runs marching cubes across the entire pool at stride 1, 2, or 4 voxels ([Stride](#stride)) and writes unwelded triangles into a single `LowLevelMesh` buffer with `previewTriangleCapacity` (400k) slots. “Captured” fills it from the front, “partly” from the back. The mesh parts are two ranges of this buffer.

```
slots     0 ……………… captured ……………→   free, zeros   ←…………… partly …………… 400k
counters: [0] captured · [1] partly · [2] all volume triangles
```

- **Shared capacity.** A cube first reserves its triangles in the total counter `[2]` and only then takes slots from its end. Thus captured + partly ≤ 400k, and the two ends never meet. If each end checked against capacity separately, in a large scene they would collide and two triangles from opposite ends of the scene would write into the same slot: long thin streaks across the frame (this happened in 0.6.0).
- **Buffer full.** Lasts longer than a single update (a sudden scene jump, e.g., turning off “Limit”) only when the scene does not fit even at stride 4 (~16× capacity, ≈ 5.8 million triangles at stride 1). Cubes that ran out of space are not visible live. Which ones are omitted depends on GPU thread execution order, so holes may shift from update to update. Everything is present in the final model: it is built from the pool, not from this buffer. Diagnostics shows `tri 400k / 400k ·4 FULL +212k` (how many did not fit).
- **Rate.** The timer runs at a fixed rate (`ContinuousClock`): each tick is scheduled 0.1 s after the previous scheduled time, not after the work finishes. Sleeping 0.1 s after work yielded 8.6–8.9 Hz (owner's report, `preview_hz_avg` 8.4). A late tick skips missed ticks instead of catching up in a burst. Sleep tolerance is 5 ms. Metal kernels are compiled once per process when the screen opens (`FusionKernels.warmUp`, event `ql_kernels` with `compile_s`), not on every “Record”.
- **Updates.** RealityKit shows new vertices as soon as the GPU finishes, while the new part ranges follow one main-actor hop later. In between, the old ranges cover whole slots of the new buffer: either an intact triangle (possibly in the other part's color) or a zero, degenerate triangle. This never causes streaks.

### Stride

At stride `s`, a marching cubes cell has `s` voxels along each edge, and its corners sit on every `s`-th voxel. There are roughly `s²` times fewer triangles, so a room fits in the buffer whole, just coarser. The stride is chosen by `QuickLidarPolicy.previewStride` after each update from `wanted` (counter `[2]`: how many triangles the volume wanted at the current stride):

```mermaid
stateDiagram-v2
  direction LR
  s1: stride 1
  s2: stride 2
  s4: stride 4
  s1 --> s2: wanted over 90%
  s2 --> s4: wanted over 90%
  s1 --> s4: over 90% at stride 2 as well
  s2 --> s1: wanted × 4 below 60%
  s4 --> s2: wanted × 4 below 60%
  s4 --> s1: wanted × 16 below 60%
```

- **Coarser** as soon as `wanted` > 90% of capacity: the finest candidate stride where the estimate `wanted · (s / stride)²` fits within that 90%, otherwise 4.
- **Finer** only when the estimate for the finer stride is < 60%. The gap between 90% and 60% prevents the stride from oscillating back and forth: after switching coarser, the estimate for the previous stride is ≈ `wanted` before the switch, i.e., > 90%.
- **Strides 1, 2, 4** divide the block side (8), so a cell's corners lie in its own block or its +x/+y/+z neighbors, just like stride 1. The stride changes for the entire mesh at once: there are no cracks at level boundaries (no distance-based mixed LOD).
- **Cell corner** is its voxel if that voxel was observed. Otherwise it is the average of observed voxels in the smallest cube `[g − k, g + k]³`, `k < s`, around the corner that contains any. A single voxel is not enough: fusion writes only 2 voxels behind the surface (`behindVoxels`, fewer at grazing angles), so a coarse cell on a slanted wall often has a deeper corner that was never seen and would become a hole (on a synthetic slanted plane, stride 2 lost a third of the area and stride 4 lost almost all of it). Likewise, a corner can lie in a block that fusion never allocated (a floor at a low angle does not allocate a block 4 voxels above itself): its cube reaches into the cell block's voxels. Because the cube reaches up to 3 voxels in any direction, the engine keeps all 26 neighbors for every block (`around`, 108 bytes per pool block: ≤ 21 MB for a 384 MB pool).
- **Vertex** is the first zero crossing between two observed voxels along the cell edge (as stride 1 produces), otherwise linear interpolation between the corners. A corner depends only on its own voxel and a vertex only on its own edge, so adjacent cells agree on shared faces: no cracks.
- **Two GPU passes.** At stride > 1, `previewSamples` first computes corners for allocated blocks into the `Live mesh samples` buffer (`blocks · (8 / s)³ · 4` bytes, growing with the volume), then `extractPreview` iterates over cells; corners in unallocated blocks are computed on the fly. There are `s³` times fewer threads than at stride 1.
- **Triangle count** is typically `s²` times smaller. Where stride 1 is patchy (a distant floor at a low angle), coarse corners fill holes and triangle count can reach up to ~1.7 × `wanted / s²`; the policy does not oscillate from this: the finer stride is estimated from the larger `wanted`, making it even harder to step back down.
- The CPU reference is `FusionCore/PreviewStride.swift` (`PreviewExtraction`); the GPU kernels are verified against it in `QuickLidarMetalTests`. The final model does not use preview stride: its marching cubes walk every voxel.

Example from the owner's journal: a ~3 × 3 m bathroom, 15 mm voxels. Previously, the buffer was full for the last 10 s (`tri_wanted` up to 559,142, meaning up to 159k triangles were not visible live). Now, right after the first update above 360k, the mesh switches to stride 2: ~140–240k triangles (35–60% of the buffer), nothing drops out, 3 cm cells. It steps back to stride 1 only once the volume drops below ~240k stride-1 triangles.

## Where everything lives

| File | Responsibility |
|---|---|
| `FusionCore/TSDFVolume.swift`, `VoxelBlockMap.swift` | CPU reference fusion: 8³ blocks, projective SDF, confidence weights, rear band |
| `FusionCore/MarchingCubes.swift`, `MeshCleanup.swift` | surface extraction from voxels, welded; debris cleanup |
| `FusionCore/PreviewStride.swift` | live mesh stride: policy (`previewStride`) and CPU reference for coarse cells (`PreviewExtraction`) |
| `FusionCore/QuickLidarReconstruction.swift` | final geometry: MC → cleanup → mirrors → simplification (meshoptimizer) → normals |
| `FusionCore/FinalExtraction.swift` | finalization memory budget, triangle prediction, stride selection, buffer ledger ([Finalization memory](#finalization-memory)) |
| `FusionCore/PoseJump.swift` | pose jumps: detector and post-jump fusion hold ([Pose jumps](#pose-jumps)) |
| `FusionCore/MirrorFilter.swift` | mirrors: walls, reflection across the plane, removal of the “room behind the mirror” ([Mirrors](#mirrors)) |
| `FusionCore/TextureAtlas.swift`, `RGBAImage+Atlas.swift` | atlas ([Texture](#texture)): per-frame visibility, coverage-based frame selection, fallback pass, fewer seams, baking, color diffusion onto unseen areas |
| `FusionCore/TextureColour.swift` | atlas color ([Color](#color-exposure-white-balance-seams)): frame gains (exposure, white balance), chart offsets, seam leveling, seam and overlap metrics |
| `FusionCore/QuickLidarTexturing.swift` | which keyframes finalization evaluates and with what options: shared by the app and `lidarka-replay` |
| `FusionCore/DepthAgreement.swift` | model accuracy: median \|model − LiDAR\| over recorded depth frames ([Accuracy](#accuracy)) |
| `FusionCore/Keyframes.swift` | motion estimation, budgeted keyframe selection that spreads frames across the scan ([Keyframes](#keyframes)), depth recording throttle |
| `FusionCore/KeyframeOrientation.swift` | how to rotate a keyframe for the thumbnail: “up” from pose |
| `FusionCore/LidarCaptureFormat.swift`, `QuickLidarReplay.swift` | raw data format (read/write), re-fusion from raw data |
| `FusionCore/CameraExport.swift` | keyframe cameras for Nerfstudio and COLMAP |
| `FusionCore/SceneMeshFormat.swift` | ARKit classified mesh in raw data (internal, [below](#arkit-classified-mesh-internal-s-ai-3)) |
| `FusionCore/SpaceCleanup.swift`, `SpacePlanes.swift`, `SpaceHoles.swift`, `SceneLabelTransfer.swift` | room “AI cleanup”: people, planes, holes, debris ([spike S-AI-3](../spikes/s-ai-3-space-cleanup.md)) |
| `FusionCore/QuickLidarPolicy.swift` | all mode constants: voxel size, memory, budgets, rates, distance hint, “Slow down” |
| `App/Capture/QuickLidar/FusionShaders.swift` | Metal kernels `integrate`, `previewSamples`, and `extractPreview` (MSL string, compiled at runtime once per process: `FusionKernels`) |
| `App/Capture/QuickLidar/MetalFusionEngine.swift` | voxel pool, CPU block hash map, “Limit”, `field()` for finalization |
| `App/Capture/QuickLidar/QuickLidarPreview.swift` | live mesh in `LowLevelMesh`, two-sided PBR material |
| `App/Capture/QuickLidar/ARKitLidarSession.swift` | `ARSession` + `ARView`, frames, relocalization, “missing” hatching. Device only |
| `App/Capture/QuickLidar/QuickLidarSession.swift` | camera protocol (`QuickLidarSessionDriving`), frame, events, availability |
| `App/Capture/QuickLidar/QuickLidarPipeline.swift` | worker queue: fusion, recording, keyframes, HUD numbers |
| `App/Capture/QuickLidar/QuickLidarModel.swift` | S12 steps, pauses, chips, bundle, finalization (`@MainActor @Observable`) |
| `App/Capture/QuickLidar/QuickLidarModelWriter.swift` | finalization to disk (camera poses from `frames.jsonl` for mirrors); thumbnail |
| `App/Capture/QuickLidar/QuickLidarScreen.swift` | S12: top bar, chips, legend, “Normal · High”, “Limit”, shutter, pause screens |
| `App/Processing/LidarReplayEngine.swift` | processing queue engine for `quickLidar`: raw data → model |
| `App/Export/ExportPipeline.swift` | “Raw data” with cameras |
| `App/Internal/QuickLidarDiagnostics.swift` | spike S2 numbers overlaid on S12 (Debug and TestFlight only) |
| `App/Internal/SpaceCleanupLab.swift` | AI space lab: toggle for recording ARKit's mesh, room cleanup run (Debug and TestFlight only) |

## Pose jumps

ARKit occasionally jumps pose: relocalization, drift correction, tracking glitch. A frame fused with a bogus pose places a surface in the wrong spot, and it stays there. TSDF only updates blocks near the measured surface, so nothing ever overwrites a ghost copy in blocks that the real surface does not reach. Most often it is a copy behind a wall: rays stop at the wall. That produces double walls and streaks.

- **Detector** (`PoseJumpDetector`): a step between consecutive frames is a jump if translation exceeds max(5 cm, 1.5 m/s · Δt) or rotation exceeds max(10°, 240°/s · Δt). Gaps longer than 0.5 s are not judged.
- **Policy** (`PoseJumpGate`): after a jump, frames are not fused until poses stabilize. It requires a streak of ≥ 3 consecutive non-jump steps with `normal` tracking spanning ≥ 0.5 s. A jump or a frame with `limited` tracking mid-streak resets it from scratch. The pipeline evaluates every camera frame (60 Hz), whether fused or not.

```mermaid
stateDiagram-v2
  direction LR
  fuse: fusing
  hold: hold (“Hold still…”)
  fuse --> hold: pose jump
  hold --> hold: another jump or limited — streak resets
  hold --> fuse: ≥ 3 steps and ≥ 0.5 s without a jump
```

Why 0.5 s and 3 steps:

- **0.5 s** is the detector's own horizon (`maxInterval`). Any follow-up correction within that window is still judged as a step and restarts the hold, so fusion only resumes after a full clean horizon. ARKit rarely jumps just once: after a correction it keeps refining the pose for several frames, and a glitch jumps “there and back”. The cost is ~15 unfused frames at 30 Hz. A handheld scan passes over the same surface many times anyway.
- **3 steps** ensures the verdict does not rest on one or two comparisons when frames are sparse: replay evaluates recorded frames (≤ 10 Hz), and a busy queue drops live frames.

Holding does not fix a jump after which ARKit permanently stays in the new pose. After 0.5 s, fusion continues from the new pose. The hold removes transient frames.

- **What the user sees:** the “Hold still…” chip (`hand.raised`, warning) in the issue chip slot while the hold lasts. Chip priority order: “Aim at a surface” → “Go back to where you stopped” → “Hold still…” → “Scene limit reached” → “Slow down”.
- **Raw data:** frames recorded during a hold carry `"skipFusion": "pose_jump"` (format 2). They never become keyframes, and the mirror filter ignores their poses. Reprocessing (`QuickLidarReplay.heldRecords`, `LidarReplayEngine`, `lidarka-replay`) skips exactly those frames. Format 1 captures have no tags: in that case the same rule is run over the recorded poses. However, at ≤ 10 Hz the detector threshold is wider (1.5 m/s · 0.1 s = 15 cm), so a small glitch is invisible there — which is why the tags are written. `lidarka-replay --no-pose-gate` fuses everything, matching pre-gate behavior.
- **Journal:** `ql_pose_jump` logs `holds`; `ql_tick` logs `holds`, `hold_s`, `holding`; `ql_summary` logs `jump_holds`, `jump_hold_s`; `lidar_replay_finalize` logs `held_frames`.

**Linux test** (`PoseJumpGateTests`). A wall 1 m away, 2.5 s pan at 60 Hz, 0.2 m/s sideways. From 1.0 to 1.3 s, the ARKit pose is 12 cm closer to the wall than the camera, then returns. Depth is what the sensor saw from the true position. Mesh is marching cubes, same as live:

| Run | Wall area | Extraneous surfaces (> 3 cm from wall) | Wall thickness |
|---|---|---|---|
| no glitch | 1.504 m² | 0 | 0 cm |
| glitch, with hold: live, 30 Hz (48 frames held) | 1.504 m² | 0 | 0 cm |
| glitch without hold: live | 1.504 m² | 1.112 m² | 12 cm |
| replay of 24 recorded frames with tags (7 skipped) | 1.504 m² | 0 | 0 cm |
| replay without hold (`--no-pose-gate`) | 1.504 m² | 1.086 m² | 12 cm |

## Mirrors

LiDAR measures ray path length. Through a mirror it sees the room and records the distance to the mirror and beyond: in the mesh, the mirror becomes a hole in the wall, and behind it sits a reflected copy of the room (the “room behind the mirror”). It is consistent from every viewpoint, so fusion treats it as a real surface. Finalization removes it (`MirrorFilter`) after cleanup and before simplification. Both “Stop” and “Reprocess” run the exact same step: both go through `QuickLidarModelWriter`, which reads camera poses from `lidar/frames.jsonl`.

From a single viewpoint, a doorway into another room looks identical. What sets them apart is that the room behind a mirror is **this same room, reflected**:

1. **Walls.** Large flat regions of the mesh: a histogram of normals, then offsets along each normal. Takes regions ≥ 0.3 m², vertical only (≤ 30° from vertical), up to the 16 largest.
2. **What is behind the wall.** Triangles more than 2 voxels behind the wall (on the side opposite the camera), split into connected components. If the camera ever stood behind the wall within its bounds (+0.5 m), the wall is skipped: someone walked in there, so it is a real room. A component whose bounding box (+0.5 m) contained the camera is likewise real.
3. **Mirror plane.** The wall shifted along its normal by −2…+8 voxels (glass sits slightly proud of the wall) and refined with ICP (tilt ≤ 6°).
4. **Reflection.** Each triangle in a component is reflected across that plane and looks for an existing surface nearby: ≤ max(3 voxels, 5 cm), normal within 60°. Only triangles that reflection moves far from themselves count as evidence. The floor, ceiling, and side walls reflect onto themselves and prove nothing.
5. **Decision.** A component is a reflection if ≥ 50% of its evidence matches (and evidence area is ≥ 0.02 m²). A wall is a mirror if reflections visible **through** the wall match over ≥ 0.1 m². Visibility check: the line from cameras that saw the component intersects the wall plane within its bounds (+0.1 m) in at least half of cases. Components with the same match rate that are seen past the wall edge (a mirror running to the edge of the wall) are then removed too.
6. **Removal.** Reflections; weaker components (≥ 30% match or no evidence) inside their bounding box (+0.15 m); the strip between them and the mirror. Followed by a second cleanup pass (anything attached only to the reflection becomes debris) and simplification.

All constants live in `MirrorPolicy` (`QuickLidarPolicy.mirrors`). Lengths are specified in voxels, so they scale with detail level. On a real room scan, the filter takes ~0.2 s (Linux, release; ~0.06 s of that is wall detection), well within the 5 s finalization budget.

**Limitations.** The filter will not remove:

- **Curved mirrors** (convex, spherical): the reflection is not planar, so there is no match.
- **Glass** (windows, glass doors, display cases): there is real space behind it, which stays. Partial reflections on glass are not caught. For those, use “Limit” during recording or crop in the Viewer.
- **A mirror with no surrounding wall** (wall-to-wall, corner-to-corner, freestanding on a stand, a mirrored wardrobe in the middle of a room): there is no wall plane to detect.
- **A mirror on a wall you walked behind:** that wall is skipped (see step 2).
- **A mirror on the ceiling, floor, or a table:** only vertical walls are checked. Otherwise a tabletop would treat the floor and ceiling as reflections of each other.
- **Reflected but never scanned directly:** there is nothing to match against, so it stays.
- **A small mirror:** less than 0.1 m² of matched area.

A false positive is possible if a real room behind a wall happens to be a mirror copy of the current room. The camera rules (steps 2 and 5) guard against this. Real rooms behind walls on test and real scans match a reflection by 3–9% (the threshold is 50%).

The user gets the same guidance in the “Mirrors and glass” tip under “?” on S12.

## Keyframes

A keyframe is a full camera image (JPEG) with its pose. They supply the model's texture, thumbnail, and “Raw data”. `KeyframeSelector` picks a frame when tracking is `normal`, ≥ 0.35 s has elapsed since the previous one, the camera is moving slowly (≤ 35°/s and ≤ 0.35 m/s, so the frame is sharp), and the viewpoint is novel: ≥ 8 cm or ≥ 10° from every frame already taken.

**Budget: 120 frames at a time** (disk space and finalization evaluation cost). In 0.12 and earlier, no new frames were taken after the 120th, so a long room scan only had texture from the first minute. Now a full budget **replaces**:

- A frame's *spread* is the distance to its nearest neighbor in position and view direction (0.5 m or 30° = one unit), multiplied by the sharpness weight `0.5 + 0.5 · sharpness`. A blurry frame weighs less and gets evicted first.
- A new frame replaces the weakest one (smallest spread; on ties, the one with the closer second neighbor — i.e., the middle of a cluster rather than its edge) if its own spread is at least 10% larger. The margin prevents frames from thrashing back and forth.
- A near-duplicate (closer than 0.5 units to a neighbor) replaces only that neighbor, and only when it is sharper by at least 0.25.

A replaced frame is deleted from disk, and a marker line is appended to `frames.jsonl` ([Raw data](#raw-data)). Fusion and reprocessing continue to use that frame's depth.

Synthetic 4-minute room walk, two laps (`KeyframesTests`): without a budget — 436 frames, the 120th at 64.9 s. Share of each wall seen by the first 120 frames: `1.0 · 1.0 · 0.69 · 0.09`. With the budget: `1.0 · 1.0 · 1.0 · 0.99`. There were 176 replacements, and 68 of the 120 frames came from the second lap.

## Texture

```mermaid
flowchart LR
  KF["≤ 160 keyframes<br/>(evenly from capture)"] --> S["Visibility: frame × triangle<br/>strict and fallback pass<br/>(in parallel)"]
  S --> C["Selection ≤ 120 / 96 frames<br/>greedy coverage"]
  C --> A["Assignment: best frame,<br/>strict before fallback,<br/>fewer seams"]
  A --> CH["Charts → atlas shelves"]
  CH --> B["Baking:<br/>one frame at a time<br/>+ colors of shared triangles"]
  B --> CO["Color: frame gains →<br/>chart offsets → seam leveling"]
  CO --> D["Diffusion:<br/>neighbor color onto unseen"]
  D --> U[("USDZ")]
```

1. **Visibility** (`TextureAtlas.sight`). Strict pass: the triangle lies wholly inside the frame, faces the camera (cosine of angle to normal ≥ 0.25), and is not occluded (frame depth is closer by no more than 3 cm + 2% of distance). The fallback pass picks up what the strict pass missed: a triangle at a very grazing angle (cosine ≥ 0.05) or clipped by the frame edge (centroid inside the frame, corners extend no further than half a frame side outside; UVs are clamped to the edge). Neither pass accepts occluded triangles: otherwise the image of whatever sits in front would be projected onto the background surface.
2. **Frame selection** (`TextureAtlas.choose`). Frames are chosen not evenly in time, but by lazy greedy coverage. First come the frames adding the most new area (m²) in the strict pass, then in the fallback pass. Next come frames that most improve quality (area × cos² / distance), as long as the gain is ≥ 0.2% of what has already been accumulated. The budget is 120 frames for “Normal” and 96 for “High” (`QuickLidarPolicy.maxTextureKeyframes`). Up to 160 capture frames are evaluated; older captures with more frames are thinned evenly before reading depth. Frames held by fusion after a pose jump never become keyframes (in format 1 captures, the same `PoseJumpGate` finds them and texturing skips them).
3. **Assignment and charts.** Each triangle takes the best selected frame (strict over fallback). Neighbors are pulled toward the majority frame to reduce seams. Connected triangles from the same frame form a chart, and charts are shelf-packed into the atlas at a shared scale with a 2 px margin of real image content.
4. **Color** (`TextureAtlas.harmonize`, after baking). Frames are matched in exposure and white balance, and steps along seams are removed ([below](#color-exposure-white-balance-seams)).
5. **Diffusion** (`TextureAtlas.fill`, after baking). Triangles with no observing frame take the color of textured neighbors: layer by layer from the boundary (average of already-colored neighbors), followed by 4 smoothing passes to prevent banding. Colors go into a palette — 4×4-texel swatches in the atlas (≤ 1024 colors; if more, quantization coarsens). These triangles get their own vertices with UVs in their swatch, leaving textured triangles' UVs untouched. Neutral grey remains only where no textured triangle can reach (a disconnected component never seen by any frame).

| Budget | Value | Why |
|---|---|---|
| Disk | ≤ 120 JPEGs at a time (~0.5–1 MB each) | spread across the whole scan instead of “the first 120” |
| Evaluation | ≤ 160 frames; ~8 B per “frame — visible triangle” pair | a room scan (150k triangles, 78 frames) is ~6 MB. An object half-visible in every frame at 160 frames is up to ~100 MB: verify on device |
| Baking | ≤ 120 / 96 frames, decoded one at a time | ~14 ms per 1280 px frame on iPhone 18 Pro Max: 120 ≈ 1.7 s. 1920 px has ~2.25× pixels: 96 ≈ 3 s. Fits the 5 s finalization budget; greedy selection usually stops earlier |
| Color | ~0.09 s for 150k triangles and a 2048 atlas (Linux, release); during baking, mean colors of ≤ 10,000 triangles in frames already decoded | no extra copies of frames or atlas: samples, seams, and vertex offsets peak briefly at ~15 MB ([below](#color-exposure-white-balance-seams)) |
| Diffusion | ~0.02 s for 150k triangles (Linux, release) | only neighbor passes and the palette |

**What this achieved.** Replaying a real room scan on Linux (`lidarka-replay`, “Normal”, with mirror filter): previously 33.3% of triangles had no image of their own (48 evenly spaced frames); now 22.7% (78 frames), and all of them receive color via diffusion (only 6 remain neutral). Another 6.4% are textured by the fallback pass. Planning dropped from 0.49 → 0.09 s. The floor for this capture is 12.7%, even if every recorded frame were a keyframe (`--every-frame`): the rest is never seen front-on by any frame (back sides of TSDF artifacts, nooks). Only capturing from additional angles can cover those.

### Color: exposure, white balance, seams

Each keyframe is captured with its own exposure and white balance, and the camera also applies content-dependent tone mapping to every shot. Without correction, charts from different frames land as patches of mismatched brightness and tint, with visible steps at seams. `TextureAtlas.harmonize` (`TextureColour.swift`) fixes this in three stages, each taking what the previous one left behind.

```mermaid
flowchart LR
  P["Plan: ≤ 10,000 triangles<br/>strictly seen by ≥ 2 frames<br/>(≤ 6 frames per triangle)"] --> S["Baking frame k:<br/>mean triangle color<br/>in the already-decoded frame"]
  S --> G["1. Gains g_k (RGB):<br/>least squares in log space,<br/>robust, clamped"]
  G --> O["2. Per-chart offset (RGB):<br/>least squares on seam steps"]
  O --> L["3. Seam leveling:<br/>remaining step → seam vertices,<br/>decays over 8 rings"]
  L --> T["Chart texels:<br/>× g_k + offset + leveling"]
  T --> D["Diffusion"]
```

1. **Frame gains.** Model: a triangle's color in frame k = its true color / g_k, separately for R, G, B. In log space this is a linear system. The true colors are eliminated (Schur complement), leaving a K×K system over frames solved by Cholesky. Regularization pulls log g_k toward 0 with a weight of 8 samples. This keeps the geometric mean of gains equal to 1 (overall brightness does not drift) and leaves a frame with few shared triangles almost unchanged. Robustness: 4 iterations with Huber weights (1.5 σ, σ = 1.4826 · MAD) and outlier rejection above 4 σ. That stops specular glare, an occlusion missed by visibility, or a pose error in one frame from skewing the gains. Blown-out (channel ≥ 250) and near-black samples are ignored. Clamps: luminance ×½…×2, tint (channel relative to the three-channel mean) ±25%. If there are < 16 shared samples or the system is ill-conditioned, all gains stay 1 and the atlas is left untouched.
2. **Chart offsets.** A single gain per frame cannot fix variation within a frame: vignetting or local camera tone mapping. On every mesh edge where charts from different frames meet, 4 points are sampled on both sides (a 5-texel cross to reduce noise). The difference after gains is the step. Each chart gets an additive RGB offset (≤ 96 levels): least squares across all steps with weak regularization toward 0, weighted by edge length, with large steps down-weighted. Solved with conjugate gradients over the chart graph.
3. **Seam leveling.** The remaining step is split in half: each copy of a seam vertex receives half the difference toward the other side (≤ 40 levels). That offset is smoothed along the seam and decays linearly over 8 vertex rings into the chart interior. Each texel interpolates its offset from its triangle's vertices. A 2.5-texel margin outside the chart boundary receives it too, so bilinear filtering and mipmaps along the edge do not pull in the old color.

A step larger than 160 levels or a blown-out side is not a lighting mismatch, it is a content mismatch (frames disagree on what is actually there: pose drift, motion in the scene). Such steps are not leveled.

**Why leveling rather than feathering.** Blending two frames near a seam requires both frames in memory at once, whereas baking holds one frame at a time to avoid keeping 120 decoded images around. Moreover, with slight pose error, blending produces ghosting and blurs detail. Leveling only adds a smooth color shift: every texel remains a pixel from a single frame, so sharpness stays intact and there is no ghosting. The trade-off: brightness and tint are matched, not content. Texture misaligned by pose error remains visible at the seam.

**Why we do not record per-frame exposure.** Shutter speed and ISO say nothing about white balance, and the iPhone's local tone mapping makes brightness nonlinear and spatially varying across the frame. As a prior it is weak, so solving from the images is needed anyway. It also works on older captures, so `frames.jsonl` did not change.

**What this achieved.** The metric is mean color |Δ| in 0–255 levels (averaged over the three channels). On seams: between the two sides of each of the 4 points on every seam edge, weighted by edge length. On overlaps: between the mean colors of the same triangle in two frames. Albedo: deviation of the atlas from ground-truth color (synthetic only).

| Scene | Overlaps | Seams: as baked → gains → chart offsets → leveling | Albedo |
|---|---|---|---|
| Synthetic (`TextureColourTests`): 12 frames, exposure ×0.67…×1.49, white balance ±8% | 31.8 → 2.2 (−93%) | 29.7 → 1.5 → 1.5 → 1.5 (−95%) | 26.8 → 0.4 |
| Synthetic: each frame also ±15% brighter on one side | — | 29.5 → 3.8 → 2.3 → 1.6 (−94%) | 26.6 → 2.7 |
| Real capture 1 (`lidarka-replay --pictures`) | 18.3 → 13.2 (−28%) | 21.0 → 16.7 → 10.3 → 7.2 (−66%) | — |
| Real capture 2 | 27.9 → 21.1 (−24%) | 30.8 → 25.1 → 15.1 → 11.1 (−64%) | — |

On real captures, overlap error drops less because actual content differences remain (pose error, view-dependent specular highlights), which no gain can remove. Runtime is 0.09–0.1 s on Linux (release) for 150k triangles, 78–98 frames, and a 2048 atlas. Color sampling during baking touches 300–500 triangles per frame at 4 points each — below measurement noise (proxy bake 0.27 → 0.25 s and 0.32 → 0.37 s). On device, baking is bottlenecked by JPEG decoding, so the 1.7 s budget for 120 frames is unchanged. Peak RSS of the whole run is ±3 MB around ~170 MB: the finalization peak is in geometry, not here.

## Accuracy

`DepthAgreement` renders the finished model (after cleanup, mirrors, and simplification) into the depth camera of 12 recorded frames, spaced evenly from first to last, excluding frames held by fusion after a pose jump ([Pose jumps](#pose-jumps)) since their poses may be wrong. It then takes the median |model − LiDAR| over high-confidence pixels where both the model and a measurement exist. The result goes into `ModelEntry.accuracyMillimetres` after both “Stop” and “Reprocess” (the engine reports it via `ReconstructionUpdate.measured`). On Linux this takes ~0.01 s.

**What this number means.** It is agreement between the model and the sensor: how far the surface drifted from the depth used to build it (voxel size, TSDF smoothing, simplification, pose discrepancy between passes). It is **not** accuracy against a tape measure: any error common to all frames (LiDAR scale bias, a warped pose track) does not show up here. For comparison: a synthetic sphere with 2 mm depth noise measures < 3 mm; the same model scaled up by 5% (1 cm on the sphere) measures > 6 mm; a real room scan with 15 mm voxels measures around half a voxel. Object cleanup uses the same measurement to verify that a model matches its capture. The UI labels it accordingly: “Matches LiDAR ±N mm”, not “Accuracy” ([app-structure](app-structure.md#matches-lidar)).

## Raw data

Everything lives inside `capture/` in the scan bundle. That is enough to re-fuse the scan from scratch and hand it to desktop tools. The format is versioned (`formatVersion`, currently 2). Version 2 added the `skipFusion` tag. All readers accept both versions: the app, `lidarka-replay`, and `tools/ml`.

| File | Contents |
|---|---|
| `images/kf-000001.jpg …` | keyframes: JPEG 0.85, full camera resolution (typically 1920×1440), **sensor orientation** (landscape, matching intrinsics) |
| `lidar/session.json` | `formatVersion`, `depthWidth`/`depthHeight` (256×192), `imageWidth`/`imageHeight`, `voxelSize` (m), `detail` (`normal` / `high`), `bounds` (`{min, max}` in meters, if “Limit” was active) |
| `lidar/frames.jsonl` | one line per recorded frame: `index` (1, 2, 3…), `time` (s, ARKit clock), `pose` (16 floats, camera → world, column-major, ARKit camera axes: +x right, +y up, +z back; ARKit world: +y up, meters), `intrinsics` (`fx, fy, cx, cy` in camera frame pixels), `depthOffset` (offset in `depth.bin`), `keyframe` (`images/kf-….jpg` if the frame became a keyframe), `skipFusion` (`pose_jump` if fusion held the frame after a pose jump, [Pose jumps](#pose-jumps); format 2; such a frame is never a keyframe). A line `{"dropped":"images/kf-….jpg"}` means the budget [replaced](#keyframes) that keyframe: the image file is gone, while its record is still read as a regular depth frame. Frame names are never reused. This line does not bump the format version: an older reader skips it |
| `lidar/depth.bin` | packed records, `w·h·3` bytes each: depth first (`w·h` × UInt16 LE, millimeters, 0 = no measurement), then confidence (`w·h` × UInt8: 0 low, 1 medium, 2 high). Rows top to bottom |

Depth intrinsics are the camera frame intrinsics scaled to 256×192. Each line and record are appended so that a crash mid-write breaks nothing: the reader skips any truncated line or record missing bytes.

**Thumbnail** is the fourth keyframe, rotated so that whichever edge world +y (opposite gravity) points toward in camera axes is at the top: it stays upright in any iPad orientation, with rotation lock enabled, and on a sideways iPhone (`KeyframeOrientation`). If the camera points within 25° of vertical, “up” is taken from the nearest keyframe where it is clear (earlier first), falling back to portrait if none exists. The format did not change: poses are already in `frames.jsonl`.

**“Raw data”** in export (S20) packs a ZIP for this scan:

```
<name>-frames/images/kf-*.jpg        keyframes
<name>-frames/transforms.json        Nerfstudio: transform_matrix = camera → world (OpenGL axes = ARKit axes), PINHOLE
<name>-frames/sparse/0/cameras.txt   COLMAP: PINHOLE per frame
<name>-frames/sparse/0/images.txt    COLMAP: world → camera (CV axes), quaternion qw qx qy qz
<name>-frames/sparse/0/points3D.txt  empty: points are generated by point_triangulator from these poses
<name>-frames/lidar/…                raw depth files, as above
```

Nerfstudio reads the folder with `transforms.json` directly (`ns-train nerfacto --data <name>-frames`). `sparse/0` is a COLMAP text model with known poses and no 3D points: pass it to `point_triangulator` after `feature_extractor` and matching over `images/`. Lens distortion is not written: ARKit delivers an almost undistorted frame. These files have not yet been opened in Nerfstudio and COLMAP on a real device scan (format verified by `CameraExportTests` and `ViewerExportTests`).

### ARKit classified mesh (internal, S-AI-3)

For room “AI cleanup” ([spike S-AI-3](../spikes/s-ai-3-space-cleanup.md)), Quick LiDAR can also record ARKit's mesh with a per-triangle class label: wall, floor, ceiling, table, seat, window, door. This is Apple's built-in model; it runs on device and downloads nothing.

- **Internal only.** Toggle “Record ARKit's classified mesh” in **Internal › AI space lab** (UserDefaults `internal.quickLidar.sceneMesh`). Available only in Debug and TestFlight (`DEBUG || LIDARKA_INTERNAL`). In an App Store build and when the toggle is off, Quick LiDAR behaves identically to before.
- **How.** The ARKit configuration sets `sceneReconstruction = .meshWithClassification` when the device supports it. `ARView` neither renders the mesh nor uses it for occlusion. The delegate retains the latest version of every `ARMeshAnchor`, plus the last version of any anchor ARKit removed during capture (“retired”): ARKit merges and rebuilds anchors, so without retired ones part of the room would disappear. Nothing is copied during capture. On “Stop”, a snapshot of the anchors is copied out of Metal buffers and written to disk before model finalization. If finalization fails, the mesh is already saved in raw data. A write failure is logged (`ql_scene_mesh_failed`) and does not fail the scan.
- **Cost** is logged to the journal ([diagnostics](diagnostics.md#categories-and-events)): `ar_hz` (camera frames per second), `skipped` (frames dropped by the fusion queue because it was busy), `mesh_anchors`/`mesh_retired`/`mesh_faces` in `ql_tick`; average and minimum in `ql_summary`; size and write time in `ql_scene_mesh`.

| File | Contents |
|---|---|
| `lidar/scene-mesh.json` | `format_version` (1), `time` (ARKit clock at “Stop”), `classes` (names by index: `none`, `wall`, `floor`, `ceiling`, `table`, `seat`, `window`, `door`), `bytes`, and per anchor: `id`, `transform` (16 floats, anchor → world, column-major), `vertex_count`, `face_count`, `classified`, `retired`, `offset` (offset in `scene-mesh.bin`) |
| `lidar/scene-mesh.bin` | per anchor starting at its `offset`: vertices (`vertex_count` × 3 Float32 LE, in anchor space), triangles (`face_count` × 3 UInt32 LE), classes (`face_count` × UInt8, if `classified`) |

The `.bin` file is written first and the index second, so a present index guarantees a complete pair. The reader (`SceneMeshFormat.read`) rejects an unknown version (`unsupportedVersion`) and corrupt offsets (`corrupt`). ARKit's mesh is coarse (triangles several centimeters across). Cleanup takes only the **classes** from it and transfers them onto the model's triangles (`SceneLabelTransfer`) without altering the model's geometry. Export “Raw data” and “Report for the developer” carry these files along with the rest of `lidar/`.

## Memory, thermals, storage

| Aspect | Mode behavior |
|---|---|
| Voxel pool | ¼ of `os_proc_available_memory` at “Record”, clamped to 16–384 MB. 6 GB → ~150–190k blocks: hundreds of m² of surface at 1 cm |
| Pool full | at 95% — “Scene limit reached” chip, warning haptic, and VoiceOver announcement. At 100%, no new blocks are allocated, while already-captured surface stays and keeps refining |
| Live mesh | up to 400k triangles in the GPU buffer, captured and partly combined ([Live mesh](#live-mesh)). Large scenes step to stride 2 or 4 and fit whole; anything that still overflows is not shown live, but is present in the final model |
| Finalization | reads the pool zero-copy (`field()` over the shared buffer). Surface extracted at stride 1, 2, or 4 within the memory budget ([below](#finalization-memory)). 2048² (16 MB) or 4096² (64 MB) atlas, keyframes decoded one at a time up to 1280 / 1920 px. Evaluating ≤ 160 frames takes ~8 B per “frame — visible triangle” pair ([Texture](#texture)) |
| Running out of memory | on system memory warning (`didReceiveMemoryWarningNotification`) or when `os_proc_available_memory` < 300 MB (checked 10 times per second), recording stops automatically as if “Stop” was tapped. The model is built from what was captured (`ql_memory_stop`) |
| Process limit | `com.apple.developer.kernel.increased-memory-limit` raises the jetsam limit where the device supports it ([processing § Entitlement](processing.md#background-gpu-entitlement)). Budgets are still derived from `os_proc_available_memory` |
| Thermal `.serious` | fusion at 15 Hz instead of 30, mesh every 0.2 s, “Device is hot” banner |
| Thermal `.critical` | “Let the device cool down” pause screen, resumes automatically at `.fair` |
| Storage | requires ≥ 300 MB free at “Record”, otherwise “Not enough space”. Raw data grows up to ~1.5 MB/s of depth (≤ 10 frames/s at 147 KB) plus keyframes (JPEG ~0.5–1 MB, at most once every 0.35 s, at most 120 at a time: after that, a new frame replaces the most redundant one and the old file is deleted). < 1 GB — “Low storage” banner; < 300 MB while recording — automatic “Stop”, model built from what was captured |
| Battery ≤ 10% unplugged | banner with “Finish” (= “Stop”) |
| Tracking `limited` | frames are not fused, “Go back to where you stopped” chip; ARKit attempts to relocalize |
| Phone call, backgrounding, camera busy | paused as in [capture § Interruptions](capture.md#interruptions-s29) |

### Finalization memory

Running marching cubes on every voxel of a full pool yields millions of triangles. Cleanup, mirror filtering, and simplification hold several additional copies, all on top of the pool itself. Therefore the geometry stage (`QuickLidarReconstruction.geometry`) first predicts triangle count and picks the finest stride that fits the budget. The rest of the stage is unchanged.

```mermaid
flowchart LR
  B["budget: ½ os_proc_available_memory,<br/>96–768 MB"] --> C["ceiling = budget / 200 B"]
  S["2048 pool blocks"] --> P["predicted triangles<br/>at stride 1"]
  C --> K{"prediction / s² ≤ 0.8 ceiling?<br/>s = 1, 2, 4"}
  P --> K
  K -->|"smallest such s"| X["marching cubes<br/>at stride s up to ceiling"]
  X -->|"hit ceiling"| N["next stride"] --> X
  X -->|"even at stride 4"| T["surface truncated"]
```

- **200 bytes per triangle.** That is the peak memory the geometry stage holds per extracted triangle. Measured on Linux: peak RSS of `geometry` (release) is 160–165 B per triangle on synthetic pools of 0.3–6.3 million triangles (floors and walls alike), plus 25% headroom for Darwin's allocator and real scans. Extraction alone on those pools:

  | Stride | Extraction buffers (ledger) | Extraction RSS | Triangles |
  |---|---|---|---|
  | 1 | 168 MB | 139 MB | 3.35M |
  | 2 | 44 MB | 42 MB | 839k |
  | 4 | 12 MB | 13 MB | 212k |

- **Budget** is half of what the process can still allocate (`os_proc_available_memory`), clamped to 96–768 MB. The 768 MB cap targets the lowest-memory device (6 GB, plan §5): the pool (≤ 384 MB), ARKit, and the app sit alongside it. Where no limit exists (Linux, macOS, Simulator), the budget is 768 MB. 768 MB / 200 B ≈ 4.0 million triangles.
- **Prediction.** Exact cube count (`MarchingCubes.countTriangles`, same rules as `extract`) over 2048 sampled blocks, scaled up to all blocks. The pool is split into 2048 equal segments, and one pseudo-random block (fixed seed) is drawn from each. This covers the whole scan while avoiding resonance with any pattern in block order (block columns, frame rows). A stride is chosen if `prediction / s² ≤ 0.8 × ceiling`. The margin covers sampling error and coarse cells, which on patchy floors can reach up to ~1.7 × `prediction / s²` ([Stride](#stride)).
- **Full 6 GB pool:** 196,608 blocks × ~62 triangles per block in a real room ≈ 12.2M. That selects stride 2: ~3M triangles, ~610 MB estimated.
- **Ceiling as safety net.** If the prediction underestimates, extraction stops at the block that breaches the ceiling and restarts at the next coarser stride (`extract_attempts` > 1). If even stride 4 does not fit, the surface is truncated (`extract_truncated`) and the process stays alive.
- **Ledger** (`ExtractionLedger`) tallies extraction buffer capacities after each block: vertices, indices, edge map, and coarse-cell corner cache. When a buffer grows, it briefly holds the old copy too — half of that is counted as well. On strides 2 and 4, the corner cache is cleared between blocks once it exceeds 65,536 entries. This does not alter the surface.
- At stride > 1, the mirror filter measures its distances in cells rather than voxels.
- “Stop” and “Reprocess” (`LidarReplayEngine`) share the same budget: both go through `GeometryOptions.for(detail)`. `lidarka-replay` prints an `extraction:` line.
- **Journal:** `ql_finalize` and `lidar_replay_finalize` log `extract_stride`, `extract_predicted_tri` (against actual `extracted_tri`), `extract_predicted_full_tri` (at stride 1), `extract_budget_mb`, `extract_predicted_mb`, `extract_peak_mb` (extraction buffers), `extract_attempts`, and `extract_truncated`.

**Linux test** (`FinalExtractionTests`). A 4096-block pool filled to 95% (3891 blocks of wavy floor). Every voxel yields 157,396 triangles, while the budget is half of what they need: 15.7 MB, ceiling 78,698 triangles. Prediction 156,368 → stride 2. At stride 2, prediction is 39,092, actual 39,628 (−1.4%). Extraction buffers peak at 3.8 MB vs 6.8 MB without a budget. The mesh is valid (finite vertices, no degenerate indices), area within 5% of stride 1. Misprediction (sampling a single empty block): 2 attempts, stride 2, peak 3.5 MB under an 8.1 MB budget. A budget too small even for stride 4 truncates the surface at the ceiling.

## Limitations

- **Simulator** has no ARKit depth: the mode is hidden there, while the Metal kernels, model, and finalization are tested on synthetic frames.
- **Voxel size is locked at “Record”.** Changing detail requires a new recording.
- **“Limit”** is a fixed 2 m cube around the point at the center of the frame, with no visible wireframe box or handles. Anything already fused outside the cube remains in the pool, but disappears from the live mesh and final model.
- **Reprocessing** fuses only recorded frames (≤ 10 Hz), whereas live capture runs up to 30 Hz. A reprocessed model can therefore differ slightly from the one built on device.
- **“Missing” hatching** requires a RealityKit 2D `depth32Float` depth texture. If the renderer supplies a different format, hatching is omitted while captured / partly remain.
- **Under memory pressure**, recording stops automatically and the model is built from what was captured so far. On a 6 GB device, the final mesh of a large scene is extracted at stride 2 (2-voxel cells) rather than per voxel ([Finalization memory](#finalization-memory)).
- **A pose jump** costs ~0.5 s of unfused frames. A jump where ARKit permanently stays in the new pose is not corrected by the hold ([Pose jumps](#pose-jumps)).
- **The model** is a single mesh with a single texture. No live vertex colors, no LOD.
- **Mirrors** are removed only when flat and on a wall; glass is not removed ([Mirrors](#mirrors)).
- **Diffusion invents color.** Anything never seen by any frame is painted from its neighbors: the unseen back of an object will be smooth and flat-colored rather than true ([Texture](#texture)).
- **Color is matched only across connections.** A chart with no seam touching other frames' charts (a disconnected mesh component, a thin part) receives only its own frame's gain, with no offset or leveling: if the camera lit that region differently, it stays that way. Steps over 160 levels and blown-out regions are not leveled, nor is texture misaligned by pose error ([Color](#color-exposure-white-balance-seams)).
- **Accuracy** measures agreement with the sensor, not with a tape measure ([Accuracy](#accuracy)).

## Verification

- `scripts/swift-linux.sh test`. FusionCore suites:
  - accuracy of synthetic scans (sphere, noisy cube, cube on a wide floor after simplification);
  - TSDF and blocks, marching cubes, cleanup;
  - keyframes (`KeyframesTests`): novelty, sharpness, tracking, interval; full budget replaces the most crowded frame; sharper duplicate replaces a blurry one; 4-minute room walk keeps frames of all walls;
  - atlas (`TextureAtlasTests`): no overlaps; coverage budget textures more than uniform-in-time; stats (`TextureStats`) reconcile; fallback pass textures a shallow-angle floor and clamps frame-clipped triangles to the frame; diffusion paints unseen triangles from textured neighbors without touching their UVs; without diffusion — neutral color; occluded frame is rejected;
  - atlas color (`TextureColourTests`, ground-truth colored box, 12 frames with random exposure and white balance): gains and leveling reduce overlap and seam error to < 20% and < 35% of initial values, and bring the atlas back to true color; frames brighter on one side — chart offsets and leveling catch what per-frame gain alone misses; single frame — atlas unchanged; frames with no shared triangles — gains of 1; extreme exposure is clamped, glare becomes an outlier; diffusion and cut-out object (`CutOutTexture`) pick up corrected colors; Cholesky and clamps ([numbers](#color-exposure-white-balance-seams));
  - thumbnail orientation from pose: all four orientations, top-down view;
  - raw data format: write, read, mid-write crash, replay; replaced keyframe loses its image but keeps its depth; format 2 with held and replaced frames together: texturing skips both, accuracy skips only the held one; model accuracy vs LiDAR (matching model < 3 mm, scaled +5% → > 6 mm); selection median without sorting;
  - ARKit classified mesh (`SpaceCleanupTests`): write and read, unknown version; room cleanup ([S-AI-3](../spikes/s-ai-3-space-cleanup.md));
  - mirrors (`MirrorFilterTests`, synthetic scene where a mirror reflects rays and depth records full path length):
    - room with a mirror on a wall: phantom removed, real walls intact;
    - doorway into another, asymmetric room: nothing removed;
    - angled mirror, partially visible;
    - room that was walked into: kept;
    - final geometry and raw data replay;
  - camera export;
  - policy;
  - pose jumps (`PoseJumpGateTests`): hold rule (0.5 s and 3 steps, there-and-back glitch, limited tracking, sparse frames, recording pause); wall with a pose glitch live and in replay, with and without hold ([numbers](#pose-jumps)); format 2 tags; format 1 capture;
  - finalization memory (`FinalExtractionTests`): budget and stride selection, ledger, prediction vs exact count, 95% pool at stride 2 within budget, misprediction, truncation, no budget — same as before ([numbers](#finalization-memory));
  - live mesh stride (`PreviewStrideTests`): hysteresis without oscillation, thresholds; strides 2 and 4 yield a closed sphere with no cracks, a slanted wall with a short rear band intact (area ±3%), a floor with no blocks above it (±1%), a fused ball with the same area (±3%), vertices within 1 mm, and `s²` times fewer triangles.
- `bash scripts/remote-xcode/remote-xcode.sh run test`. App suites:
  - `QuickLidarMetalTests` — Metal ↔ CPU parity: identical blocks, ≤ 0.1% of voxels differing in TSDF by more than 0.01, mean difference < 0.002; live mesh has the same triangle count as CPU MC (±2%), vertices on the scene within 1 cm; overflowing buffer (64 and 256 slots) emits only intact triangles from their own part, edges ≤ √3 voxels, captured + partly = capacity; strides 2 and 4: only intact triangles with edges ≤ √3 · s voxels, each once, parts do not overlap, floor area around cube within ±3% of stride 1, at least `s²/2` times fewer triangles, count matches `PreviewExtraction` (±2%); overflowing `QuickLidarPreview` switches to stride 2 and stays there; “Limit” clips both the mesh (including at stride 2) and the field;
  - `QuickLidarModelTests` — model on a fake camera: ready, record → finished scan with model, raw data, and thumbnail (plus ARKit mesh when provided by the camera; no mesh files without it); cancel; hand-off; detail; “Limit”; thermals; call; storage; memory (warning and threshold stop recording and save the scan); pose jump (“Hold still…” chip, tags in `frames.jsonl`); nothing fused; camera failure;
  - `QuickLidarThumbnailTests` — frame rotates upright in all four orientations; level camera keeps landscape thumbnail; no keyframes means no thumbnail;
  - `LidarReplayEngineTests` — raw data → USDZ with a 2048 texture readable by Model I/O; accuracy reported to runner (`.measured`); mirror filter receives camera poses; texture, color, and accuracy finalization fields; failure with no frames;
  - `QuickLidarScreenTests` — tier B, hand-off from Object Capture, rendering steps up to `accessibility5`, strings matching the design sheet, diagnostics `tri` line (with stride `·2`);
  - `CaptureScreenTests` — S12 “?” tips (all four, including “Mirrors and glass”) render and SF Symbols exist;
  - `ViewerExportTests` — “Raw data” ZIP with cameras;
  - `ProcessingRunnerTests` — `quickLidar` routes to `LidarReplayEngine`.
- **On device** — [spike S2](../spikes/s2-metal-tsdf.md) protocol: rates, finalization time, dimensional error, memory, tier B.

## Deviations from the design

S12 is built from sheet 11, and its pre-recording state from sheet 7 (S06): the same controls, positions, and copy (uk from the PDF, en alongside). Below is everything that differs and why.

| Screen (PDF sheet) | Deviation | Why |
|---|---|---|
| S12 recording (11) | No white wireframe lines on the live mesh: the surface is solid, in the “captured” / “partly” legend colors | the sheet shows a large regular grid, whereas marching cubes triangles are 1–2 cm and would turn into wireframe noise. A wireframe would also require a second render pass over the same mesh at every 10 Hz update. Legend and colors match the sheet |
| S12 recording (11) | “Missing” is a post-process hatch wherever LiDAR sees a surface with no mesh, rather than hatched mesh cells | unscanned surface is not in the mesh by definition; hatching can only happen in screen space. Works only with a `depth32Float` depth texture (see “Limitations”) |
| S12 recording (11) | The scene size chip “4.2 × 3.1 × 2.6 m” appears after the first fused block | there is no extent before that |
| S12 recording (11) | The issue chip (“Slow down”, “Go back to where you stopped”, “Hold still…”, “Scene limit reached”, “Aim at a surface”) sits centered below the second row of chips | the sheet has no issue state; the S12 spec requires prompts for fast motion and tracking loss. Placing it under the top chips avoids covering the mesh in the center |
| S12 recording (11) | “Normal · High” remains visible during recording, but the control is disabled (hint “Chosen before recording”) | voxel size is fixed at “Record”: a pool for another size is a different scene |
| S12 recording (11) | “Limit” toggles a 2 m cube around the frame center. No wireframe box is drawn; mesh outside the cube simply disappears | a box with drag handles is out of scope for MVP. With no surface at center, the chip prompts “Aim at a surface” |
| S12 recording (11) | No pause button, matching the sheet. Pauses happen only on interruptions; Magic Tap toggles record / stop | S09 has a pause button, S12 does not; kept as designed |
| S12 recording (11) | The distance chip turns orange (warning) when “1.8 m · good” changes to “… · move back” / “… · move closer” or “No depth here” | the sheet only illustrates the “good” state |
| S12 pre-recording (7 + 11) | The “ready” state combines S06 (switcher “Object · Quick LiDAR · Area”, mode card, shutter) with S12 controls (distance chip, “Normal · High”, “Limit”). The issue chip sits in the center of the top bar where the timer appears during recording. No live mesh before “Record” | there is no separate sheet for S12 before recording; the voxel pool is allocated at “Record” once detail and distance are known |
| S12 pre-recording (7) | Left and right of the shutter are empty: no last-scan thumbnail and no “Auto / Manual” | there is no thumbnail in S06 either ([capture](capture.md#deviations-from-the-design)); “Auto / Manual” only applies to Object Capture shots |
| S12 finalizing | After “Stop”, a progress ring and “Building the model…” appear over the camera, then straight into the Viewer | no sheet for finalization; spec states “Stop → finalization → straight into Viewer” |
| S12 (Debug / TestFlight) | Diagnostics line “fuse · mesh · blocks · kf · last finalize” above the buttons | internal tool for spike S2, absent in App Store builds |
| S20 “Raw data” (15) | For a Quick LiDAR scan, the card shows the sheet's copy “Frames + poses · COLMAP, Nerfstudio”. For Object Capture it stays “Frames · ZIP, no camera poses yet” | only Quick LiDAR records poses |
