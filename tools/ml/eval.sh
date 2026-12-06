#!/usr/bin/env bash
# Runs lidarka-ml-eval (Packages/LidarkaCore, release) in the Swift image on the Linux host, like
# scripts/diag/replay.sh: the capture, the refined folder and the output folder must share one parent
# folder, which is mounted at /data.
#   tools/ml/eval.sh <data folder> <capture> <refined> <out> [lidarka-ml-eval options…]
# <capture>, <refined> and <out> are relative to <data folder>, e.g.
#   tools/ml/eval.sh reports Lidarka-report-…/scan/capture s-ai-1/refined-vits s-ai-1/eval --voxels 0.015,0.008
set -euo pipefail

[ $# -ge 4 ] || { echo "usage: tools/ml/eval.sh <data folder> <capture> <refined> <out> [options…]" >&2; exit 2; }
data="$1" capture="$2" refined="$3" out="$4"
shift 4
[ -d "$data" ] || { echo "eval: not a folder: $data" >&2; exit 2; }
mkdir -p "$data/$out"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

LK_SWIFT_DATA="$data" exec "$root/scripts/swift-linux.sh" run -c release lidarka-ml-eval \
  "/data/$capture" --refined "/data/$refined" --out "/data/$out" "$@"
