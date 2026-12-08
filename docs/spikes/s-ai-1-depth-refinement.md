# Spike S-AI-1 · LiDAR + RGB Depth Refinement (Prompt Depth Anything)

> 2026-12-06 · product plan: [02 · On-device AI, Spikes S-AI-1 and S-AI](../02-product-plan.md#on-device-ai) · mode: [Quick LiDAR](../dev/quick-lidar.md) · tools: [`tools/ml`](../../tools/ml/README.md).
> **Status:** Phase A (Linux, CPU) complete. **Verdict: not better in the fused Quick LiDAR model.** Individual depth frames improve noticeably, but there is no gain after TSDF fusion. Not worth integrating right now. Phase B (on device) is cost measurement only; see below.

## Question

Does a Quick LiDAR model improve if each keyframe's depth is refined by a neural network? Input is 256×192 LiDAR as a prompt plus the 1920×1440 RGB frame; output is dense metric depth. What we evaluate: noise on large planes, holes, thin details, glass, mirrors, dark and glossy surfaces, edges, and runtime cost.

## Candidate and License

[Prompt Depth Anything](https://github.com/DepthAnything/PromptDA) (CVPR 2025) takes ARKit LiDAR depth as a "prompt" alongside RGB and outputs metric depth up to 4K. This spike uses the small ViT-S checkpoints (25M parameters). Code and weights are fetched at pinned revisions, and weights are verified by sha256 (`tools/ml/common.py`).

| Asset | License | Source | Verdict |
|---|---|---|---|
| PromptDA code @ `9161547` | Apache-2.0 | [LICENSE](https://github.com/DepthAnything/PromptDA/blob/9161547ca7151e14fcc8f490ad3cc02fa9437483/LICENSE) | ok |
| `torchhub/facebookresearch_dinov2_main` in the same repo (encoder code) | LICENSE file is **CC-BY-NC-4.0**: DINOv2 snapshot from before relicensing; mixed file headers | [LICENSE](https://github.com/DepthAnything/PromptDA/blob/9161547ca7151e14fcc8f490ad3cc02fa9437483/torchhub/facebookresearch_dinov2_main/LICENSE) | do not ship in the app. Take the Core ML graph from upstream DINOv2, where code and weights are [Apache-2.0](https://github.com/facebookresearch/dinov2#license) (identical architecture) |
| Weights `prompt-depth-anything-vits` @ `bdc8715` | Apache-2.0 (model card) | [HF](https://huggingface.co/depth-anything/prompt-depth-anything-vits) | ok |
| Weights `prompt-depth-anything-vits-transparent` @ `9380192` (fine-tuned on HAMMER) | Apache-2.0 (model card) | [HF](https://huggingface.co/depth-anything/prompt-depth-anything-vits-transparent) | ok |
| Initialization source: Depth Anything V2 metric model (paper, §3.4) | Small and Metric-Hypersim-Small are Apache-2.0; Base/Large/Giant are CC-BY-NC-4.0 | [DA-V2 LICENSE](https://github.com/DepthAnything/Depth-Anything-V2#license), [HF](https://huggingface.co/depth-anything/Depth-Anything-V2-Metric-Hypersim-Small) | ViT-S lineage is clean |
| `prompt-depth-anything-vitl` | card says Apache-2.0, but large DA-V2 is CC-BY-NC-4.0 | [HF](https://huggingface.co/depth-anything/prompt-depth-anything-vitl) | skip (and too large for on-device anyway) |
| Training data: Hypersim (CC BY-SA 3.0), ScanNet++ and ARKitScenes (research-only terms), HAMMER (license unspecified) | — | [paper](https://arxiv.org/abs/2412.14015) | residual risk: dataset terms do not directly transfer to published weights, and the authors released the weights under Apache-2.0 |

**License verdict:** both ViT-S checkpoints can be shipped in an App Store app. Apache-2.0 obligations: include license text and NOTICE in [THIRD_PARTY_NOTICES](../../THIRD_PARTY_NOTICES.md) if the model actually ships in the app. Use upstream DINOv2 encoder code for conversion.

## Method

```mermaid
flowchart LR
  C[("owner's scan<br/>635 depth frames · 78 keyframes")] --> R["refine.py · ViT-S<br/>1008×756, CPU"]
  R --> E["lidarka-ml-eval · FusionCore TSDF<br/>raw · refined · both · fill<br/>15 mm (live) and 8 mm"]
  C --> E
  E --> M["metrics + PLY + renders from frame poses"]
```

- **Data** — a real scan from the owner's phone. The scene contains thin metallic details (rails, faucets, hose), a glass partition, a mirror, and dark glossy surfaces. Raw data, depths, meshes, and images stay in `reports/` and are not committed to the repo. Only aggregated numbers appear here.
- **Refinement** (`refine.py`). Each keyframe is resized to 1008×756 (matching the authors: a multiple of patch size 14, exact 4:3). Its LiDAR frame serves as the prompt, with zeros filled from neighbors. Output is written with intrinsics scaled the same way as `CameraIntrinsics.scaled`. Input stays in sensor orientation, as in the authors' code: rotating "upright" made no systematic difference (across 3 frames, median |Δ| 1.77 cm vs. 1.69).
- **Fusion** (`lidarka-ml-eval`, CPU reference `TSDFVolume.update` across all cores). `raw` — all LiDAR frames, matching "Reprocess". `refined` — only the 78 refined frames. `both` — LiDAR plus the refined frame immediately after its corresponding frame with weight 1 or 4. `fill` — same, except refined depth is used only where LiDAR confidence was weak. `+offset` — subtracts each frame's signed median discrepancy against LiDAR (see "Scale offset").
- **Metrics** — [tools/ml/README](../../tools/ml/README.md#lidarka-ml-eval-modes-and-metrics). Planes (6 largest via RANSAC) are extracted from `raw` and reused across all runs. Holes and "phantoms" are measured against LiDAR from all 78 keyframe poses. For `raw`, the "Mesh − LiDAR" column measures self-consistency of the mesh with its own input data.

## Results

Machine: i5-12400F, torch 2.7 CPU (6 threads). Fusion runs on CPU across all 12 threads. Timings are relative: on device, fusion runs on the GPU.

**Refined depth vs. LiDAR** (high-confidence pixels, 78 frames):

| Model | |Δ| med / p90, cm | Signed offset, cm | After `offset`, med / p90, cm | Time per frame, 1008×756 | 672×504 |
|---|---|---|---|---|---|
| vits | 1.40 / 2.90 | **+1.40** | 0.31 / 1.17 | 2.35 s (p90 2.59) | 0.71 s |
| vits-transparent | 0.90 / 1.60 | **+0.90** | 0.14 / 0.47 | 2.39 s | — |

Weak LiDAR pixels (low or zero confidence) make up 5.3% of a frame, and 94% of them are seen by the `raw` mesh from other frames. On those pixels, refined depth differs from the mesh by 8.7–8.9 cm (median; away from edges: 8.2), while weak LiDAR itself differs by 9.4 (9.0). Thus the model improves weak values by only ~0.5–0.8 cm and mostly follows the prompt.

**Fusion, 15 mm** (capture voxel, "Normal" detail):

| Run | Model | Frames | Pre-decim. tri | Boundary, m/m² | Planes RMS, mm | Local 10 cm, mm | Plane shift, mm | Missed, % | Phantom, % | Weak covered, % | Mesh − LiDAR, med / p90, cm | Fuse + finalize, s |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| raw | — | 635 | 488k | 7.24 | 4.91 | 0.42 | −0.3 | 5.00 | 5.33 | 93.9 | 0.57 / 2.40 | 1.2 + 0.4 |
| refined | vits | 78 | 437k | 9.82 | 6.41 | 0.73 | −13.7 | 12.13 | 5.22 | 87.7 | 1.72 / 5.46 | 1.4 + 0.4 |
| refined | transparent | 78 | 428k | 9.86 | 5.75 | 0.61 | −9.1 | 9.27 | 5.28 | 87.8 | 1.07 / 3.91 | 1.4 + 0.4 |
| refined+offset | transparent | 78 | 415k | 10.32 | 5.73 | 0.58 | −0.9 | 8.35 | 5.38 | 87.0 | 0.55 / 2.85 | 1.5 + 0.3 |
| both | vits | 713 | 514k | 6.88 | 5.15 | 0.46 | −2.6 | 5.75 | 5.24 | 95.1 | 0.59 / 2.83 | 2.6 + 0.4 |
| both+offset | vits | 713 | 502k | 7.52 | 5.16 | 0.42 | −0.6 | 5.32 | 5.37 | 95.0 | 0.57 / 2.50 | 2.7 + 0.4 |
| both+offset | transparent | 713 | 500k | 7.67 | 5.08 | 0.41 | −0.5 | 5.17 | 5.39 | 94.9 | 0.56 / 2.43 | 2.6 + 0.4 |
| both+offset, weight 4 | transparent | 713 | 506k | 7.65 | 5.23 | 0.43 | −0.8 | 5.42 | 5.32 | 94.7 | 0.53 / 2.46 | 2.8 + 0.4 |
| fill+offset | transparent | 713 | 502k | 7.89 | 5.10 | 0.42 | −0.4 | 5.27 | 5.46 | 94.2 | 0.58 / 2.45 | 1.6 + 0.5 |

**Fusion, 8 mm** (finer than "High" at 1–2 m):

| Run | Model | Frames | Pre-decim. tri | Boundary, m/m² | Planes RMS, mm | Local 10 cm, mm | Plane shift, mm | Missed, % | Phantom, % | Weak covered, % | Mesh − LiDAR, med / p90, cm | Fuse + finalize, s |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| raw | — | 635 | 1,875k | 13.84 | 5.78 | 0.61 | −3.5 | 8.47 | 5.26 | 90.8 | 0.54 / 3.95 | 1.9 + 1.9 |
| refined | vits | 78 | 1,618k | 18.06 | 6.50 | 0.81 | −15.2 | 16.32 | 5.50 | 86.8 | 2.09 / 6.88 | 2.8 + 1.9 |
| refined | transparent | 78 | 1,565k | 16.76 | 5.73 | 0.66 | −10.9 | 12.50 | 5.57 | 86.6 | 1.18 / 5.58 | 1.7 + 1.7 |
| refined+offset | transparent | 78 | 1,517k | 17.55 | 5.91 | 0.65 | −2.7 | 10.95 | 5.61 | 85.8 | 0.52 / 4.29 | 1.7 + 1.5 |
| both | vits | 713 | 2,340k | 12.32 | 7.14 | 1.62 | −8.2 | 12.27 | 5.20 | 91.6 | 0.65 / 5.99 | 3.9 + 2.4 |
| both+offset | vits | 713 | 1,930k | 15.00 | 5.92 | 0.63 | −4.0 | 9.41 | 5.56 | 91.8 | 0.55 / 4.50 | 3.9 + 2.1 |
| both+offset | transparent | 713 | 1,905k | 13.93 | 5.82 | 0.58 | −3.7 | 8.66 | 5.31 | 92.5 | 0.53 / 4.10 | 3.9 + 2.0 |
| both+offset, weight 4 | transparent | 713 | 1,989k | 13.72 | 5.77 | 0.55 | −3.6 | 8.67 | 5.27 | 93.1 | 0.51 / 4.27 | 3.9 + 2.1 |
| fill+offset | transparent | 713 | 1,910k | 14.81 | 5.88 | 0.62 | −3.7 | 8.86 | 5.38 | 91.3 | 0.55 / 4.07 | 2.7 + 2.1 |

The final decimated model is ≈ 150k triangles across all runs ("Normal" budget). "Photo | raw | refined | both" comparisons rendered from 10 keyframe poses live in `reports/s-ai-1/eval-*/compare/`, and depth previews live in `reports/s-ai-1/refined-*/preview/`. Both directories are local and excluded from the repository.

## Findings

- **Scale offset.** The model places surfaces 0.9 cm (transparent) or 1.4 cm (vits) farther than LiDAR. The bias is constant with depth: slope 0.996–1.007, intercept +1.2…2.1 cm across three frames from 0.5 to 3 m. The authors' own iPhone sample shows +1.7 / +1.8 cm as well, so this is a property of the model rather than our pipeline. Without alignment, walls shift by 9–15 mm. At 8 mm, `both` produces doubled surfaces: vits gains +25% triangles and ×2.7 local noise. Without a tape measure we cannot tell whether LiDAR or the model is closer to ground truth. App accuracy (S2: ≤ 1 cm per 1 m) relies on LiDAR, making `offset` alignment mandatory.
- **Thin details.** In an individual frame, the model cleanly delineates faucets, the hose loop, and rails where LiDAR misses or blurs them. Transparent renders them sharper, while vits smears the rail into the background. **None of that survives in the fused mesh in any mode**, even with `--keep-small` (skipping small-component removal). A 2–3 cm feature spans only 1–2 voxels. Other frames with ~1 cm pose error carve it away as free space, and point sampling a voxel from crisp 1008×756 depth misses it more often than from blurred 256×192 depth. With vits, even the section of rail present in 15 mm `raw` vanishes in `refined` and `both`.
- **Mirror.** Both models follow the LiDAR prompt and predict the reflected room behind the mirror rather than the mirror plane itself. They do not help here: mirrors remain a geometric filtering problem.
- **Glass.** vits sees straight through glass just like LiDAR. Transparent fills a narrow strip of glass near the frame and rail, but does not recover the full plane. Glass does not appear in the mesh in any mode.
- **Dark and glossy surfaces, edges.** Edges and rims where LiDAR is weak are filled in plausibly per frame. However, at depth discontinuities the model produces smooth ramps from foreground to background ("flying" pixels). As a result, `refined` develops fringes and holes around silhouettes: boundary length +20–50%, missed +2.5–8 pp.
- **Planes.** 635 averaged LiDAR frames are already smooth: 0.42 mm local RMS at 15 mm. 78 refined frames on their own are noisier (0.58–0.73), and combined with LiDAR match `raw`. The only noticeable positive is 8 mm `both+offset` weight 4 (transparent): −10% local noise (0.55 vs. 0.61) and +2.3 pp weak-pixel coverage. Even there, holes do not decrease (8.67% vs. 8.47%).
- **Time.** CPU: 2.4 s per frame at 1008×756 and 0.7 s at 672×504, i.e. ~3 min for 78 frames. `both` fusion takes twice as long as `raw` because it integrates 713 frames and each refined frame is 0.76 MP.

## Core ML (Off-Device)

`convert_coreml.py` on Linux (coremltools 9.0, torch 2.7) **converts** ViT-S into an FP16 ML Program (`iOS17`). The package is written to `~/.cache/lidarka-ml/coreml` and is not committed to the repo.

- Unmodified, two ops fail conversion: `quantile` (prompt min/max) and `upsample_bicubic2d` (DINOv2 positional embedding interpolation). Two export-only patches eliminate both: `amin`/`amax` in place of `quantile(0/1)`, and positional embeddings precomputed once for the fixed input size. FP32 output is unchanged (max |Δ| 0.0000 mm). After patching, zero unsupported ops remain.
- Inputs: `image` — ImageType RGB 1008×756 (or 672×504), scale 1/255; `prompt_depth` — 1×1×192×256 float32, meters. Output `depth` — 1×1×756×1008 (504×672), meters. 1,236 MIL ops: `const` 843, `linear` 48, `conv` 43, `layer_norm` 28, `matmul` 24, `softmax` 12…
- Size: **52.2 MB** (1008×756) and **50.5 MB** (672×504). That exceeds the entire ≤ 50 MB app budget, so weights would require on-demand download or 8-/6-bit palettization. Post-palettization quality is a Phase B question.
- Inference, ANE compilation, and FP16 accuracy cannot be tested on Linux (`libcoremlpython` is unavailable). Those belong to Phase B.

## Verdict

**Not better** for Quick LiDAR as currently built, i.e. 8–15 mm TSDF on ARKit poses.

1. No metric of the fused model at capture voxel size (15 mm) improved beyond noise. Holes did not decrease in any mode. Thin details, glass, and mirrors look the same or worse.
2. Raw model output shifts surfaces by +0.9…1.4 cm. Without per-frame alignment it degrades dimensional accuracy.
3. Cost: ~50 MB of weights and 0.7–2.4 s CPU per frame. ANE cost still needs to be measured.

The model is valuable where per-frame depth is used directly without TSDF. The closest candidate is the visibility test in the texture atlas: `TextureKeyframe` consumes keyframe depth, and crisp silhouettes would reduce texture bleeding across edges. Other candidates are object masks and single-frame measurements of thin details. Those belong to a separate spike, not this one.

**If revisiting fusion**, use this setup: finalization only (not during live capture, when ANE/GPU and thermals are busy with live fusion), keyframes only, per-frame `offset`, `both` with weight ~4 at "High" voxel size (7.5–8 mm), and the transparent checkpoint. First, prove on Linux a fusion method that preserves thin details (a local fine volume around them or depth-edge-aware weights). These tools are sufficient for that exploration.

## Phase B (On Device) — Plan

Cost measurement only, with no UI integration. Goal: close the open numbers in case another feature (atlas, masks) wants this model.

| # | Item | How | Target |
|---|---|---|---|
| B1 | FP16 vs. FP32 and 8-/6-bit palettization | build-Mac: both `.mlpackage` bundles, authors' sample, |Δ| vs. torch fp32 | median ≤ 2 mm; 8-bit ≤ 26 MB with no quality loss |
| B2 | ANE latency and memory | internal benchmark in Debug / TestFlight (like S2 diagnostics), iPhone 18 Pro Max: cold load, ms/frame at 672×504 and 1008×756, peak memory, 78 consecutive frames (thermals) | ≤ 0.2 s/frame, i.e. finalization +≤ 15 s for 78 frames; no `.serious` |
| B3 | Scale ground truth | scan with 2–3 tape-measured distances: LiDAR vs. model | decide whether to keep `offset` to LiDAR |
| B4 | Weight delivery | Background Assets or on-demand download, signature and sha256 verification | outside the ≤ 50 MB app budget |

To reproduce: [tools/ml/README](../../tools/ml/README.md). `scripts/swift-linux.sh test` tests format parsing, intrinsics scaling, and fusion (`LidarkaMLEvalTests`).
