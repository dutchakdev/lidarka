"""Side-by-side pictures for lidarka-ml-eval's views (S-AI-1).

    uv run compose.py <capture | scan | report folder> <eval out folder> [--runs raw,refined+offset,both+offset]

For every keyframe in <eval out>/renders/: the photo, then each run's shaded mesh seen from the same
pose, one row per voxel size, turned upright by the pose. Writes <eval out>/compare/<keyframe>.jpg.
"""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

import common


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("capture")
    parser.add_argument("eval", help="lidarka-ml-eval --out folder")
    parser.add_argument("--runs", default="", help="run kinds to show, without the voxel (raw,refined,both+offset); default all")
    args = parser.parse_args()

    capture = common.Capture.open(args.capture)
    evaluation = Path(args.eval)
    metrics = json.loads((evaluation / "metrics.json").read_text())
    names = [run["run"] for run in metrics["runs"]]
    kinds: list[str] = []
    voxels: list[str] = []
    for name in names:
        kind, voxel = re.fullmatch(r"(.+)-([\d.]+mm)", name).groups()
        kinds += [kind] if kind not in kinds else []
        voxels += [voxel] if voxel not in voxels else []
    if args.runs:
        kinds = [kind for kind in args.runs.split(",") if kind in kinds]
    keyframes = {Path(r["keyframe"]).stem: r for r in capture.keyframes()}

    out = evaluation / "compare"
    out.mkdir(exist_ok=True)
    for folder in sorted((evaluation / "renders").iterdir()):
        record = keyframes.get(folder.name)
        if record is None:
            continue
        turns = common.upright_turns(record["pose"])
        rows = []
        for voxel in voxels:
            panels = []
            for kind in kinds:
                path = folder / f"{kind}-{voxel}.pgm"
                if path.exists():
                    panels.append((f"{kind} {voxel}", Image.open(path).convert("RGB")))
            if not panels:
                continue
            size = panels[0][1].size
            photo = Image.open(capture.root / record["keyframe"]).convert("RGB").resize(size, Image.Resampling.BOX)
            rows.append([("photo", photo)] + panels)
        if not rows:
            continue
        upright = [[(label, Image.fromarray(np.rot90(np.asarray(image), turns))) for label, image in row] for row in rows]
        width, height = upright[0][0][1].size
        columns = max(len(row) for row in upright)
        canvas = Image.new("RGB", (columns * (width + 4), len(upright) * (height + 4)), (255, 255, 255))
        draw = ImageDraw.Draw(canvas)
        for r, row in enumerate(upright):
            for c, (label, image) in enumerate(row):
                x, y = c * (width + 4), r * (height + 4)
                canvas.paste(image, (x, y))
                draw.rectangle((x, y, x + 8 * len(label) + 8, y + 16), fill=(0, 0, 0))
                draw.text((x + 4, y + 3), label, fill=(255, 255, 255))
        path = out / f"{folder.name}.jpg"
        canvas.save(path, quality=88)
        print(path)


if __name__ == "__main__":
    main()
