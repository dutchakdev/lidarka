"""Refines every keyframe's LiDAR depth with Prompt Depth Anything (S-AI-1, phase A).

    uv run refine.py <capture | scan | report folder> <out folder> [--model vits] [--size 1008x756]

For each keyframe of a Quick LiDAR capture: the keyframe JPEG (1920×1440, sensor orientation) and the
depth frame recorded with it (256×192 metres + confidence) go through the model; the output is dense
metric depth at --size, in the same sensor orientation, with the colour intrinsics scaled to it.
Writes <out>/refined.json and <out>/depth/kf-*.bin (format: tools/ml/README.md), prints the runtime
and the agreement with the LiDAR per keyframe. lidarka-ml-eval fuses the result.
"""

from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np
from PIL import Image

import common


def parse_size(text: str) -> tuple[int, int]:
    width, height = (int(part) for part in text.lower().split("x"))
    if width % 14 or height % 14:
        raise argparse.ArgumentTypeError("both sides must be multiples of 14 (the ViT patch)")
    return width, height


def fill_missing(depth: np.ndarray, iterations: int = 64) -> np.ndarray:
    """Zeros (no measurement) take the mean of their measured 4-neighbours, growing inward. The model
    normalises the prompt by its min and max, so a zero would stretch the range to 0."""
    depth = depth.copy()
    for _ in range(iterations):
        missing = depth <= 0
        if not missing.any():
            break
        padded = np.pad(depth, 1)
        neighbours = np.stack([padded[:-2, 1:-1], padded[2:, 1:-1], padded[1:-1, :-2], padded[1:-1, 2:]])
        valid = neighbours > 0
        count = valid.sum(axis=0)
        mean = np.where(count > 0, (neighbours * valid).sum(axis=0) / np.maximum(count, 1), 0)
        depth = np.where(missing & (count > 0), mean, depth)
    if (depth <= 0).any():
        depth[depth <= 0] = np.median(depth[depth > 0]) if (depth > 0).any() else 1.0
    return depth.astype(np.float32)


def sample_at_lidar_pixels(refined: np.ndarray, lidar_size: tuple[int, int]) -> np.ndarray:
    """The refined depth at each LiDAR pixel centre (bilinear), as a LiDAR-sized array."""
    height, width = refined.shape
    lw, lh = lidar_size
    xs = (np.arange(lw) + 0.5) * width / lw - 0.5
    ys = (np.arange(lh) + 0.5) * height / lh - 0.5
    x0 = np.clip(np.floor(xs).astype(int), 0, width - 2)
    y0 = np.clip(np.floor(ys).astype(int), 0, height - 2)
    fx = np.clip(xs - x0, 0, 1)[None, :]
    fy = np.clip(ys - y0, 0, 1)[:, None]
    a = refined[np.ix_(y0, x0)]
    b = refined[np.ix_(y0, x0 + 1)]
    c = refined[np.ix_(y0 + 1, x0)]
    d = refined[np.ix_(y0 + 1, x0 + 1)]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def upsample_nearest(values: np.ndarray, size: tuple[int, int]) -> np.ndarray:
    """LiDAR-sized → size (W, H), nearest pixel centre."""
    lh, lw = values.shape
    width, height = size
    xs = np.minimum(((np.arange(width) + 0.5) * lw / width).astype(int), lw - 1)
    ys = np.minimum(((np.arange(height) + 0.5) * lh / height).astype(int), lh - 1)
    return values[np.ix_(ys, xs)]


def agreement(refined_at_lidar: np.ndarray, depth: np.ndarray, confidence: np.ndarray) -> dict:
    high = (confidence >= 2) & (depth > 0)
    weak = (confidence < 1) | (depth <= 0)
    stats = {"highPixels": int(high.sum()), "weakShare": float(weak.mean())}
    if high.any():
        error = np.abs(refined_at_lidar[high] - depth[high])
        signed = refined_at_lidar[high] - depth[high]
        stats.update(
            medianAbsCm=float(np.median(error) * 100),
            p90AbsCm=float(np.percentile(error, 90) * 100),
            medianSignedCm=float(np.median(signed) * 100),
        )
    return stats


def preview(path: Path, image: Image.Image, depth: np.ndarray, confidence: np.ndarray, refined: np.ndarray, turns: int) -> None:
    """photo | LiDAR (weak pixels dimmed) | refined | |refined − LiDAR| (0…10 cm), upright."""
    height, width = refined.shape
    size = (width // 2, height // 2)
    lidar_big = upsample_nearest(depth, (width, height))
    weak_big = upsample_nearest((confidence < 1) | (depth <= 0), (width, height))
    valid = depth[(depth > 0) & (confidence >= 1)]
    low, high = (np.percentile(valid, [2, 98]) if valid.size else (0.3, 4.0))
    scale = lambda d: (d - low) / max(high - low, 1e-3)  # noqa: E731
    lidar_rgb = common.turbo(scale(lidar_big))
    lidar_rgb[weak_big] = (lidar_rgb[weak_big] * 0.25).astype(np.uint8)
    difference = np.abs(refined - lidar_big)
    difference_rgb = common.turbo(difference / 0.10)
    difference_rgb[weak_big] = (difference_rgb[weak_big] * 0.25).astype(np.uint8)
    panels = [
        image.resize(size, Image.Resampling.BOX),
        Image.fromarray(lidar_rgb).resize(size, Image.Resampling.NEAREST),
        Image.fromarray(common.turbo(scale(refined))).resize(size, Image.Resampling.BOX),
        Image.fromarray(difference_rgb).resize(size, Image.Resampling.NEAREST),
    ]
    panels = [Image.fromarray(np.rot90(np.asarray(panel), turns)) for panel in panels]
    canvas = Image.new("RGB", (sum(p.width for p in panels) + 3 * 4, panels[0].height), (255, 255, 255))
    x = 0
    for panel in panels:
        canvas.paste(panel, (x, 0))
        x += panel.width + 4
    path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(path, quality=90)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("capture", help="capture/ folder, scan bundle or unpacked report")
    parser.add_argument("out", help="output folder (refined.json, depth/)")
    parser.add_argument("--model", choices=sorted(common.MODELS), default="vits")
    parser.add_argument("--size", type=parse_size, default=(1008, 756), help="WxH of the model input and the written depth (default 1008x756)")
    parser.add_argument("--orientation", choices=["sensor", "upright"], default="sensor",
                        help="feed the model the sensor-orientation frame (as upstream does) or turn it upright by the pose first; the output is always sensor orientation")
    parser.add_argument("--device", default="cpu")
    parser.add_argument("--threads", type=int, default=0, help="torch CPU threads (0 = all cores)")
    parser.add_argument("--keyframes", default="", help="only these keyframes, comma-separated (kf-000062,kf-000066)")
    parser.add_argument("--preview", default="", help="keyframes to also write photo | LiDAR | refined | difference JPEGs for, or 'all'")
    args = parser.parse_args()

    import torch

    if args.threads:
        torch.set_num_threads(args.threads)
    capture = common.Capture.open(args.capture)
    out = Path(args.out)
    (out / "depth").mkdir(parents=True, exist_ok=True)
    width, height = args.size
    image_size = capture.image_size
    if abs(width / height - image_size[0] / image_size[1]) > 0.01:
        raise SystemExit(f"--size {width}x{height} does not keep the image's aspect {image_size[0]}x{image_size[1]}")

    wanted = {name.strip() for name in args.keyframes.split(",") if name.strip()}
    previews = {name.strip() for name in args.preview.split(",") if name.strip()}
    keyframes = [r for r in capture.keyframes() if not wanted or Path(r["keyframe"]).stem in wanted]
    common.log(f"capture {capture.root}: {len(capture.records)} frames, {len(keyframes)} keyframes to refine")

    load_start = time.perf_counter()
    model = common.load_model(args.model, args.device)
    load_seconds = time.perf_counter() - load_start
    spec = common.MODELS[args.model]
    common.log(f"model {spec.repo}@{spec.revision[:12]} on {args.device} ({torch.get_num_threads()} threads), loaded in {load_seconds:.1f} s")

    frames = []
    print(f"{'keyframe':<11} {'model s':>8} {'|Δ| med cm':>11} {'p90 cm':>7} {'signed cm':>10} {'weak %':>7}  turns")
    for record in keyframes:
        name = Path(record["keyframe"]).stem
        lidar = capture.depth(record)
        if lidar is None:
            common.log(f"{name}: depth record missing, skipped")
            continue
        depth, confidence = lidar
        image = Image.open(capture.root / record["keyframe"]).convert("RGB")
        if image.size != image_size:
            raise SystemExit(f"{name}: image {image.size}, session says {image_size}")
        turns = common.upright_turns(record["pose"]) if args.orientation == "upright" else 0
        rgb = np.asarray(image.resize((width, height), Image.Resampling.BOX), dtype=np.float32) / 255.0
        prompt = fill_missing(depth)
        rgb_in, prompt_in = np.rot90(rgb, turns), np.rot90(prompt, turns)
        image_tensor = torch.from_numpy(np.ascontiguousarray(rgb_in)).permute(2, 0, 1)[None].to(args.device)
        prompt_tensor = torch.from_numpy(np.ascontiguousarray(prompt_in))[None, None].to(args.device)
        start = time.perf_counter()
        with torch.inference_mode():
            output = model.predict(image_tensor, prompt_tensor)
        seconds = time.perf_counter() - start
        refined = np.rot90(output[0, 0].float().cpu().numpy(), -turns).astype(np.float32)
        if refined.shape != (height, width):
            raise SystemExit(f"{name}: model returned {refined.shape}, expected {(height, width)}")

        confidence_big = upsample_nearest(confidence, (width, height))
        depth_file = f"depth/{name}.bin"
        (out / depth_file).write_bytes(common.encode_record(refined, confidence_big))
        stats = agreement(sample_at_lidar_pixels(refined, capture.depth_size), depth, confidence)
        frames.append({
            "index": record["index"],
            "keyframe": record["keyframe"],
            "depthFile": depth_file,
            "pose": record["pose"],
            "intrinsics": common.scale_intrinsics(record["intrinsics"], image_size, (width, height)),
            "turns": turns,
            "seconds": seconds,
            "agreement": stats,
        })
        print(f"{name:<11} {seconds:8.2f} {stats.get('medianAbsCm', float('nan')):11.2f} {stats.get('p90AbsCm', float('nan')):7.2f}"
              f" {stats.get('medianSignedCm', float('nan')):10.2f} {stats['weakShare'] * 100:7.1f}  {turns}", flush=True)
        if "all" in previews or name in previews:
            preview(out / "preview" / f"{name}.jpg", image, depth, confidence, refined,
                    common.upright_turns(record["pose"]))

    manifest = {
        "format": common.REFINED_FORMAT,
        "formatVersion": common.REFINED_VERSION,
        "width": width,
        "height": height,
        "orientation": "sensor",
        "units": "millimetres (UInt16 LE, 0 = none), then UInt8 LiDAR confidence upsampled (nearest)",
        "model": {
            "name": args.model,
            "repo": spec.repo,
            "revision": spec.revision,
            "sha256": spec.sha256,
            "upstream": common.UPSTREAM_URL,
            "upstreamCommit": common.UPSTREAM_COMMIT,
            "device": args.device,
            "threads": torch.get_num_threads(),
            "inputOrientation": args.orientation,
        },
        "capture": {"imageWidth": image_size[0], "imageHeight": image_size[1],
                    "depthWidth": capture.depth_size[0], "depthHeight": capture.depth_size[1]},
        "frames": frames,
    }
    (out / common.REFINED_MANIFEST).write_text(json.dumps(manifest, indent=1))

    if not frames:
        raise SystemExit("no keyframes refined")
    runtimes = np.array([f["seconds"] for f in frames])
    steady = runtimes[1:] if len(runtimes) > 1 else runtimes
    medians = np.array([f["agreement"].get("medianAbsCm", np.nan) for f in frames])
    p90s = np.array([f["agreement"].get("p90AbsCm", np.nan) for f in frames])
    weak = np.array([f["agreement"]["weakShare"] for f in frames])
    print(f"refined {len(frames)} keyframes at {width}x{height} with {args.model} ({args.orientation} input) on {args.device}")
    print(f"  model time per keyframe: first {runtimes[0]:.2f} s, then median {np.median(steady):.2f} s, p90 {np.percentile(steady, 90):.2f} s · total {runtimes.sum():.1f} s · load {load_seconds:.1f} s")
    print(f"  vs LiDAR (high confidence): median of per-keyframe |Δ| median {np.nanmedian(medians):.2f} cm, p90 {np.nanmedian(p90s):.2f} cm")
    print(f"  LiDAR low/no confidence: {np.mean(weak) * 100:.1f} % of pixels (fusion ignores them today; refined depth covers them)")
    print(f"  wrote {out / common.REFINED_MANIFEST}")


if __name__ == "__main__":
    main()
