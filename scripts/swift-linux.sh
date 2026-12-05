#!/usr/bin/env bash
# Builds and tests the portable core (Packages/LidarkaCore) on the Linux dev host, in the official
# Swift image pinned to the Swift of the pinned Xcode (config/xcode-version → Swift 6.4.2).
#   scripts/swift-linux.sh test        # swift test
#   scripts/swift-linux.sh build       # swift build
#   scripts/swift-linux.sh <args…>     # any swift subcommand
# Docker is used because swift.org's Linux toolchains target Ubuntu/Debian/Fedora libraries that a
# rolling distribution may not ship. The container runs as the caller's uid, so .build stays theirs.
set -euo pipefail

LK_SWIFT_IMAGE="${LK_SWIFT_IMAGE:-swift:6.4.2}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ $# -gt 0 ] || set -- test

exec docker run --rm \
  --user "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  -v "$root/Packages/LidarkaCore:/work" \
  -w /work \
  "$LK_SWIFT_IMAGE" \
  swift "$@" --scratch-path /work/.build/linux
