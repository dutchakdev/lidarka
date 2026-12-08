# Spike S-AI-3 · Room AI cleanup: people, walls, holes, floaters

> 2026-12-06 · product plan: [02 · On-device AI](../02-product-plan.md#on-device-ai) · mode: [Quick LiDAR](../dev/quick-lidar.md) · "object" branch: [S-AI-2](s-ai-2-object-cleanup.md) · journal and replay: [diagnostics](../dev/diagnostics.md#ai-space-lab-replaying-a-run-on-linux).
> **Status:** the algorithm, recording of the ARKit classified mesh, the on-device lab, and Linux replay are ready. Verified on synthetic scenes (Linux and Mac). **Verdict: yes, as the "space" branch of experimental "AI cleanup" in 1.0. Enable ARKit labels once on-device testing confirms recording them does not slow capture down.** Without them, cleanup works nearly as well from geometry alone. What is missing: iPhone runs on 3–5 real rooms and measuring the cost of recording the mesh ([below](#verdict)).

## Question

A Quick LiDAR room scan has wavy walls (LiDAR noise and ±5 mm systematic bias), small holes where LiDAR got no return, "ghosts" of people who stood or walked through, and floating debris in mid-air. Can a single tap remove people and moving objects, straighten walls, floors, and ceilings, fill small holes in them, and drop floaters — while keeping real furniture, baseboards, frames, and doorways intact? Without downloading weights, on device, as the second branch of the same "AI cleanup" action as "Cut out object" (S-AI-2).

## Method

Idea: for people, iOS has built-in Vision segmentation (`VNGeneratePersonSegmentationRequest`), and for walls, floors, and ceilings it has built-in ARKit scene classification (`.meshWithClassification`: wall, floor, ceiling, table, seat, window, door). Both models are Apple's, run on device, and add no weights to the app. Geometry handles the rest.

```mermaid
flowchart LR
  subgraph capture ["Capture"]
    Q["Quick LiDAR"] --> R[("raw data<br/>frames · poses · LiDAR")]
    Q -.->|internal toggle| S[("lidar/scene-mesh.*<br/>ARKit classified mesh")]
  end
  M[("scan model")] --> T
  S --> T["labels → model triangles<br/>SceneLabelTransfer"]
  R --> V["Vision: people<br/>on every keyframe"]
  T --> P["planes: walls · floor · ceiling<br/>(without labels — from geometry)"]
  P --> F["flatten within 1 cm<br/>relief stays"]
  V --> X["votes: person · moving<br/>(LiDAR sees through it)"]
  P --> X
  F & X --> D["floaters → holes in planes"]
  D --> N["new version +ai-space<br/>original stays"]
```

`SpaceCleanup` (`FusionCore`, no Apple frameworks, tested on Linux) runs in seven steps:

1. **Labels.** If the scan recorded the ARKit classified mesh, each triangle of our model takes the class of the nearest ARKit triangle within 6 cm with a similar normal (cosine ≥ 0.5). Next come two rounds of majority smoothing across neighbors and up to 6 layers of filling for triangles left unlabeled (`SceneLabelTransfer`). ARKit's mesh is coarse, so we take only the class labels from it while keeping our own model geometry.
2. **Planes.** With labels: triangles classified as "wall", "floor", or "ceiling" are grouped via a distance histogram (`WallFinder` from the mirror filter), and each plane is refined by robust regression (IRLS, Tukey biweight, 5 iterations). Without labels (**fallback path**): the floor is the lowest horizontal plane ≥ 1 m², the ceiling is the highest downward-facing plane, and walls are vertical planes ≥ 0.5 m² that are at least 1 m tall (area-weighted 5th–95th height percentile). That height check prevents a sofa back from being treated as a wall. Planes within 5° and 2τ are merged.
3. **Relief.** Near each plane (band 2τ, angle ≤ 35°), triangles are split into regions. Two neighbors belong to the same region only if their distances to the plane differ by no more than τ/3. Noise and gentle waves do not break regions, whereas the step of a baseboard or frame does. A region is "on the plane" if its mean distance is ≤ τ/2; otherwise it is **relief** and stays untouched.
4. **Flattening.** Vertices of "on the plane" regions within τ are projected onto the plane, and their normals become the plane normal. Along the edge of two planes a vertex snaps to their intersection line; at the corner of three, to their intersection point. Between τ and 2τ, the displacement blends smoothly to zero (`2(|d| − τ)`), avoiding steps at the boundary.
5. **People and moving objects.** Each triangle is projected into every keyframe where it is visible (mesh z-buffer and LiDAR frame, as in S-AI-2). The person mask votes bilinearly. **Person** requires at least 2 frames, ≥ 1.5 votes, and ≥ 50% "person". If ARKit labels the triangle as "table", "seat", "window", or "door", the threshold rises to 80%. **Moving (transient)** means that in ≥ 2 frames and ≥ 35% of frames where the triangle is in view, LiDAR sees through it by more than 5 cm + 2%. This catches someone who walked away even without a person mask. Structure (any "on the plane" region, or a direct ARKit "wall/floor/ceiling" label with matching orientation) is protected from both. Removal grows outward from deleted triangles onto under-observed neighbors (up to 6 layers), never crossing into structure or furniture. "Person" pieces smaller than 0.02 m² where LiDAR never saw through them are restored: these are stray false masks.
6. **Floaters.** Connected pieces containing no structure triangles, up to 0.05 m², and not labeled furniture by ARKit.
7. **Holes.** Boundary loops of the remaining mesh (computed on welded vertices so UV seams do not count as holes). A loop is filled when at least half of its vertices lie on one plane and all are within 2τ of it, when it is an interior hole rather than an outer border (area sign in plane coordinates), when it is no larger than 0.25 m² and 0.8 m across, and when less than 20% of its rim is labeled window or door by ARKit. The patch uses ear clipping with no new vertices. Patch UVs come from its rim: if a single affine mapping explains the entire rim's UVs (one atlas chart), the patch samples texture from it; otherwise it uses the first vertex's color. Skipped loops record a reason: `degenerate`, `too_large`, `not_planar`, `outer_border`, `window_or_door`, `not_triangulated`.

The output is a new model version `…+ai-space`; the original stays unchanged. The report (`SpaceCleanup.Report`, `summaryLines`) logs every stage: label source, planes with RMS before and after, vertices snapped to edges and corners, people, transient geometry, grown removal, protected triangles, filled holes and skip reasons, floaters, per-step timings, and `outcome` (`cleaned` · `no_structure` · `unchanged`).

### Tolerance τ = 1 cm

τ is the maximum distance from a plane that cleanup treats as noise. Why 1 cm:

- **Noise.** On synthetic walls (LiDAR noise + slow systematic wave), RMS error to the true plane is 5–6 mm. 93–97% of vertices lie within 1 cm (`within τ` below): almost all noise, while the τ…2τ band gently pulls in the rest.
- **Real relief.** A baseboard protrudes 10–20 mm, a door frame 20–25 mm. With τ = 1 cm, a 15 mm baseboard survives (15.3 → 14.7 mm) because its mean offset exceeds τ/2 = 5 mm. With τ = 1.5 cm, the same baseboard gets flattened down to 4.4 mm (2 cm voxels) and 4.3 mm (1.5 cm voxels): RMS improves slightly (0.6 vs. 0.7 mm), but a real architectural edge disappears. A 25 mm frame survives under both.
- **Limit.** Relief smaller than ~5 mm (τ/2) is treated as noise and flattened. That is also the threshold where LiDAR itself cannot tell relief from noise.

### Fallback path: without ARKit labels

Without the ARKit classified mesh (how all scans are recorded while the toggle is off), there are no semantic labels and planes are detected from geometry alone (step 2). On the synthetic room, it finds the exact same 6 planes plus the hallway wall beyond the doorway, yielding the same overall quality (table below). The one difference appears with false person masks: without "table" or "seat" labels, the threshold for furniture does not rise to 80%. As a result, when Vision misfires on furniture in some frames, part of the table gets removed without labels ([below](#results)).

### Licenses and models

Getting wall and floor labels from RGB images requires a semantic segmentation model. Checked against primary sources (2026-12-06):

| Candidate | Code / weights license | Data | Verdict |
|---|---|---|---|
| **ARKit `.meshWithClassification`** (iOS 13.4+, LiDAR) | system framework | — | **Selected**: wall, floor, ceiling, table, seat, window, door; on device, zero weights |
| **Vision `VNGeneratePersonSegmentationRequest`** (iOS 15+) | system framework | — | **Selected**: people |
| ARKit `ARPlaneAnchor.Classification` (iOS 12+) | system | — | ok, but flat anchors only; the mesh is more complete |
| RoomPlan (iOS 16+; `RoomCaptureSession(arSession:)` from iOS 17) | system | — | ok: walls, doors, windows, 16 furniture types, floor from iOS 17. Uses its own capture session — a separate mode, not Quick LiDAR. Candidate for "Room" mode after 1.0 |
| NVIDIA SegFormer (ADE20K) | NVIDIA Source Code License: "research or evaluation" only | ADE20K | **Rejected**: non-commercial |
| Mask2Former | MIT code, CC BY-NC 4.0 weights | ADE20K | **Rejected**: non-commercial (CC-BY-NC) |
| Apple ml-cvnets MobileViT / `apple/deeplabv3-mobilevit-*` | since Feb 2025 AMLR: "use in any commercial product" excluded | ADE20K | **Rejected** |
| TF DeepLab MobileNetV2 ADE20K | Apache-2.0 code, weights have no separate license | ADE20K: "non-commercial research and educational purposes" | **Risk**: dataset terms; also weak (32.0 mIoU), 24.8 MB |
| OneFormer | MIT code, weights tagged MIT | ADE20K | **Risk**: dataset; 203 MB+ |
| Apple DeepLabV3 (model gallery) | Apache-2.0 | PASCAL VOC | **Rejected**: no wall, floor, ceiling, or door classes |
| ScanNet | — | "only for non-commercial research" | **Rejected** |
| ESANet-R34-NBt1D on Hypersim (TUI-NICR) | BSD-3 / Apache-2.0 code and weights | Hypersim CC BY-SA 3.0 | **Best fallback** if ARKit labels ever prove insufficient: RGB-D, NYU40 classes. Needs legal review: whether weights count as an "adaptation" under ShareAlike, and whether CC 3.0's anti-DRM clause conflicts with App Store FairPlay |

Conclusion: **ARKit labels + Vision person masks** provide everything needed with zero bundled weights and zero licensing risk on every LiDAR device. No external model is needed. If on-device tests show recording the ARKit mesh is too costly, the geometry fallback already works. An image model (ESANet/Hypersim) is only worth revisiting after a legal review of CC BY-SA.

### Recording ARKit's classified mesh and its cost

The "Record ARKit's classified mesh" toggle in **Internal › AI space lab** enables `sceneReconstruction = .meshWithClassification` in the Quick LiDAR session ([format and details](../dev/quick-lidar.md#arkit-classified-mesh-internal-s-ai-3)). During capture, the delegate only holds references to ARKit anchors without copying buffers. Copying and writing happen on "Stop", alongside the model. The synthetic room (19 anchors, 60.9k triangles) takes 2.8 MB in `scene-mesh.bin` + 9 KB for the index. A real room is roughly 1–5 MB (≈ 25–45 bytes per triangle).

What recording might cost on device, and how it shows up in the journal:

| Risk | Journal field |
|---|---|
| ARKit delivers frames less often (reconstruction on GPU/Neural Engine) | `ar_hz` in `ql_tick`, `ar_hz_avg`/`ar_hz_min` in `ql_summary` |
| Fusion queue falls behind and drops frames | `skipped`, `fuse_hz`, `fuse_hz_avg`/`fuse_hz_min` |
| Thermal load | `thermal`, `thermal_max` |
| Memory (anchors grow with the room) | `mem_mb`, `mem_min_mb`, `mesh_faces`, `mesh_faces_max` |
| Delay on "Stop" | `ql_scene_mesh`: `convert_s`, `write_s`, `size_mb`; `ql_finalize`: `total_s` |

This has not been measured on device yet: the Simulator has no ARKit depth. The test protocol is in [next steps](#next-steps).

### On-device lab

`App/Internal/SpaceCleanupLab.swift`, `DEBUG || LIDARKA_INTERNAL` only. Path: Library → wrench icon at the top right → **AI space lab**. At the top sits the toggle to record ARKit's classified mesh. Below it are toggles for "Person segmentation" and "ARKit's labels" (turn it off to compare the geometry fallback on the exact same scan). Each Quick LiDAR scan with raw data indicates whether it contains an ARKit mesh. Tapping runs the full pipeline on the phone on the scan's original model and displays selectable text: ARKit mesh info, frames with people, per-frame timings (decode, rotate, people), cleanup time, model vs. LiDAR agreement, and the line-by-line cleanup report.

If cleanup changed anything (`cleaned`), the result is saved as a new version `…+ai-space`. **Every run** is saved to `capture/ai-lab/<UTC timestamp>-space/` (`run.json`, person masks, mesh) and travels with "Report for the developer" when "Add raw scan data" is enabled. The journal records `ai_space_run`. Replay on Linux: `scripts/diag/ai-lab.sh <report> <run>` ([diagnostics](../dev/diagnostics.md#ai-space-lab-replaying-a-run-on-linux)).

Tools:

- Core `swift test` on Linux: `scripts/swift-linux.sh test --filter SpaceCleanupTests` (12 tests, lines `S-AI-3 …`).
- `lidarka-cleanup --space --synthetic [--no-labels] [--walk-away] [--no-masks] [--voxel 0.01] [--triangles 150000] [--tolerance 0.015] [--lab-run-out <dir>]` — synthetic room with per-part shares and ground-truth metrics (RMS to true planes, holes, baseboard). `lidarka-cleanup --space <capture> --mesh in.ply` runs on a real capture. `lidarka-cleanup --lab-run <capture>/ai-lab/<run>-space` replays a lab run.
- `Packages/LidarkaAI`: `PersonSegmenter`, `SpaceCleanupRunner`, test `SpaceCleanupVisionTests` (Vision on rendered frames of the room; `swift test` on Mac and scheme in Simulator).

## Results

The scene is `SyntheticRoom`: a 3.6 × 2.5 × 3.0 m room. Walls, floor, and ceiling carry LiDAR-like noise and a slow systematic wave. There is a 0.9 × 2.05 m doorway with jambs leading to a corridor, a window on one wall (ARKit sees it as "window"; there is no hole there), a baseboard protruding 15 mm, a 25 mm picture frame, a four-legged table, a box, a sofa, a mannequin person standing in the room, three holes (floor r = 22 cm, wall 14 cm, ceiling 17 cm), and floating debris in mid-air. Keyframes sweep rings around the room like a real scan. The scene produces LiDAR depth, ideal person masks, color frames for Vision, and a classified ARKit mesh (with noisy labels and vertex positions). Ground truth evaluates everything against the true scene geometry (`SpaceCleanupTruth`).

### Synthetic room (Linux, release, i5-12400F, 12 threads)

96 keyframes, fused at 2 cm voxels to 60k triangles (matching "Normal" on phone), 256×192 masks, τ = 1 cm. Percentages show the share of each part's area removed.

| Scenario | Person removed | Floaters | Furniture falsely removed | Structure falsely removed | RMS to true planes | Holes | 15 mm baseboard | Cleanup |
|---|---|---|---|---|---|---|---|---|
| ARKit labels, person standing, person masks | **99.0%** | 100% | 0.0% | 0.0% | **4.9 → 0.7 mm** | 3 / 3 | 15.3 → 14.7 mm | 0.40 s |
| without labels (fallback path) | 99.2% | 100% | 0.0% | 0.0% | 4.9 → 0.7 mm | 3 / 3 | 15.3 → 14.7 mm | 0.10 s |
| person left after first sweep, masks | 98.2% | 100% | 0.0% | 0.0% | 4.9 → 0.7 mm | 3 / 3 | 15.3 → 14.7 mm | 0.39 s |
| person left, **no masks** (LiDAR only) | 56.0% | 100% | 0.0% | 0.0% | 4.9 → 0.7 mm | 3 / 3 | 15.3 → 14.7 mm | 0.38 s |
| person standing, **no masks** | 0.0% | 100% | 0.0% | 0.0% | 4.9 → 0.7 mm | 3 / 3 | 15.3 → 14.7 mm | 0.42 s |
| 1 cm voxel, 150k triangles | 99.2% | 100% | 0.0% | 0.0% | 4.9 → 0.8 mm | 3 / 3 | 14.6 → 14.6 mm | 0.87 s |
| τ = 1.5 cm | 99.0% | 100% | 0.0% | 0.0% | 4.9 → 0.6 mm | 3 / 3 | 15.3 → **4.4 mm** | 0.40 s |
| τ = 1.5 cm, 1.5 cm voxel | 98.9% | 100% | 0.0% | 0.0% | 5.0 → 0.6 mm | 3 / 3 | 15.1 → **4.3 mm** | 0.39 s |

In every scenario, the window and doorway stayed open, and the frame went from 24.6 → 24.5 mm. Hole patches lie on the true plane with 1.6–2.0 mm RMS (2.9 mm at 1 cm voxels), with nothing spilling into the corridor. Beyond the three true holes, tiny fusion pinholes also close (51 patches, 0.66 m² total including the three holes). Left unfilled: up to 2 loops near the window and door (`window_or_door`), one over size (`too_large`), one outer mesh border (`outer_border`), and 36–47 non-planar loops (`not_planar`: furniture boundaries, corners).

On the detected planes (area-weighted RMS to the fitted plane): 5.4 → 0.9 mm with labels, 5.1 → 1.0 mm without labels. On walls, 93–97% of vertices sit within τ; on the ceiling and floor, 94–95%. 22k vertices were flattened (19 on edges and corners, ~1,000 in the smooth transition band), with a maximum shift of 13.4 mm.

**Runtime.** Cleanup on 60k triangles takes 0.4 s, of which 0.3 s is ARKit label transfer. Without labels it takes 0.1 s. At 150k triangles it takes 0.9 s. On phone, roughly 1–2 s (not measured). The remaining time goes to Vision across keyframes.

**Person without masks.** LiDAR sees through whatever moved. That is why a person who walked away partially disappears even without Vision (56%), whereas someone standing still the whole time stays without Vision. Person masks are the primary mechanism; LiDAR only assists.

### Linux tests (debug)

`SpaceCleanupTests` (12 tests): 48 keyframes, 2 cm fusion to 40k triangles.

| Test | What it verifies | Result |
|---|---|---|
| `labelsReachTheFusedMesh` | ARKit labels on fused model | 98.6% of area correctly labeled, structure 98.8% |
| `cleansTheRoomWithARKitLabels` | full pipeline with labels | person 99.0%, RMS 5.3 → 1.0 mm, holes 3 / 3, furniture & structure 0% |
| `fallsBackToGeometryWithoutLabels` | fallback path | 5 walls (including corridor), not sofa back; person 99.4%, RMS 5.3 → 0.9 mm |
| `removesAPersonWhoWalkedAway` | person walked away | LiDAR only 56.9%, with masks 98.5% |
| `aStillPersonNeedsThePersonMasks` | person standing, no masks | 0% (invents nothing) |
| `aFewFalsePersonMasksDoNotTakeFurniture` | false person mask on sofa and table in every fifth frame | with labels: sofa 0.0%, table 0.0%; **without labels: sofa 1.3%, table 11.5%**; person 99.0 / 99.4% |
| `flattensFillsAndDropsOnATexturedMesh` | textured box room (UV seams) | 6 planes, RMS 2.8 → 0.0 mm, 1 hole filled with UVs and normals, 1 floater dropped |
| `nothingFlatIsNotASpace` | object scan | `no_structure`, nothing changed |
| `earClippingCoversAConcavePolygon`, `theSceneMeshRoundTrips`, `optionsReadLeniently`, `theLabRunRoundTripsAndReplays` | ear clipping; ARKit mesh format (and unknown version); options; lab run round-trip and replay | pass |

**False masks without labels** are a known limitation of the fallback path. The table is viewed from all sides, so a false mask in every fifth frame reaches 50% "person" on parts of the tabletop that are rarely seen. With ARKit's "table" label, the threshold jumps to 80% and the table stays intact. Without labels, the threshold remains 50% plus the small-piece filter (< 0.02 m²).

### Vision (Mac and Simulator)

Test `SpaceCleanupVisionTests` (`swift test` on package `LidarkaAI` on the build Mac, debug; Mac shared with other builds). Renders 48 color frames at 640×480 of the synthetic room; Vision receives them rotated upright as in S-AI-2. Ground truth is the ideal rendered person mask on the 256×192 grid.

| Metric | Result |
|---|---|
| person in frame (16 frames) | Vision found them in 9; mean IoU 23.7%, min 0% |
| frames without person (32) | 72,002 false pixels total (~4.6% of frame on average) |
| time per frame | rotate 0 ms, people 17 ms |
| cleanup with Vision masks, ARKit labels | person −47.9%, furniture −0.0%, structure −0.0%, floaters −100%; RMS 5.3 → 0.9 mm; holes 3 / 3 |
| same without labels | person −48.2%, furniture −0.0%, structure −0.0%, floaters −100%; RMS 5.3 → 0.9 mm; holes 3 / 3 |

- **A mannequin does not look human to Vision.** The synthetic "person" is made of flat-shaded capsules and spheres. Vision recognizes it in only half the frames and with low IoU, removing half of it. On real photos of people, Vision is trained for the job and expected to perform far better — though only a physical phone can confirm that (C and D in [next steps](#next-steps)). Synthetics test something else here: that Vision's false masks do not touch furniture or walls.
- **False pixels cause no damage.** 72k false pixels across frames with no person removed neither furniture nor structure: an isolated bad frame cannot win the vote.
- **Runtime.** 17 ms per frame on Mac. Across 96 frames that is ~2 s plus JPEG decoding, roughly 3–6 s on phone.
- **Simulator.** As in S-AI-2, `VNGeneratePersonSegmentationRequest` fails in the Simulator, so the scheme test stops at the Vision error. Measurements come from Mac.

### App (`swift test` and Mac scheme)

`test` task on the build Mac: `test: 830/830 scheme tests passed`. Packages on macOS: `LidarkaCore` — 204 + 185 + 12 + 133 + 17 tests, `LidarkaAI` — 3 (including `SpaceCleanupVisionTests`), all passed. In the scheme, `QuickLidarModelTests` verifies that on "Stop" the ARKit mesh from a fake camera is written to `lidar/scene-mesh.*` and reads back identically, and that without it (as for regular users) no files are written.

One scenario gave a different number on Mac than on Linux: false person masks without labels removed 0.0% of the table on Mac (vs. 11.5% on Linux). The synthetic scene fuses into slightly different meshes on macOS and Linux (40,285 vs. 40,279 triangles), placing that case right on the 50% boundary. The test allows up to 15% and explains why.

## Verdict

**Yes: the "space" branch can ship in 1.0 as part of experimental "AI cleanup" for supporters.** The flow: room scan → "AI cleanup" → people gone, straight walls, small holes and floaters cleaned up → new model version. ARKit labels stay behind the internal toggle until device measurements prove recording them is cheap. Why:

- **Quality on synthetics.** With ideal masks, 98–99% of the person and 100% of floaters are removed, while 0% of furniture and structure are touched; Vision's false masks do not harm furniture or walls. Walls are straight (RMS to true planes 4.9 → 0.7 mm), baseboard and frame survive, window and doorway remain open, and all three holes are closed.
- **Does not depend on ARKit labels.** The geometry fallback yields the same numbers. Existing scans without an ARKit mesh still get cleaned, and recording the classified mesh can be enabled for everyone only once on-device data shows it is cheap.
- **Zero app-size overhead.** Vision and ARKit are built in: no weights, no licensing questions, nothing leaves the device.
- **Speed.** Cleanup takes fractions of a second. Vision takes 17 ms/frame on Mac, roughly 3–6 s for 48–96 frames on phone (person segmentation only, no foreground instances).
- **No risk to user data.** New model version; original stays untouched.

What we still do not know (hence "experimental"):

- **Cost of recording the ARKit classified mesh** on device: capture and fusion frame rates, thermals, memory, and delay on "Stop".
- **Real people with on-device Vision.** Vision only detects the synthetic mannequin in half the frames (48% removed), so real-person quality can only be evaluated on a phone.
- **Real rooms.** LiDAR noise on dark and glossy surfaces, real ARKit classifications (whether a wardrobe gets confused with a wall), and mirrors interacting with the mirror filter.
- **False masks without labels** can bite into a table (11.5% on Linux synthetics, 0% on Mac). If that happens on real scans, it is solved either by recording ARKit labels or by raising the threshold for large horizontal surfaces.

What is still needed for 1.0:

1. On-device lab runs on iPhone across 3–5 rooms (with and without a person, with and without the ARKit mesh toggle) — [next steps](#next-steps).
2. Automatic routing between the "object" and "space" branches under a single "AI cleanup" action. Handled by the parallel task (S-AI-2): `outcome` `no_structure` here and `no_single_subject` there are natural signals.
3. S17 integration matching "Cut out object": edit-as-version, progress and cancellation, `uk`/`en` strings, and an AI-created version indicator in "Details".

## Failure modes

| Case | What happens | Mitigation |
|---|---|---|
| Person stands still for the entire scan and Vision misses them (back turned, dark room, partial view) | stays: LiDAR cannot see through them | person mask; rescan |
| Person walks through | mask + LiDAR see-through (98%); without mask — partial (56%) | — |
| False person mask on furniture | with ARKit labels — nothing; without labels — up to ~12% of a tabletop | ARKit labels; higher threshold for large furniture |
| Wardrobe or shelving along a wall (fallback path) | a tall flat front may be treated as a "wall": flattened within 1 cm, small holes filled | ARKit labels tell them apart; little harm since the front is flat anyway |
| Relief smaller than ~5 mm (wallpaper, thin molding) | flattened as noise | lowering τ hurts flattening; leave as is |
| Hole larger than 0.25 m² or 0.8 m | not filled (`too_large`) | scan the missing area; limit is intentional: a large hole is genuinely unscanned space |
| Hole spanning two planes or bordering furniture | not filled (`not_planar`) | — |
| Window, doorway | stay open (in synthetics, both with and without labels): loops bordering an ARKit window/door are skipped (`window_or_door`), and without labels a window exceeds the size limit | — |
| Mirror | the "room behind the mirror" is stripped by the mirror filter during finalization; the hole where the mirror was may exceed the fill limit | — |
| Object scan, not a room | `no_structure`, nothing changed | "object" branch (S-AI-2) |
| Model does not align with frames (scaled, imported) | `misaligned`, nothing changed | use the original model |
| Scan without raw data | action unavailable | — |

## Next steps

1. **On-device lab on iPhone** (internal build, TestFlight), one room, Quick LiDAR "Normal", ~60 s, repeating the same walk path:
   1. **A — without mesh (baseline):** "Record ARKit's classified mesh" off; room scan with no people.
   2. **B — with mesh:** toggle on; same path. Compare A vs. B via `ql_summary`: `fuse_hz_avg`/`min`, `ar_hz_avg`/`min`, `skipped`, `preview_hz_avg`, `thermal_max`, `mem_min_mb`; plus `ql_scene_mesh` (`size_mb`, `convert_s`, `write_s`) and `ql_finalize` `total_s`. Acceptable if frame rates drop by ≤ 10%, thermal state is no worse, and "Stop" is ≤ 1 s slower.
   3. **C — person standing** in the room for the whole scan (with mesh).
   4. **D — person walking** through the frame and leaving (with mesh).
   5. For B, C, D: **AI space lab** → tap the scan → wait for the report → open the `+ai-space` version in the viewer. Run C a second time with "ARKit's labels" turned off (fallback path).
   6. Send "Report for the developer" with "Add raw scan data" for C and D (the lab runs and ARKit mesh travel inside raw data; the journals for A and B are in every report). Record numbers and observations here without including images or dimensions from personal scans.
2. **If recording cost is low** — enable the ARKit classified mesh for all Quick LiDAR scans (in 1.0 or 1.1) and remove the toggle.
3. **Integration** alongside "Cut out object": single "AI cleanup" action, automatic branch routing, edit-as-version, progress and cancellation, localized strings.
4. **After 1.0:** rebake the texture atlas over filled holes (currently patches inherit rim UVs/color), fill larger holes from raw data, and use RoomPlan as a structure source for "Room" mode.
