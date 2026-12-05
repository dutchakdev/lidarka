#!/usr/bin/env bash
# Builds and tests the portable core (Packages/LidarkaCore) on the Linux dev host, in the official
# Swift image pinned to the Swift of the pinned Xcode (config/xcode-version → Swift 6.4.2).
#   scripts/swift-linux.sh test        # swift test
#   scripts/swift-linux.sh build       # swift build
#   scripts/swift-linux.sh <args…>     # any swift subcommand, e.g. run -c release lidarka-replay …
# LK_SWIFT_DATA=<folder> mounts that folder at /data (read-write), for tools that read or write
# files outside the package (scripts/diag/replay.sh).
# Docker is used because swift.org's Linux toolchains target Ubuntu/Debian/Fedora libraries that a
# rolling distribution may not ship. The container runs as the caller's uid, so .build stays theirs.
set -euo pipefail

LK_SWIFT_IMAGE="${LK_SWIFT_IMAGE:-swift:6.4.2}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ $# -gt 0 ] || set -- test

# The scratch path goes right after the subcommand: after `run <product>` it would reach the tool.
subcommand="$1"
shift
mounts=(-v "$root/Packages/LidarkaCore:/work")
if [ -n "${LK_SWIFT_DATA:-}" ]; then
  [ -d "$LK_SWIFT_DATA" ] || { echo "swift-linux: LK_SWIFT_DATA is not a folder: $LK_SWIFT_DATA" >&2; exit 2; }
  mounts+=(-v "$(cd "$LK_SWIFT_DATA" && pwd):/data")
fi

exec docker run --rm \
  --user "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  "${mounts[@]}" \
  -w /work \
  "$LK_SWIFT_IMAGE" \
  swift "$subcommand" --scratch-path /work/.build/linux "$@"
