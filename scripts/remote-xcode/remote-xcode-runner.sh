#!/bin/bash
# The LaunchAgent job com.dutchakdev.lidarka.build:
# it runs the queued Xcode runs in the Mac's console (GUI) session, where the login keychain is
# unlocked (signing) and the Simulator has a window server. remote-xcode-install.sh installs a copy as
# ~/lk-build/bin/remote-xcode-runner.sh; launchd starts it when ~/lk-build/queue changes (WatchPaths),
# at load and every 5 minutes (StartInterval), and the entry nudges it with `launchctl kickstart`.
# bash 3.2 (macOS's /bin/bash).
#
# 1. With nothing queued and nothing left behind, it ends at once, without touching the lock. Else it
#    takes the build lock: an exclusive flock(2) on ~/lk-build/lock (descriptor 9, taken through
#    Bun's FFI: the lock belongs to the open file, so it stays while this runner holds descriptor 9
#    and goes with it), tried for 3 s. Without it another runner works the queue, and this one ends.
# 2. What an earlier runner left behind, before any checkout:
#    - each job record <id>.pgid ("<pgid> <boot session id>", kern.bootsessionuuid) is judged:
#        gone       another boot session, no live process in the group, or another process now leads
#                   a group with that id: the record goes;
#        ours       this boot session, and the group's leader is `remote-xcode-runner.sh --job <id>`:
#                   the group is stopped (TERM, KILL after 10 s), checked gone, and the record goes;
#        uncertain  no boot id in the record, this boot's id unreadable, `ps` listing nothing, or a
#                   group alive without its leader: NO signal is sent, the record stays.
#    - each run claimed without an exit gets its cleanup marked pending (<id>.cleanup), then exit 70;
#    - each pending cleanup runs; its marker goes only when it succeeds.
#    A group that is uncertain, or ours and will not stop, a pending cleanup that fails, or a marker
#    that cannot be written BLOCKS the Mac: ~/lk-build/blocked holds the reason (the probe reports the
#    Mac `locked`, the entry refuses runs), every queued run is refused (exit 75, "operator recovery
#    needed"), and no checkout happens. Each runner start judges again; once nothing blocks, the
#    block goes.
# 3. Each queued run, oldest first, is claimed (<id>.job renamed <id>.run) and run:
#    - refused (exit 75) when it was queued over 120 s ago: nobody waits for it;
#    - refused (exit 2) when its job file is not a job, a sha, a time and the job's argument (one
#      12-digit build number for testflight, appstore and beta-submit*, <variant>:<screens run id>
#      for listing-*,
#      none for the others);
#    - the job is `/bin/bash remote-xcode-runner.sh --job <id> <job> <sha> [<n>]`, in a process group
#      of its own, without the lock's descriptor, stdout and stderr to <id>.log. It does NOTHING until
#      the runner gives it permission over a pipe whose only write end the runner holds, and the
#      runner gives it only once the record <id>.pgid (the group, this boot's id) is in place, written
#      whole. A boot id that cannot be read, or a record that cannot be written: not started (71).
#      With permission, it refuses a build clone that is not a real directory, or a
#      ~/lk-build/DerivedData that is not one (a symlink), then in ~/lk-build/lidarka:
#        git checkout --force --detach <sha>; git clean -ffd (ignored files, build/ among them, stay);
#        with LK_DERIVED_DATA=~/lk-build/DerivedData:
#          build       bash scripts/ci/build.sh
#          test        bash scripts/ci/test.sh
#          test-full   bash scripts/ci/test.sh --full
#          screens     bash scripts/ci/screens.sh, with LK_SCREENS_OUT=~/lk-build/screens/<run-id>
#                      (refused when ~/lk-build/screens is not a real directory); the entry's
#                      `fetch screens <run-id>` hands the PNGs out once the run has ended
#          testflight  bash scripts/ci/testflight.sh --build-number <N> (reserved by the dispatcher)
#          appstore    bash scripts/ci/testflight.sh --build-number <N> --appstore
#          appstore-check  bash scripts/ci/testflight.sh --appstore --check: the App Store path up
#                      to the upload, an .ipa exported here and checked, nothing uploaded
#          listing-plan / listing-apply  bash scripts/ci/listing.sh plan|apply [--variant ai|noai]
#                      --screens ~/lk-build/screens/<run-id> (refused when that is not a real
#                      directory): the App Store listing into App Store Connect, never submitted
#          beta-plan / beta-apply  bash scripts/ci/beta.sh plan|apply: the TestFlight public beta
#                      (Test Information, Beta App Review information, the group), never submitted
#          beta-submit / beta-submit-dry  bash scripts/ci/beta.sh submit <N>
#                      --yes-this-is-an-appstore-build [--dry-run]: build N into "Public beta" and
#                      Beta App Review (the dispatcher checked N is an App Store candidate)
#    - <id>.stop (the entry's stop, or its lost connection) stops it: TERM to its process group, KILL
#      after 10 s, checked gone. The run's exit is then 130.
#    - THE FINALIZE PHASE, under the lock, with signals held until it ends: what is left of the job's
#      process group is stopped and checked gone; then its cleanup; then Lidarka's own simulators
#      (the iPhone and the iPad) are shut down if a job left them booted (best effort); then the
#      prune (queue files older than 14 days, build refs beyond the newest 10, screenshot runs in
#      ~/lk-build/screens beyond the newest 3); then the record goes and <id>.exit is written, whole.
#      The cleanup removes what the run's own build left, and nothing else: in the clone, the
#      generated Lidarka.xcodeproj and App/Info.plist, build/ci/DerivedData, build/testflight/*/
#      DerivedData and */*.xcarchive, a check's build/testflight/check-*/export and */unpacked (its
#      signed .ipa), test result bundles beyond the newest 5
#      (build/ci/test-*.xcresult) and screenshot result bundles beyond the newest 4
#      (build/ci/screens-*.xcresult: two runs); and ~/lk-build/DerivedData (the jobs' LK_DERIVED_DATA). Logs stay,
#      and so does build/ci/swiftpm (the core's SwiftPM cache). Never anything in the user's
#      ~/Library/Developer/Xcode, nor outside ~/lk-build. Each path is removed only when the physical
#      directory holding it lies inside its root (the clone, or ~/lk-build, each a real directory): a
#      symlink is removed itself, never followed. A removal that is refused or fails makes a
#      successful run's exit 74.
#      A job group that will not stop makes the exit 70: the record stays, <id>.cleanup marks the
#      cleanup as pending, the Mac is blocked, and the runner ends.
# Stopped itself (TERM, INT, HUP: a logout, `launchctl bootout`) while a job runs, it stops the job's
# group and finalizes the run with the signal's code (143, 130, 129). Then it ends with that code.
# LK_BUILD_GRACE_SECONDS and LK_BUILD_KILL_SECONDS (whole seconds) override the 10 s and 20 s.
set -u

PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

LK_BUILD="$HOME/lk-build"
LK_QUEUE="$LK_BUILD/queue"
LK_CLONE="$LK_BUILD/lidarka"
LK_LOCK="$LK_BUILD/lock"
# The confirmed block (its reason), outside the queue so writing it does not wake launchd again.
LK_BLOCKED="$LK_BUILD/blocked"
# The jobs' own DerivedData (LK_DERIVED_DATA), which the cleanup removes after each run.
LK_DERIVED="$LK_BUILD/DerivedData"
# Lidarka's simulators (scripts/ci/common.sh, LK_SIM_NAME's and LK_IPAD_SIM_NAME's defaults).
LK_SIM_NAME="LK iPhone 18 Pro Max"
LK_IPAD_SIM_NAME="LK iPad Pro 13-inch"
# The screens job's output, one directory per run (LK_SCREENS_OUT), handed out by the entry's fetch.
LK_SCREENS="$LK_BUILD/screens"
LK_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/$(basename "${BASH_SOURCE[0]}")"
LK_STALE_SECONDS=120
LK_GRACE_SECONDS=10
LK_KILL_SECONDS=20
case "${LK_BUILD_GRACE_SECONDS:-}" in '' | *[!0-9]*) ;; *) LK_GRACE_SECONDS="$LK_BUILD_GRACE_SECONDS" ;; esac
case "${LK_BUILD_KILL_SECONDS:-}" in '' | *[!0-9]*) ;; *) LK_KILL_SECONDS="$LK_BUILD_KILL_SECONDS" ;; esac
LK_KEEP_REFS=10
LK_KEEP_DAYS=14
LK_KEEP_RESULTS=5
LK_KEEP_SCREEN_RESULTS=4
LK_KEEP_SCREENS=3
LK_CODE_LEFT=70
LK_CODE_NOT_STARTED=71
LK_CODE_CLEANUP=74
LK_RE_ID='^[0-9]{8}T[0-9]{6}Z-[0-9]{1,10}$'
LK_RE_SHA='^[0-9a-f]{40}$'
LK_RE_NUMBER='^[0-9]+$'
LK_RE_BUILD='^[0-9]{12}$'
LK_RE_LISTING='^(ai|noai|auto):[0-9]{8}T[0-9]{6}Z-[0-9]{1,10}$'
LK_RE_BOOT='^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$'

# The run being worked on, and its job's process (the leader of its process group).
LK_RUN_ID=""
LK_RUN_PID=""
LK_RUN_RC=0
# The run id a `--job` process works for (its screens output is named after it).
LK_JOB_ID=""
LK_DEFERRED=""
# lk_group_identify's verdict (gone, ours, uncertain) and why it is uncertain; lk_reap's block.
LK_IDENTITY=""
LK_WHY=""
LK_LIVE=""
LK_RECOVERY=""

say() { echo "remote-xcode-runner: $*"; }

lk_valid_job() {
  case "$1" in
    build | test | test-full | screens | testflight | appstore | appstore-check | listing-plan | listing-apply) return 0 ;;
    beta-plan | beta-apply | beta-submit | beta-submit-dry) return 0 ;;
  esac
  return 1
}

# lk_flock <fd> <op> <tries>: flock(2) on the inherited descriptor <fd> through Bun's FFI (as in
# remote-xcode-entry.sh). 0: locked (it stays with the descriptor's open file), 1: not, else bun failed.
lk_flock() {
  bun -e "import { dlopen } from 'bun:ffi';
const { symbols: { flock } } = dlopen('/usr/lib/libSystem.B.dylib', { flock: { args: ['i32', 'i32'], returns: 'i32' } });
for (let i = 0; i < $3; i++) { if (flock($1, $2) === 0) process.exit(0); if (i + 1 < $3) Bun.sleepSync(100); }
process.exit(1);"
}

# lk_lock_take: the exclusive lock on descriptor 9 (LOCK_EX | LOCK_NB), tried for 3 s (a probe's
# shared lock is momentary).
lk_lock_take() {
  lk_flock 9 6 30
}

# lk_hold / lk_traps: signals held (the first one kept in LK_DEFERRED), or acted on (lk_signalled).
lk_defer() { [ -n "$LK_DEFERRED" ] || LK_DEFERRED="$1"; }
lk_hold() {
  LK_DEFERRED=""
  trap 'lk_defer 130' INT
  trap 'lk_defer 143' TERM
  trap 'lk_defer 129' HUP
}
lk_traps() {
  trap 'lk_signalled 130' INT
  trap 'lk_signalled 143' TERM
  trap 'lk_signalled 129' HUP
}

# lk_phys_dir <dir>: the directory's physical path (symlinks resolved); fails when it is not one.
lk_phys_dir() {
  (cd -P -- "$1" 2>/dev/null && pwd -P)
}

# lk_clone_real: ~/lk-build, the build clone and its .git are real directories, not symlinks.
lk_clone_real() {
  [ -d "$LK_BUILD" ] && [ ! -L "$LK_BUILD" ] && [ -d "$LK_CLONE" ] && [ ! -L "$LK_CLONE" ] &&
    [ -d "$LK_CLONE/.git" ] && [ ! -L "$LK_CLONE/.git" ]
}

# lk_rm_tree <path> <root>: removes <path> (a symlink itself, never what it points to) when the
# physical directory that holds it is <root> or lies below it. 1 when that is not so, or when the path
# is still there afterwards.
lk_rm_tree() {
  local path="$1" root="$2" parent target
  [ -e "$path" ] || [ -L "$path" ] || return 0
  if [ -z "$root" ]; then
    say "refused to remove $path: its root is not a real directory"
    return 1
  fi
  if ! parent="$(lk_phys_dir "$(dirname -- "$path")")" || [ -z "$parent" ]; then
    say "refused to remove $path: its directory cannot be resolved"
    return 1
  fi
  case "$parent/" in
    "$root"/*) ;;
    *)
      say "refused to remove $path: it lies in $parent, outside $root (a symlink on the way)"
      return 1
      ;;
  esac
  target="$parent/$(basename -- "$path")"
  say "removing $path"
  rm -rf -- "$target"
  if [ -e "$target" ] || [ -L "$target" ]; then
    say "could not remove $path"
    return 1
  fi
}

# lk_keep_newest <keep> <root> <path>…: of the paths (in the glob's order: by their UTC stamp), all
# but the newest <keep> go, each through lk_rm_tree under <root>. 1 when a removal failed.
lk_keep_newest() {
  local keep="$1" root="$2" path total=0 n=0 failed=0
  shift 2
  for path in "$@"; do
    if [ -e "$path" ] || [ -L "$path" ]; then total=$((total + 1)); fi
  done
  for path in "$@"; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    n=$((n + 1))
    [ "$n" -le $((total - keep)) ] || break
    lk_rm_tree "$path" "$root" || failed=1
  done
  return "$failed"
}

# lk_cleanup: what a run's own build leaves on the Mac, whatever its job and however it ended (header,
# the finalize phase). 1 when anything was refused or could not be removed.
lk_cleanup() {
  local clone="" build="" path failed=0
  say "cleanup: the generated project, the run's own DerivedData and archives, old test results"
  if lk_clone_real; then
    clone="$(lk_phys_dir "$LK_CLONE")"
    build="$(lk_phys_dir "$LK_BUILD")"
  fi
  lk_rm_tree "$LK_CLONE/Lidarka.xcodeproj" "$clone" || failed=1
  lk_rm_tree "$LK_CLONE/App/Info.plist" "$clone" || failed=1
  lk_rm_tree "$LK_CLONE/build/ci/DerivedData" "$clone" || failed=1
  for path in "$LK_CLONE/build/testflight"/*/DerivedData "$LK_CLONE/build/testflight"/*/*.xcarchive \
    "$LK_CLONE/build/testflight"/check-*/export "$LK_CLONE/build/testflight"/check-*/unpacked; do
    lk_rm_tree "$path" "$clone" || failed=1
  done
  # Result bundles sort by their UTC stamp: all but the newest few go.
  lk_keep_newest "$LK_KEEP_RESULTS" "$clone" "$LK_CLONE/build/ci"/test-*.xcresult || failed=1
  lk_keep_newest "$LK_KEEP_SCREEN_RESULTS" "$clone" "$LK_CLONE/build/ci"/screens-*.xcresult || failed=1
  lk_rm_tree "$LK_DERIVED" "$build" || failed=1
  if [ "$failed" = 1 ]; then
    say "cleanup: FAILED (above)"
    return 1
  fi
}

# lk_sim_shutdown: Lidarka's own simulators, when a job left one booted (test.sh and screens.sh shut
# theirs down themselves unless they were killed): the build Mac is small. Best effort: it never
# changes the run's exit.
lk_sim_shutdown() {
  local udid name list
  list="$(xcrun simctl list devices 2>/dev/null)" || return 0
  for name in "$LK_SIM_NAME" "$LK_IPAD_SIM_NAME"; do
    printf '%s\n' "$list" |
      sed -n "s/^ *$name (\([0-9A-F-]\{36\}\)) (Booted).*/\1/p" |
      while IFS= read -r udid; do
        say "shutting down the simulator \"$name\" ($udid), left booted"
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || say "could not shut down $udid"
      done
  done
  return 0
}

# lk_bootid: this boot session's id (kern.bootsessionuuid), to tell a recorded process group from a
# later boot's. Not kern.boottime: macOS moves that when the clock is set.
lk_bootid() {
  local id
  id="$(sysctl -n kern.bootsessionuuid 2>/dev/null)"
  if [[ $id =~ $LK_RE_BOOT ]]; then echo "$id"; fi
}

# lk_group_alive <pgid>: some process of the group still runs (a zombie does not). A `ps` that fails or
# lists nothing counts as alive.
lk_group_alive() {
  local table
  [ -n "$1" ] || return 1
  table="$(ps -A -o pgid=,stat= 2>/dev/null)" || return 0
  [ -n "$table" ] || return 0
  printf '%s\n' "$table" | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { found = 1 } END { exit found ? 0 : 1 }'
}

# lk_group_stop <pgid>: TERM to the group, KILL after the grace, until it is gone (0) or the kill time
# has passed with it still there (1). Only for a group known to be the job's.
lk_group_stop() {
  local pgid="$1" polls=0
  lk_group_alive "$pgid" || return 0
  kill -TERM -- "-$pgid" 2>/dev/null
  while lk_group_alive "$pgid" && [ "$polls" -lt $((LK_GRACE_SECONDS * 5)) ]; do
    sleep 0.2
    polls=$((polls + 1))
  done
  polls=0
  while lk_group_alive "$pgid" && [ "$polls" -lt $((LK_KILL_SECONDS * 5)) ]; do
    kill -KILL -- "-$pgid" 2>/dev/null
    sleep 0.2
    polls=$((polls + 1))
  done
  ! lk_group_alive "$pgid"
}

# lk_group_live <pgid>: LK_IDENTITY stays uncertain (1) when `ps` fails or lists nothing; else 0, with
# LK_LIVE set to 1 when the group has a live (not zombie) member.
lk_group_live() {
  local table
  LK_LIVE=""
  if ! table="$(ps -A -o pgid=,stat= 2>/dev/null)" || [ -z "$table" ]; then
    LK_WHY="ps lists no processes, to judge process group $1"
    return 1
  fi
  if printf '%s\n' "$table" | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { found = 1 } END { exit found ? 0 : 1 }'; then LK_LIVE=1; fi
  return 0
}

# lk_group_identify <pgid> <run-id> <boot>: is the recorded group still that run's job? Sets
# LK_IDENTITY to gone, ours or uncertain (the reason in LK_WHY). It sends no signal.
lk_group_identify() {
  local pgid="$1" id="$2" boot="$3" now leader
  LK_IDENTITY=uncertain
  LK_WHY=""
  if ! [[ $pgid =~ $LK_RE_NUMBER ]] || [ "$pgid" -le 1 ]; then
    LK_WHY="its record names no process group"
    return 0
  fi
  if ! [[ $boot =~ $LK_RE_BOOT ]]; then
    LK_WHY="its record of process group $pgid has no boot id"
    return 0
  fi
  now="$(lk_bootid)"
  if [ -z "$now" ]; then
    LK_WHY="this boot's id cannot be read, to judge process group $pgid"
    return 0
  fi
  if [ "$boot" != "$now" ]; then
    # Another boot session: no process of that group survived the restart.
    LK_IDENTITY=gone
    return 0
  fi
  lk_group_live "$pgid" || return 0
  if [ -z "$LK_LIVE" ]; then
    LK_IDENTITY=gone
    return 0
  fi
  leader="$(ps -o stat=,command= -p "$pgid" 2>/dev/null)"
  case "$leader" in
    "" | Z*)
      LK_WHY="process group $pgid lives on without its leader"
      return 0
      ;;
    *"remote-xcode-runner.sh --job $id "*)
      LK_IDENTITY=ours
      return 0
      ;;
  esac
  # Another process leads a group with that id: an id is not reused while its group lives, so the
  # job's group is gone (and that one is not ours to touch).
  LK_IDENTITY=gone
}

# lk_mark_pending <run-id>: the run's cleanup marked pending; 0 only once the marker is there.
lk_mark_pending() {
  : >"$LK_QUEUE/$1.cleanup" 2>/dev/null
  [ -f "$LK_QUEUE/$1.cleanup" ]
}

# lk_block <reason> / lk_unblock: the confirmed block the probe reports (written whole).
lk_block() {
  printf '%s\n' "$1" >"$LK_BLOCKED.tmp" && mv -f "$LK_BLOCKED.tmp" "$LK_BLOCKED"
}
lk_unblock() {
  rm -f "$LK_BLOCKED"
}

# lk_finish <run-id> <code>: the run's exit, written whole; its stop request goes.
lk_finish() {
  printf '%s\n' "$2" >"$LK_QUEUE/.$1.exit.tmp" && mv -f "$LK_QUEUE/.$1.exit.tmp" "$LK_QUEUE/$1.exit"
  rm -f "$LK_QUEUE/$1.stop"
}

# lk_claim <run-id>: the queued run is this runner's (0), or the entry cancelled it first (1).
lk_claim() {
  mv "$LK_QUEUE/$1.job" "$LK_QUEUE/$1.run" 2>/dev/null
}

# lk_next: the oldest queued run's id (the ids begin with their UTC time).
lk_next() {
  local file id
  for file in "$LK_QUEUE"/*.job; do
    [ -f "$file" ] || continue
    id="$(basename "$file" .job)"
    [[ $id =~ $LK_RE_ID ]] || continue
    echo "$id"
    return 0
  done
  return 1
}

# lk_step <command…>: one command of the job, named in the log first.
lk_step() {
  say "$*"
  "$@"
}

# lk_valid_build <job> <n> <more>: the argument the job carries: testflight, appstore and beta-submit*
# one 12-digit build number, listing-* one <variant>:<screens run id>, the others none.
lk_valid_build() {
  case "$1" in
    testflight | appstore | beta-submit | beta-submit-dry) [[ $2 =~ $LK_RE_BUILD ]] && [ -z "$3" ] ;;
    listing-plan | listing-apply) [[ $2 =~ $LK_RE_LISTING ]] && [ -z "$3" ] ;;
    *) [ -z "$2" ] && [ -z "$3" ] ;;
  esac
}

# lk_job <job> <sha> [<n>]: the run itself (`--job`: its own process, the leader of the job's group).
lk_job() {
  local job="$1" sha="$2" build="${3:-}" head
  if ! lk_clone_real; then
    say "refused: ~/lk-build, the build clone or its .git is not a real directory (a symlink?)"
    return 1
  fi
  if [ -L "$LK_DERIVED" ] || { [ -e "$LK_DERIVED" ] && [ ! -d "$LK_DERIVED" ]; }; then
    say "refused: ~/lk-build/DerivedData is not a real directory (a symlink?)"
    return 1
  fi
  # Xcode's DerivedData for this run: the jobs' own, removed by the cleanup.
  export LK_DERIVED_DATA="$LK_DERIVED"
  cd "$LK_CLONE" || return 1
  say "checking out $sha (detached)"
  git checkout --quiet --force --detach "$sha" || return 1
  git clean -ffdq || return 1
  head="$(git rev-parse HEAD)"
  if [ "$head" != "$sha" ]; then
    say "the clone is at $head, not $sha"
    return 1
  fi
  case "$job" in
    build) lk_step bash scripts/ci/build.sh ;;
    test) lk_step bash scripts/ci/test.sh ;;
    test-full) lk_step bash scripts/ci/test.sh --full ;;
    screens)
      if [ -L "$LK_SCREENS" ] || [ ! -d "$LK_SCREENS" ]; then
        say "refused: ~/lk-build/screens is not a real directory (run remote-xcode-install.sh)"
        return 1
      fi
      # The run's own folder, which the entry's `fetch screens <run-id>` reads.
      export LK_SCREENS_OUT="$LK_SCREENS/$LK_JOB_ID"
      lk_step bash scripts/ci/screens.sh
      ;;
    testflight) lk_step bash scripts/ci/testflight.sh --build-number "$build" ;;
    appstore) lk_step bash scripts/ci/testflight.sh --build-number "$build" --appstore ;;
    appstore-check) lk_step bash scripts/ci/testflight.sh --appstore --check ;;
    listing-plan | listing-apply)
      # <variant>:<run-id> (checked): the pictures of that screens run, here on this Mac.
      local variant="${build%%:*}" shots="$LK_SCREENS/${build#*:}" mode="${job#listing-}"
      if [ -L "$LK_SCREENS" ] || [ ! -d "$LK_SCREENS" ] || [ -L "$shots" ] || [ ! -d "$shots" ]; then
        say "refused: ~/lk-build/screens/${build#*:} is not a screens run on this Mac (the newest three are kept)"
        return 1
      fi
      if [ "$variant" = auto ]; then
        lk_step bash scripts/ci/listing.sh "$mode" --screens "$shots"
      else
        lk_step bash scripts/ci/listing.sh "$mode" --variant "$variant" --screens "$shots"
      fi
      ;;
    beta-plan) lk_step bash scripts/ci/beta.sh plan ;;
    beta-apply) lk_step bash scripts/ci/beta.sh apply ;;
    # The dispatcher checked the build is an App Store candidate (this clone has no tags to tell).
    beta-submit) lk_step bash scripts/ci/beta.sh submit "$build" --yes-this-is-an-appstore-build ;;
    beta-submit-dry) lk_step bash scripts/ci/beta.sh submit "$build" --yes-this-is-an-appstore-build --dry-run ;;
    *) return 2 ;;
  esac
}

# lk_job_status: LK_RUN_RC, the job leader's exit code, once it has ended (never waited for while it
# runs, so a held signal cannot cut the wait short).
lk_job_status() {
  LK_RUN_RC=0
  while kill -0 "$LK_RUN_PID" 2>/dev/null; do sleep 0.2; done
  wait "$LK_RUN_PID" 2>/dev/null || LK_RUN_RC=$?
}

# lk_finalize <run-id> <code> <pgid>: the finalize phase (the caller holds the signals). 1 when the
# group would not stop: exit 70, the record kept and the cleanup marked pending, both before the exit.
lk_finalize() {
  local id="$1" rc="$2" pgid="$3" log="$LK_QUEUE/$1.log"
  if [ -n "$pgid" ] && lk_group_alive "$pgid"; then
    say "run $id: stopping what is left of its job (process group $pgid)" >>"$log"
    if ! lk_group_stop "$pgid"; then
      say "run $id: its job's processes do not stop: its cleanup waits until they are gone, and no run starts here until then" >>"$log"
      if lk_mark_pending "$id"; then
        say "run $id: exit $LK_CODE_LEFT" >>"$log"
        lk_finish "$id" "$LK_CODE_LEFT"
      else
        say "run $id: its cleanup cannot be marked pending: no exit written yet" >>"$log"
      fi
      LK_RECOVERY="run $id: its job (process group $pgid) does not stop"
      return 1
    fi
  fi
  if ! lk_cleanup >>"$log" 2>&1; then
    if [ "$rc" = 0 ]; then rc="$LK_CODE_CLEANUP"; fi
  fi
  lk_sim_shutdown >>"$log" 2>&1 9>&-
  lk_prune
  rm -f "$LK_QUEUE/$id.pgid"
  say "run $id: exit $rc" >>"$log"
  lk_finish "$id" "$rc"
}

# lk_signalled <code>: the runner itself is stopped while a job runs: the job's group is stopped and
# the run finalized with <code>; then it ends.
lk_signalled() {
  local code="$1"
  lk_hold
  if [ -n "$LK_RUN_ID" ]; then
    if [ -n "$LK_RUN_PID" ]; then
      say "the runner was stopped: stopping run $LK_RUN_ID" >>"$LK_QUEUE/$LK_RUN_ID.log"
      if lk_group_stop "$LK_RUN_PID"; then lk_job_status; fi
    fi
    lk_finalize "$LK_RUN_ID" "$code" "$LK_RUN_PID" || lk_block "$LK_RECOVERY"
  fi
  exit "$code"
}

# lk_run <run-id>: one claimed run, from its job file to its exit. 1 when its job would not stop.
lk_run() {
  local id="$1" log="$LK_QUEUE/$1.log" job="" sha="" epoch="" n1="" more="" now boot rc=0 stopped="" stuck="" started=""
  local go="$LK_QUEUE/.$1.go" record="$LK_QUEUE/$1.pgid" tmp="$LK_QUEUE/.$1.pgid.tmp"
  read -r job sha epoch n1 more <"$LK_QUEUE/$id.run" 2>/dev/null
  if ! lk_valid_job "$job" || ! [[ $sha =~ $LK_RE_SHA ]] || ! [[ $epoch =~ $LK_RE_NUMBER ]] || ! lk_valid_build "$job" "$n1" "$more"; then
    say "run $id: refused: its job file is not a job, a sha, a time and the job's build number" >>"$log"
    lk_finish "$id" 2
    return 0
  fi
  now="$(date +%s)"
  if [ $((now - epoch)) -gt "$LK_STALE_SECONDS" ]; then
    say "run $id: refused: queued $((now - epoch)) s ago, nobody waits for it" >>"$log"
    lk_finish "$id" 75
    return 0
  fi
  # The record will need this boot's id; without it the job is not started.
  boot="$(lk_bootid)"
  rm -f "$go"
  if [ -z "$boot" ] || ! mkfifo "$go" 2>/dev/null; then
    say "run $id: not started: this boot's id cannot be read, or the start pipe cannot be made" >>"$log"
    lk_finish "$id" "$LK_CODE_NOT_STARTED"
    return 0
  fi
  say "run $id: $job at $sha" >>"$log"
  # The start pipe: this runner holds its only write end (3, read-write so neither open waits); the job
  # reads it as stdin (4) and waits for "go" before its first step. Its path goes at once.
  exec 3<>"$go"
  exec 4<"$go"
  rm -f "$go"
  # A signal between starting the job and recording its group waits until the record is settled.
  lk_hold
  LK_RUN_ID="$id"
  set -m
  if [ -n "$n1" ]; then
    /bin/bash "$LK_SELF" --job "$id" "$job" "$sha" "$n1" <&4 >>"$log" 2>&1 3>&- 4<&- 9>&- &
  else
    /bin/bash "$LK_SELF" --job "$id" "$job" "$sha" <&4 >>"$log" 2>&1 3>&- 4<&- 9>&- &
  fi
  LK_RUN_PID=$!
  set +m
  exec 4<&-
  # The record, whole (a temp file, then a rename), and only then the permission.
  if printf '%s %s\n' "$LK_RUN_PID" "$boot" >"$tmp" 2>/dev/null && mv -f "$tmp" "$record" 3>&- 2>/dev/null && [ -f "$record" ]; then
    printf 'go\n' >&3
    started=1
  else
    rm -f "$tmp" 3>&-
    say "run $id: not started: its process group cannot be recorded" >>"$log"
  fi
  exec 3>&-
  lk_traps
  if [ -n "$LK_DEFERRED" ]; then lk_signalled "$LK_DEFERRED"; fi
  if [ -n "$started" ]; then
    while kill -0 "$LK_RUN_PID" 2>/dev/null; do
      if [ -e "$LK_QUEUE/$id.stop" ]; then
        say "run $id: stop requested: stopping the job" >>"$log"
        stopped=1
        break
      fi
      sleep 0.5
    done
  fi
  # The finalize phase: a signal from here on waits for its end.
  lk_hold
  if [ -n "$stopped" ]; then lk_group_stop "$LK_RUN_PID" || stuck=1; fi
  if [ -z "$stuck" ]; then
    lk_job_status
    rc="$LK_RUN_RC"
  fi
  if [ -z "$started" ]; then rc="$LK_CODE_NOT_STARTED"; fi
  if [ -n "$stopped" ]; then rc=130; fi
  lk_finalize "$id" "$rc" "$LK_RUN_PID" || stuck=1
  LK_RUN_ID=""
  LK_RUN_PID=""
  lk_traps
  if [ -n "$LK_DEFERRED" ]; then exit "$LK_DEFERRED"; fi
  [ -z "$stuck" ]
}

# lk_refuse_queued <reason>: the Mac is blocked: each fresh queued run is refused (75) with why.
lk_refuse_queued() {
  local id
  while id="$(lk_next)"; do
    if ! lk_claim "$id"; then
      [ ! -e "$LK_QUEUE/$id.job" ] || break
      continue
    fi
    say "run $id: refused: $1" >>"$LK_QUEUE/$id.log"
    lk_finish "$id" 75
  done
}

# lk_settle_blocked <run-id>: a run whose group blocks the Mac, still without an exit, ends now: its
# cleanup marked pending, exit 70 (its entry stops waiting; the record stays).
lk_settle_blocked() {
  if [ -e "$LK_QUEUE/$1.run" ] && [ ! -e "$LK_QUEUE/$1.exit" ] && lk_mark_pending "$1"; then
    lk_finish "$1" "$LK_CODE_LEFT"
  fi
}

# lk_reap: what an earlier runner left behind (this one holds the lock). 1, with LK_RECOVERY, when a
# recorded group is uncertain or will not stop: no checkout may happen here then.
lk_reap() {
  local file id pgid boot log
  LK_RECOVERY=""
  for file in "$LK_QUEUE"/*.pgid; do
    [ -f "$file" ] || continue
    id="$(basename "$file" .pgid)"
    [[ $id =~ $LK_RE_ID ]] || continue
    log="$LK_QUEUE/$id.log"
    pgid=""
    boot=""
    read -r pgid boot <"$file" 2>/dev/null
    lk_group_identify "$pgid" "$id" "$boot"
    case "$LK_IDENTITY" in
      gone)
        rm -f "$file"
        ;;
      ours)
        say "run $id: its job (process group $pgid) outlived its runner: stopping it" >>"$log"
        if ! lk_group_stop "$pgid"; then
          LK_RECOVERY="run $id: its job (process group $pgid) does not stop"
          say "$LK_RECOVERY: operator recovery needed" >>"$log"
          lk_settle_blocked "$id"
          return 1
        fi
        say "run $id: its job is stopped" >>"$log"
        rm -f "$file"
        ;;
      *)
        LK_RECOVERY="run $id: $LK_WHY; it is left alone, no signal sent"
        say "$LK_RECOVERY: operator recovery needed (end that group, then remove $file)" >>"$log"
        lk_settle_blocked "$id"
        return 1
        ;;
    esac
  done
  # Runs claimed without an exit (their runner died): their cleanup marked pending, then exit 70.
  for file in "$LK_QUEUE"/*.run; do
    [ -f "$file" ] || continue
    id="$(basename "$file" .run)"
    [[ $id =~ $LK_RE_ID ]] || continue
    [ ! -e "$LK_QUEUE/$id.exit" ] || continue
    say "run $id: the runner that ran it stopped (a crash or a restart): its cleanup runs now" >>"$LK_QUEUE/$id.log"
    if ! lk_mark_pending "$id"; then
      LK_RECOVERY="run $id: its cleanup cannot be marked pending"
      say "$LK_RECOVERY: operator recovery needed" >>"$LK_QUEUE/$id.log"
      return 1
    fi
    lk_finish "$id" "$LK_CODE_LEFT"
  done
  # Pending cleanups, before any checkout; a marker goes only with a cleanup that succeeded.
  for file in "$LK_QUEUE"/*.cleanup; do
    [ -f "$file" ] || continue
    id="$(basename "$file" .cleanup)"
    [[ $id =~ $LK_RE_ID ]] || continue
    say "run $id: its pending cleanup runs now" >>"$LK_QUEUE/$id.log"
    if ! lk_cleanup >>"$LK_QUEUE/$id.log" 2>&1; then
      LK_RECOVERY="run $id: its pending cleanup failed (its log names the path); it is tried again at the next start"
      say "$LK_RECOVERY: operator recovery needed" >>"$LK_QUEUE/$id.log"
      return 1
    fi
    lk_sim_shutdown >>"$LK_QUEUE/$id.log" 2>&1 9>&-
    say "run $id: its pending cleanup is done" >>"$LK_QUEUE/$id.log"
    rm -f "$file"
  done
}

# lk_prune: old queue files, screenshot runs beyond the newest LK_KEEP_SCREENS, and build refs beyond
# the newest LK_KEEP_REFS (HEAD keeps its commit).
lk_prune() {
  local ref build=""
  find "$LK_QUEUE" -type f -mtime +"$LK_KEEP_DAYS" ! -name '*.pgid' ! -name '*.cleanup' -exec rm -f {} + 2>/dev/null
  # Screenshot runs (named by their run id, so by time): the newest LK_KEEP_SCREENS stay.
  if [ -d "$LK_SCREENS" ] && [ ! -L "$LK_SCREENS" ] && lk_clone_real; then
    build="$(lk_phys_dir "$LK_BUILD")"
    lk_keep_newest "$LK_KEEP_SCREENS" "$build" "$LK_SCREENS"/*T*Z-* >/dev/null 2>&1
  fi
  git -C "$LK_CLONE" for-each-ref --sort=-committerdate --format='%(refname)' refs/lk-build/ 2>/dev/null |
    sed -n "$((LK_KEEP_REFS + 1)),\$p" |
    while IFS= read -r ref; do
      case "$ref" in
        refs/lk-build/*) git -C "$LK_CLONE" update-ref -d "$ref" ;;
      esac
    done
  return 0
}

# lk_has_work: the Mac is blocked, a run is queued, a job group is recorded, a cleanup is pending, or
# a run was claimed and has no exit.
lk_has_work() {
  local file
  [ ! -f "$LK_BLOCKED" ] || return 0
  for file in "$LK_QUEUE"/*.job "$LK_QUEUE"/*.pgid "$LK_QUEUE"/*.cleanup; do
    [ ! -f "$file" ] || return 0
  done
  for file in "$LK_QUEUE"/*.run; do
    [ -f "$file" ] || continue
    [ -e "${file%.run}.exit" ] || return 0
  done
  return 1
}

lk_runner_main() {
  local id
  [ -d "$LK_QUEUE" ] || return 0
  lk_has_work || return 0
  # launchd may not set TMPDIR; the tools expect the user's own.
  if [ -z "${TMPDIR:-}" ]; then
    TMPDIR="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)" || TMPDIR=/tmp
    export TMPDIR
  fi
  exec 9>>"$LK_LOCK"
  # Without the lock another runner works the queue; it looks again before it ends.
  lk_lock_take || return 0
  lk_traps
  if ! lk_reap; then
    lk_block "$LK_RECOVERY"
    lk_refuse_queued "operator recovery needed: $LK_RECOVERY"
    return 0
  fi
  lk_unblock
  while id="$(lk_next)"; do
    if ! lk_claim "$id"; then
      # Cancelled by its entry meanwhile; anything else that keeps it from moving ends the loop.
      [ ! -e "$LK_QUEUE/$id.job" ] || break
      continue
    fi
    if ! lk_run "$id"; then
      lk_block "$LK_RECOVERY"
      lk_refuse_queued "operator recovery needed: $LK_RECOVERY"
      return 0
    fi
  done
}

# `--job <run-id> <job> <sha> [<n>]`: the job's own process (started by lk_run, never by launchd). It
# waits for the runner's "go" on stdin, which comes only once its group is recorded; EOF (the runner
# is gone) or anything else, and it ends without doing anything.
if [ "${1:-}" = --job ]; then
  if [ $# -lt 4 ] || [ $# -gt 5 ] || ! [[ $2 =~ $LK_RE_ID ]] || ! lk_valid_job "$3" || ! [[ $4 =~ $LK_RE_SHA ]] || ! lk_valid_build "$3" "${5:-}" ""; then
    say "--job: not a run id, a job, a sha and the job's build number"
    exit 2
  fi
  token=""
  IFS= read -r token || true
  exec </dev/null
  if [ "$token" != go ]; then
    say "run $2: not started: no permission from the runner (it is gone, or could not record the job)"
    exit "$LK_CODE_NOT_STARTED"
  fi
  LK_JOB_ID="$2"
  lk_job "$3" "$4" "${5:-}"
  exit $?
fi
lk_runner_main
