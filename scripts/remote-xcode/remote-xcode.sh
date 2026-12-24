#!/usr/bin/env bash
# The remote Xcode dispatcher, run on the Linux dev host: every job that needs Xcode goes over SSH to
# whichever build Mac is better at that moment and runs there in the Mac's console session
# (docs/dev/remote-builds.md).
#   bash scripts/remote-xcode/remote-xcode.sh probe
#   bash scripts/remote-xcode/remote-xcode.sh choose <job> [--host <host>]
#   bash scripts/remote-xcode/remote-xcode.sh run <job> [--full | --appstore [--check]] [--sha <sha>] [--host <host>]
#   bash scripts/remote-xcode/remote-xcode.sh run listing [plan | apply] [--variant ai|noai] [--screens <run-id>] [--sha <sha>] [--host <host>]
#   bash scripts/remote-xcode/remote-xcode.sh run beta [plan | apply] [--sha <sha>] [--host <host>]
#   bash scripts/remote-xcode/remote-xcode.sh run beta submit <build> [--dry-run] [--yes-this-is-an-appstore-build] [--sha <sha>] [--host <host>]
#   bash scripts/remote-xcode/remote-xcode.sh stop <host> <run-id>
#   bash scripts/remote-xcode/remote-xcode.sh fetch <host> <run-id>
# Jobs (run on the Mac in the build clone's root, see remote-xcode-runner.sh):
#   build       bash scripts/ci/build.sh
#   test        bash scripts/ci/test.sh (heavy synthetic tests skipped: Linux runs them; a short Vision set)
#   test-full   bash scripts/ci/test.sh --full (everything; also `run test --full`)
#   screens     bash scripts/ci/screens.sh (the PNGs come back to build/screens/<run-id>/, below)
#   testflight  bash scripts/ci/testflight.sh --build-number <N> (N reserved here, below)
#   appstore    bash scripts/ci/testflight.sh --build-number <N> --appstore: an App Store candidate,
#               without the internal tools (also `run testflight --appstore`). Refused here, before
#               any Mac, when the commit's project.yml names LIDARKA_INTERNAL outside a comment
#               (scripts/release/internal-scan.cjs --spec). Otherwise as testflight: lock, number, tag.
#               testflight and appstore are refused here too when the commit has a feat, fix, perf or
#               breaking change that no release has (scripts/release/release.cjs released).
#   appstore-check  bash scripts/ci/testflight.sh --appstore --check (also `run testflight --appstore
#               --check`): the App Store path up to the upload and no further: archive, its checks,
#               an .ipa exported on the Mac and checked, NOTHING uploaded. Refused here as appstore is;
#               no TestFlight lock, no build number reserved, no tag.
#   listing-plan, listing-apply  bash scripts/ci/listing.sh plan|apply [--variant …] --screens
#               ~/lk-build/screens/<run-id> (also `run listing [plan | apply]`, plan by default): the
#               App Store listing (config/app-store/) into App Store Connect; plan only reads, apply
#               never submits (docs/release/app-store.md). --variant: ai or noai, default the code's
#               (ReleaseScope). --screens: the screens run whose pictures go to App Store Connect,
#               still on that Mac (the newest three are kept); default the newest run in
#               build/screens/ here. No TestFlight lock, no build number, no tag.
#   beta-plan, beta-apply  bash scripts/ci/beta.sh plan|apply (also `run beta [plan | apply]`, plan by
#               default): the TestFlight public beta (config/app-store/testflight.json) into App Store
#               Connect; plan only reads, apply never submits (docs/release/testflight-beta.md).
#   beta-submit, beta-submit-dry  bash scripts/ci/beta.sh submit <build> --yes-this-is-an-appstore-build
#               [--dry-run] (also `run beta submit <build> [--dry-run]`): that build (12 digits) into
#               the group "Public beta", submitted for Beta App Review; --dry-run only reads. Refused
#               here, before any Mac, unless `node scripts/ci/asc-beta.cjs candidate <build>` says it
#               is an App Store candidate (its tag build/<N> says "App Store …", or a
#               build/remote/*-appstore.log made it); --yes-this-is-an-appstore-build here answers for
#               a build nothing here knows, never for one tagged "TestFlight …". The Mac's clone has no
#               tags, so it always gets the flag. No TestFlight lock, no build number, no tag.
# test-full, appstore, appstore-check, listing-* and beta-* need a Mac whose entry and runner know them
# (remote-xcode-install.sh from this checkout); an older one refuses them (exit 2) and runs nothing.
# Hosts, per clone (git config is shared by every worktree of the clone and never committed):
#   git config lidarka.remote.hosts   "<ssh alias> …"   the build Macs, space-separated, in tie order
#   git config lidarka.remote.laptops "<ssh alias> …"   those of them on battery (optional)
# LK_REMOTE_HOSTS / LK_REMOTE_LAPTOPS in the environment, when set, win over git config. No hosts at
# all is a usage error (exit 2) that says how to set them.
# On a Mac, ~/lk-build/bin/remote-xcode-entry.sh (the build key's forced command) answers, and
# remote-xcode-runner.sh (a LaunchAgent) runs the job.
# - probe: asks every Mac at once, `ssh -o ConnectTimeout=8 -o BatchMode=yes <host> probe`, and prints
#   one JSON probe per host on stdout, in host order (the shape: remote-xcode-choose.cjs). Each ssh
#   gets 8 s in all, enforced here: a Mac that is asleep, off the network, refuses the key or answers
#   no probe is `{"host":…,"reachable":false}`, named on stderr. It never waits longer than that.
# - choose: checks the job and --host before any ssh, probes, then prints the chosen host. Exit 1 when
#   no Mac is eligible (or the --host one is not), with one `  <host>: <reason>` line per host on
#   stderr; exit 2 on a usage error. The Xcode pin is this checkout's config/xcode-version.
# - run: builds a commit (HEAD, or --sha: 4 to 40 hex digits of a commit here) on the chosen Mac.
#   1. It refuses a dirty working tree (changed or untracked files; exit 1): the Mac builds commits.
#   2. The log is build/remote/<UTC>-<job>.log (git-ignored), created exclusively for this run (-2,
#      -3… for another run of the same second); its first line names the sha. When an `origin`
#      remote exists and none of its branches holds the sha, it warns and builds anyway.
#   3. The Xcode pin is the commit's own config/xcode-version (none: refused, exit 1). It probes and
#      chooses as `choose` does (--host still needs the Mac eligible), and prints each Mac's verdict.
#      A testflight job first takes the TestFlight lock, ${LK_BUILD_HOME:-~/.lk-build}/testflight.lock:
#      ONE for every worktree here, a kernel flock (util-linux flock(1) on descriptor 8), held until
#      this dispatcher ends and closed in the processes it starts. Another TestFlight run holding it:
#      this one says so once and waits (Ctrl-C ends the wait; nothing ran). build and test never take
#      it. A lock that cannot be opened or taken refuses the run (exit 1).
#   4. `git push <host>:lk-build/lidarka <sha>:refs/lk-build/<sha>` over the same ssh options: the
#      commit arrives by this push; the Mac needs no other credential.
#   4b. A testflight job's build number is reserved, under the lock: above both the UTC minute
#      (YYYYMMDDHHmm) and the last number issued, ${LK_BUILD_HOME:-~/.lk-build}/testflight-last-build,
#      which then holds it (written whole, before the run: a failed run's number stays used). A file
#      there that does not hold a 12-digit number, a clock that gives none, or a record that cannot be
#      written refuses the run (exit 1) before it reaches the Mac.
#   5. `ssh <host> run <job> <sha> [<n>]`, its output on stdout, appended to the log and kept in this
#      run's private copy (its temp dir), where its run id and TestFlight lines are read. Its stdin is
#      the read end of a FIFO whose ONLY write end this dispatcher holds (descriptor 7, closed in every
#      other process): when this dispatcher is gone, ssh reads EOF, the Mac's entry reads EOF, and the
#      entry stops the run. ServerAliveInterval 15 × 4 ends the connection to a Mac that went away.
#   6. The exit code is the job's: the entry's, as ssh returns it (75: the Mac was locked; 69: no
#      runner in its console session; 74: the job's cleanup failed; 71: the job was not started; 70:
#      its runner died, or its job would not stop; 255: ssh failed or the connection was lost, and
#      then, with the run's id known, it asks the Mac once to stop the run). On success it appends
#      `host\tjob\tseconds` to ${LK_BUILD_HOME:-~/.lk-build}/history.tsv (a row that cannot be written
#      is a warning). A testflight job that ends 0 with `testflight: OK: build <N>` (VALID) gets a
#      local annotated tag `build/<N>` on the shipped commit, "TestFlight <version> (<N>)" (an appstore
#      job's: "App Store <version> (<N>)", which `run beta submit` looks for), the version from the
#      job's `testflight: archived` line (docs/dev/releasing.md). Never pushed; a tag that cannot be
#      made is a warning.
#   7. A screens job that ran (any exit but 69, 71, 75 and 255: a failed run's pictures show why)
#      is fetched as `fetch` does, into build/screens/<run-id>/; a fetch that fails is a warning
#      (the PNGs stay on the Mac for the newest three runs).
#   Interrupted (INT, TERM, HUP; exit 130, 143, 129): while probing, it stops the probes; while
#   pushing, the push; while running, it sends `stop <run-id>` (the id this run's own entry printed
#   first), so the Mac kills the job, runs its cleanup and frees its lock, and waits for the run's end
#   on the stream (30 s at most). Without an id (none within 5 s), or when the stop fails, it closes
#   the FIFO instead: the entry then stops or cancels the run itself. A signal that comes while a
#   process starts is held until its PID is known.
# - stop <host> <run-id>: `ssh <host> stop <run-id>`, for a run whose dispatcher is gone (the id is in
#   its log's `remote-xcode: run <run-id>:` line).
# - fetch <host> <run-id>: `ssh <host> fetch screens <run-id>` streams the ended screens run's PNGs as
#   a tar; it is read whole into a temp dir and accepted only as a flat set of regular files named
#   [a-z0-9-]+.png, each once, then unpacked into build/screens/<run-id>/ (git-ignored; refused when
#   that folder exists). It prints the count and each device's picture size (from the PNG headers).
# - Key: LK_BUILD_SSH_KEY, default ~/.ssh/lk_build_ed25519 (`-i`, with IdentitiesOnly so no other key
#   is tried). Its path and contents are never printed. No readable key: exit 1.
# - Needs node (the choice) and, for testflight, flock(1).
# - A bad job, host, sha or command is never printed back: the error names the argument.
set -euo pipefail

LK_REMOTE_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LK_REMOTE_ROOT="$(cd "$LK_REMOTE_SCRIPTS/../.." && pwd)"
LK_REMOTE_CHOOSE="$LK_REMOTE_SCRIPTS/remote-xcode-choose.cjs"
LK_PROBE_SECONDS=8
LK_RUN_ID_RE='^[0-9]{8}T[0-9]{6}Z-[0-9]{1,10}$'
LK_HOST_RE='^[A-Za-z0-9][A-Za-z0-9.-]{0,62}$'
LK_STATE="${LK_BUILD_HOME:-$HOME/.lk-build}"

# lk_setting <env name> <git config key>: the environment's value when the variable is set (even
# empty), else this clone's git config value, else nothing (status 1).
lk_setting() {
  if [ -n "${!1+set}" ]; then
    printf '%s' "${!1}"
    return 0
  fi
  git -C "$LK_REMOTE_ROOT" config --get "$2" 2>/dev/null
}

# The Macs, in remote-xcode-choose.cjs's order (tie order), and the laptops among them. Both are
# exported as resolved, so the chooser sees what this script sees.
LK_HOSTS_SET=1
LK_REMOTE_HOSTS="$(lk_setting LK_REMOTE_HOSTS lidarka.remote.hosts)" || LK_HOSTS_SET=""
LK_REMOTE_LAPTOPS="$(lk_setting LK_REMOTE_LAPTOPS lidarka.remote.laptops)" || LK_REMOTE_LAPTOPS=""
export LK_REMOTE_HOSTS LK_REMOTE_LAPTOPS
read -r -a LK_HOSTS <<<"$LK_REMOTE_HOSTS"
read -r -a LK_LAPTOPS <<<"$LK_REMOTE_LAPTOPS"
# lk_names_ok <name…>: every name an SSH alias, none repeated.
lk_names_ok() {
  local host seen=" "
  for host in "$@"; do
    [[ $host =~ $LK_HOST_RE ]] || return 1
    case "$seen" in *" $host "*) return 1 ;; esac
    seen="$seen$host "
  done
}
lk_hosts_ok() {
  [ "${#LK_HOSTS[@]}" -gt 0 ] && lk_names_ok "${LK_HOSTS[@]}"
}

lk_usage() {
  local hosts
  hosts="$(IFS='|'; echo "${LK_HOSTS[*]}")"
  echo "remote-xcode: usage: remote-xcode.sh probe | choose <job> [--host $hosts] | run <job> [--full | --appstore [--check]] [--sha <sha>] [--host $hosts] | run listing [plan | apply] [--variant ai|noai] [--screens <run-id>] [--sha <sha>] [--host $hosts] | run beta [plan | apply | submit <build> [--dry-run] [--yes-this-is-an-appstore-build]] [--sha <sha>] [--host $hosts] | stop <host> <run-id> | fetch <host> <run-id>" >&2
}

# The dispatcher's ssh options, before the host: `ssh "${LK_SSH_OPTS[@]}" <host> <command…>`.
LK_SSH_KEY="${LK_BUILD_SSH_KEY:-$HOME/.ssh/lk_build_ed25519}"
LK_SSH_OPTS=(-o ConnectTimeout="$LK_PROBE_SECONDS" -o BatchMode=yes -i "$LK_SSH_KEY" -o IdentitiesOnly=yes)
# A run's and a stop's connections also end when the Mac stops answering: 4 keepalives, 15 s apart.
LK_SSH_LIVE=(-o ServerAliveInterval=15 -o ServerAliveCountMax=4)

# The run's temp dir (probe answers, the stream's private copy).
LK_REMOTE_TMP=""

# A run's state, for its interrupt and its EXIT trap.
LK_RUN_PHASE=""
LK_RUN_HOST=""
LK_RUN_LOG=""
LK_RUN_PUSH=""
LK_RUN_SSH=""
LK_RUN_READER=""
LK_RUN_FIFO=""
LK_RUN_STREAM=""
LK_DEFERRED=""
# A testflight run's reserved build number.
LK_TF_BUILD=""
LK_BUILD_RE='^[0-9]{12}$'
# A listing run's one argument for the Mac: <variant>:<screens run id> (variant ai, noai or auto); a
# beta submit's: its build number.
LK_RUN_ARG=""
LK_XCODE_RE='^[0-9]+(\.[0-9]+){0,2}$'

# lk_remote_cleanup: the EXIT trap. A run's processes still there are killed first; the temp dir goes.
lk_remote_cleanup() {
  set +e
  if [ -n "$LK_RUN_PUSH" ]; then kill -KILL -- "-$LK_RUN_PUSH" 2>/dev/null; fi
  if [ -n "$LK_RUN_SSH" ]; then kill -KILL "$LK_RUN_SSH" 2>/dev/null; fi
  if [ -n "$LK_RUN_READER" ]; then kill -KILL "$LK_RUN_READER" 2>/dev/null; fi
  if [ -n "$LK_RUN_FIFO" ]; then exec 7>&-; fi
  if [ -n "$LK_REMOTE_TMP" ]; then rm -rf -- "$LK_REMOTE_TMP"; fi
  return 0
}

# lk_remote_interrupt <exit code>: the INT, TERM and HUP trap of probe and choose: every probe worker
# is told to stop, all are waited for, then the script exits.
lk_remote_interrupt() {
  trap '' INT TERM HUP
  # shellcheck disable=SC2046 # one PID per word
  kill -TERM $(jobs -p) 2>/dev/null || true
  wait 2>/dev/null || true
  exit "$1"
}

# A probe worker's own ssh and clock (set in the worker's subshell), for its TERM trap.
LK_PROBE_SSH=""
LK_PROBE_CLOCK=""

# lk_probe_stop: a probe worker's TERM trap: its ssh and its clock go, it waits for them, it ends.
lk_probe_stop() {
  # shellcheck disable=SC2046 # one PID per word
  kill -KILL $(jobs -p) 2>/dev/null || true
  wait 2>/dev/null || true
  exit 143
}

# lk_probe_host <host> <dir>: runs `probe` on <host>, its answer to <dir>/<host>.out, then writes
# <dir>/<host>.status: ssh's exit code, or `timeout` once LK_PROBE_SECONDS have passed (ssh is then
# killed). Run it in the background with stderr to /dev/null.
lk_probe_host() {
  local host="$1" dir="$2" rc=0
  trap lk_probe_stop TERM
  # ssh itself is the background job, so the kill below reaches it.
  ssh "${LK_SSH_OPTS[@]}" "$host" probe </dev/null >"$dir/$host.out" 2>/dev/null 8>&- &
  LK_PROBE_SSH=$!
  sleep "$LK_PROBE_SECONDS" &
  LK_PROBE_CLOCK=$!
  while kill -0 "$LK_PROBE_SSH" 2>/dev/null; do
    if ! kill -0 "$LK_PROBE_CLOCK" 2>/dev/null; then
      kill -KILL "$LK_PROBE_SSH" 2>/dev/null || true
      wait "$LK_PROBE_SSH" 2>/dev/null || true
      LK_PROBE_SSH=""
      LK_PROBE_CLOCK=""
      echo timeout >"$dir/$host.status"
      return 0
    fi
    sleep 0.1
  done
  kill "$LK_PROBE_CLOCK" 2>/dev/null || true
  wait "$LK_PROBE_SSH" || rc=$?
  wait "$LK_PROBE_CLOCK" 2>/dev/null || true
  LK_PROBE_SSH=""
  LK_PROBE_CLOCK=""
  echo "$rc" >"$dir/$host.status"
}

# lk_remote_probe <dir>: probes every Mac in parallel; one JSON probe line per host on stdout.
lk_remote_probe() {
  local dir="$1" host status
  for host in "${LK_HOSTS[@]}"; do
    lk_probe_host "$host" "$dir" 2>/dev/null &
  done
  wait
  for host in "${LK_HOSTS[@]}"; do
    status="$(cat "$dir/$host.status" 2>/dev/null || echo none)"
    case "$status" in
      0)
        node "$LK_REMOTE_CHOOSE" probe-line "$host" "$dir/$host.out"
        continue
        ;;
      timeout) echo "remote-xcode: $host: no answer to probe within $LK_PROBE_SECONDS s" >&2 ;;
      none) echo "remote-xcode: $host: the probe did not finish" >&2 ;;
      *) echo "remote-xcode: $host: ssh ended with exit $status (unreachable, or the build key is not authorized there)" >&2 ;;
    esac
    printf '{"host":"%s","reachable":false}\n' "$host"
  done
}

# lk_say <line>: a line of the dispatcher's own, on stderr and in the run's log.
lk_say() {
  printf '%s\n' "$*" >&2
  if [ -n "$LK_RUN_LOG" ]; then printf '%s\n' "$*" >>"$LK_RUN_LOG"; fi
}

# lk_say_file <file>: a file's lines, as lk_say says them.
lk_say_file() {
  [ -s "$1" ] || return 0
  cat "$1" >&2 7>&-
  if [ -n "$LK_RUN_LOG" ]; then cat "$1" >>"$LK_RUN_LOG" 7>&-; fi
}

# lk_hold_signals / lk_run_traps: around starting a process. A signal that comes before its PID is
# recorded waits in LK_DEFERRED and is acted on once the PID is known.
lk_hold_signals() {
  LK_DEFERRED=""
  trap 'LK_DEFERRED=130' INT
  trap 'LK_DEFERRED=143' TERM
  trap 'LK_DEFERRED=129' HUP
}
lk_run_traps() {
  trap 'lk_run_interrupt 130' INT
  trap 'lk_run_interrupt 143' TERM
  trap 'lk_run_interrupt 129' HUP
  if [ -n "$LK_DEFERRED" ]; then lk_run_interrupt "$LK_DEFERRED"; fi
}

# lk_run_id: the run's id, as THIS run's entry printed it first (from the run's private copy of its
# stream); empty until it has come.
lk_run_id() {
  local id
  [ -n "$LK_RUN_STREAM" ] && [ -f "$LK_RUN_STREAM" ] || return 0
  id="$(sed -n 's/^remote-xcode: run \([0-9]\{8\}T[0-9]\{6\}Z-[0-9]\{1,10\}\): .*/\1/p' "$LK_RUN_STREAM" 7>&- | sed -n '1p' 7>&-)"
  if [[ $id =~ $LK_RUN_ID_RE ]]; then echo "$id"; fi
}

# lk_nap: a short wait that never holds the FIFO's write end.
lk_nap() {
  sleep 0.2 7>&-
}

# lk_close_fifo: this dispatcher's write end goes: ssh, and then the Mac's entry, read EOF.
lk_close_fifo() {
  if [ -n "$LK_RUN_FIFO" ]; then
    exec 7>&-
    LK_RUN_FIFO=""
  fi
}

# lk_reserve_log <dir> <stamp> <job>: a log of this run's own, created exclusively (noclobber).
lk_reserve_log() {
  local dir="$1" stamp="$2" job="$3" n=1 name
  while [ "$n" -le 99 ]; do
    if [ "$n" = 1 ]; then name="$dir/$stamp-$job.log"; else name="$dir/$stamp-$job-$n.log"; fi
    if (set -C && : >"$name") 2>/dev/null; then
      echo "$name"
      return 0
    fi
    n=$((n + 1))
  done
  return 1
}

# lk_run_stop: the run's interrupt, once it is on the Mac: `stop <run-id>`, then the run's own
# connection ends with the run's exit. Without an id (none within 5 s), or when the stop fails, the
# FIFO is closed instead. The connection gets 30 s to end, then ssh is killed.
lk_run_stop() {
  local id="" polls=0 rc=0
  while :; do
    id="$(lk_run_id)"
    [ -z "$id" ] || break
    if [ -z "$LK_RUN_SSH" ] || ! kill -0 "$LK_RUN_SSH" 2>/dev/null || [ "$polls" -ge 25 ]; then break; fi
    polls=$((polls + 1))
    lk_nap
  done
  if [ -n "$id" ]; then
    lk_say "remote-xcode: interrupted: stopping run $id on $LK_RUN_HOST"
    # shellcheck disable=SC2029 # the id is checked (lk_run_id): it expands here, on purpose
    ssh "${LK_SSH_OPTS[@]}" "${LK_SSH_LIVE[@]}" "$LK_RUN_HOST" "stop $id" </dev/null >"$LK_REMOTE_TMP/stop.out" 2>&1 7>&- 8>&- || rc=$?
    lk_say_file "$LK_REMOTE_TMP/stop.out"
    if [ "$rc" != 0 ]; then lk_say "remote-xcode: the stop of run $id failed or was not confirmed (exit $rc): closing the connection, so the Mac stops the run itself"; fi
  else
    lk_say "remote-xcode: interrupted: no run id from $LK_RUN_HOST yet: closing the connection, so the Mac cancels the run itself"
  fi
  if [ -z "$id" ] || [ "$rc" != 0 ]; then lk_close_fifo; fi
  if [ -n "$LK_RUN_SSH" ]; then
    polls=0
    while kill -0 "$LK_RUN_SSH" 2>/dev/null && [ "$polls" -lt 150 ]; do
      polls=$((polls + 1))
      lk_nap
    done
    lk_close_fifo
    kill -KILL "$LK_RUN_SSH" 2>/dev/null
    wait "$LK_RUN_SSH" 2>/dev/null
    LK_RUN_SSH=""
  fi
  if [ -n "$LK_RUN_READER" ]; then
    polls=0
    while kill -0 "$LK_RUN_READER" 2>/dev/null && [ "$polls" -lt 25 ]; do
      polls=$((polls + 1))
      lk_nap
    done
    kill -KILL "$LK_RUN_READER" 2>/dev/null
    wait "$LK_RUN_READER" 2>/dev/null
    LK_RUN_READER=""
  fi
}

# lk_run_interrupt <exit code>: run's INT, TERM and HUP trap, by phase. One more signal while it works
# does not cut it short.
lk_run_interrupt() {
  set +e
  trap ':' INT TERM HUP
  case "$LK_RUN_PHASE" in
    wait) lk_say "remote-xcode: interrupted while waiting for the TestFlight lock: nothing ran" ;;
    probe)
      # shellcheck disable=SC2046 # one PID per word
      kill -TERM $(jobs -p) 2>/dev/null
      wait 2>/dev/null
      ;;
    push)
      if [ -n "$LK_RUN_PUSH" ]; then
        kill -TERM -- "-$LK_RUN_PUSH" 2>/dev/null
        wait "$LK_RUN_PUSH" 2>/dev/null
        LK_RUN_PUSH=""
      fi
      lk_say "remote-xcode: interrupted while pushing: nothing ran"
      ;;
    run) lk_run_stop ;;
  esac
  exit "$1"
}

# lk_history_add <host> <job> <seconds>: the choice's history gains a row. It never fails.
lk_history_add() {
  local file="$LK_STATE/history.tsv"
  if ! mkdir -p "$LK_STATE" 2>/dev/null; then
    lk_say "remote-xcode: warning: no history row: $LK_STATE cannot be made"
    return 0
  fi
  if [ -e "$file" ] && [ ! -f "$file" ]; then
    lk_say "remote-xcode: warning: $file is not a regular file: no history row"
    return 0
  fi
  if ! { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$file"; } 2>/dev/null; then
    lk_say "remote-xcode: warning: no history row: $file cannot be appended to"
  fi
  return 0
}

# lk_tf_lock: the TestFlight lock (header, run 3), on descriptor 8 until this dispatcher ends:
# util-linux flock(1) locks the descriptor it is given, so the lock stays with this shell's open file
# after flock exits. It waits for another TestFlight run, saying so once. 1 when it cannot be had.
lk_tf_lock() {
  local lock="$LK_STATE/testflight.lock" said="" rc
  if ! command -v flock >/dev/null 2>&1; then
    lk_say "remote-xcode: refused: flock (util-linux) is not installed, so the TestFlight lock cannot be taken: nothing ran"
    return 1
  fi
  if ! mkdir -p "$LK_STATE" 2>/dev/null || ! { exec 8>>"$lock"; } 2>/dev/null; then
    lk_say "remote-xcode: refused: the TestFlight lock $lock cannot be opened: nothing ran"
    return 1
  fi
  while :; do
    rc=0
    flock -n 8 7>&- || rc=$?
    case "$rc" in
      0) break ;;
      1) ;;
      *)
        lk_say "remote-xcode: refused: the TestFlight lock $lock cannot be taken (flock exit $rc): nothing ran"
        return 1
        ;;
    esac
    if [ -z "$said" ]; then
      lk_say "remote-xcode: another TestFlight run holds $lock: waiting for it (TestFlight runs go one at a time, so their build numbers never collide)"
      said=1
    fi
    sleep 1 7>&- 8>&-
  done
  if [ -n "$said" ]; then lk_say "remote-xcode: the TestFlight lock is free: going on"; fi
}

# lk_tf_reserve: the build number, under the TestFlight lock, into LK_TF_BUILD (header, run 4b).
lk_tf_reserve() {
  local file="$LK_STATE/testflight-last-build" last=0 minute="" next
  if [ -e "$file" ] || [ -L "$file" ]; then
    last=""
    if [ -f "$file" ]; then last="$(sed -n 1p "$file" 2>/dev/null || true)"; fi
    if ! [[ $last =~ $LK_BUILD_RE ]]; then
      lk_say "remote-xcode: refused: $file does not hold the last TestFlight build number (12 digits): write the highest build App Store Connect has for the app there, then run again; nothing ran"
      return 1
    fi
  fi
  minute="$(date -u +%Y%m%d%H%M 7>&- 8>&-)" || minute=""
  if ! [[ $minute =~ $LK_BUILD_RE ]]; then
    lk_say "remote-xcode: refused: the clock gives no build number (YYYYMMDDHHmm): nothing ran"
    return 1
  fi
  # Above both the minute and the last number issued (10#: a leading zero is no octal).
  next=$((10#$minute > 10#$last ? 10#$minute : 10#$last))
  next=$((next + 1))
  if ! [[ $next =~ $LK_BUILD_RE ]] ||
    ! { printf '%s\n' "$next" >"$file.tmp.$$" && mv -f "$file.tmp.$$" "$file"; } 2>/dev/null; then
    rm -f "$file.tmp.$$" 2>/dev/null || true
    lk_say "remote-xcode: refused: the TestFlight build number $next cannot be recorded in $file: nothing ran"
    return 1
  fi
  LK_TF_BUILD="$next"
  lk_say "remote-xcode: TestFlight build number reserved: $next (recorded in $file)"
}

# lk_testflight_summary: the TestFlight outcome, from the run's private copy of its stream.
lk_testflight_summary() {
  awk '
    /^testflight: uploaded build / { sub(/^testflight: /, ""); print "remote-xcode: TestFlight: " $0 }
    /^testflight: OK: build / { sub(/^testflight: OK: /, ""); print "remote-xcode: TestFlight: " $0 " is VALID on App Store Connect" }
  ' "$LK_RUN_STREAM" >"$LK_REMOTE_TMP/testflight"
  lk_say_file "$LK_REMOTE_TMP/testflight"
}

# lk_tf_tag <repo> <sha> <job>: a VALID TestFlight build's tag, build/<N> on <sha> (header, run 6):
# "TestFlight <version> (<N>)", or "App Store <version> (<N>)" for an appstore job. It never fails the
# run.
lk_tf_tag() {
  local repo="$1" sha="$2" job="$3" tag="build/$LK_TF_BUILD" version kind=TestFlight
  if ! grep -qx "testflight: OK: build $LK_TF_BUILD" "$LK_RUN_STREAM" 7>&- 8>&-; then
    lk_say "remote-xcode: warning: the run did not report build $LK_TF_BUILD VALID: no tag $tag"
    return 0
  fi
  version="$(sed -n "s/^testflight: archived [^ ]* \([0-9][0-9.]*\) ($LK_TF_BUILD), .*/\1/p" "$LK_RUN_STREAM" 7>&- 8>&- | sed -n 1p)"
  if ! [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    lk_say "remote-xcode: warning: no archived version for build $LK_TF_BUILD in the run's output: no tag $tag"
    return 0
  fi
  if [ "$job" = appstore ]; then kind="App Store"; fi
  if git -C "$repo" tag -a -m "$kind $version ($LK_TF_BUILD)" "$tag" "$sha" >"$LK_REMOTE_TMP/tag.out" 2>&1 7>&- 8>&-; then
    lk_say "remote-xcode: tagged $sha as $tag: $kind $version ($LK_TF_BUILD) (local; not pushed)"
  else
    lk_say_file "$LK_REMOTE_TMP/tag.out"
    lk_say "remote-xcode: warning: the tag $tag could not be made"
  fi
  return 0
}

# lk_tf_job <job>: whether the job uploads a build (the TestFlight lock, a build number, a tag).
lk_tf_job() {
  [ "$1" = testflight ] || [ "$1" = appstore ]
}

# lk_appstore_job <job>: whether the job builds an App Store candidate (refused for a spec that names
# the internal tools' flag itself).
lk_appstore_job() {
  [ "$1" = appstore ] || [ "$1" = appstore-check ]
}

# lk_check_summary: an App Store check's outcome, from the run's private copy of its stream.
lk_check_summary() {
  awk '
    /^appstore-check: (internal tools: |the \.ipa is signed by |OK: )/ { sub(/^appstore-check: /, ""); print "remote-xcode: App Store check: " $0 }
  ' "$LK_RUN_STREAM" >"$LK_REMOTE_TMP/check"
  lk_say_file "$LK_REMOTE_TMP/check"
}

# lk_remote_run <job> [--full | --appstore [--check]] [--sha <sha>] [--host <host>]: see the header.
lk_remote_run() {
  local job="" sha="" host="" with_host="" repo resolved dirty pin rc=0 started seconds re_hex='^[0-9a-fA-F]{4,40}$'
  local variant="" screens="" newest yes=""
  if [ $# -lt 1 ]; then
    lk_usage
    return 2
  fi
  job="$1"
  shift
  # `listing [plan | apply]`: the job is listing-plan (the default) or listing-apply.
  if [ "$job" = listing ]; then
    job=listing-plan
    case "${1:-}" in
      plan | apply)
        job="listing-$1"
        shift
        ;;
    esac
  fi
  # `beta [plan | apply | submit <build>]`: beta-plan (the default), beta-apply or beta-submit.
  if [ "$job" = beta ]; then
    job=beta-plan
    case "${1:-}" in
      plan | apply)
        job="beta-$1"
        shift
        ;;
      submit)
        if [ $# -lt 2 ] || ! [[ $2 =~ $LK_BUILD_RE ]]; then
          echo "remote-xcode: beta submit: <build> is the build number, 12 digits (as tag build/<N> names it)" >&2
          return 2
        fi
        job=beta-submit
        LK_RUN_ARG="$2"
        shift 2
        ;;
    esac
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --variant | --screens)
        if [ $# -lt 2 ] || [ "${job%-*}" != listing ]; then
          echo "remote-xcode: --variant and --screens go with listing only" >&2
          return 2
        fi
        if [ "$1" = --variant ]; then
          if [ "$2" != ai ] && [ "$2" != noai ]; then
            echo "remote-xcode: --variant: ai or noai" >&2
            return 2
          fi
          variant="$2"
        else
          if ! [[ $2 =~ $LK_RUN_ID_RE ]]; then
            echo "remote-xcode: --screens: not a screens run id (<UTC yyyymmddThhmmssZ>-<number>, as build/screens/ names it)" >&2
            return 2
          fi
          screens="$2"
        fi
        shift 2
        ;;
      --dry-run | --yes-this-is-an-appstore-build)
        if [ "${job%-dry}" != beta-submit ]; then
          echo "remote-xcode: --dry-run and --yes-this-is-an-appstore-build go with beta submit only" >&2
          return 2
        fi
        if [ "$1" = --dry-run ]; then job=beta-submit-dry; else yes=1; fi
        shift
        ;;
      --full | --appstore | --check)
        # A job's variant: test --full is test-full, testflight --appstore is appstore, and
        # testflight --appstore --check is appstore-check.
        case "$job $1" in
          "test --full") job=test-full ;;
          "testflight --appstore") job=appstore ;;
          "appstore --check") job=appstore-check ;;
          *)
            echo "remote-xcode: --full goes with test only, --appstore with testflight only, --check after --appstore only" >&2
            return 2
            ;;
        esac
        shift
        ;;
      --sha | --host)
        if [ $# -lt 2 ]; then
          lk_usage
          return 2
        fi
        if [ "$1" = --sha ]; then
          # Checked here: an empty value (a variable that expanded to nothing) is never HEAD.
          if ! [[ $2 =~ $re_hex ]]; then
            echo "remote-xcode: --sha: not 4 to 40 hex digits of a commit" >&2
            return 2
          fi
          sha="$2"
        else
          host="$2" with_host=1
        fi
        shift 2
        ;;
      *)
        lk_usage
        return 2
        ;;
    esac
  done
  # The job and --host first: a typo reaches no Mac.
  if [ -n "$with_host" ]; then
    node "$LK_REMOTE_CHOOSE" check "$job" --host "$host" || return $?
  else
    node "$LK_REMOTE_CHOOSE" check "$job" || return $?
  fi
  # A listing's screenshots: the run named, else the newest one fetched here (header).
  if [ "${job%-*}" = listing ]; then
    if [ -z "$screens" ]; then
      newest="$(find "$LK_REMOTE_ROOT/build/screens" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | grep -E "$LK_RUN_ID_RE" | sort | tail -n 1)" || newest=""
      if [ -z "$newest" ]; then
        echo "remote-xcode: listing: no screens run in build/screens/ here: pass --screens <run-id>" >&2
        return 2
      fi
      screens="$newest"
      echo "remote-xcode: listing: screenshots of screens run $screens (the newest in build/screens/)" >&2
    fi
    LK_RUN_ARG="${variant:-auto}:$screens"
  fi
  # A beta submission takes an App Store candidate only: checked here, where the tags and the
  # dispatcher's logs are (header); the Mac then gets the flag.
  if [ "${job%-dry}" = beta-submit ]; then
    if [ -z "$LK_RUN_ARG" ]; then
      lk_usage
      return 2
    fi
    if ! node "$LK_REMOTE_ROOT/scripts/ci/asc-beta.cjs" candidate "$LK_RUN_ARG" ${yes:+--yes-this-is-an-appstore-build} >&2; then
      echo "remote-xcode: refused: build $LK_RUN_ARG is not known here as an App Store candidate (above): nothing ran" >&2
      return 1
    fi
  fi
  if ! repo="$(git -C "$LK_REMOTE_SCRIPTS" rev-parse --show-toplevel 2>/dev/null)"; then
    echo "remote-xcode: run: this script is not in a git checkout" >&2
    return 1
  fi
  if ! resolved="$(git -C "$repo" rev-parse --verify --quiet "${sha:-HEAD}^{commit}")"; then
    if [ -n "$sha" ]; then echo "remote-xcode: --sha: not a commit in this repository" >&2; else echo "remote-xcode: HEAD is not a commit" >&2; fi
    return 2
  fi
  sha="$resolved"
  # An App Store candidate whose project.yml still names the internal tools' flag would only fail on
  # the Mac, after taking the lock and a build number: refused here instead.
  if lk_appstore_job "$job" && ! git -C "$repo" show "$sha:project.yml" 2>/dev/null |
    node "$LK_REMOTE_ROOT/scripts/release/internal-scan.cjs" --spec - >&2; then
    echo "remote-xcode: refused: an App Store build of this commit would carry the internal tools (project.yml above): nothing ran" >&2
    return 1
  fi
  # Every build for TestFlight carries a version of its own (docs/dev/releasing.md): one with changes
  # that no release has would go out under the last release's number.
  if lk_tf_job "$job" && ! (cd "$repo" && node "$LK_REMOTE_ROOT/scripts/release/release.cjs" released "$sha") >&2; then
    echo "remote-xcode: refused: this commit is not a release (above): nothing ran" >&2
    return 1
  fi
  dirty="$(git --no-optional-locks -C "$repo" status --porcelain --untracked-files=normal)"
  if [ -n "$dirty" ]; then
    echo "remote-xcode: refused: the working tree is dirty ($(printf '%s\n' "$dirty" | wc -l | tr -d ' ') changed or untracked paths): commit or remove them; a Mac builds commits only" >&2
    return 1
  fi
  # The commit's own Xcode pin: the Mac must have exactly that Xcode.
  pin="$(git -C "$repo" show "$sha:config/xcode-version" 2>/dev/null | tr -d '[:space:]')" || pin=""
  if ! [[ $pin =~ $LK_XCODE_RE ]]; then
    echo "remote-xcode: refused: the commit has no config/xcode-version holding an Xcode version: nothing ran" >&2
    return 1
  fi
  export LK_XCODE_PIN="$pin"

  mkdir -p "$LK_REMOTE_ROOT/build/remote"
  if ! LK_RUN_LOG="$(lk_reserve_log "$LK_REMOTE_ROOT/build/remote" "$(date -u +%Y%m%dT%H%M%SZ)" "$job")"; then
    echo "remote-xcode: cannot create a log in $LK_REMOTE_ROOT/build/remote" >&2
    return 1
  fi
  lk_say "remote-xcode: $job at $sha (log: $LK_RUN_LOG)"
  if git -C "$repo" remote get-url origin >/dev/null 2>&1 &&
    [ -z "$(git -C "$repo" for-each-ref --contains "$sha" --format='%(refname)' refs/remotes/origin/ 2>/dev/null)" ]; then
    lk_say "remote-xcode: warning: $sha is not on origin (no origin branch here holds it): building it anyway"
  fi

  trap lk_remote_cleanup EXIT
  trap 'lk_run_interrupt 130' INT
  trap 'lk_run_interrupt 143' TERM
  trap 'lk_run_interrupt 129' HUP
  LK_REMOTE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lk-remote-xcode.XXXXXX")"

  # TestFlight runs go one at a time across every Mac (header, run 3).
  if lk_tf_job "$job"; then
    LK_RUN_PHASE="wait"
    lk_tf_lock || return 1
  fi

  LK_RUN_PHASE=probe
  lk_remote_probe "$LK_REMOTE_TMP" >"$LK_REMOTE_TMP/probes.jsonl" 2>"$LK_REMOTE_TMP/probe.err"
  lk_say_file "$LK_REMOTE_TMP/probe.err"
  if [ -n "$with_host" ]; then
    LK_RUN_HOST="$(node "$LK_REMOTE_CHOOSE" choose "$LK_REMOTE_TMP/probes.jsonl" "$LK_STATE/history.tsv" "$job" --host "$host" 2>"$LK_REMOTE_TMP/choose.err")" || rc=$?
  else
    LK_RUN_HOST="$(node "$LK_REMOTE_CHOOSE" choose "$LK_REMOTE_TMP/probes.jsonl" "$LK_STATE/history.tsv" "$job" 2>"$LK_REMOTE_TMP/choose.err")" || rc=$?
  fi
  lk_say_file "$LK_REMOTE_TMP/choose.err"
  if [ "$rc" != 0 ]; then return "$rc"; fi
  node "$LK_REMOTE_CHOOSE" verdicts "$LK_REMOTE_TMP/probes.jsonl" >"$LK_REMOTE_TMP/verdicts"
  lk_say "remote-xcode: the Macs (Xcode $pin pinned):"
  lk_say_file "$LK_REMOTE_TMP/verdicts"
  lk_say "remote-xcode: $job goes to $LK_RUN_HOST"

  LK_RUN_PHASE=push
  lk_say "remote-xcode: pushing $sha to $LK_RUN_HOST:lk-build/lidarka as refs/lk-build/$sha"
  lk_hold_signals
  set -m
  GIT_SSH_COMMAND="ssh$(printf ' %q' "${LK_SSH_OPTS[@]}")" GIT_SSH_VARIANT=ssh \
    git -C "$repo" push --no-verify "$LK_RUN_HOST:lk-build/lidarka" "$sha:refs/lk-build/$sha" </dev/null >"$LK_REMOTE_TMP/push.out" 2>&1 8>&- &
  LK_RUN_PUSH=$!
  set +m
  lk_run_traps
  wait "$LK_RUN_PUSH" 2>/dev/null || rc=$?
  LK_RUN_PUSH=""
  lk_say_file "$LK_REMOTE_TMP/push.out"
  if [ "$rc" != 0 ]; then
    lk_say "remote-xcode: the push to $LK_RUN_HOST failed (exit $rc): nothing ran"
    return 1
  fi
  if lk_tf_job "$job"; then lk_tf_reserve || return 1; fi

  LK_RUN_PHASE=run
  LK_RUN_STREAM="$LK_REMOTE_TMP/stream"
  mkfifo "$LK_REMOTE_TMP/in" "$LK_REMOTE_TMP/out"
  lk_hold_signals
  # The reader and ssh start before descriptor 7 exists, so neither holds the FIFO's write end; ssh
  # opens its read end (stdin), and this shell then opens the write end, the only one: when this
  # shell is gone, ssh reads EOF, and so does the Mac's entry.
  set -m
  tee -a "$LK_RUN_LOG" "$LK_RUN_STREAM" <"$LK_REMOTE_TMP/out" 8>&- &
  LK_RUN_READER=$!
  # shellcheck disable=SC2029 # the job and the sha are checked: they expand here, on purpose
  ssh "${LK_SSH_OPTS[@]}" "${LK_SSH_LIVE[@]}" "$LK_RUN_HOST" "run $job $sha${LK_TF_BUILD:+ $LK_TF_BUILD}${LK_RUN_ARG:+ $LK_RUN_ARG}" <"$LK_REMOTE_TMP/in" >"$LK_REMOTE_TMP/out" 2>&1 8>&- &
  LK_RUN_SSH=$!
  set +m
  exec 7>"$LK_REMOTE_TMP/in"
  LK_RUN_FIFO=1
  lk_run_traps
  started=$SECONDS
  wait "$LK_RUN_SSH" 2>/dev/null || rc=$?
  LK_RUN_SSH=""
  lk_close_fifo
  wait "$LK_RUN_READER" 2>/dev/null || true
  LK_RUN_READER=""
  seconds=$((SECONDS - started))
  [ "$seconds" -ge 1 ] || seconds=1

  lk_say "remote-xcode: $job on $LK_RUN_HOST ended with exit $rc after $seconds s; log: $LK_RUN_LOG"
  case "$rc" in
    75) lk_say "remote-xcode: $LK_RUN_HOST was locked: another run holds it, or it is blocked (its log says why)" ;;
    69) lk_say "remote-xcode: $LK_RUN_HOST has no runner: is its console session logged in (automatic login)?" ;;
    74) lk_say "remote-xcode: the run's cleanup on $LK_RUN_HOST failed (its log says what): not a success" ;;
    70) lk_say "remote-xcode: the run's runner on $LK_RUN_HOST died, or its job would not stop: see its log" ;;
    71) lk_say "remote-xcode: the job was not started on $LK_RUN_HOST (its process group could not be recorded): nothing was checked out" ;;
    255)
      # The connection was lost (or ssh failed): a Mac that answers again is told to stop the run.
      local id
      id="$(lk_run_id)"
      if [ -n "$id" ]; then
        lk_say "remote-xcode: the connection to $LK_RUN_HOST was lost: asking it to stop run $id"
        # shellcheck disable=SC2029 # the id is checked (lk_run_id)
        ssh "${LK_SSH_OPTS[@]}" "${LK_SSH_LIVE[@]}" "$LK_RUN_HOST" "stop $id" </dev/null >"$LK_REMOTE_TMP/stop.out" 2>&1 8>&- || true
        lk_say_file "$LK_REMOTE_TMP/stop.out"
      fi
      ;;
  esac
  if lk_tf_job "$job"; then lk_testflight_summary || lk_say "remote-xcode: warning: the TestFlight summary could not be read"; fi
  if [ "$job" = appstore-check ]; then lk_check_summary || lk_say "remote-xcode: warning: the check's summary could not be read"; fi
  # A screens run that ran (even one that failed: its pictures show why) hands its PNGs over.
  if [ "$job" = screens ]; then
    case "$rc" in
      69 | 71 | 75 | 255) ;;
      *)
        local run_id
        run_id="$(lk_run_id)"
        if [ -n "$run_id" ]; then
          lk_screens_fetch "$LK_RUN_HOST" "$run_id" || lk_say "remote-xcode: warning: the screenshots were not fetched (later: remote-xcode.sh fetch $LK_RUN_HOST $run_id)"
        fi
        ;;
    esac
  fi
  if [ "$rc" = 0 ]; then lk_history_add "$LK_RUN_HOST" "$job" "$seconds" || true; fi
  if lk_tf_job "$job" && [ "$rc" = 0 ]; then lk_tf_tag "$repo" "$sha" "$job" || true; fi
  return "$rc"
}

# lk_screens_fetch <host> <run-id>: the PNGs of an ended screens run into build/screens/<run-id>/
# (header, fetch). 1 when there are none, the tar is not as the entry makes it, or the folder exists.
lk_screens_fetch() {
  local host="$1" id="$2" root="$LK_REMOTE_ROOT/build/screens" dir tmp rc=0 names kinds name re_name='^[a-z0-9-]+\.png$'
  dir="$root/$id"
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    lk_say "remote-xcode: screens: $dir is there already: not fetched again"
    return 1
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/lk-screens.XXXXXX")" || return 1
  # shellcheck disable=SC2029 # the id is checked (a run id): it expands here, on purpose
  ssh "${LK_SSH_OPTS[@]}" "${LK_SSH_LIVE[@]}" "$host" "fetch screens $id" </dev/null >"$tmp/screens.tar" 2>"$tmp/err" 7>&- 8>&- || rc=$?
  lk_say_file "$tmp/err"
  if [ "$rc" != 0 ]; then
    lk_say "remote-xcode: screens: no screenshots from $host for run $id (exit $rc)"
    rm -rf -- "$tmp"
    return 1
  fi
  # Only what the entry sends: flat regular files named [a-z0-9-]+.png, each once.
  if ! names="$(tar -tf "$tmp/screens.tar" 2>/dev/null)" || ! kinds="$(tar -tvf "$tmp/screens.tar" 2>/dev/null | cut -c1 | sort -u)" ||
    [ -z "$names" ] || [ "$kinds" != "-" ] || [ -n "$(printf '%s\n' "$names" | sort | uniq -d)" ]; then
    lk_say "remote-xcode: screens: the archive from $host is not a flat set of PNG files: refused"
    rm -rf -- "$tmp"
    return 1
  fi
  while IFS= read -r name; do
    if ! [[ $name =~ $re_name ]]; then
      lk_say "remote-xcode: screens: the archive from $host holds a name that is not [a-z0-9-]+.png: refused"
      rm -rf -- "$tmp"
      return 1
    fi
  done <<<"$names"
  mkdir -p "$tmp/out" "$root"
  tar -xf "$tmp/screens.tar" -C "$tmp/out" --no-same-owner --no-same-permissions
  mv -T -- "$tmp/out" "$dir"
  rm -rf -- "$tmp"
  lk_say "remote-xcode: screens: $(printf '%s\n' "$names" | wc -l | tr -d ' ') PNG in $dir"
  # The sizes, from each PNG's header, per device.
  # shellcheck disable=SC2016 # JavaScript in single quotes, not shell
  node -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const dir = process.argv[1];
    const groups = new Map();
    for (const name of fs.readdirSync(dir).sort()) {
      const b = fs.readFileSync(path.join(dir, name));
      const png = b.length > 24 && b.readUInt32BE(0) === 0x89504e47 && b.toString("latin1", 12, 16) === "IHDR";
      const size = png ? `${b.readUInt32BE(16)}×${b.readUInt32BE(20)}` : "not a PNG";
      const device = name.replace(/-(uk|en)-(light|dark)-[a-z0-9]+\.png$/, "");
      const key = `${device}: ${size}`;
      groups.set(key, (groups.get(key) ?? 0) + 1);
    }
    for (const [key, n] of groups) console.log(`remote-xcode: screens: ${key} (${n})`);
  ' "$dir" >"$root/.$id.sizes" 2>&1 7>&- 8>&- || true
  lk_say_file "$root/.$id.sizes"
  rm -f -- "$root/.$id.sizes"
}

# lk_remote_fetch <host> <run-id>: see the header.
lk_remote_fetch() {
  local known="" candidate
  if [ $# -ne 2 ]; then
    lk_usage
    return 2
  fi
  for candidate in "${LK_HOSTS[@]}"; do
    if [ "$1" = "$candidate" ]; then known=1; fi
  done
  if [ -z "$known" ]; then
    echo "remote-xcode: <host>: not one of ${LK_HOSTS[*]}" >&2
    lk_usage
    return 2
  fi
  if ! [[ $2 =~ $LK_RUN_ID_RE ]]; then
    echo "remote-xcode: <run-id>: not a run id (<UTC yyyymmddThhmmssZ>-<number>, as the run's first line names it)" >&2
    return 2
  fi
  lk_screens_fetch "$1" "$2"
}

# lk_remote_stop <host> <run-id>: see the header.
lk_remote_stop() {
  local known="" candidate
  if [ $# -ne 2 ]; then
    lk_usage
    return 2
  fi
  for candidate in "${LK_HOSTS[@]}"; do
    if [ "$1" = "$candidate" ]; then known=1; fi
  done
  if [ -z "$known" ]; then
    echo "remote-xcode: <host>: not one of ${LK_HOSTS[*]}" >&2
    lk_usage
    return 2
  fi
  if ! [[ $2 =~ $LK_RUN_ID_RE ]]; then
    echo "remote-xcode: <run-id>: not a run id (<UTC yyyymmddThhmmssZ>-<number>, as the run's first line names it)" >&2
    return 2
  fi
  # shellcheck disable=SC2029 # the host and the id are checked above
  ssh "${LK_SSH_OPTS[@]}" "${LK_SSH_LIVE[@]}" "$1" "stop $2" </dev/null || return $?
}

lk_remote_main() {
  local command="${1:-}" rc=0
  if [ -z "$LK_HOSTS_SET" ]; then
    echo "remote-xcode: no build Macs configured. Name them once per clone (shared by its worktrees):" >&2
    echo "  git config lidarka.remote.hosts \"<ssh alias> …\"      # tie order: the first one wins a tie" >&2
    echo "  git config lidarka.remote.laptops \"<ssh alias> …\"    # optional: those on battery" >&2
    echo "or set LK_REMOTE_HOSTS (and LK_REMOTE_LAPTOPS) for one run. See docs/dev/remote-builds.md." >&2
    return 2
  fi
  if ! lk_hosts_ok; then
    echo "remote-xcode: LK_REMOTE_HOSTS / lidarka.remote.hosts: not a space-separated list of distinct SSH aliases ([A-Za-z0-9][A-Za-z0-9.-]*)" >&2
    return 2
  fi
  if [ "${#LK_LAPTOPS[@]}" -gt 0 ] && ! lk_names_ok "${LK_LAPTOPS[@]}"; then
    echo "remote-xcode: LK_REMOTE_LAPTOPS / lidarka.remote.laptops: not a space-separated list of distinct SSH aliases ([A-Za-z0-9][A-Za-z0-9.-]*)" >&2
    return 2
  fi
  case "$command" in
    probe | choose | run | stop | fetch)
      if ! command -v node >/dev/null 2>&1; then
        echo "remote-xcode: node is not on PATH (the choice needs it)" >&2
        return 1
      fi
      if [ ! -r "$LK_SSH_KEY" ] || [ ! -f "$LK_SSH_KEY" ]; then
        echo "remote-xcode: no readable build key (LK_BUILD_SSH_KEY, default ~/.ssh/lk_build_ed25519): see docs/dev/remote-builds.md, First-time install" >&2
        return 1
      fi
      ;;
  esac
  case "$command" in
    probe)
      [ $# -eq 1 ] || { lk_usage; return 2; }
      ;;
    choose)
      shift
      # The job and --host first: a typo reaches no Mac.
      node "$LK_REMOTE_CHOOSE" check "$@" || return $?
      ;;
    # Called plainly (not in a condition), so `set -e` holds inside them; a non-zero return ends the
    # script with that code.
    run)
      shift
      lk_remote_run "$@"
      return 0
      ;;
    stop)
      shift
      lk_remote_stop "$@"
      return 0
      ;;
    fetch)
      shift
      lk_remote_fetch "$@"
      return 0
      ;;
    *)
      lk_usage
      return 2
      ;;
  esac
  trap lk_remote_cleanup EXIT
  trap 'lk_remote_interrupt 130' INT
  trap 'lk_remote_interrupt 143' TERM
  trap 'lk_remote_interrupt 129' HUP
  LK_REMOTE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/lk-remote-xcode.XXXXXX")"
  if [ "$command" = probe ]; then
    lk_remote_probe "$LK_REMOTE_TMP"
    return 0
  fi
  lk_remote_probe "$LK_REMOTE_TMP" >"$LK_REMOTE_TMP/probes.jsonl"
  node "$LK_REMOTE_CHOOSE" choose "$LK_REMOTE_TMP/probes.jsonl" "$LK_STATE/history.tsv" "$@" || rc=$?
  return "$rc"
}

lk_remote_main "$@"
