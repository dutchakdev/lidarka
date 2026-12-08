# tools/ml — Spike S-AI-1 (LiDAR + RGB Depth Refinement)

Phase A tooling for [Spike S-AI-1](../../docs/spikes/s-ai-1-depth-refinement.md). Evaluates whether a Quick LiDAR model improves when keyframe depth is refined using [Prompt Depth Anything](https://github.com/DepthAnything/PromptDA) (CVPR 2025). Everything runs on Linux on CPU; no Mac is required. Nothing from this directory ships in the app.

```mermaid
flowchart LR
  CAP[("capture/<br/>lidar/ + images/kf-*.jpg")] --> R["refine.py<br/>PromptDA ViT-S, CPU"]
  R --> RD[("refined/<br/>refined.json + depth/kf-*.bin")]
  CAP --> E["eval.sh → lidarka-ml-eval<br/>FusionCore: raw · refined · both · fill"]
  RD --> E
  E --> OUT[("eval/<br/>metrics.json · runs/*.ply · renders/")]
  OUT --> C["compose.py"] --> CMP[("eval/compare/kf-*.jpg")]
  M["convert_coreml.py"] --> ML[("~/.cache/lidarka-ml/coreml/*.mlpackage")]
```

## Requirements

- [`uv`](https://docs.astral.sh/uv/) (automatically installs Python 3.12 and dependencies from `uv.lock`; torch uses the CPU build from `download.pytorch.org/whl/cpu`), `git`.
- Docker for the Swift portion (same as `scripts/swift-linux.sh`).
- ~1 GB in the cache directory `~/.cache/lidarka-ml` (or `$LIDARKA_ML_CACHE`): PromptDA source at a pinned commit, Hugging Face weights at pinned revisions (verified by sha256), and converted models. None of this is committed to the repository. Pins live in `common.py` (`UPSTREAM_COMMIT`, `MODELS`).

## Usage

```sh
cd tools/ml
uv sync --group coreml          # once

# 1. Refine depth for all keyframes (≈ 2.4 s per frame on 6 CPU cores)
uv run refine.py ../../reports/<report> ../../reports/s-ai-1/refined-vits \
  [--model vits | vits-transparent] [--size 1008x756] [--orientation sensor | upright] \
  [--keyframes kf-000062,kf-000066] [--preview kf-000007,kf-000066 | all]

# 2. Fuse and compare (Swift, Docker; all paths are relative to the first dir, mounted as /data)
./eval.sh ../../reports <report>/scan/capture s-ai-1/refined-vits s-ai-1/eval-vits \
  --modes raw,refined,both,fill --align none,offset --voxels 0.015,0.008 [--weight 1] \
  [--views kf-000007,kf-000066] [--keep-small]

# 3. Side-by-side "photo | raw mesh | refined mesh | …" renders from keyframe poses
uv run compose.py ../../reports/<report> ../../reports/s-ai-1/eval-vits [--runs raw,refined+offset,both+offset]

# 4. Core ML (ML Program, FP16) — conversion only; inference requires macOS (Phase B)
uv run --group coreml convert_coreml.py [--size 1008x756 --size 672x504]
```

`refine.py` prints inference time and agreement with LiDAR for each frame, and `--preview` writes `preview/kf-*.jpg`: photo | LiDAR (weak pixels darkened) | refined | |difference| 0–10 cm. `lidarka-ml-eval` prints a Markdown table and writes `metrics.json`, `runs/<run>.ply` (cleaned marching-cubes mesh, meters, ARKit axes), and `renders/<kf>/<run>.pgm`.

## Refined Depth Format

| File | Contents |
|---|---|
| `refined.json` | `format` = `lidarka-refined-depth`, `formatVersion` 1, `width`/`height`, `orientation` = `sensor`, `model` (repo, revision, sha256, source commit, device), `frames[]`: `index` and `keyframe` (matching `frames.jsonl`), `depthFile`, `pose` (camera → world, column-major), `intrinsics` (color camera `fx, fy, cx, cy` scaled to `width × height` identically to `CameraIntrinsics.scaled`: pixel centers remain pixel centers), `seconds` (inference time), `agreement` (against LiDAR on high-confidence pixels: median, p90, and signed median in cm, plus weak-pixel fraction) |
| `depth/kf-*.bin` | `depth.bin` record layout at `width × height`: UInt16 LE millimeters (0 = missing), followed by UInt8 LiDAR confidence for that frame (nearest pixel). Top-to-bottom rows, sensor orientation |

Why 1008×756: this is the resolution the authors feed iPhone frames at (`max_size=1008`), a multiple of the ViT patch size (14), and exact 4:3 like 1920×1440 frames, so intrinsics scale identically on both axes. Model output is stored without resampling. A pixel spans 1.4 mm at 1 m and 4.2 mm at 3 m — finer than an 8 mm voxel. 672×504 is the cheaper option for on-device execution (Phase B).

## `lidarka-ml-eval` Modes and Metrics

- **`raw`** — all recorded LiDAR frames, matching "Reprocess". **`refined`** — refined keyframes only. **`both`** — LiDAR frames, plus immediately after each frame that became a keyframe, its refined depth with weight `--weight`. **`fill`** — like `both`, except refined depth is used only on pixels where LiDAR was weak (confidence below medium): it fills gaps without overriding LiDAR anywhere.
- **`--align offset`** subtracts each refined frame's signed median discrepancy against LiDAR. The model consistently places surfaces 0.9–1.4 cm farther than LiDAR (see the spike report).
- **`--keep-small`** retains small disconnected components (faucet, rail) in metric meshes that cleanup normally removes. Finalization always runs with the app's standard settings.
- **Triangles** — app-equivalent finalization (`QuickLidarReconstruction.geometry`) and the cleaned pre-decimation mesh: metrics are computed on the latter.
- **Plane noise.** Up to 6 largest planes (RANSAC) are fitted on the first `raw` run. For each mesh, vertices within ±3 cm of a plane, inside its footprint cells, and with normals aligned to it are selected. RMS is measured to the mesh's own best-fit plane, `local` is the median RMS inside 10 cm squares (noise without slow waviness), and `shift` is displacement along the normal (+ toward cameras).
- **Holes.** `boundary m/m²` — total boundary edge length per m² of surface area. `missed %` — pixels where LiDAR (confidence ≥ medium) sees a surface while the mesh from the keyframe pose does not, or places it > 5 cm farther. `phantom %` — mesh > 5 cm closer. `weak covered %` — fraction of pixels where LiDAR is weak but the mesh has coverage.
- **Refined vs. LiDAR** — on high-confidence pixels (|Δ| median / p90, signed median). On weak pixels — compared against the `raw` mesh from the same pose, separately excluding depth edges.
- **Time** — fusion (`EvalVolume`, CPU, all cores) and finalization. These are relative numbers: on device, fusion runs on the GPU.

## Privacy

The owner's scans show their home. Outputs stay in `reports/` (git-ignored): refined depths, PLY meshes, renders, previews, and logs. Only aggregated numbers in the spike document are committed to the repository.
