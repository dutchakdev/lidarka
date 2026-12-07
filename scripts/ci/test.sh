#!/usr/bin/env bash
# Job `test`: every test target once on the Mac (docs/dev/remote-builds.md, «Тести на Mac»):
# - the AI glue's (Packages/LidarkaAI) natively, Vision on the Mac's own Neural Engine; the Simulator
#   runs no Vision model, so they are not in the scheme. It prints the S-AI-2 numbers
#   (docs/spikes/s-ai-2-object-cleanup.md) for four of the ten scans;
# - then the scheme's tests (the app's, with the Metal fusion against the CPU reference, and the
#   packages': ScanCore, MeshCore, FusionCore, DesignTokens, LidarkaUI) on Lidarka's own simulator,
#   which is shut down afterwards (the build Mac is small). FusionCore's heavy synthetic scans
#   (`.tags(.heavy)`) are skipped here: Linux runs them (scripts/swift-linux.sh test), as it runs
#   every portable test.
# --full (`remote-xcode.sh run test --full`) runs everything: the heavy scans and all ten Vision scans.
# The app is built with VERSION as its version (checked in the built app). The Simulator has no
# camera or LiDAR: capture is verified on devices (TestFlight).
#   bash scripts/ci/test.sh [--full]
# The result bundle: $LK_OUT/test-<UTC>.xcresult.
LK_JOB="test"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

full=0
case "${1:-}" in
  --full) full=1 ;;
  "") ;;
  *) echo "usage: test.sh [--full]" >&2; exit 2 ;;
esac

lk_check_xcode
lk_load_ids
lk_generate

if [ "$full" = 1 ]; then
  lk_log "swift test: Packages/LidarkaAI (macOS), every Vision scan"
  LIDARKA_TEST_FULL=1 swift test --package-path Packages/LidarkaAI --scratch-path "$LK_OUT/swiftpm-ai"
else
  lk_log "swift test: Packages/LidarkaAI (macOS)"
  swift test --package-path Packages/LidarkaAI --scratch-path "$LK_OUT/swiftpm-ai"
  # Reaches the tests' process as LIDARKA_SKIP_HEAVY (xcodebuild passes TEST_RUNNER_ variables on).
  export TEST_RUNNER_LIDARKA_SKIP_HEAVY=1
fi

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

if [ "$full" = 1 ]; then
  lk_log "xcodebuild test: scheme Lidarka on \"$LK_SIM_NAME\" ($udid), heavy tests too"
else
  lk_log "xcodebuild test: scheme Lidarka on \"$LK_SIM_NAME\" ($udid), heavy tests skipped (Linux runs them)"
fi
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
# The App Store check's markers, on a build that has the internal tools: each should be found here
# (informational; testflight.sh --appstore requires none).
lk_log "$(lk_internal_markers "$LK_DERIVED_DATA/Build/Products/Debug-iphonesimulator/Lidarka.app")" || true

# `-quiet` hides the tests themselves: print each suite's count from the result bundle, so the log
# shows which tests ran. Informational only: a summary that cannot be read never fails the job.
lk_test_summary() {
  # shellcheck disable=SC2016 # JavaScript in single quotes, not shell
  xcrun xcresulttool get test-results tests --path "$result" --compact 2>/dev/null | node -e '
    let input = "";
    process.stdin.on("data", (chunk) => (input += chunk)).on("end", () => {
      const counts = { ran: 0, passed: 0, skipped: 0 };
      const lines = [];
      const suites = [];
      const leaves = (node) => (node.children ?? []).flatMap((c) => (c.nodeType === "Test Case" ? [c] : leaves(c)));
      // Seconds of a node: durationInSeconds, or its duration text ("12.3s", "1m 2s").
      const seconds = (node) => {
        if (typeof node.durationInSeconds === "number") return node.durationInSeconds;
        const text = String(node.duration ?? "").replace(",", ".");
        const m = /(?:(\d+)m\s*)?([\d.]+)s/.exec(text);
        return m ? Number(m[1] ?? 0) * 60 + Number(m[2]) : null;
      };
      const walk = (node) => {
        if (node.nodeType === "Test Suite" && (node.children ?? []).some((c) => c.nodeType === "Test Case")) {
          const cases = (node.children ?? []).filter((c) => c.nodeType === "Test Case");
          const passed = cases.filter((c) => c.result === "Passed").length;
          const skipped = cases.filter((c) => c.result === "Skipped").length;
          const ran = cases.length - skipped;
          lines.push(`  ${node.name}: ${passed}/${ran} passed${skipped ? `, ${skipped} skipped` : ""}`);
          const total = cases.map(seconds).reduce((sum, s) => (s === null || sum === null ? null : sum + s), 0);
          if (total !== null) suites.push({ name: node.name, total });
        }
        (node.children ?? []).forEach(walk);
      };
      const roots = JSON.parse(input).testNodes ?? [];
      roots.forEach(walk);
      for (const leaf of roots.flatMap(leaves)) {
        if (leaf.result === "Skipped") { counts.skipped += 1; continue; }
        counts.ran += 1;
        if (leaf.result === "Passed") counts.passed += 1;
      }
      const skipped = counts.skipped ? ` (${counts.skipped} skipped: heavy, Linux runs them)` : "";
      console.log(`test: ${counts.passed}/${counts.ran} scheme tests passed${skipped}`);
      console.log(lines.join("\n"));
      // Where the time goes: the slowest suites by the time of their own tests (they overlap in parallel).
      if (suites.length) {
        console.log("test: slowest suites (the sum of the seconds of their tests):");
        suites.sort((a, b) => b.total - a.total).slice(0, 10).forEach((s) => console.log(`  ${s.total.toFixed(1)} s  ${s.name}`));
      }
    });'
}
lk_test_summary || lk_log "(no test summary: xcresulttool could not read $result)"

lk_log "OK ($result)"
