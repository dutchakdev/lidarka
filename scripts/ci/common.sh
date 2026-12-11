# Shared setup for the Mac jobs (build.sh, test.sh, screens.sh, testflight.sh, listing.sh, beta.sh). Sourced, never run.
# shellcheck shell=bash source-path=SCRIPTDIR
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
# The test simulator: Lidarka's own, so it never shares a device with another project's jobs. The
# screenshot job (screens.sh) also uses an iPad of its own.
LK_SIM_NAME="${LK_SIM_NAME:-LK iPhone 18 Pro Max}"
LK_SIM_TYPE="${LK_SIM_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max}"
LK_SIM_RUNTIME="${LK_SIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}"
LK_IPAD_SIM_NAME="${LK_IPAD_SIM_NAME:-LK iPad Pro 13-inch}"
LK_IPAD_SIM_TYPE="${LK_IPAD_SIM_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB}"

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
# for `xcodegen generate`, which expands ${LK_BUNDLE_ID} and ${LK_TEAM_ID} in project.yml; then the
# version (lk_load_version).
lk_load_ids() {
  set -a
  # shellcheck source=../../config/app-ids.conf
  source config/app-ids.conf
  # shellcheck source=/dev/null # a fork's own ids, git-ignored
  if [ -f config/app-ids.local.conf ]; then source config/app-ids.local.conf; fi
  set +a
  [ -n "${LK_BUNDLE_ID:-}" ] || lk_die "LK_BUNDLE_ID is empty (config/app-ids.conf)"
  lk_load_version
  lk_load_commit
}

# The commit being built: HEAD's short hash, exported as LK_COMMIT, which project.yml's Info.plist key
# LidarkaCommit expands (the developer report's header, About in internal builds:
# docs/dev/diagnostics.md). "unknown" outside a git checkout; a build made without these scripts
# carries no hash and the app says "unknown" too.
lk_load_commit() {
  LK_COMMIT="$(git rev-parse --short=7 HEAD 2>/dev/null)" || LK_COMMIT=""
  [[ $LK_COMMIT =~ ^[0-9a-f]{7,40}$ ]] || LK_COMMIT="unknown"
  export LK_COMMIT
  lk_log "commit $LK_COMMIT"
}

# lk_check_app_commit <app>: the built app's LidarkaCommit, logged. A mismatch is a warning only: the
# commit is for diagnostics and never a reason to stop a build.
lk_check_app_commit() {
  local have
  have="$(/usr/libexec/PlistBuddy -c "Print :LidarkaCommit" "$1/Info.plist" 2>/dev/null)" || have="<missing>"
  if [ "$have" = "$LK_COMMIT" ]; then
    lk_log "$(basename "$1") is commit $have (LidarkaCommit)"
  else
    lk_log "warning: $(basename "$1") carries LidarkaCommit $have, HEAD is $LK_COMMIT"
  fi
}

# The version: VERSION, the single source (docs/dev/releasing.md), one line of MAJOR.MINOR.PATCH,
# digits only (CFBundleShortVersionString takes no pre-release suffix). Exported as LK_VERSION, which
# project.yml's MARKETING_VERSION expands; every xcodebuild also gets MARKETING_VERSION="$LK_VERSION".
LK_VERSION_RE='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
lk_load_version() {
  [ -f VERSION ] || lk_die "VERSION is missing (docs/dev/releasing.md)"
  LK_VERSION="$(cat VERSION)"
  [[ $LK_VERSION =~ $LK_VERSION_RE ]] || lk_die "VERSION does not hold one line of MAJOR.MINOR.PATCH (digits only)"
  export LK_VERSION
  lk_log "version $LK_VERSION (VERSION)"
}

# Generates Lidarka.xcodeproj, then checks it carries VERSION and nothing else as MARKETING_VERSION
# (a copy left in project.yml, or an unset LK_VERSION, fails here).
# The internal tools (App/Internal, `LIDARKA_INTERNAL`) are in every job's build, as TestFlight's,
# unless LK_APPSTORE=1 (`testflight.sh --appstore`): then project.yml's ${LK_INTERNAL_CONDITION} is
# empty, and a generated project that still names LIDARKA_INTERNAL fails here (docs/dev/releasing.md).
lk_generate() {
  local found
  if [ "${LK_APPSTORE:-}" = 1 ]; then
    export LK_INTERNAL_CONDITION=""
    lk_log "xcodegen generate (App Store: without the internal tools)"
  else
    export LK_INTERNAL_CONDITION="LIDARKA_INTERNAL"
    lk_log "xcodegen generate"
  fi
  xcodegen generate --spec project.yml --quiet
  found="$(grep -o 'MARKETING_VERSION = [^;]*;' Lidarka.xcodeproj/project.pbxproj | tr -d '"' | sort -u)"
  [ "$found" = "MARKETING_VERSION = $LK_VERSION;" ] ||
    lk_die "the generated project's MARKETING_VERSION is not VERSION's $LK_VERSION (found: $(printf '%s' "$found" | tr '\n' ' ')): project.yml must take it from \${LK_VERSION}"
  if [ "${LK_APPSTORE:-}" = 1 ] && grep -q LIDARKA_INTERNAL Lidarka.xcodeproj/project.pbxproj; then
    lk_die "App Store build refused: the generated project still sets LIDARKA_INTERNAL (project.yml must take it from \${LK_INTERNAL_CONDITION} only): nothing built"
  fi
}

# lk_asc_env: the App Store Connect key for testflight.sh, listing.sh and beta.sh: ASC_KEY_ID, ASC_ISSUER_ID,
# ASC_KEY_PATH; when any is unset, $LK_ASC_ENV_FILE is sourced (default ~/.appstoreconnect/lidarka.env,
# on the build Mac only). They stay shell variables, out of every child's environment (a job hands
# them over per command), and lk_mask hides each of them in output.
lk_asc_env() {
  local env_file name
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
}

# lk_mask: replaces every value of the key (lk_asc_env) in a stream with <masked> (xcodebuild echoes
# its command line; nothing else should name them, and this makes sure).
lk_mask() {
  LK_MASK_1="$ASC_KEY_PATH" LK_MASK_2="$ASC_ISSUER_ID" LK_MASK_3="$ASC_KEY_ID" node -e '
    const values = [process.env.LK_MASK_1, process.env.LK_MASK_2, process.env.LK_MASK_3].filter(Boolean);
    const lines = require("node:readline").createInterface({ input: process.stdin, crlfDelay: Infinity });
    lines.on("line", (line) => {
      for (const value of values) line = line.split(value).join("<masked>");
      process.stdout.write(line + "\n");
    });'
}

# lk_internal_markers <app>: what of the internal tools the app's own code carries
# (scripts/release/internal-scan.cjs), one line; exit 1 when it carries any, 0 when none, 2 when the
# app cannot be read.
lk_internal_markers() {
  node scripts/release/internal-scan.cjs "$1"
}

# lk_check_app_version <app>: the built app's CFBundleShortVersionString is VERSION's.
lk_check_app_version() {
  local have
  have="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Info.plist" 2>/dev/null)" || have="<missing>"
  [ "$have" = "$LK_VERSION" ] || lk_die "$1 carries version $have, VERSION says $LK_VERSION"
  lk_log "$(basename "$1") is version $have (CFBundleShortVersionString = VERSION)"
}

# lk_simulator [<name> <device type>]: the UDID of one of Lidarka's simulators (default: the test
# simulator), created on first use.
lk_simulator() {
  local udid name="${1:-$LK_SIM_NAME}" type="${2:-$LK_SIM_TYPE}"
  udid="$(xcrun simctl list devices --json | LK_SIM_NAME="$name" LK_SIM_RUNTIME="$LK_SIM_RUNTIME" node -e '
    let input = "";
    process.stdin.on("data", (chunk) => (input += chunk)).on("end", () => {
      const devices = JSON.parse(input).devices[process.env.LK_SIM_RUNTIME] ?? [];
      const found = devices.find((d) => d.name === process.env.LK_SIM_NAME && d.isAvailable);
      process.stdout.write(found ? found.udid : "");
    });')"
  if [ -z "$udid" ]; then
    udid="$(xcrun simctl create "$name" "$type" "$LK_SIM_RUNTIME")" ||
      lk_die "could not create the simulator \"$name\" ($LK_SIM_RUNTIME): is that runtime installed?"
    echo "${LK_JOB:-ci}: created the simulator \"$name\" ($udid)" >&2
  fi
  echo "$udid"
}
