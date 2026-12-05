#!/usr/bin/env bash
# Replays a Quick LiDAR capture on Linux (docs/dev/diagnostics.md): FusionCore's CPU reference fuses
# the recorded depth and poses again and prints the mesh's numbers (triangles, bounds, longest edge,
# non-finite vertices) and the pose jumps; writes replay-final.ply and replay-raw.ply into the folder.
#   scripts/diag/replay.sh <report folder | scan folder | capture folder> [--voxel <metres>]
# The folder: a report unpacked by scripts/diag/report.cjs (reports/<name>/, with scan/capture), a scan
# bundle (with capture/) or its capture/ folder. Runs lidarka-replay in the Swift image
# (scripts/swift-linux.sh, release build) with the folder mounted at /data.
set -euo pipefail

[ $# -ge 1 ] || { echo "usage: scripts/diag/replay.sh <report | scan | capture folder> [--voxel <metres>]" >&2; exit 2; }
folder="$1"
shift
[ -d "$folder" ] || { echo "replay: not a folder: $folder" >&2; exit 2; }
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

LK_SWIFT_DATA="$folder" exec "$root/scripts/swift-linux.sh" run -c release lidarka-replay /data \
  --ply /data/replay-final.ply --raw-ply /data/replay-raw.ply "$@"
