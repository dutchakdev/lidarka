# Spike S-AI-2 · AI cleanup: "Cut out object"

> 2026-12-06 · product plan: [02 · On-device AI](../02-product-plan.md#on-device-ai) · mode: [Quick LiDAR](../dev/quick-lidar.md) · edits and versions: [viewer-export](../dev/viewer-export.md#editing-a-new-version-not-an-overwrite).
> **Status:** the algorithm and Vision integration are ready and verified on synthetic scenes (Linux and Mac). The on-device lab is included in internal builds. **Verdict: yes, as an experimental 1.0 AI feature for supporters.** Condition: verification in the lab on several real scans on iPhone (time ≤ 10 s, clean result). Vision does not run in the Simulator. The first run on iPhone was on a room scan and kept nothing — and for a room, that is the right answer ([below](#first-run-on-iphone-a-room)). Cleanup now explains where the target came from and why a frame did not vote, and the lab saves every run for replay on Linux.
> **S-AI-2b** ([below](#s-ai-2b--small-and-large-objects-ai-cleanup-routing)): on synthetic scenes, cutting out works from a 6 cm ring box (from 25 cm) to a sofa against a wall (from 1.7 m). A single "AI cleanup" action decides on its own whether a scan is an object or a space using four rules; the lab shows the decision and lets you choose manually. The working name "Object only" became "Cut out object".

## Question

Can a single tap keep only the object from a Quick LiDAR scan: removing the table, the room, hands, and floating pieces? Without downloading weights, on device, in under 10 s (the S-AI target in the [product plan](../02-product-plan.md)). Does it qualify as the 1.0 AI feature for supporters? The first candidate for it, depth refinement [S-AI-1](s-ai-1-depth-refinement.md), showed no improvement in phase A.

## Method

Idea: Vision can already segment the main subject in a photo (`VNGenerateForegroundInstanceMaskRequest`) and people (`VNGeneratePersonSegmentationRequest`). Both are built into iOS, so no weights are downloaded and nothing leaves the device. A Quick LiDAR scan saves 48–78 keyframes with poses and a LiDAR depth frame. Therefore, every triangle in the model can be projected into every keyframe where it is visible, letting the mask "vote".

```mermaid
flowchart LR
  K[("raw scan data<br/>keyframes · poses · LiDAR")] --> D["JPEG → ≤ 1024 px<br/>rotate upright"]
  D --> V["Vision: objects + people<br/>mask back to sensor orientation, 256×192"]
  M[("scan model<br/>in capture axes")] --> A{"model agrees with<br/>LiDAR? (≤ 3 cm)"}
  A -->|yes| C
  V --> C["ObjectCleanup<br/>visibility · votes · neighbors<br/>support plane · pieces · holes"]
  C --> N["new model version<br/>+ai-object; original stays"]
```

`ObjectCleanup` (`FusionCore`, no Apple frameworks, tested on Linux) works as follows:

1. **Visibility.** Each keyframe renders the mesh into a z-buffer on the mask grid (`MeshRasterizer`). A triangle is "visible" when its center faces the camera, lies inside the frame (away from the edges), and is no deeper than the nearest z-buffer depth within a ±2 px window and the LiDAR frame (+6 mm and 1% of distance). LiDAR hides what is missing from the model but present in the photo: a hand that was already removed, or a cropped-out part.
2. **Target.** In each keyframe, this is the mask instance at the focus point or closest to it (within a radius of ~15% of the frame diagonal). The focus is the center of the "Limit" box. Without a Limit box, it is the point where the keyframes' optical axes converge (least squares). If the axes do not converge in front of the cameras, the focus is the median surface point under the frame centers. A tap on the model (`.point`) selects the instance that most triangles near the tapped point fall into. Person pixels do not belong to the object unless the target itself is a person. An automatic focus is accepted only when it hits an instance in at least **half of all keyframes**. Otherwise the target falls back to the **consensus subject**, and if none exists, the outcome is **"no single subject"** ([below](#target-where-it-comes-from-and-no-single-subject)).
3. **Votes.** Each visible triangle votes bilinearly, so mask edges give half a vote. A triangle is dropped when "object" receives less than 50% of its votes. It is kept when "object" receives at least 50% and at least 1.5 "object" votes. The remaining triangles (seen too little) adopt the side of the majority of their neighbors layer by layer. Adjacency is computed over edges after welding duplicate vertices along UV seams, so a textured model remains connected as a single surface.
4. **Support plane.** The lowest horizontal region among what was kept (world +Y up; height histogram with 2 mm bins). Pieces of this plane that touch the mesh border or touch a dropped flat region at the same height that is at least as large as themselves (S-AI-2b) are removed. A patch enclosed by the object (the inside bottom of a bowl) and the flat top of a small object stay. This removes the ring of table around a base where the mask spilled over.
5. **Pieces and holes.** The piece containing the target stays, along with pieces at least 10% of its size, and (S-AI-2b) smaller pieces within 2% of the target's size (1–3 cm): armrests, feet. Any piece farther from the target than half the target's size (at least 5 cm) is dropped regardless of size: it is a separate object. Pieces are pruned both before and after support-plane removal. Dropped patches enclosed by the object and no larger than 3% of the kept area are restored.

### Target: where it comes from, and "no single subject"

```mermaid
flowchart TD
  S{"Limit box?"} -->|yes| B["focus = box center<br/>limit_box"]
  S -->|no| R{"frame axes converge<br/>in front of cameras?"}
  R -->|yes| CR["camera_rays"]
  R -->|no| CH["median surface under frame centers<br/>centre_hit"]
  B & CR & CH --> G{"focus in an instance<br/>in ≥ 50% of all frames?"}
  G -->|yes| V["votes for focus"]
  G -->|no| C{"consensus subject:<br/>piece in an instance<br/>in ≥ 50% of all frames?"}
  C -->|yes| VC["votes for it, like a tap<br/>consensus"]
  C -->|no| N["nothing is kept<br/>no_single_subject"]
```

The **cleanup report** (`ObjectCleanup.Report`, `summaryLines`) states where the focus and target came from (`limit_box` · `camera_rays` · `centre_hit` · `given_focus` · `consensus` · `point` · `none`), their coordinates, and how many frames were skipped for each reason. Skips are counted separately for the focus pass and for the final votes:

| Reason | Sheet letter | Meaning |
|---|---|---|
| `no_instance` | N | Vision found nothing in the frame |
| `no_focus` | B | no focus, or focus is behind the camera |
| `focus_outside_image` | X | focus projects outside the frame |
| `no_instance_near_focus` | F | no instance within the search radius around the focus |
| `seed_not_seen` | U | target seeds (tap or consensus subject) are not visible in the frame |
| `seed_not_labelled` | L | a seed is visible, but it is not inside any instance |

**Consensus subject** handles single-object scans where the focus missed: optical axes do not converge (passing alongside the object), or the focus lands on the table or wall.

1. **Seeds.** Triangles visible in at least 2 frames that lie inside a non-person instance in ≥ 70% of those frames (`seedShare`).
2. **Candidates.** Connected pieces of seeds, taking up to the 16 largest by area.
3. **Found in a frame.** At least 10% of the candidate's area is visible (`subjectVisibleShare`), and ≥ 50% of the visible area lies inside an instance (`subjectInsideShare`).
4. **Qualifies.** The candidate is found in ≥ 50% of **all** keyframes (`minSubjectShare`). Among qualifying candidates, the one closest to the focus is chosen — or the largest if there is no focus. Its area-weighted centroid becomes the target, and every frame then votes as if for a tap.

**"No single subject"** (`outcome` `no_single_subject`) is a distinct outcome, not an error. Nothing is kept and the model is left unchanged. The lab reports: `"no single subject: this tool is for scans of one object; use Limit or (later) tap a target"`.

**Why these thresholds.**

- **50% of all frames.** When scanning an object, you walk around it so it stays in frame almost continuously: 36 of 36 frames in synthetics, and 24 of 24 in a pass alongside the vase. When scanning a room, you sweep the camera around, so each item only enters the frame during its segment of the sweep. In the synthetic room (48 frames; vase, book, and cabinet), the focus hit an instance in 11 of 48 frames (23%). The best consensus candidate also reached only 23%. The 50% threshold separates the two cases cleanly with margin to spare.
  - The denominator is **all** frames, not just frames where Vision found something. In the room scan, Vision found an instance in only 16 of 48 frames. A threshold relative to those frames (e.g., 25% of 16 = 4 frames) would let a piece of furniture slip through as "an object".
  - The same threshold applies to the focus check; otherwise a focus that accidentally lands on a cabinet would bypass the gate.
- **70% for seeds.** A triangle must be inside a mask almost every time it is seen. That way spilled mask edges and occasional bad masks do not produce seeds (6 wrong frames out of 36 do not change the result).
- **10% visible.** A frame that catches only a tiny sliver of a candidate tells you nothing about it.
- **50% of visible area inside an instance.** Most of the visible portion must be covered by the mask.

All thresholds live in `ObjectCleanup.Options` (saved inside every lab run). `lidarka-cleanup --lab-run` lets you override them during replay: `--min-subject-share`, `--seed-share`, `--focus-search-radius`.

The test scene is `SyntheticTabletop`: a vase (`DemoModel.vase`) on a cabinet in a room, a book beside it, and optionally a bottle in front of the vase, a hand on the vase, and a sheet that is not present in the mesh. The scene renders LiDAR depth, ideal masks with arbitrary labels, and color frames for Vision (glaze, wood grain, contact shadow, Lambertian shading). Keyframes form rings around the vase as during real scanning; "portrait phone" produces sideways-rotated frames just like real captures.

Tools:
- Core `swift test` on Linux: `scripts/swift-linux.sh test --filter "ObjectCleanup|AIProcessingKind"` (37 tests: `ObjectCleanupTests` 15, `ObjectCleanupSubjectTests` 10, `ObjectCleanupSizeTests` 6, and `AIProcessingKindTests` 6 from S-AI-2b; output lines `S-AI-2 …` and `S-AI-2b …`).
- `lidarka-cleanup --synthetic [--subject vase] [--scan object] [--detail normal] [--spill 0] [--keyframes 78] [--triangles 150000]` — runtime, area share per scene part, where any lost part of the subject went, and routing ([all options](../dev/diagnostics.md#ai-cleanup-lab-replaying-a-run-on-linux); `--room` runs a room sweep). `lidarka-cleanup <capture> --mesh in.ply [--masks …]` runs on a real capture with masks from files. `lidarka-cleanup --lab-run <capture>/ai-lab/<run>` replays a lab run (wrapped by `scripts/diag/ai-lab.sh`, [diagnostics](../dev/diagnostics.md#ai-cleanup-lab-replaying-a-run-on-linux)).
- `Packages/LidarkaAI` (Apple-only): `ObjectSegmenter`, `ObjectCleanupRunner`, tests `ObjectCleanupVisionTests` and `ObjectCleanupSizeVisionTests` (S-AI-2b: every size and route). The `test` task runs them on Mac (`swift test`, lines `S-AI-2 Vision (Mac)` and `S-AI-2b Vision (Mac)`) and in the Simulator (scheme).
- **AI cleanup lab** ([below](#on-device-lab)).

### On-device lab

`App/Internal/ObjectCleanupLab.swift`, `DEBUG || LIDARKA_INTERNAL` only. Path: Library → wrench icon at the top right → **AI cleanup lab** → tap a Quick LiDAR scan that has raw data. The lab runs the full pipeline on the phone using the scan's original model (without `+`); if a "Limit" box was used, its center becomes the focus. It displays selectable, copyable text showing:

- the model, model vs. LiDAR agreement, Vision mask (dimensions, or "none" if Vision found nothing in any frame), how many frames Vision found something in, and per-step timing;
- the cleanup report: where the focus came from, how many frames it hit (and how many are required), skips by reason, consensus subject, target, votes, what remained, and a single-line `outcome`;
- the "AI cleanup" route (S-AI-2b, [below](#routing-object-or-space)): `route: object|space`, one line per rule, and supporting metrics. A **Route** picker (Automatic / Object / Space) lets you override the route manually; on the "space" route, no model is saved.

If anything remains, a copy is saved as a new version `…+ai-object`. **Every run** (even when nothing remains) is saved to `capture/ai-lab/<UTC timestamp>/`: `run.json`, masks, mesh. It is included in "Report for the developer" when "Add raw scan data" is enabled, and an `ai_lab_run` event is written to the journal. Replay on Linux: `scripts/diag/ai-lab.sh <report>` ([diagnostics](../dev/diagnostics.md#ai-cleanup-lab-replaying-a-run-on-linux)) — reproduces the exact report, `kept.ply`/`dropped.ply`, and a contact sheet of masks overlaid with the focus point.

## Results

### Algorithm with ideal masks (Linux)

| Scene | Vase kept | Everything else kept |
|---|---|---|
| scene mesh (81k triangles), 36 frames | 100% | 0% (book 0%) |
| same, portrait phone (sideways frames) | same | same |
| 6 of 36 frames with wrong mask (target is book or empty) | 100% | 0% |
| bottle in front of the vase | 100% | bottle 0% |
| hand on the vase, with / without person mask | 100% | hand 0% / 100% |
| target itself is a "person" (vase in person mask, like a bust) | > 98%, person pixels not subtracted | — |
| tap on the book | book 100% | vase 0% |
| fused model 1 cm (429k → 60k, as on phone) | 98.0% | 0.0% |
| masks spilled 4 px onto the table (fused, cropped) | 100% → 99.9% | table 0.8% → 0.1% with support plane (found at 0.750 m, table is 0.75) |
| focus on wall behind vase (outside frame or behind camera in all 36 frames) → consensus subject in 100% of frames | > 98% | < 0.2% |
| pass alongside cabinet (24 frames, parallel axes, focus on table missed every frame) → consensus subject | 65.8%: 99.6% of what was visible (far side was never scanned) | 0.0% |
| room sweep (48 frames; vase, book, and cabinet are separate instances) | nothing: "no single subject" (focus hit in 11 of 48 frames, best candidate 23%, need 24 frames) | 0% |

Sheet missing from the mesh in front of the vase (single frame): without LiDAR, 6,900 vase triangles vote, and only 4,833 vote "object". With LiDAR, 4,875 triangles vote, and 4,823 of them vote "object": triangles occluded by the sheet simply do not vote.

### Cleanup runtime (release, Linux, i5-12400F, 12 threads)

Synthetic scene fused at 8 mm voxels to ~150k triangles (≈ "High" budget), 256×192 masks:

| Frames | Voting | Total | Vase kept | Book / table / room |
|---|---|---|---|---|
| 48 | 0.07 s | 0.09 s | 98.2% | 0 / 0 / 0% |
| 78 | 0.12 s | 0.13 s | 98.1% | 0 / 0 / 0% |

Cleanup itself takes fractions of a second even on a phone's 6 cores. Almost all wall-clock time goes to Vision.

### Vision (Mac and Simulator)

Test `ObjectCleanupVisionTests` (`swift test` on package `LidarkaAI` on the build Mac, debug; two runs gave identical quality, times shown as ranges because the Mac is shared with other builds). Renders 24 color frames at 640×480 of the scene with the vase and book, phone held vertically so frames lie sideways just like real ones. Vision receives them in three ways. Ground truth is the ideal rendered mask on the 256×192 grid.

| How the frame goes into Vision | Vase IoU, mean / min | Foreground IoU | Instances per frame (frames) | Time per frame |
|---|---|---|---|---|
| rotated upright (default) | 89.6% / 33.6% | 79.0% | 1 (12), 2 (12) | rotate 1 ms · objects 26–28 ms · people 13–49 ms |
| as recorded + EXIF orientation passed to Vision | 89.6% / 33.6% | 79.0% | 1 (12), 2 (12) | objects 17–19 ms |
| as recorded (sideways), no orientation | 83.6% / 0% | 81.1% | 0 (2), 1 (7), 2 (15) | objects 15–16 ms |

- **Orientation matters.** On a sideways frame, Vision sees the vase less accurately, and in 2 of 24 frames finds nothing at all. Rotating upright and passing EXIF orientation give identical results; rotating costs 1 ms. `ObjectMask(upright:orientation:)` rotates the mask back to sensor orientation; test `turningUprightMatchesTheCore` verifies that CoreGraphics rotation matches the core rotation.
- **Vision mask size** is 512×512 regardless of frame aspect ratio and covers the entire frame. Before voting, it is downsampled to 256×192.
- **Minimum 33.6%.** In half of the frames Vision returns a single instance. The flat book is either missed or merged with the vase. Multi-view voting cancels this out for automatic mode, though tapping the book does not (below).

Cleanup using Vision masks (same 24 frames, 1 cm fused model, ~60k triangles, + LiDAR):

| Target | Vase | Book | Table | Room |
|---|---|---|---|---|
| automatic | **95.0%** | 0.0% | 0.0% | 0.0% |
| tap on book | 24.9% | 86.6% | 0.0% | 0.0% |

Compared to ideal masks (98%), ~3% of the vase is lost: Vision's mask edge is softer and slightly erodes the thin rim. Tapping the book pulls along a quarter of the vase because both share one instance in some frames.

**Simulator.** Vision models do not work here. `VNGenerateForegroundInstanceMaskRequest` in the "LK iPhone 18 Pro Max" Simulator (Xcode 27.2) fails with `com.apple.Vision Code=9 "Could not create inference context"`. `VNGeneratePersonSegmentationRequest` fails with `com.apple.VisionCore Code=1 "E5RT is not supported"`. Explicitly choosing a compute device does not help: the foreground request only offers "Apple iOS simulator GPU" and fails identically, while the person request on GPU or CPU returns an error with no description. Therefore the scheme test in Simulator stops at the Vision error, and measurements come from Mac. Simulator timing is unrepresentative anyway. On-device verification happens exclusively via **Internal › AI cleanup lab** in a TestFlight build.

**Estimated phone runtime** (not measured): per frame, the Mac spends ~30 ms on objects and 13–50 ms on people, plus decoding 1920×1440 → 1024 JPEG. Across 48–78 frames that is roughly 4–8 s for Vision and < 1 s for cleanup, within the ≤ 10 s target. The lab will give exact numbers. Person segmentation accounts for a quarter to half of the time and can be toggled off.

### First run on iPhone: a room

On-device lab on iPhone, Quick LiDAR scan, 78 keyframes. Vision found nothing in 47 frames; model vs. LiDAR agreement was 6.1 mm (this scan's own model). 0 of 78 frames voted and nothing remained. At the time, the report did not explain why. The owner clarified that this was a **room scan**, not an object on a table, so keeping nothing was the right answer. Such a run now ends with "no single subject": in a room, no single item stays in view for half the frames. The synthetic room row in the table above shows what this looks like.

What was checked while hunting for a real bug behind "78 skipped":

- **Orientation and projection had no bug.** Keyframes are written in sensor orientation without EXIF, and intrinsics match that exact frame. Rotating upright for Vision and rotating back (`ObjectMask(upright:orientation:)`) are exact inverses, so a wrong orientation could degrade Vision masks but never misalign them. Vision's square mask covers the entire frame, and `CameraIntrinsics.scaled` scales axes independently. Test `aSquareVisionMaskOfAnUprightPictureLandsOnTheKeyframe`: a 512×512 square grid from a portrait frame lands on the vase with 98.3% IoU, whereas rotating the wrong way gives 0.3%.
- **Report bug found and fixed.** The line "Vision mask 256×341" was reading the size from an empty placeholder on the first frame (where Vision found nothing) instead of a real Vision mask. It now reports the size of the first real mask, or "none" if Vision found nothing in any frame.

## S-AI-2b · Small and large objects, AI cleanup routing

> 2026-12-06. Two questions. Does "Cut out object" work for small objects (3–10 cm, scanned from 20–40 cm) and large ones (0.8–2 m, scanned from 1–2 m), not just a vase? And how can a single **"AI cleanup"** action decide on its own what to do with a scan: cut out an object (this spike) or clean up a space (a room, spike S-AI-3)?

The working name "Object only" is now **"Cut out object"**: the lab, code, and docs have been updated to match. This action is not in the user-facing app UI yet. Only the supporter roadmap card (`App/Support/Roadmap.json`) still says "Object only": that is user-facing copy, changed by the owner.

### Scenes

`SyntheticTabletop(.init(subject:))` — the same room (4×4 m floor, back and side walls, cabinet, book). Only the scanned subject changes. Keyframes come from `objectScan`, matching how a person scans an object of that size.

| Subject | Size | Placement | How captured | Quick LiDAR fusion voxel |
|---|---|---|---|---|
| ring box (`ring_box`) | 6×4×5 cm | on cabinet | 3 rings, radius 24 cm, 6–22 cm above object (0.24–0.33 m) | 1 cm ("Normal"), 5 mm ("High") |
| wallet (`wallet`), lying flat | 11×2×9 cm | on cabinet | same | same |
| cup (`cup`), 4 mm wall | ⌀ 8 × 9.5 cm | on cabinet | same | same |
| figurine (`figurine`): 8 mm base, head ⌀ 3.2 cm | ⌀ 5 × 10 cm | on cabinet | same | same |
| vase (`vase`) | 0.31 m | on cabinet | 3 rings, radius 0.55 m | 1 cm |
| chair (`chair`) | 0.92 m tall | on floor | 3 rings, radius 1.3 m | 1.5 cm |
| sofa (`sofa`) against wall, cabinet with book beside it | 2.0 × 0.9 × 0.85 m | on floor | 2 arcs in front of it, 1.7 m, wall behind | 1.5 cm |

The fused model is cropped with a bounding box like "Limit" (`scanBounds`): the cabinet top for small items, or the object with nearby floor and wall for large ones. Ideal masks come from the renderer. "Soft edges" dilate the mask by 2 px (small) or 3 px (large) into surrounding pixels to mimic Vision's soft mask boundary.

### What changed in cleanup

1. **Support plane no longer removes the flat top of a small object.** Previously, the top of the figurine's base (8 mm) could become the lowest flat patch after the table and get discarded as "support". Now a support patch is removed only if it touches the mesh border or touches a dropped flat region (horizontal, at the same height) at least as large as itself. The table satisfies this; the top of the figurine base does not. Figurine at 1 cm: **76.5% → 88.0%**.
2. **Pieces near the target stay.** Pieces smaller than 10% of the target used to be dropped. Now they stay if they are within `pieceReach`: 2% of the target size, clamped to 1–3 cm. A sofa's armrests and feet are separate boxes, so on the scene's own mesh the sofa now stays at **100% instead of 80.9%**. The report logs "M near it kept" and the object size.
3. **Order: pieces → support plane → pieces.** Stray floor fragments under the cabinet left before support-plane detection threw off the height histogram so the support plane was missed. Vase with 8 px spilled masks: table kept **1.4% → 0.1%**.
4. **A distant piece is a different object, no matter how large.** Previously, every piece at least 10% of the target's size stayed. Now any piece whose bounding box is farther from the target's bounding box than half the target's size (at least 5 cm, `pieceFar`) is dropped. Why: Vision on Mac merged the book with the figurine into a single instance in most frames, leaving **78.9%** of the book (and 13% with the cup). Once voting removes the table between them, the book becomes a separate piece 11 cm away from a 10 cm figurine, so it is now dropped: 0% even in a test where masks merge them in every frame. The book 4 cm from the vase (31 cm) is unaffected: this rule targets objects standing apart. Report: "F far from it".

The new options (`pieceReach`, `pieceReachMin`, `pieceReachMax`, `pieceFar`, `pieceFarMin`) are written into `run.json`. Older runs load with default values.

### Results by size: ideal masks (Linux)

Test `ObjectCleanupSizeTests`. "Above bottom voxel" is the share of the object higher than one fusion voxel step above the support surface.

**Small** (36 frames, fused model without simplification):

| Subject | Step | Triangles | Sharp masks | Soft edges | Above bottom voxel | Table and book |
|---|---|---|---|---|---|---|
| ring box | 1 cm | 7,394 | 85.7% | 94.1% | 100% | 0% |
| ring box | 5 mm | 28,688 | 89.7% | 92.7% | 100% | 0% |
| wallet | 1 cm | 7,222 | 80.8% | 91.5% | 100% | 0% |
| wallet | 5 mm | 28,622 | 85.8% | 89.6% | 100% | 0% |
| cup | 1 cm | 7,937 | 94.6% | 97.3% | 100% | 0% |
| cup | 5 mm | 31,401 | 96.3% | 98.0% | 100% | 0% |
| figurine | 1 cm | 7,384 | 88.0% | 92.0% | 100% | 0% |
| figurine | 5 mm | 28,908 | 89.5% | 94.3% | 100% | 0% |

**Everything lost sits in the bottom voxel.** TSDF fusion blends the object's base into the table as a one-voxel-thick fillet. Those triangles sit on the boundary and the sharp mask barely covers them. Cleanup is not at fault here: above the bottom voxel, 100% of every object stays, and 0% of the table and book. The flat wallet loses the most because its entire height is only 2 voxels at 1 cm. A softer mask edge recovers part of the fillet: with 4 px spill, the wallet reaches 95.4% and the figurine reaches 99.4% (`lidarka-cleanup --synthetic --subject wallet --spill 4`).

**Medium** (vase): 100% on the scene mesh, 98.2% fused at 1 cm, 99.1% at 5 mm, and with 8 px spilled masks — 99.9% vase and 0.1% table.

**Large** (fused at 1.5 cm, soft edges 3 px ≈ 2 cm at 1.5 m):

| Scan | Triangles | Subject | Room (floor, walls) | Cabinet, book | Support |
|---|---|---|---|---|---|
| chair, 3 rings from 1.3 m | 44,184 | 99.5% | 0.0% | — | floor (0.001 m) |
| sofa, 2 arcs from 1.7 m | 78,412 | 99.6% | 0.0% | 0.0% | none (floor strip removed by votes) |
| sofa close-up, 0.6 m along front, 24 frames (scene mesh) | — | 100% | 0% | 0% | — |

Up close, each frame sees only part of the sofa, so frame borders clip it. A single subject is still found in 24 of 24 frames. On the fused model (CLI, 36 frames), 94.8% is kept: the remaining 5.2% never landed inside any frame on the mask grid and neighbors could not pull it back. Wall and floor: 0%.

**What remains unsolved.** If a mask spills by 8 px (≈ 5 cm at 1.7 m) and covers adjacent furniture in most frames, voting cannot separate them. On the sofa that leaves 46% of the adjacent cabinet, 7.5% of the book, and 8.2% of the room (a strip of wall behind the backrest). Support-plane removal only strips the floor. On synthetics, Vision does not spill that badly: on the sofa and chair scans its spill is 6% of the object's area (below). Vision only merged neighboring furniture with the sofa on the panorama from 2.6 m, which routing already sends to "space". If real scans exhibit that kind of spill, the next step is a "background planes" rule: drop any kept patch that continues a large discarded plane (a wall).

### Results by size: Vision (Mac)

Test `ObjectCleanupSizeVisionTests` (`swift test` on package `LidarkaAI` on the build Mac, debug). 640×480 frames, portrait phone, same scenes and paths, with 6 frames per ring: 18 frames total. Vision receives frames rotated upright with person masks enabled. The fused model uses Quick LiDAR's voxel step for the median distance, simplified to 60k triangles, + LiDAR. "Found" means Vision's best instance matches the object with IoU ≥ 50%. "Spill" is that instance's area outside the object as a fraction of the object's area.

| Scan | Distance | Vision found | IoU mean / min | Spill | Subject kept: Vision / ideal masks | Rest kept with Vision | Route |
|---|---|---|---|---|---|---|---|
| ring box | 0.28 m | 13 of 18 | 73% / 0% | 344% | 88.7% / 85.8% | 0% | object (94% of frames, 154°) |
| wallet | 0.28 m | 9 of 18 | 50% / 0% | 244% | 88.5% / 80.7% | table 0.1% | object (72%, 154°) |
| cup | 0.28 m | 16 of 18 | 91% / 46% | 16% | 93.9% / 94.4% | 0% (book: 13% before far-piece rule) | object (100%, 152°) |
| figurine | 0.28 m | 13 of 18 | 70% / 0% | 22% | 87.9% / 87.9% | 0% (book: 78.9% before far-piece rule) | object (89%, 136°) |
| vase | 0.63 m | 18 of 18 | 90% / 63% | 12% | 95.7% / 97.9% | 0% | object (100%, 154°) |
| chair | 1.41 m | 18 of 18 | 95% / 66% | 6% | 99.0% / 99.4% | 0% | object (100%, 163°) |
| sofa, arcs | 1.86 m | 18 of 18 | 95% / 87% | 6% | 99.6% / 99.6% | 0% | object (100%, 130°) |
| sofa close-up, 12 frames | 1.31 m | 8 of 12 | 61% / 0% | 7% | 95.2% / 95.2% | 0% | object (**50%** — borderline, 77°) |
| panorama in front of sofa | 2.61 m | 18 of 18 | 84% / 53% | 23% | 98.8% / 98.8% | **cabinet 87.7%** | space (13–14°) |
| walked through room, 24 frames | 2.76 m | 7 of 8 where visible | 83% / 49% | 27% | 0% — "no single subject" | 0% | space (33%) |

- **Vision sees large and medium objects well.** It finds the chair and sofa in every frame (95% IoU) with 6% spill. Cleanup with Vision masks matches ideal masks: 99–99.6%, with no floor, wall, or cabinet. The severe spill feared earlier did not occur on object scans.
- **Vision struggles more with small objects, yet cleanup still holds up.** On the ring box and wallet, Vision misses them in a third to half of the frames or grabs a chunk of cabinet along with them: the instance is three times the object's size. Still, multi-view voting, LiDAR occlusion, support-plane removal (which strips 1,800 cabinet triangles on the wallet), and far-piece pruning (17 cabinet fragments on the ring box) leave 88% of the object and 0–0.1% of the table. That is actually higher than ideal masks because the spilled edge recovers the bottom voxel. A single subject is found in 72–100% of frames, comfortably above threshold.
- **Vision merges a small object with its neighbor.** Vision usually placed the book 11 cm from the figurine into the same instance, so the first run kept 78.9% of the book (13% with the cup). The test failed, prompting the far-piece rule (above). Second run: 0% book in both, with the same object retention.
- **Up close to a large object, the "one subject" threshold is right on the edge.** Every frame sees only a slice of the sofa, and Vision finds it in just 8 of 12 frames. The target is found in exactly 50% of frames — still "object", but a real close-up scan could drop below 50%. That would yield "no single subject" and route to "space".
- **A panorama from a few steps back truly is a space.** Here Vision merged the sofa with the cabinet (87.7% of the cabinet stayed). Routing selects "space" because the view spread is only 14°, so cutting out does not run. If you pick Object manually in the lab, the cabinet remains.
- **Vision time:** objects take 15–28 ms per frame on Mac, same as in S-AI-2.

### Routing: object or space

"AI cleanup" first runs Vision and the object cleanup pass. It is the same pass, and it is fast. Then `AIProcessingKind.decide` (`FusionCore`) inspects the cleanup report and the camera path. A scan is an **object** when all four rules hold; otherwise it is a **space**:

```mermaid
flowchart TD
  A["Vision on keyframes<br/>+ object cleanup"] --> S{"1 · one subject<br/>in ≥ 50% of all frames?"}
  S -->|no| SP["space<br/>(room cleanup, S-AI-3)"]
  S -->|yes| L{"2 · near frame center<br/>in ≥ 50% of frames?"}
  L -->|no| SP
  L -->|yes| W{"3 · seen from directions<br/>≥ 30° apart?"}
  W -->|no| SP
  W -->|yes| O{"4 · camera outside it<br/>in > 50% of frames?"}
  O -->|no| SP
  O -->|yes| OB["object<br/>Cut out object"]
```

1. **One subject** (`one_subject`) — the same check that produces "no single subject": the focus or consensus subject lies inside an instance in at least half of **all** frames. In a room scan, each piece of furniture appears only during its portion of the walk.
2. **Near frame center** (`looked_at`). The kept mesh is rendered into each frame (64 px wide). A frame counts when part of the subject lies within a circle of radius 25% of the frame diagonal around the center. When scanning an object, you keep it centered. When walking through or panning across a room, things slide past the edges.
3. **Walked around** (`walked_around`) — the largest angle between directions from the object's center to the cameras that see it. You orbit an object or walk along it. Turning in place or panning from one spot views everything from a single side.
4. **From outside** (`from_outside`): the camera stands inside the object's horizontal bounds in no more than half the frames. An "object" surrounding the camera is a space.

The object's size relative to the full scan does not decide the route; it is reported only. A scan bounded with "Limit" is almost entirely the object, while a sofa occupies half of a room scan.

Routing on synthetic scans (ideal masks; `AIProcessingKindTests`, `ObjectCleanupSizeTests`, `lidarka-cleanup --synthetic --scan …`):

| Scan | One subject | Near center | Angle | Inside | Route |
|---|---|---|---|---|---|
| ring box, wallet, cup: 3 rings from 0.24–0.33 m | 100% | 100% | 154° | 0% | **object** |
| figurine | 100% | 100% | 150° | 0% | **object** |
| vase: 3 rings from 0.55 m | 100% | 100% | 154° | 0% | **object** |
| chair: 3 rings from 1.3 m | 100% | 100% | 163° | 0% | **object** |
| sofa: 2 arcs from 1.7 m | 100% | 100% | 129° | 0% | **object** |
| sofa close-up along the front, 0.6 m | 100% | 100% | 76° | 0% | **object** |
| room: turn in place near vase / sofa | 23% / 33% | — | — | — | **space** |
| room: walked through (sofa / chair) | 38% / 27% | — | — | — | **space** |
| panorama 2.4 m in front of sofa / chair, a few steps sideways | 100% / 92% | 100% / 61% | 13° / 12° | 0% | **space** |
| pass alongside vase (parallel axes) | consensus | yes | 17° | 0% | **space** |
| chair close-up along the front (7 cm path) | 100% | 100% | 13° | 0% | **space** — false negative |

With Vision masks (Mac, table above), the route matches on all ten scans. The one false negative is the last row: a tiny pass along a narrow object. The camera barely moved, so the angular spread is small. A scan taken strictly from the front over an arc narrower than 30° will behave the same way. For such scans the lab has manual selection, and the threshold needs validation on real captures.

**Where this lives in code.** `AIProcessingKind` (`FusionCore`, tested on Linux): `decide(mesh:views:result:)` returns a `Decision` — what was executed, what the rules said, whether it was manually chosen, each check's value and threshold, supporting data, and formatted lines for the lab. `ObjectCleanupRunner` puts the decision in `Outcome.route` (manual override via `Options.route`). The lab displays the routing lines and provides a **Route: Automatic / Object / Space** picker. The "space" route saves nothing because room cleanup (S-AI-3) is not wired into this lab. Routing fields are recorded in `run.json` (`route`), in the `ai_lab_run` journal event (`route`, `route_auto`, `route_manual`, `looked_at`, `view_spread_deg`, …), and in `lidarka-cleanup --lab-run` replay (which also accepts `--route` for manual overrides).

### S-AI-2b verdict

- **Small objects — yes.** Cleanup keeps everything above the bottom voxel and nothing from the table. A strip one fusion voxel thick at the base is lost because TSDF fusion merges it into the table (81–95% of the object at 1 cm with ideal masks, 86–96% at 5 mm). With Vision masks it reaches 88–94% at 1 cm because the spilled mask edge recovers part of that strip. Vision finds the ring box and wallet in only half to two-thirds of frames, yet voting still suffices. For tiny items, use "High" detail and scan from 20–30 cm. A flat object lying down (wallet) is the hardest case.
- **Medium objects — unchanged:** vase with Vision 95.7%, with ideal masks 98%.
- **Large objects — yes.** The chair and sofa against a wall retain 99–99.6% with Vision masks, with no floor, wall, or cabinet. Vision finds them in every frame. Risk: close-up scans, where "one subject" lands right on the 50% boundary.
- **Routing — yes.** Four rules separate all synthetic scans with both ideal masks and Vision. Exception: a very short pass across a narrow object routes to "space". Thresholds need checking against the owner's real scans.
- **New rule — far pieces.** Vision merges a small object with a nearby item. Any piece farther away than half the object's size is now dropped.

## Verdict

**Worth shipping in 1.0 as an experimental AI feature for supporters.** In the product plan (§6), it takes the slot that "On-device AI" was meant to get from S-AI-1. The decision belongs to the owner, after which the plan should be updated: §6, the "On-device AI" table, and §11 spikes. Why:

- **Zero app-size overhead.** Vision is built into iOS: no weights needed, the ≤ 50 MB budget is untouched, and nothing leaves the device (P3). No licensing issues like in S-AI-1.
- **Quality on synthetics.** With real Vision masks, 95% of the vase stays and 0% of the book, table, and room. Voting across 24–78 frames cancels out per-frame mask errors: 6 wrong frames out of 36 do not change the result.
- **Speed.** Cleanup takes fractions of a second. Vision takes roughly 4–8 s per scan, within the ≤ 10 s goal.
- **No risk to user data.** The output is a new model version; the original stays untouched.
- **Testability.** The core algorithm lives in `FusionCore` and runs tests on Linux.

What we still do not know (hence "experimental"):

- Real object scans on a physical device. The Simulator cannot run Vision, and the first iPhone run was on a room, so we do not yet have real on-device timings or visual output on an actual object.
- How specular highlights, dark objects, and objects resting on a floor instead of a table behave.

Known limitations that remain:

- Requires raw scan data.
- The texture atlas is not rebaked.
- Thin edges erode slightly (95% vs. 98% with ideal masks).

## Where it lives (integration sketch)

- **Location.** S17 Edit, "AI" section (experimental, for supporters): the "Cut out object" action. Available when the scan is Quick LiDAR and still has raw data (keyframes and LiDAR). After "Delete raw data", the action hides with an explanation. Not needed for Object Capture, where reconstruction already separates the object.
- **As an edit.** Output is a `MeshEdit` "keep triangles" (a bitmask over the source mesh) in `EditHistory`. That makes "Undo" work just like crop and floor removal, and tapping the model changes the target. "Done" saves a new version (`addModel`, suffix `+edit`; the lab writes `+ai-object`). The original is never overwritten, though there is no UI yet to revert to an older version: older versions are only deleted along with the scan.
- **Source mesh.** Start from the scan's original model (without `+`). A scaled edit no longer aligns with keyframes, which `depthAgreement` catches (median |mesh − LiDAR| > 3 cm → `misaligned`). Cropping does not shift the model, so it still works.
- **Progress and cancellation.** Vision runs frame by frame with progress reporting in a background task off the main thread. Cancellation happens between frames.
- **Texture.** The atlas stays the same, so file size barely shrinks. Next step: rebake the atlas for the kept object alone (more texels on the object) or reconstruct the mesh from raw data inside the object's bounding box at the full triangle budget.

## Failure modes

| Case | What happens | Mitigation |
|---|---|---|
| Thin parts (handle, wire, leg thinner than ~5 mm) | a 256×192 mask pixel at 0.5 m is ≈ 2.4 mm. Vision softens mask edges, so thin geometry gets half a vote or less and may disappear. A 1 cm fused model already loses such features on its own | higher-resolution mask for thin parts; tap to restore |
| Transparent objects (glass) | LiDAR does not see them, so they barely exist in the model — nothing to clean | — (LiDAR limitation, S-AI-1) |
| Object larger than the frame (sofa, car) | Vision may not treat it as "foreground" or may split it into multiple instances; triangles near frame edges do not vote. S-AI-2b synthetics: from 1.9 m Vision sees the sofa in every frame (99.6%); up close — in 8 of 12, leaving "one subject" right on the 50% threshold | scan from 1–2 m in an arc; tap target; use "Crop" for very large subjects |
| Multiple touching objects | Vision often assigns them one instance, so they stay together | "Crop", or tap if instances are separate |
| Vision merges object with a separate nearby item (book 11 cm from figurine) | after voting it becomes a separate piece; farther than half the object's size (≥ 5 cm) → dropped (S-AI-2b). Closer pieces stay | "Crop" |
| Mask spills onto support surface | ring of table around the base | support plane (step 4) |
| Small object (3–10 cm) | TSDF fusion blends the bottom voxel into the table: a strip one voxel thick is lost (at 1 cm, 5–20% of a small object's area; everything above it stays) | "High" detail (5 mm), scan from 20–30 cm |
| Large object's mask spills onto adjacent furniture or wall (≈ 5 cm) | neighbor lies inside the mask in most frames, so votes keep it (sofa: 46% of adjacent cabinet, 8% wall strip) | "Crop"; next — "background planes" rule (S-AI-2b) |
| Object scanned from one side only (arc < 30°) or a short pass along it | routes to "space" even though it is an object | Route: Object in lab; walk farther around or along the object |
| Wrong masks in some frames | outvoted (6 of 36 frames — zero loss) | — |
| Hand in frame | person mask removes the hand; without it, the hand stays attached to the object | person mask enabled by default |
| Room scan: objects only visible during part of the sweep | "no single subject" (`no_single_subject`), nothing changed | use "Limit" before recording or (later) tap a target |
| Focus missed: axes do not converge, focus lands on table or wall | target falls back to consensus subject if present in ≥ 50% of frames | — |
| Vision finds nothing in any frame | `no_instances`, nothing changed | — |
| Model does not align with frames (scaled, imported) | `misaligned`, nothing changed | use the original model |
| Scan without raw data | action unavailable | — |

## Next steps

1. **On-device lab on iPhone** (internal build, TestFlight): 3–5 real Quick LiDAR scans of a **single object** (on a table, on a floor, thin, dark, with a hand in frame) while walking around it. Record per-frame timings (decode, objects, people), total time, and how `+ai-object` looks in the viewer. Afterward, send "Report for the developer" with "Add raw scan data" for that scan: the lab run travels with it and can be replayed on Linux (`scripts/diag/ai-lab.sh`). Log metrics and observations here without storing images or dimensions from personal scans.
   **What to capture for S-AI-2b** (Quick LiDAR, lab with Route: Automatic; for each, record whether it routed to "object", how much stayed, and how it looks):
   - **small**, "High" detail, walking around at **20–30 cm**: ring box or matchbox, figurine, cup, flat wallet;
   - **medium**, "Normal", **0.4–0.8 m**: vase, shoe, backpack on the floor;
   - **large**, "Normal", **1–2 m**: chair in the middle of a room (walk around), sofa or armchair against a wall (arc in front), and the same sofa up close (walk along the front at ~0.6 m);
   - **space** (must route to "space"): pan around a room from one spot; walk through a room sweeping along the walls; panorama 2–3 steps back from a sofa.
2. **Routing:** verify the thresholds (half of frames, 30°) on those captures. If single-sided object scans route to "space", lower the angle threshold or account for camera travel along the object.
3. **Large objects with mask spill:** if Vision spills onto walls or neighboring furniture on real scans, add the "background planes" rule (drop any kept patch that continues a large discarded plane).
4. **If results look good — S17 integration:**
   - `MeshEdit` "keep triangles";
   - single "AI cleanup" action in the "AI" section for supporters: routing (`AIProcessingKind`) chooses between "Cut out object" and room cleanup (S-AI-3);
   - progress and cancellation;
   - tap to change target;
   - `uk`/`en` strings;
   - badge in "Details" marking that the version was created by AI (P6, P7).
5. **Person mask:** if it is as expensive on device as on Mac (up to half the runtime), switch to `.fast` or run it only when a person is present.
6. **Post-cleanup improvements:**
   - rebake the texture atlas for the object alone;
   - or rebuild the mesh from raw data inside the object's bounding box at the full triangle budget ("Reprocess" with mask).
7. **Versions:** add UI to revert to an earlier model version. Currently older versions are only visible in the manifest.
