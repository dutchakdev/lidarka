"""Core ML feasibility for S-AI-1 on Linux: Prompt Depth Anything ViT-S → ML Program (FP16).

    uv run --group coreml convert_coreml.py [--model vits] [--size 1008x756] [--size 672x504]

For each size: traces the model on the upstream example (public, no capture needed), lists the ops
coremltools cannot convert, converts with two export-only changes that keep the maths — the prompt's
min/max via amin/amax instead of torch.quantile(0)/(1), and DINOv2's position embedding interpolated
once for the fixed size (bicubic is not convertible) — and reports the package's size, inputs, outputs
and op histogram. The .mlpackage goes to ~/.cache/lidarka-ml/coreml (never the repository).
Prediction needs Core ML, i.e. macOS or a device: that is phase B.
"""

from __future__ import annotations

import argparse
import collections
import time
import types
import warnings
from pathlib import Path

import numpy as np
import torch
from PIL import Image

import common
from refine import fill_missing, parse_size


class Export(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, image, prompt_depth):
        return self.model(image, prompt_depth)


def example_inputs(size: tuple[int, int]) -> tuple[torch.Tensor, torch.Tensor]:
    """Upstream's public example (an iPhone frame and its ARKit depth), resized like refine.py."""
    folder = common.upstream_dir() / "assets" / "example_images"
    image = Image.open(folder / "image.jpg").convert("RGB").resize(size, Image.Resampling.BOX)
    depth = np.asarray(Image.open(folder / "arkit_depth.png")).astype(np.float32) / 1000.0
    rgb = torch.from_numpy(np.asarray(image, dtype=np.float32) / 255.0).permute(2, 0, 1)[None]
    return rgb, torch.from_numpy(fill_missing(depth))[None, None]


def unsupported_ops(traced) -> list[str]:
    from coremltools.converters.mil.frontend.torch.torch_op_registry import _TORCH_OPS_REGISTRY

    missing = set()
    for node in traced.inlined_graph.nodes():
        kind = node.kind()
        if not kind.startswith("aten::"):
            continue
        name = kind[len("aten::"):].lower()  # aten::Int is registered as "int"
        if name not in _TORCH_OPS_REGISTRY and name.rstrip("_") not in _TORCH_OPS_REGISTRY:
            missing.add(name)
    return sorted(missing)


def make_exportable(model, image, prompt) -> None:
    """The two export-only changes (same outputs, see main)."""

    def normalize(self, prompt_depth):
        batch = prompt_depth.shape[0]
        flat = prompt_depth.reshape(batch, -1)
        low = flat.amin(dim=1, keepdim=True)[:, :, None, None]
        high = flat.amax(dim=1, keepdim=True)[:, :, None, None]
        return (prompt_depth - low) / (high - low), low, high

    model.normalize = types.MethodType(normalize, model)
    vit = model.pretrained
    original = vit.interpolate_pos_encoding
    cache: dict[tuple[int, int], torch.Tensor] = {}

    def interpolate(x, w, h):
        key = (int(w), int(h))
        if key not in cache:
            cache[key] = original(x, w, h).detach()
        return cache[key]

    vit.interpolate_pos_encoding = interpolate
    with torch.inference_mode():
        model(image, prompt)  # fills the cache outside the trace: the embedding becomes a constant


def op_histogram(mlmodel) -> collections.Counter:
    counts: collections.Counter = collections.Counter()
    spec = mlmodel.get_spec()

    def walk(block):
        for operation in block.operations:
            counts[operation.type] += 1
            for nested in operation.blocks:
                walk(nested)

    for function in spec.mlProgram.functions.values():
        for block in function.block_specializations.values():
            walk(block)
    return counts


def folder_size(path: Path) -> int:
    return sum(f.stat().st_size for f in path.rglob("*") if f.is_file())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--model", choices=sorted(common.MODELS), default="vits")
    parser.add_argument("--size", type=parse_size, action="append", help="WxH, repeatable (default 1008x756 and 672x504)")
    parser.add_argument("--out", type=Path, default=common.CACHE / "coreml")
    args = parser.parse_args()

    import coremltools as ct

    warnings.filterwarnings("ignore", category=torch.jit.TracerWarning)

    sizes = args.size or [(1008, 756), (672, 504)]
    args.out.mkdir(parents=True, exist_ok=True)
    print(f"coremltools {ct.__version__} · torch {torch.__version__} · model {common.MODELS[args.model].repo}@{common.MODELS[args.model].revision[:12]}")
    for width, height in sizes:
        print(f"\n== {width}x{height}")
        model = common.load_model(args.model)
        image, prompt = example_inputs((width, height))
        with torch.inference_mode():
            reference = model(image, prompt)
        traced = torch.jit.trace(Export(model).eval(), (image, prompt), check_trace=False)
        print(f"as is: ops coremltools cannot convert: {', '.join(unsupported_ops(traced)) or 'none'}")

        make_exportable(model, image, prompt)
        with torch.inference_mode():
            patched = model(image, prompt)
        print(f"export changes: max |Δ| vs upstream {float((patched - reference).abs().max()) * 1000:.4f} mm (fp32, torch)")

        traced = torch.jit.trace(Export(model).eval(), (image, prompt), check_trace=False)
        missing = unsupported_ops(traced)
        print(f"after export changes: ops coremltools cannot convert: {', '.join(missing) or 'none'}")
        start = time.perf_counter()
        try:
            mlmodel = ct.convert(
                traced,
                inputs=[
                    ct.ImageType(name="image", shape=(1, 3, height, width), scale=1 / 255.0, color_layout=ct.colorlayout.RGB),
                    ct.TensorType(name="prompt_depth", shape=(1, 1, 192, 256), dtype=np.float32),
                ],
                outputs=[ct.TensorType(name="depth")],
                convert_to="mlprogram",
                compute_precision=ct.precision.FLOAT16,
                minimum_deployment_target=ct.target.iOS17,
            )
        except Exception as error:  # noqa: BLE001
            print(f"conversion failed: {type(error).__name__}: {str(error).splitlines()[0]}")
            continue
        seconds = time.perf_counter() - start
        path = args.out / f"PromptDA-{args.model}-{width}x{height}-fp16.mlpackage"
        mlmodel.short_description = f"Prompt Depth Anything {args.model} (Apache-2.0), {width}x{height}, FP16 (Lidarka spike S-AI-1)"
        mlmodel.save(str(path))
        spec = mlmodel.get_spec()
        histogram = op_histogram(mlmodel)
        print(f"converted in {seconds:.1f} s → {path} ({folder_size(path) / 1e6:.1f} MB)")
        for feature in spec.description.input:
            print(f"  input  {feature.name}: {feature.type.WhichOneof('Type')} {describe(feature)}")
        for feature in spec.description.output:
            print(f"  output {feature.name}: {feature.type.WhichOneof('Type')} {describe(feature)}")
        print(f"  {sum(histogram.values())} ops: " + ", ".join(f"{name} {count}" for name, count in histogram.most_common(12)))


def describe(feature) -> str:
    kind = feature.type.WhichOneof("Type")
    if kind == "imageType":
        return f"{feature.type.imageType.width}x{feature.type.imageType.height} RGB"
    if kind == "multiArrayType":
        return "x".join(str(d) for d in feature.type.multiArrayType.shape) or "(shape set at runtime)"
    return ""


if __name__ == "__main__":
    main()
