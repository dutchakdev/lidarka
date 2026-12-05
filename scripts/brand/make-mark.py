#!/usr/bin/env python3
"""Draws the launch-screen mark (design v1, sheet 1 · S01) with ImageMagick: a silver hemisphere
over a LiDAR dot grid, split by a laser line, on transparency. The app icon itself is the
designer's Icon Composer file, App/AppIcon.icon; this script only makes LaunchMark.png.

  python3 scripts/brand/make-mark.py launch App/Assets.xcassets/LaunchMark.imageset/LaunchMark.png

Needs `magick` (ImageMagick 7) on PATH. Deterministic: same input, same pixels.
"""
import subprocess
import sys
import tempfile
from pathlib import Path


def mvg_dots(cx, cy, r, spacing, dot_r, top):
    """Dots on a grid inside the lower half-disk, fading and shrinking towards the bottom."""
    lines = []
    y = top
    while y < cy + r:
        x = cx - r
        depth = (y - cy) / r  # 0 at the equator, 1 at the bottom
        alpha = max(0.18, 0.85 * (1 - depth) ** 1.1)
        rad = dot_r * (1 - 0.45 * depth)
        col = 0
        while x <= cx + r:
            if (x - cx) ** 2 + (y - cy) ** 2 <= (r - dot_r) ** 2:
                lines.append(f"fill rgba(236,236,232,{alpha:.3f}) circle {x:.1f},{y:.1f} {x + rad:.1f},{y:.1f}")
            x += spacing
            col += 1
        y += spacing
    return "\n".join(lines)


def draw(size, cx, cy, r, out, background, line_w):
    tmp = Path(tempfile.mkdtemp(prefix="lk-mark."))
    s = size
    dots = tmp / "dots.mvg"
    dots.write_text(f"viewbox 0 0 {s} {s}\n" + mvg_dots(cx, cy, r, spacing=r * 0.094, dot_r=r * 0.024, top=cy + r * 0.085))
    hemi = tmp / "hemi.png"
    # Silver hemisphere: an off-centre radial highlight, clipped to the upper half-disk.
    subprocess.run([
        "magick", "-size", f"{2 * r}x{2 * r}",
        "-define", f"gradient:center={int(r * 0.9)},{int(r * 0.3)}",
        "-define", f"gradient:radii={int(r * 1.45)},{int(r * 1.0)}",
        "radial-gradient:#FFFFFE-#757671", "-gamma", "1.5",
        "(", "-size", f"{2 * r}x{2 * r}", "xc:black", "-fill", "white",
        "-draw", f"circle {r},{r} {r},0", "-fill", "black", "-draw", f"rectangle 0,{r} {2 * r},{2 * r}", ")",
        "-alpha", "off", "-compose", "CopyOpacity", "-composite", str(hemi),
    ], check=True)
    laser = f"rectangle {cx - line_w},{cy - r * 0.012:.1f} {cx + line_w},{cy + r * 0.012:.1f}"
    cmd = ["magick"] + background + [
        str(hemi), "-geometry", f"+{cx - r}+{cy - r}", "-compose", "Over", "-composite",
        "-draw", f"@{dots}",
        # Laser line with a soft glow.
        "(", "-size", f"{s}x{s}", "xc:none", "-fill", "rgba(255,255,255,0.9)", "-draw", laser, "-blur", f"0x{r * 0.03:.1f}", ")",
        "-compose", "Screen", "-composite",
        "-fill", "white", "-draw", laser,
    ]
    cmd += [f"PNG32:{out}"]
    subprocess.run(cmd, check=True)
    for f in tmp.iterdir():
        f.unlink()
    tmp.rmdir()


def main():
    if len(sys.argv) < 3 or sys.argv[1] != "launch":
        sys.exit(__doc__)
    out = sys.argv[2]
    s = 360  # 120 pt @3x
    draw(s, 180, 180, 150, out, ["-size", f"{s}x{s}", "xc:none"], line_w=150)


if __name__ == "__main__":
    main()
