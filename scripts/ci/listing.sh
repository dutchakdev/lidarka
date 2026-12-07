#!/usr/bin/env bash
# Job `listing`: the App Store listing (config/app-store/) into App Store Connect, through
# scripts/ci/asc-listing.cjs (docs/release/app-store.md). Never submits, releases, attaches a build or
# touches TestFlight.
#   bash scripts/ci/listing.sh plan|apply [--variant ai|noai] [--screens <dir>]
# - plan: what differs, read only; apply: makes App Store Connect match (run again: no changes).
# - --variant: default ReleaseScope.current.aiProcessing (`ai` while it is on).
# - --screens: a `screens` run's folder with the store screenshots and the purchase's review
#   screenshot (the remote dispatcher passes ~/lk-build/screens/<run-id>).
# - Key: as testflight.sh (lk_asc_env): ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, else
#   ~/.appstoreconnect/lidarka.env; handed to node for this one command, every value masked in the output.
# - Ends with `asc-listing: OK: plan …` / `asc-listing: OK: apply …`; exit 1 on a problem in the
#   listing (nothing sent) or an App Store Connect error.
set -euo pipefail
LK_JOB="listing"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

LK_LISTING_USAGE="usage: listing.sh plan|apply [--variant ai|noai] [--screens <dir>]"
case "${1:-}" in
  plan | apply) mode="$1" ;;
  *) echo "$LK_LISTING_USAGE" >&2; exit 2 ;;
esac
shift
args=("$mode")
while [ $# -gt 0 ]; do
  case "$1" in
    --variant)
      [ $# -ge 2 ] && { [ "$2" = ai ] || [ "$2" = noai ]; } || { echo "$LK_LISTING_USAGE" >&2; exit 2; }
      args+=(--variant "$2")
      shift
      ;;
    --screens)
      [ $# -ge 2 ] && [ -d "$2" ] || lk_die "--screens: not a folder"
      args+=(--screens "$2")
      shift
      ;;
    *) echo "$LK_LISTING_USAGE" >&2; exit 2 ;;
  esac
  shift
done

command -v node >/dev/null || lk_die "node is not on PATH (brew install node)"
lk_asc_env
lk_log "App Store listing: $mode (scripts/ci/asc-listing.cjs; nothing is submitted)"
set +e
ASC_KEY_ID="$ASC_KEY_ID" ASC_ISSUER_ID="$ASC_ISSUER_ID" ASC_KEY_PATH="$ASC_KEY_PATH" \
  node scripts/ci/asc-listing.cjs "${args[@]}" 2>&1 | lk_mask
codes=("${PIPESTATUS[@]}")
set -e
[ "${codes[1]}" = 0 ] || lk_die "the mask failed: output above may be incomplete"
exit "${codes[0]}"
