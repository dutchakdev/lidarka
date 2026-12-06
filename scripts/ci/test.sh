#!/usr/bin/env bash
# Job `test`: the portable core's tests on macOS (as on Linux) and the AI glue's (Packages/LidarkaAI,
# Vision), then the scheme's tests (the app's and the packages') on Lidarka's own simulator, which is shut down afterwards (the build Mac is small).
# The app is built with VERSION as its version (checked in the built app). The Simulator has no
# camera or LiDAR: capture is verified on devices (TestFlight).
#   bash scripts/ci/test.sh
# The result bundle: $LK_OUT/test-<UTC>.xcresult.
LK_JOB="test"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

lk_check_xcode
lk_load_ids
lk_generate

lk_log "swift test: Packages/LidarkaCore (macOS)"
swift test --package-path Packages/LidarkaCore --scratch-path "$LK_OUT/swiftpm"
# Vision on the Mac's own Neural Engine; it prints the S-AI-2 numbers (docs/spikes/s-ai-2-object-cleanup.md).
lk_log "swift test: Packages/LidarkaAI (macOS)"
swift test --package-path Packages/LidarkaAI --scratch-path "$LK_OUT/swiftpm-ai"

udid="$(lk_simulator)"
trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true' EXIT
result="$LK_OUT/test-$(date -u +%Y%m%dT%H%M%SZ).xcresult"
mkdir -p "$LK_OUT"

# `-quiet` also hides why a test failed: on a failure, print each failing test's issues from the
# result bundle (informational; the job fails with xcodebuild's status either way).
lk_test_failures() {
  [ -d "$result" ] || return 0
  # shellcheck disable=SC2016 # JavaScript in single quotes, not shell
  xcrun xcresulttool get test-results summary --path "$result" --compact 2>/dev/null | node -e '
    let input = "";
    process.stdin.on("data", (chunk) => (input += chunk)).on("end", () => {
      for (const f of JSON.parse(input).testFailures ?? []) {
        console.log(`test: FAILED ${f.testIdentifierString ?? f.testName}: ${f.failureText}`);
      }
    });'
}

lk_log "xcodebuild test: scheme Lidarka on \"$LK_SIM_NAME\" ($udid)"
status=0
xcodebuild test -quiet \
  -project Lidarka.xcodeproj -scheme Lidarka \
  -destination "id=$udid" -derivedDataPath "$LK_DERIVED_DATA" \
  -resultBundlePath "$result" \
  CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$LK_VERSION" || status=$?
if [ "$status" -ne 0 ]; then
  lk_test_failures || lk_log "(no failure details: xcresulttool could not read $result)"
  exit "$status"
fi
lk_check_app_version "$LK_DERIVED_DATA/Build/Products/Debug-iphonesimulator/Lidarka.app"
lk_check_app_commit "$LK_DERIVED_DATA/Build/Products/Debug-iphonesimulator/Lidarka.app"

# `-quiet` hides the tests themselves: print each suite's count from the result bundle, so the log
# shows which tests ran. Informational only: a summary that cannot be read never fails the job.
lk_test_summary() {
  # shellcheck disable=SC2016 # JavaScript in single quotes, not shell
  xcrun xcresulttool get test-results tests --path "$result" --compact 2>/dev/null | node -e '
    let input = "";
    process.stdin.on("data", (chunk) => (input += chunk)).on("end", () => {
      const counts = { all: 0, passed: 0 };
      const lines = [];
      const leaves = (node) => (node.children ?? []).flatMap((c) => (c.nodeType === "Test Case" ? [c] : leaves(c)));
      const walk = (node) => {
        if (node.nodeType === "Test Suite" && (node.children ?? []).some((c) => c.nodeType === "Test Case")) {
          const cases = (node.children ?? []).filter((c) => c.nodeType === "Test Case");
          const passed = cases.filter((c) => c.result === "Passed").length;
          lines.push(`  ${node.name}: ${passed}/${cases.length} passed`);
        }
        (node.children ?? []).forEach(walk);
      };
      const roots = JSON.parse(input).testNodes ?? [];
      roots.forEach(walk);
      for (const leaf of roots.flatMap(leaves)) {
        counts.all += 1;
        if (leaf.result === "Passed") counts.passed += 1;
      }
      console.log(`test: ${counts.passed}/${counts.all} scheme tests passed`);
      console.log(lines.join("\n"));
    });'
}
lk_test_summary || lk_log "(no test summary: xcresulttool could not read $result)"

lk_log "OK ($result)"
