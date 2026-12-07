#!/usr/bin/env bash
# Job `testflight`: archives the app (Release) with cloud-managed signing through the App Store
# Connect API key, uploads it to App Store Connect and waits until the build is VALID. It never
# submits for review, adds testers or changes App Store metadata.
#   bash scripts/ci/testflight.sh [--build-number <n>] [--no-wait] [--appstore] [--check]
# - Internal tools (App/Internal, `LIDARKA_INTERNAL`): in by default, as every TestFlight build for
#   the team has them. --appstore (or LK_APPSTORE=1) makes the build an App Store candidate: the project
#   is generated without the flag, and the job fails, uploading nothing, if the generated project still
#   names it or the archived app carries any internal tool (scripts/release/internal-scan.cjs).
# - --check: the same path up to the upload, and no further: archive, the archive's checks, then an
#   export signed for App Store distribution written HERE (ExportOptions destination `export`, never
#   `upload`), and the same checks on the exported .ipa (bundle, internal tools, Apple Distribution
#   signature, get-task-allow false). Nothing is uploaded and App Store Connect is only read (the
#   record's id). The job is then `appstore-check` (with --appstore; docs/dev/releasing.md) and its
#   output build/testflight/check-<UTC>/; the .ipa is removed on exit. Ends with `<job>: OK: … nothing
#   uploaded`.
# - Build number (CFBundleVersion): --build-number (the remote dispatcher reserves one, above every
#   number issued), else the UTC minute as YYYYMMDDHHmm. Version (CFBundleShortVersionString): VERSION
#   (docs/dev/releasing.md); TestFlight builds between releases share it.
# - Key: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH; when any is unset, $LK_ASC_ENV_FILE is sourced
#   (default ~/.appstoreconnect/lidarka.env). The key lives on the build Mac only. Its values are
#   kept out of children's environments (xcodebuild gets them as flags) and masked in all output.
# - Before building: the App Store Connect record for LK_BUNDLE_ID must exist (asc.cjs app-id).
#   Before uploading: the archived Info.plist must carry that bundle id, VERSION's version, this build
#   number, ITSAppUsesNonExemptEncryption=false and an icon, and the app its PrivacyInfo.xcprivacy;
#   the log says which internal tools are in it (`internal tools in Lidarka: …`).
# - Output: build/testflight/<n>/ (git-ignored): the masked logs and ExportOptions.plist; the
#   DerivedData and the archive are removed on exit.
set -euo pipefail
LK_JOB="testflight"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

build=""
wait_valid=1
LK_TF_USAGE="usage: testflight.sh [--build-number <n>] [--no-wait] [--appstore] [--check]"
check=0
while [ $# -gt 0 ]; do
  case "$1" in
    --build-number)
      [ $# -ge 2 ] || { echo "$LK_TF_USAGE" >&2; exit 2; }
      build="$2"
      shift
      ;;
    --no-wait) wait_valid=0 ;;
    --appstore) export LK_APPSTORE=1 ;;
    --check) check=1 ;;
    *) echo "$LK_TF_USAGE" >&2; exit 2 ;;
  esac
  shift
done
[ -n "$build" ] || build="$(date -u +%Y%m%d%H%M)"
[[ "$build" =~ ^[0-9]{1,18}$ ]] || { echo "testflight: --build-number must be digits" >&2; exit 2; }
appstore=0
if [ "${LK_APPSTORE:-}" = 1 ]; then appstore=1; fi
# A check uploads nothing (header): its lines say so in their prefix.
if [ "$check" = 1 ]; then
  if [ "$appstore" = 1 ]; then LK_JOB="appstore-check"; else LK_JOB="testflight-check"; fi
fi

lk_check_xcode
lk_load_ids
[ -n "${LK_TEAM_ID:-}" ] || lk_die "LK_TEAM_ID is empty: a TestFlight build needs the signing team"

if [ -z "${ASC_KEY_ID:-}" ] || [ -z "${ASC_ISSUER_ID:-}" ] || [ -z "${ASC_KEY_PATH:-}" ]; then
  env_file="${LK_ASC_ENV_FILE:-$HOME/.appstoreconnect/lidarka.env}"
  [ -r "$env_file" ] || lk_die "ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH are unset and $env_file is not readable"
  # shellcheck disable=SC1090
  source "$env_file"
fi
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH; do
  [ -n "${!name:-}" ] || lk_die "$name is not set"
done
export -n ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH
[ -f "$ASC_KEY_PATH" ] || lk_die "the file ASC_KEY_PATH names does not exist"

asc() { ASC_KEY_ID="$ASC_KEY_ID" ASC_ISSUER_ID="$ASC_ISSUER_ID" ASC_KEY_PATH="$ASC_KEY_PATH" node scripts/ci/asc.cjs "$@"; }
# Replaces every value of the key in a stream with <masked> (xcodebuild echoes its command line).
lk_mask() {
  LK_MASK_1="$ASC_KEY_PATH" LK_MASK_2="$ASC_ISSUER_ID" LK_MASK_3="$ASC_KEY_ID" node -e '
    const values = [process.env.LK_MASK_1, process.env.LK_MASK_2, process.env.LK_MASK_3].filter(Boolean);
    const lines = require("node:readline").createInterface({ input: process.stdin, crlfDelay: Infinity });
    lines.on("line", (line) => {
      for (const value of values) line = line.split(value).join("<masked>");
      process.stdout.write(line + "\n");
    });'
}
LK_TF_SHOW='^\*\* |error:|Signing Identity|Provisioning Profile|Upload|upload|EXPORT|ARCHIVE'
run_masked() {
  local log="$1" codes
  shift
  set +e
  "$@" 2>&1 | lk_mask | tee "$log" | grep --line-buffered -E "$LK_TF_SHOW"
  codes=("${PIPESTATUS[@]}")
  set -e
  [ "${codes[1]}" = 0 ] || { echo "testflight: the mask failed; see $log" >&2; return 1; }
  return "${codes[0]}"
}

lk_log "App Store Connect record for $LK_BUNDLE_ID"
if ! app_id="$(asc app-id "$LK_BUNDLE_ID")"; then
  lk_die "create the App Store Connect app record for $LK_BUNDLE_ID first (docs/dev/remote-builds.md, First TestFlight build)"
fi
[ "$check" = 0 ] || lk_log "App Store Connect record $app_id found (read only: a check uploads nothing)"

if [ "$check" = 1 ]; then
  out="$LK_ROOT/build/testflight/check-$(date -u +%Y%m%dT%H%M%SZ)"
else
  out="$LK_ROOT/build/testflight/$build"
fi
[ ! -e "$out" ] || lk_die "$out exists (build $build was made already): pass another --build-number"
mkdir -p "$out"
derived="$out/DerivedData"
archive="$out/Lidarka.xcarchive"
scrub() {
  local info="$archive/Info.plist" i=0 bundle
  if [ -f "$info" ]; then
    while /usr/libexec/PlistBuddy -c "Print :Distributions:$i" "$info" >/dev/null 2>&1; do
      /usr/libexec/PlistBuddy -c "Delete :Distributions:$i:providerId" "$info" >/dev/null 2>&1
      i=$((i + 1))
    done
  fi
  [ -f "$out/export.log" ] || return 0
  grep -o 'Created bundle at path "[^"]*\.xcdistributionlogs"' "$out/export.log" | sed 's/^Created bundle at path "//; s/"$//' |
    while IFS= read -r bundle; do
      case "$bundle" in
        /var/folders/*/T/*.xcdistributionlogs | /private/var/folders/*/T/*.xcdistributionlogs) rm -rf "$bundle" ;;
        *) echo "testflight: left Xcode's distribution logs at an unexpected path: $bundle" >&2 ;;
      esac
    done
}
cleanup() {
  local status=$?
  set +e
  scrub
  rm -rf "$derived" "$archive"
  # A check's signed .ipa and its unpacked copy never stay (header).
  if [ "$check" = 1 ]; then rm -rf "$out/export" "$out/unpacked"; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' TERM INT HUP

lk_generate
if [ "$appstore" = 1 ] && [ "$check" = 1 ]; then
  lk_log "version $LK_VERSION, build $build of $LK_BUNDLE_ID → $out (App Store candidate, check only: nothing is uploaded)"
elif [ "$appstore" = 1 ]; then
  lk_log "version $LK_VERSION, build $build of $LK_BUNDLE_ID → $out (App Store candidate)"
else
  lk_log "version $LK_VERSION, build $build of $LK_BUNDLE_ID → $out"
fi
auth=(
  -allowProvisioningUpdates
  -authenticationKeyPath "$ASC_KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"
)
lk_log "archiving (Release); full log: $out/archive.log"
if ! run_masked "$out/archive.log" xcodebuild -project Lidarka.xcodeproj -scheme Lidarka -configuration Release \
  -destination "generic/platform=iOS" -derivedDataPath "$derived" -archivePath "$archive" archive \
  "${auth[@]}" DEVELOPMENT_TEAM="$LK_TEAM_ID" CODE_SIGN_STYLE=Automatic \
  MARKETING_VERSION="$LK_VERSION" CURRENT_PROJECT_VERSION="$build"; then
  lk_die "the archive failed; the errors are in $out/archive.log"
fi

plist="$archive/Products/Applications/Lidarka.app/Info.plist"
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || echo "<missing>"; }
bundle_id="$(read_plist CFBundleIdentifier)"
version="$(read_plist CFBundleShortVersionString)"
archived_build="$(read_plist CFBundleVersion)"
encryption="$(read_plist ITSAppUsesNonExemptEncryption)"
icon="$(read_plist CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName)"
lk_log "archived $bundle_id $version ($archived_build), ITSAppUsesNonExemptEncryption=$encryption, icon=$icon"
if [ "$bundle_id" != "$LK_BUNDLE_ID" ] || [ "$version" != "$LK_VERSION" ] || [ "$archived_build" != "$build" ] ||
  [ "$encryption" != false ] || [ "$icon" = "<missing>" ]; then
  lk_die "the archive does not match (want $LK_BUNDLE_ID, version $LK_VERSION from VERSION, build $build, encryption false, an icon): nothing uploaded"
fi
[ -f "$(dirname "$plist")/PrivacyInfo.xcprivacy" ] ||
  lk_die "the archived app has no PrivacyInfo.xcprivacy (App/PrivacyInfo.xcprivacy): nothing uploaded"
# The commit the developer report and About show (LidarkaCommit): logged, never a reason to stop.
lk_check_app_commit "$(dirname "$plist")"
# The internal tools (App/Internal) ship when LIDARKA_INTERNAL is set: in TestFlight builds for the
# team, never in an App Store candidate (docs/release/app-store.md, submission checklist).
markers_rc=0
markers="$(lk_internal_markers "$(dirname "$plist")")" || markers_rc=$?
lk_log "$markers"
if [ "$appstore" = 1 ]; then
  [ "$markers_rc" = 0 ] || lk_die "App Store build refused: the archived app carries internal tools (above): nothing uploaded"
  lk_log "internal tools: excluded (App Store candidate: the project without LIDARKA_INTERNAL, none in the binary)"
elif grep -q LIDARKA_INTERNAL Lidarka.xcodeproj/project.pbxproj; then
  lk_log "internal tools: included (LIDARKA_INTERNAL): TestFlight only, not for App Store review (--appstore builds without)"
else
  lk_log "internal tools: excluded"
fi

if [ "$check" = 1 ]; then
  destination=export
else
  destination=upload
fi
printf '%s\n' \
  '<?xml version="1.0" encoding="UTF-8"?>' \
  '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
  '<plist version="1.0">' \
  '<dict>' \
  '  <key>method</key><string>app-store-connect</string>' \
  "  <key>destination</key><string>$destination</string>" \
  "  <key>teamID</key><string>$LK_TEAM_ID</string>" \
  '  <key>signingStyle</key><string>automatic</string>' \
  '  <key>manageAppVersionAndBuildNumber</key><false/>' \
  '  <key>uploadSymbols</key><true/>' \
  '</dict>' \
  '</plist>' >"$out/ExportOptions.plist"
plutil -lint "$out/ExportOptions.plist" >/dev/null
[ "$(/usr/libexec/PlistBuddy -c "Print :destination" "$out/ExportOptions.plist")" = "$destination" ] ||
  lk_die "ExportOptions.plist does not say destination $destination: nothing exported"

if [ "$check" = 1 ]; then
  # The export the upload would make, signed for App Store distribution, but written here (header).
  lk_log "exporting for App Store distribution, destination export (no upload); full log: $out/export.log"
  if ! run_masked "$out/export.log" xcodebuild -exportArchive -archivePath "$archive" \
    -exportOptionsPlist "$out/ExportOptions.plist" -exportPath "$out/export" "${auth[@]}"; then
    lk_die "the export failed; see $out/export.log: nothing uploaded"
  fi
  ipa="$(find "$out/export" -maxdepth 1 -name '*.ipa' -type f | sed -n 1p)"
  [ -n "$ipa" ] || lk_die "the export wrote no .ipa: nothing uploaded"
  lk_log "exported $(basename "$ipa"), $(($(stat -f %z "$ipa") / 1048576)) MiB"
  mkdir -p "$out/unpacked"
  ditto -x -k "$ipa" "$out/unpacked"
  app="$out/unpacked/Payload/Lidarka.app"
  [ -d "$app" ] || lk_die "the .ipa holds no Payload/Lidarka.app: nothing uploaded"
  plist="$app/Info.plist"
  ipa_line="$(read_plist CFBundleIdentifier) $(read_plist CFBundleShortVersionString) ($(read_plist CFBundleVersion)), ITSAppUsesNonExemptEncryption=$(read_plist ITSAppUsesNonExemptEncryption)"
  lk_log "the .ipa: $ipa_line"
  [ "$ipa_line" = "$LK_BUNDLE_ID $LK_VERSION ($build), ITSAppUsesNonExemptEncryption=false" ] ||
    lk_die "the .ipa does not match the archive: nothing uploaded"
  [ -f "$app/PrivacyInfo.xcprivacy" ] || lk_die "the .ipa has no PrivacyInfo.xcprivacy: nothing uploaded"
  markers_rc=0
  markers="$(lk_internal_markers "$app")" || markers_rc=$?
  lk_log "the .ipa: $markers"
  if [ "$appstore" = 1 ] && [ "$markers_rc" != 0 ]; then
    lk_die "App Store build refused: the .ipa carries internal tools (above): nothing uploaded"
  fi
  authority="$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=//p' | sed -n 1p)"
  lk_log "the .ipa is signed by ${authority:-<nothing>}"
  case "$authority" in
    "Apple Distribution"* | "iPhone Distribution"*) ;;
    *) lk_die "the .ipa is not signed for distribution: nothing uploaded" ;;
  esac
  codesign -d --entitlements - --xml "$app" >"$out/unpacked/entitlements.plist" 2>/dev/null ||
    lk_die "the .ipa's entitlements cannot be read: nothing uploaded"
  task_allow="$(/usr/libexec/PlistBuddy -c "Print :get-task-allow" "$out/unpacked/entitlements.plist" 2>/dev/null)" ||
    task_allow="<missing>"
  lk_log "the .ipa's get-task-allow: $task_allow"
  [ "$task_allow" != true ] || lk_die "the .ipa allows a debugger (get-task-allow true): nothing uploaded"
  lk_log "OK: version $LK_VERSION, build $build checked through the export; nothing uploaded (a check)"
  exit 0
fi

lk_log "exporting and uploading to App Store Connect; full log: $out/export.log"
if ! run_masked "$out/export.log" xcodebuild -exportArchive -archivePath "$archive" \
  -exportOptionsPlist "$out/ExportOptions.plist" -exportPath "$out/export" "${auth[@]}"; then
  if grep -q "Cloud signing permission error" "$out/export.log"; then
    echo "testflight: the key may not use cloud-managed distribution certificates (403): it needs the Admin role. Nothing was uploaded." >&2
  fi
  lk_die "the export or upload failed; see $out/export.log"
fi
lk_log "uploaded build $build"

if [ "$wait_valid" = 1 ]; then
  lk_log "waiting until App Store Connect reads build $build VALID"
  asc wait "$app_id" "$build" 3600
fi
lk_log "OK: build $build"
