#!/usr/bin/env bash
# Cuts a Lidarka release on the Linux dev host (docs/dev/releasing.md): the next semantic version from
# the conventional commits since the last release tag, written to VERSION and CHANGELOG.md, committed
# and tagged; then, with --testflight, a TestFlight build of the release commit, or with --appstore,
# an App Store candidate of it.
#   bash scripts/release/release.sh [auto|major|minor|patch] [--dry-run] [--testflight | --appstore]
# - auto (the default): the level the commits call for (release.cjs, POLICY); none: nothing to
#   release (exit 0). major|minor|patch: that level, whatever the commits (0.x → 1.0.0 is `major`).
# - Refused (exit 1, nothing changed): a dirty working tree (changed or untracked files); a detached
#   HEAD or a branch other than main (LK_RELEASE_ALLOW_BRANCH=1 lifts the branch check: for testing
#   this script only, never for a real release); no vMAJOR.MINOR.PATCH tag reachable from HEAD;
#   VERSION differing from that tag; the new tag existing already.
# - The release: VERSION and CHANGELOG.md (a section on top, release.cjs), a commit of those two files
#   by name, `chore(release): vX.Y.Z`, and an annotated tag vX.Y.Z on it holding the section.
# - --dry-run: prints the plan (versions, levels, the CHANGELOG.md section) and changes nothing.
# - --testflight: then `bash scripts/remote-xcode/remote-xcode.sh run testflight` on the release
#   commit; its exit code is this script's. It tags the build `build/<N>` once VALID. The build has
#   the internal tools (App/Internal), as every TestFlight build for the team.
# - --appstore: the same with `run appstore`: the build App Store review gets, without the internal
#   tools; it fails, uploading nothing, when they would be in it (docs/dev/releasing.md). One of the
#   two only.
# - Nothing is pushed: `git push origin main vX.Y.Z` (and build tags, if wanted) is the owner's step.
# Needs git and node (no npm dependencies).
set -euo pipefail

LK_RELEASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LK_RELEASE_USAGE="usage: release.sh [auto|major|minor|patch] [--dry-run] [--testflight | --appstore]"

die() {
  echo "release: $*" >&2
  exit 1
}

level=""
dry_run=0
testflight=0
# The dispatcher's job for the build after the release: testflight or appstore (none: no build).
build_job=""
for arg in "$@"; do
  case "$arg" in
    auto | major | minor | patch)
      [ -z "$level" ] || { echo "release: $LK_RELEASE_USAGE" >&2; exit 2; }
      level="$arg"
      ;;
    --dry-run) dry_run=1 ;;
    --testflight | --appstore)
      job="${arg#--}"
      if [ -n "$build_job" ] && [ "$build_job" != "$job" ]; then
        echo "release: --testflight and --appstore: one build only" >&2
        echo "release: $LK_RELEASE_USAGE" >&2
        exit 2
      fi
      build_job="$job"
      testflight=1
      ;;
    -h | --help)
      echo "$LK_RELEASE_USAGE"
      exit 0
      ;;
    *)
      echo "release: $LK_RELEASE_USAGE" >&2
      exit 2
      ;;
  esac
done
level="${level:-auto}"

command -v node >/dev/null 2>&1 || die "node is not on PATH"
root="$(git -C "$LK_RELEASE_DIR" rev-parse --show-toplevel 2>/dev/null)" || die "this script is not in a git checkout"
cd "$root"

dirty="$(git --no-optional-locks status --porcelain --untracked-files=normal)"
if [ -n "$dirty" ]; then
  die "refused: the working tree is dirty ($(printf '%s\n' "$dirty" | wc -l | tr -d ' ') changed or untracked paths): commit or remove them first"
fi
branch="$(git symbolic-ref --quiet --short HEAD)" || die "refused: HEAD is detached: releases are cut on main"
if [ "$branch" != main ]; then
  if [ "${LK_RELEASE_ALLOW_BRANCH:-}" != 1 ]; then
    die "refused: on branch $branch: releases are cut on main"
  fi
  echo "release: warning: on branch $branch, not main (LK_RELEASE_ALLOW_BRANCH=1): for testing this script only" >&2
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/lk-release.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
section="$tmp/section.md"
date="$(date -u +%Y-%m-%d)"

plan="$(node "$LK_RELEASE_DIR/release.cjs" plan "$level" "$date" "$section")" || exit 1
read -r last current next applied auto count <<<"$plan"

echo "release: last release $last; VERSION $current; $count commit(s) since (merges left out)"
if [ "$next" = - ]; then
  if [ "$count" = 0 ]; then
    echo "release: nothing to release: no commits since $last"
  else
    echo "release: nothing to release: no feat, fix, perf or breaking commit since $last (force a level: release.sh patch|minor|major)"
  fi
  if [ "$testflight" = 1 ]; then
    echo "release: no $build_job build either; for one of $current as it is: bash scripts/remote-xcode/remote-xcode.sh run $build_job"
  fi
  exit 0
fi
if git rev-parse --quiet --verify "refs/tags/v$next" >/dev/null; then
  die "refused: the tag v$next exists already (not on this branch's history): settle the version by hand first"
fi
if [ "$level" = auto ]; then
  echo "release: the commits call for a $auto release: $current → $next"
else
  echo "release: forced $applied release: $current → $next (the commits call for: $auto)"
fi
echo "release: CHANGELOG.md gets:"
sed 's/^/  | /' "$section"

if [ "$dry_run" = 1 ]; then
  echo "release: dry run: would write VERSION ($next) and CHANGELOG.md, commit \"chore(release): v$next\", tag v$next"
  if [ "$testflight" = 1 ]; then echo "release: dry run: would then run: bash scripts/remote-xcode/remote-xcode.sh run $build_job"; fi
  echo "release: dry run: nothing changed"
  exit 0
fi

node "$LK_RELEASE_DIR/release.cjs" write "$next" "$section" || die "VERSION and CHANGELOG.md could not be written: nothing committed"
git add -- VERSION CHANGELOG.md
if ! git commit --quiet -m "chore(release): v$next" -- VERSION CHANGELOG.md; then
  git reset --quiet -- VERSION CHANGELOG.md || true
  git checkout --quiet HEAD -- VERSION CHANGELOG.md || true
  die "the release commit failed: VERSION and CHANGELOG.md are restored"
fi
{
  printf 'Lidarka %s\n\n' "$next"
  cat "$section"
} >"$tmp/tag-message"
if ! git tag --annotate --cleanup=whitespace --file="$tmp/tag-message" "v$next" HEAD; then
  die "the release commit $(git rev-parse --short HEAD) is made, but the tag failed: git tag -a v$next $(git rev-parse --short HEAD)"
fi
echo "release: released v$next at $(git rev-parse --short HEAD) (commit and tag are local: git push origin main v$next)"

if [ "$testflight" = 1 ]; then
  if [ "$build_job" = appstore ]; then echo "release: App Store build of v$next"; else echo "release: TestFlight build of v$next"; fi
  rc=0
  bash scripts/remote-xcode/remote-xcode.sh run "$build_job" || rc=$?
  exit "$rc"
fi
