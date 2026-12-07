"""Shared pieces of the S-AI-1 tools (docs/spikes/s-ai-1-depth-refinement.md).

- The pinned upstream: Prompt Depth Anything's code (a git commit) and checkpoints (Hugging Face
  revisions + sha256). Both are fetched into the cache (``~/.cache/lidarka-ml`` or
  ``$LIDARKA_ML_CACHE``), never into the repository.
- Quick LiDAR's raw capture format (docs/dev/quick-lidar.md, ``FusionCore/LidarCaptureFormat.swift``).
- The refined-depth format the Swift evaluator reads (``lidarka-ml-eval``, tools/ml/README.md).
"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np

CACHE = Path(os.environ.get("LIDARKA_ML_CACHE", Path.home() / ".cache" / "lidarka-ml"))

UPSTREAM_URL = "https://github.com/DepthAnything/PromptDA.git"
UPSTREAM_COMMIT = "9161547ca7151e14fcc8f490ad3cc02fa9437483"


@dataclass(frozen=True)
class Checkpoint:
    repo: str
    revision: str
    sha256: str
    encoder: str = "vits"

    @property
    def url(self) -> str:
        return f"https://huggingface.co/{self.repo}/tree/{self.revision}"


# Only the small (ViT-S) checkpoints: Apache-2.0 down the whole chain (the spike doc has the licence
# findings). The large one is not used.
MODELS = {
    "vits": Checkpoint(
        "depth-anything/prompt-depth-anything-vits",
        "bdc8715134ff95362ffd0402748c6f08071bc1e4",
        "51b99fef5e3c467f3ccd12f2f4687220e7f1e88f6a07fe21f7a66adffca2af99",
    ),
    "vits-transparent": Checkpoint(
        "depth-anything/prompt-depth-anything-vits-transparent",
        "9380192c7acb15653561cde3e6505c6c7067a51e",
        "4202b8167c4877f5415a98969f9077ad60447e6424164aa1336fab9e741c15e2",
    ),
}

# Refined depth (refine.py → lidarka-ml-eval).
REFINED_FORMAT = "lidarka-refined-depth"
REFINED_VERSION = 1
REFINED_MANIFEST = "refined.json"


def log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


# MARK: - Upstream code and weights


def upstream_dir() -> Path:
    """PromptDA's repository at the pinned commit (fetched once with git, checked every time)."""
    path = CACHE / "src" / f"PromptDA-{UPSTREAM_COMMIT[:12]}"
    if not (path / "promptda" / "promptda.py").exists():
        log(f"fetching {UPSTREAM_URL} @ {UPSTREAM_COMMIT[:12]} → {path}")
        path.mkdir(parents=True, exist_ok=True)
        git = ["git", "-C", str(path)]
        subprocess.run([*git, "init", "-q"], check=True)
        subprocess.run([*git, "fetch", "-q", "--depth", "1", UPSTREAM_URL, UPSTREAM_COMMIT], check=True)
        subprocess.run([*git, "checkout", "-q", "--detach", "FETCH_HEAD"], check=True)
    head = subprocess.run(
        ["git", "-C", str(path), "rev-parse", "HEAD"], check=True, capture_output=True, text=True
    ).stdout.strip()
    if head != UPSTREAM_COMMIT:
        raise SystemExit(f"{path} is at {head}, expected {UPSTREAM_COMMIT}; delete it to fetch again")
    return path


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        for chunk in iter(lambda: file.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def checkpoint_path(name: str) -> Path:
    """The checkpoint file at its pinned revision, downloaded once and verified by sha256."""
    from huggingface_hub import hf_hub_download

    spec = MODELS[name]
    path = Path(
        hf_hub_download(spec.repo, "model.ckpt", revision=spec.revision, cache_dir=str(CACHE / "hf"))
    )
    actual = sha256(path)
    if actual != spec.sha256:
        raise SystemExit(f"{path}: sha256 {actual}, expected {spec.sha256}")
    return path


def load_model(name: str, device: str = "cpu"):
    """PromptDA with the pinned checkpoint, in eval mode. The state dict is read with
    ``weights_only=True`` (no pickled code)."""
    import torch

    src = str(upstream_dir())
    if src not in sys.path:
        sys.path.insert(0, src)
    from promptda.promptda import PromptDA  # noqa: E402  (pinned upstream)
    from promptda.utils.logger import Log

    Log.log_on = False  # the missing-checkpoint warning below is expected
    spec = MODELS[name]
    model = PromptDA(encoder=spec.encoder, ckpt_path=str(CACHE / "nonexistent"))
    Log.log_on = True
    state = torch.load(checkpoint_path(name), map_location="cpu", weights_only=True)["state_dict"]
    # Lightning saved the network as `pipeline.`; upstream strips 9 characters blindly.
    prefix = "pipeline."
    if not all(key.startswith(prefix) for key in state):
        raise SystemExit("unexpected checkpoint layout")
    model.load_state_dict({key[len(prefix) :]: value for key, value in state.items()})
    return model.to(device).eval()


# MARK: - Quick LiDAR capture


def find_capture(path: str | Path) -> Path:
    """The `capture/` folder inside a capture, scan bundle or unpacked report (like lidarka-replay)."""
    root = Path(path)
    for candidate in (root, root / "capture", root / "scan" / "capture"):
        if (candidate / "lidar" / "session.json").exists():
            return candidate
    raise SystemExit(f"no Quick LiDAR capture in {root} (expected lidar/session.json)")


@dataclass
class Capture:
    root: Path
    info: dict
    records: list[dict]

    @classmethod
    def open(cls, path: str | Path) -> "Capture":
        root = find_capture(path)
        info = json.loads((root / "lidar" / "session.json").read_text())
        # Version 2 marks the depth frames fusion held after a pose jump ("skipFusion"); they are
        # never keyframes, so the tools here read both versions alike.
        if info.get("formatVersion", 0) > 2:
            raise SystemExit(f"capture format {info['formatVersion']} is newer than this tool")
        records = []
        for line in (root / "lidar" / "frames.jsonl").read_bytes().split(b"\n"):
            try:
                record = json.loads(line)
            except ValueError:
                continue  # a half-written last line
            if len(record.get("pose", [])) == 16 and len(record.get("intrinsics", [])) == 4:
                records.append(record)
        return cls(root, info, records)

    @property
    def depth_size(self) -> tuple[int, int]:
        return self.info["depthWidth"], self.info["depthHeight"]

    @property
    def image_size(self) -> tuple[int, int]:
        return self.info["imageWidth"], self.info["imageHeight"]

    def keyframes(self) -> list[dict]:
        return [record for record in self.records if record.get("keyframe")]

    def depth(self, record: dict) -> tuple[np.ndarray, np.ndarray] | None:
        """Depth (float32 metres, 0 = none) and ARKit confidence (uint8), rows top first."""
        width, height = self.depth_size
        count = width * height
        with open(self.root / "lidar" / "depth.bin", "rb") as file:
            file.seek(record["depthOffset"])
            data = file.read(count * 3)
        if len(data) < count * 3:
            return None
        depth = np.frombuffer(data, dtype="<u2", count=count).astype(np.float32) / 1000.0
        confidence = np.frombuffer(data, dtype=np.uint8, count=count, offset=count * 2).copy()
        return depth.reshape(height, width), confidence.reshape(height, width)


def scale_intrinsics(intrinsics, size: tuple[int, int], new_size: tuple[int, int]) -> list[float]:
    """`CameraIntrinsics.scaled` in FusionCore: pixel centres stay pixel centres."""
    fx, fy, cx, cy = intrinsics
    sx, sy = new_size[0] / size[0], new_size[1] / size[1]
    return [fx * sx, fy * sy, (cx + 0.5) * sx - 0.5, (cy + 0.5) * sy - 0.5]


def upright_turns(pose: list[float]) -> int:
    """Quarter turns counter-clockwise (``np.rot90``'s k) that put the world's up at the top of a
    sensor-orientation image (like `KeyframeOrientation` in FusionCore). Column-major camera→world."""
    # World +y in camera axes is the second row of the rotation: (R00.., R01.., R02..)[1].
    up_x, up_y = pose[1], pose[5]  # camera x and y components of world up
    # Image axes: x right, y down, so up points to (up_x, -up_y) on the image.
    if abs(up_x) > abs(up_y):
        return 1 if up_x > 0 else 3
    return 0 if up_y > 0 else 2


# MARK: - Refined depth records


def encode_record(depth: np.ndarray, confidence: np.ndarray) -> bytes:
    """The same layout as a `depth.bin` record: UInt16 LE millimetres (0 = none), then UInt8 confidence."""
    millimetres = np.where(np.isfinite(depth) & (depth > 0), np.round(depth * 1000.0), 0)
    millimetres = np.clip(millimetres, 0, 65535).astype("<u2")
    return millimetres.tobytes() + confidence.astype(np.uint8).tobytes()


def decode_record(data: bytes, width: int, height: int) -> tuple[np.ndarray, np.ndarray]:
    count = width * height
    depth = np.frombuffer(data, dtype="<u2", count=count).astype(np.float32) / 1000.0
    confidence = np.frombuffer(data, dtype=np.uint8, count=count, offset=count * 2)
    return depth.reshape(height, width), confidence.reshape(height, width)


# MARK: - Pictures


def turbo(values: np.ndarray) -> np.ndarray:
    """Google's Turbo colormap (polynomial fit), values 0…1 → uint8 RGB."""
    x = np.clip(values, 0.0, 1.0)[..., None]
    red = (0.13572138, 4.61539260, -42.66032258, 132.13108234, -152.94239396, 59.28637943)
    green = (0.09140261, 2.19418839, 4.84296658, -14.18503333, 4.27729857, 2.82956604)
    blue = (0.10667330, 12.64194608, -60.58204836, 110.36276771, -89.90310912, 27.34824973)
    channels = []
    for c in (red, green, blue):
        channels.append(c[0] + x * (c[1] + x * (c[2] + x * (c[3] + x * (c[4] + x * c[5])))))
    return (np.clip(np.concatenate(channels, axis=-1), 0, 1) * 255).astype(np.uint8)
