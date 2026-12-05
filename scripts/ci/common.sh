# Shared setup for the Mac jobs (build.sh, test.sh, testflight.sh). Sourced, never run.
# The jobs run in a checkout's root on a Mac with the pinned Xcode (config/xcode-version),
# XcodeGen and Node: locally, or on a build Mac through scripts/remote-xcode (docs/dev/remote-builds.md).
# - LK_OUT: where a job writes (default build/ci, git-ignored); LK_DERIVED_DATA: its DerivedData
#   (default $LK_OUT/DerivedData; the remote runner points it into its own build root).
set -euo pipefail

LK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$LK_ROOT"
# Homebrew's tools (xcodegen, node) for a non-login shell such as a LaunchAgent's.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

LK_OUT="${LK_OUT:-$LK_ROOT/build/ci}"
LK_DERIVED_DATA="${LK_DERIVED_DATA:-$LK_OUT/DerivedData}"
# The test simulator: Lidarka's own, so it never shares a device with another project's jobs.
LK_SIM_NAME="${LK_SIM_NAME:-LK iPhone 18 Pro Max}"
LK_SIM_TYPE="${LK_SIM_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max}"
LK_SIM_RUNTIME="${LK_SIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"

lk_log() { echo "${LK_JOB:-ci}: $*"; }
lk_die() {
  echo "${LK_JOB:-ci}: $*" >&2
  exit 1
}

# The pinned Xcode, exactly (config/xcode-version): a build never runs on another one.
lk_check_xcode() {
  local want have
  want="$(tr -d '[:space:]' <config/xcode-version)"
  have="$(xcodebuild -version 2>/dev/null | awk 'NR == 1 { print $2 }')"
  [ "$have" = "$want" ] || lk_die "Xcode ${have:-<none>} is selected, config/xcode-version pins $want"
  command -v xcodegen >/dev/null || lk_die "xcodegen is not on PATH (brew install xcodegen)"
  command -v node >/dev/null || lk_die "node is not on PATH (brew install node)"
}

# The official ids (config/app-ids.conf), then a fork's own (config/app-ids.local.conf), exported
# for `xcodegen generate`, which expands ${LK_BUNDLE_ID} and ${LK_TEAM_ID} in project.yml.
lk_load_ids() {
  set -a
  # shellcheck source=../../config/app-ids.conf
  source config/app-ids.conf
  if [ -f config/app-ids.local.conf ]; then source config/app-ids.local.conf; fi
  set +a
  [ -n "${LK_BUNDLE_ID:-}" ] || lk_die "LK_BUNDLE_ID is empty (config/app-ids.conf)"
}

lk_generate() {
  lk_log "xcodegen generate"
  xcodegen generate --spec project.yml --quiet
}

# The UDID of Lidarka's test simulator, created on first use.
lk_simulator() {
  local udid
  udid="$(xcrun simctl list devices --json | LK_SIM_NAME="$LK_SIM_NAME" LK_SIM_RUNTIME="$LK_SIM_RUNTIME" node -e '
    let input = "";
    process.stdin.on("data", (chunk) => (input += chunk)).on("end", () => {
      const devices = JSON.parse(input).devices[process.env.LK_SIM_RUNTIME] ?? [];
      const found = devices.find((d) => d.name === process.env.LK_SIM_NAME && d.isAvailable);
      process.stdout.write(found ? found.udid : "");
    });')"
  if [ -z "$udid" ]; then
    udid="$(xcrun simctl create "$LK_SIM_NAME" "$LK_SIM_TYPE" "$LK_SIM_RUNTIME")" ||
      lk_die "could not create the simulator \"$LK_SIM_NAME\" ($LK_SIM_RUNTIME): is that runtime installed?"
    echo "${LK_JOB:-ci}: created the simulator \"$LK_SIM_NAME\" ($udid)" >&2
  fi
  echo "$udid"
}
