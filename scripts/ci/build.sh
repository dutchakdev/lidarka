#!/usr/bin/env bash
# Job `build`: compiles the portable core for macOS and the app for a generic iOS device
# (Debug, unsigned). A quick "does it compile" gate; it uploads and signs nothing.
#   bash scripts/ci/build.sh
LK_JOB=build
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

lk_check_xcode
lk_load_ids
lk_generate

lk_log "swift build: Packages/LidarkaCore (macOS)"
swift build --package-path Packages/LidarkaCore --scratch-path "$LK_OUT/swiftpm"

lk_log "xcodebuild build: Lidarka, generic iOS device, Debug, unsigned"
xcodebuild build -quiet \
  -project Lidarka.xcodeproj -scheme Lidarka -configuration Debug \
  -destination "generic/platform=iOS" -derivedDataPath "$LK_DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO

lk_log "OK"
