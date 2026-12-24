#!/usr/bin/env bash
# Job `screens`: App Store and design-review screenshots (docs/dev/screenshots.md). Builds the app and
# the LidarkaScreenshots UI tests once, runs them on Lidarka's own iPhone 18 Pro Max and iPad Pro
# 13-inch simulators (status bar pinned to 9:41, full signal and battery), exports each run's
# attachments as <name>.png and checks every picture's size. The simulators are shut down afterwards.
# Not part of `test`: only this job runs the UI tests.
#   bash scripts/ci/screens.sh
# Output: $LK_SCREENS_OUT (default build/screens/<UTC>, git-ignored): the PNGs, named
# <device>-<locale>-<appearance>-<screen>[-supporter][-noai].png (-noai: the 1.0 variant without AI
# cleanup), and sizes.tsv. Result bundles:
# $LK_OUT/screens-<UTC>-<device>.xcresult. Exit 1 when a test failed, a picture is missing or a size
# is not the device's (the PNGs that were made stay, for a look).
LK_JOB="screens"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
out="${LK_SCREENS_OUT:-$LK_ROOT/build/screens/$stamp}"

lk_check_xcode
lk_load_ids
lk_generate
mkdir -p "$out" "$LK_OUT"

iphone="$(lk_simulator)"
ipad="$(lk_simulator "$LK_IPAD_SIM_NAME" "$LK_IPAD_SIM_TYPE")"
trap 'xcrun simctl shutdown "$iphone" >/dev/null 2>&1 || true; xcrun simctl shutdown "$ipad" >/dev/null 2>&1 || true' EXIT

lk_log "xcodebuild build-for-testing: scheme LidarkaScreenshots"
xcodebuild build-for-testing -quiet \
  -project Lidarka.xcodeproj -scheme LidarkaScreenshots \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$LK_DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$LK_VERSION"
lk_check_app_version "$LK_DERIVED_DATA/Build/Products/Debug-iphonesimulator/Lidarka.app"

# lk_boot <udid>: booted, and the status bar as App Store screenshots show it.
lk_boot() {
  xcrun simctl boot "$1" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl status_bar "$1" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName "" --batteryState charged --batteryLevel 100 ||
    lk_log "warning: the status bar of $1 could not be pinned"
}

# lk_collect <result bundle> <device>: the run's attachments as <name>.png in $out, by the names the
# tests gave them (manifest.json's suggestedHumanReadableName, without the `_<n>_<UUID>` xcresulttool
# adds). Prints how many.
lk_collect() {
  local export="$LK_OUT/screens-export-$2"
  rm -rf "$export"
  mkdir -p "$export"
  xcrun xcresulttool export attachments --path "$1" --output-path "$export" --filter "*.png" >/dev/null
  # shellcheck disable=SC2016 # JavaScript in single quotes, not shell
  node -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const [from, to] = process.argv.slice(1);
    let copied = 0;
    for (const test of JSON.parse(fs.readFileSync(path.join(from, "manifest.json"), "utf8"))) {
      for (const a of test.attachments ?? []) {
        const match = /^([a-z0-9-]+?)(?:_\d+_[0-9A-Fa-f-]{36})?\.png$/.exec(a.suggestedHumanReadableName ?? "");
        if (!match) {
          console.error(`screens: skipped an attachment named ${JSON.stringify(a.suggestedHumanReadableName)}`);
          continue;
        }
        const source = path.join(from, a.exportedFileName ?? "");
        if (!a.exportedFileName || !fs.existsSync(source)) continue;
        fs.copyFileSync(source, path.join(to, `${match[1]}.png`));
        copied += 1;
      }
    }
    console.log(copied);
  ' "$export" "$out"
  rm -rf "$export"
}

status=0
# device token, UDID, expected size (portrait). On the iPad the tests also shoot landscape.
for spec in "iphone69 $iphone 1320x2868" "ipad13 $ipad 2064x2752"; do
  read -r device udid size <<<"$spec"
  result="$LK_OUT/screens-$stamp-$device.xcresult"
  lk_log "booting \"$device\" ($udid)"
  lk_boot "$udid"
  lk_log "xcodebuild test-without-building: LidarkaScreenshots on $device"
  rc=0
  TEST_RUNNER_LK_SCREENS_DEVICE="$device" xcodebuild test-without-building -quiet \
    -project Lidarka.xcodeproj -scheme LidarkaScreenshots \
    -destination "id=$udid" -derivedDataPath "$LK_DERIVED_DATA" \
    -resultBundlePath "$result" \
    CODE_SIGNING_ALLOWED=NO MARKETING_VERSION="$LK_VERSION" || rc=$?
  if [ "$rc" -ne 0 ]; then
    lk_log "the tests on $device failed (exit $rc)"
    status=1
  fi
  if [ -d "$result" ]; then
    lk_log "$device: $(lk_collect "$result" "$device") screenshots"
  else
    lk_log "$device: no result bundle"
    status=1
  fi
  xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
done

# Every picture's size from its PNG header, against its device's: portrait, or turned for landscape.
# shellcheck disable=SC2016 # JavaScript in single quotes, not shell
node -e '
  const fs = require("node:fs");
  const path = require("node:path");
  const dir = process.argv[1];
  const sizes = { iphone69: [1320, 2868], ipad13: [2064, 2752] };
  // As built: 17 screens + 4 supporter screens × uk/en × light/dark, and on the iPad one landscape
  // each; without AI (-noai): 7 screens × uk/en, light. The AI screens (ai, versions: 2 supporter
  // screens, 8 on the iPhone, 10 on the iPad) only when the build has AI cleanup: all or none.
  const expected = { iphone69: 84 + 14, ipad13: 105 + 14 };
  const expectedAI = { iphone69: 8, ipad13: 10 };
  const isAI = (name) => /-(ai|versions)-supporter\.png$/.test(name);
  const rows = ["name\twidth\theight\tok"];
  const counts = {};
  const aiCounts = {};
  let bad = 0;
  for (const name of fs.readdirSync(dir).filter((n) => n.endsWith(".png")).sort()) {
    const b = fs.readFileSync(path.join(dir, name));
    const png = b.length > 24 && b.readUInt32BE(0) === 0x89504e47 && b.toString("latin1", 12, 16) === "IHDR";
    const [w, h] = png ? [b.readUInt32BE(16), b.readUInt32BE(20)] : [0, 0];
    const device = name.split("-")[0];
    const landscape = name.startsWith(`${device}-landscape-`);
    const want = sizes[device];
    const ok = !!want && (landscape ? w === want[1] && h === want[0] : w === want[0] && h === want[1]);
    if (!ok) bad += 1;
    if (isAI(name)) aiCounts[device] = (aiCounts[device] ?? 0) + 1;
    else counts[device] = (counts[device] ?? 0) + 1;
    rows.push(`${name}\t${w}\t${h}\t${ok ? "yes" : "NO"}`);
  }
  fs.writeFileSync(path.join(dir, "sizes.tsv"), `${rows.join("\n")}\n`);
  for (const [device, [w, h]] of Object.entries(sizes)) {
    const n = counts[device] ?? 0;
    const ai = aiCounts[device] ?? 0;
    console.log(`screens: ${device}: ${n}/${expected[device]} screenshots and ${ai}/${expectedAI[device]} AI ones (or none), ${w}x${h} expected`);
    if (n !== expected[device] || (ai !== 0 && ai !== expectedAI[device])) bad += 1;
  }
  if (bad > 0) {
    console.log(`screens: ${bad} problem(s): see sizes.tsv`);
    process.exit(1);
  }
' "$out" || status=1

if [ "$status" -ne 0 ]; then
  lk_log "FAILED ($out)"
  exit 1
fi
lk_log "OK ($out)"
