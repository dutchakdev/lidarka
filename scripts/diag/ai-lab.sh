#!/usr/bin/env bash
# Replays an AI cleanup lab run on Linux (docs/dev/diagnostics.md, «AI cleanup lab»): `ObjectCleanup`
# again with the masks, mesh, options and target the phone saved in capture/ai-lab/<run>/, on the
# capture's keyframes and LiDAR. Prints the device's text, the replay's report (target, skip reasons,
# consensus, outcome) and a line per keyframe; writes kept.ply, dropped.ply and masks.png (the masks'
# contact sheet, the focus marked) into <run>/replay/. A space lab run (`<time>-space`, spike S-AI-3)
# replays `SpaceCleanup` the same way: people, planes, holes and debris against the device's numbers;
# cleaned.ply, removed.ply, filled.ply and labels.ply into <run>/replay/.
#   scripts/diag/ai-lab.sh <report | scan | capture folder> [<run>] [lidarka-cleanup options]
# <run>: a folder name under ai-lab/ (e.g. 20261206T141203Z); the newest without it. Options go to
# lidarka-cleanup: --min-subject-share 0.4, --seed-share 0.6, --focus-search-radius 0.25,
# --keep-people, --no-depth, --tap x,y,z, --out-dir /data/…; for a space run --no-labels,
# --no-depth, --tolerance 0.015, --out-dir /data/…
# Runs lidarka-cleanup (release) in the Swift image (scripts/swift-linux.sh) with the folder at /data.
set -euo pipefail

usage="usage: scripts/diag/ai-lab.sh <report | scan | capture folder> [<run>] [lidarka-cleanup options]"
[ $# -ge 1 ] || { echo "$usage" >&2; exit 2; }
folder="$1"
shift
[ -d "$folder" ] || { echo "ai-lab: not a folder: $folder" >&2; exit 2; }
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# The capture inside: a report (scan/capture), a scan bundle (capture) or the capture itself.
if [ -d "$folder/scan/capture" ]; then
  capture="scan/capture"
elif [ -d "$folder/capture/lidar" ]; then
  capture="capture"
elif [ -d "$folder/lidar" ]; then
  capture="."
else
  echo "ai-lab: no capture in $folder (a report needs «Додати сирі дані скану»)" >&2
  exit 1
fi
labs="$folder/$capture/ai-lab"
[ -d "$labs" ] || { echo "ai-lab: no AI cleanup lab runs in $labs: run the lab on the phone, then send the report with this scan's raw data" >&2; exit 1; }
runs="$(find "$labs" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)"
[ -n "$runs" ] || { echo "ai-lab: $labs is empty" >&2; exit 1; }

run=""
if [ $# -ge 1 ] && [[ "$1" != -* ]]; then
  run="$1"
  shift
else
  run="$(printf '%s\n' "$runs" | tail -n 1)"
  count="$(printf '%s\n' "$runs" | wc -l)"
  [ "$count" -le 1 ] || echo "ai-lab: $count runs ($(printf '%s ' $runs)); replaying the newest, $run" >&2
fi
[ -f "$labs/$run/run.json" ] || { echo "ai-lab: no run.json in $labs/$run" >&2; exit 1; }

LK_SWIFT_DATA="$folder" exec "$root/scripts/swift-linux.sh" run -c release lidarka-cleanup \
  --lab-run "/data/$capture/ai-lab/$run" "/data/$capture" "$@"
