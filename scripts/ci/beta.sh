#!/usr/bin/env bash
# Job `beta`: the TestFlight public beta (config/app-store/testflight.json) into App Store Connect,
# through scripts/ci/asc-beta.cjs (docs/release/testflight-beta.md).
#   bash scripts/ci/beta.sh plan|apply
#   bash scripts/ci/beta.sh submit <build> [--dry-run] [--yes-this-is-an-appstore-build]
# - plan: what differs, read only; apply: makes App Store Connect's TestFlight pages match (Test
#   Information, Beta App Review information with the contact copied from the App Store version, the
#   group "Public beta"); run again: no changes. Neither submits nor touches a build.
# - submit: that one build into "Public beta" with its What to Test, submitted for Beta App Review;
#   only an App Store candidate (asc-beta.cjs candidate; the remote dispatcher checks it on the dev
#   host and passes --yes-this-is-an-appstore-build). --dry-run: the same checks and the changes it
#   would make, read only. Run only with the owner's OK.
# - Key: as testflight.sh (lk_asc_env): ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, else
#   ~/.appstoreconnect/lidarka.env; handed to node for this one command, every value masked in the output.
# - Ends with `asc-beta: OK: …`; exit 1 on a problem in the beta (nothing sent), a refusal, or an App
#   Store Connect error; 2 on a usage error.
set -euo pipefail
LK_JOB="beta"
# shellcheck source-path=SCRIPTDIR source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

LK_BETA_USAGE="usage: beta.sh plan|apply | submit <build> [--dry-run] [--yes-this-is-an-appstore-build]"
args=()
case "${1:-}" in
  plan | apply)
    [ $# -eq 1 ] || { echo "$LK_BETA_USAGE" >&2; exit 2; }
    args=("$1")
    ;;
  submit)
    [ $# -ge 2 ] && [[ $2 =~ ^[0-9]{1,18}$ ]] || { echo "$LK_BETA_USAGE" >&2; exit 2; }
    args=(submit "$2")
    shift 2
    while [ $# -gt 0 ]; do
      case "$1" in
        --dry-run | --yes-this-is-an-appstore-build) args+=("$1") ;;
        *) echo "$LK_BETA_USAGE" >&2; exit 2 ;;
      esac
      shift
    done
    ;;
  *) echo "$LK_BETA_USAGE" >&2; exit 2 ;;
esac

command -v node >/dev/null || lk_die "node is not on PATH (brew install node)"
lk_asc_env
lk_log "TestFlight public beta: ${args[*]} (scripts/ci/asc-beta.cjs)"
set +e
ASC_KEY_ID="$ASC_KEY_ID" ASC_ISSUER_ID="$ASC_ISSUER_ID" ASC_KEY_PATH="$ASC_KEY_PATH" \
  node scripts/ci/asc-beta.cjs "${args[@]}" 2>&1 | lk_mask
codes=("${PIPESTATUS[@]}")
set -e
[ "${codes[1]}" = 0 ] || lk_die "the mask failed: output above may be incomplete"
exit "${codes[0]}"
