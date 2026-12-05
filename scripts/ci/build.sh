#!/usr/bin/env bash
# Job `build`: compiles the portable core for macOS and the app for a generic iOS device
# (Debug, unsigned), with VERSION as its version (checked in the built app). A quick "does it
# compile" gate; it uploads and signs nothing.
#   bash scripts/ci/build.sh
LK_JOB="build"
# shellcheck source-path=SCRIPTDIR source=common.sh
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
  CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$LK_VERSION"
lk_check_app_version "$LK_DERIVED_DATA/Build/Products/Debug-iphoneos/Lidarka.app"
lk_check_app_commit "$LK_DERIVED_DATA/Build/Products/Debug-iphoneos/Lidarka.app"

lk_log "OK"
