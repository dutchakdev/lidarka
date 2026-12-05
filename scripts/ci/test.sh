#!/usr/bin/env bash
# Job `test`: the portable core's tests on macOS (as on Linux), then the scheme's tests (the app's
# and the core's) on Lidarka's own simulator, which is shut down afterwards (the build Mac is small).
# The Simulator has no camera or LiDAR: capture is verified on devices (TestFlight).
#   bash scripts/ci/test.sh
# The result bundle: $LK_OUT/test-<UTC>.xcresult.
LK_JOB=test
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

lk_check_xcode
lk_load_ids
lk_generate

lk_log "swift test: Packages/LidarkaCore (macOS)"
swift test --package-path Packages/LidarkaCore --scratch-path "$LK_OUT/swiftpm"

udid="$(lk_simulator)"
trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true' EXIT
result="$LK_OUT/test-$(date -u +%Y%m%dT%H%M%SZ).xcresult"
mkdir -p "$LK_OUT"

lk_log "xcodebuild test: scheme Lidarka on \"$LK_SIM_NAME\" ($udid)"
xcodebuild test -quiet \
  -project Lidarka.xcodeproj -scheme Lidarka \
  -destination "id=$udid" -derivedDataPath "$LK_DERIVED_DATA" \
  -resultBundlePath "$result" \
  CODE_SIGNING_ALLOWED=NO

lk_log "OK ($result)"
