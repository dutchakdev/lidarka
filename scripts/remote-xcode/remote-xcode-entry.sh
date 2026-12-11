#!/bin/bash
# The build key's forced command on each build Mac.
# remote-xcode-install.sh installs a COPY of it as ~/lk-build/bin/remote-xcode-entry.sh, and
# ~/.ssh/authorized_keys names that copy:
#   command="/Users/<you>/lk-build/bin/remote-xcode-entry.sh",restrict ssh-ed25519 AAAA… lidarka-build@<dev-host>
# It never runs from the commit being built: that is only ever checked out in ~/lk-build/lidarka.
# bash 3.2 (macOS's /bin/bash). sshd's PATH lacks Homebrew, so the PATH is set below.
#
# sshd puts the client's command in SSH_ORIGINAL_COMMAND. Only these are accepted, each matched whole:
#   probe                       one JSON line: the probe remote-xcode-choose.cjs reads
#   run build|test|test-full|screens|appstore-check|beta-plan|beta-apply <sha>  <sha> 40 lowercase hex
#                               digits, already pushed
#   run testflight|appstore <sha> <n>  with the build number the dispatcher reserved (12 digits)
#   run listing-plan|listing-apply <sha> <variant>:<run-id>  the App Store listing: <variant> ai, noai
#                               or auto (the code's), <run-id> the screens run whose PNGs it uses
#   run beta-submit|beta-submit-dry <sha> <n>  the TestFlight public beta: build <n> (12 digits),
#                               which the dispatcher checked is an App Store candidate
#   stop <run-id>               <run-id> as `run` printed it: <UTC yyyymmddThhmmssZ>-<number>
#   fetch screens <run-id>      the PNGs of an ended `screens` run, as a tar on stdout (below)
#   git-receive-pack '~/lk-build/lidarka'  (or 'lk-build/lidarka', as `git push <mac>:lk-build/lidarka`
#                               sends it): the dispatcher's push, into the persistent clone. Refused
#                               (exit 2) unless ~/lk-build, the clone, its .git and .git/hooks are real
#                               directories (not symlinks) and .git/hooks/pre-receive is a regular
#                               executable file; git then runs with core.hooksPath set to that
#                               directory on its command line, so the hook takes only
#                               refs/lk-build/<sha> pointing at <sha>.
# Anything else exits 2 and runs nothing. The command received is never printed back.
#
# Locks: flock(2) through Bun's FFI (no Perl): the build lock ~/lk-build/lock is held (exclusive) by
# the runner; here it is only tested, with a shared non-blocking try on a descriptor of its own that
# closes when the helper exits. A test that cannot run (no bun) counts as held (closed).
#
# probe: every value is checked before it is printed. `locked` is true while the build lock is held, a
# fresh run is queued, or the runner has blocked the Mac (~/lk-build/blocked). xcodegen, node and bun
# are reported present or not. Without the load average, the core count or the memory pressure it
# prints nothing and exits 1. An Xcode version, free space, AC power or Low Power Mode it cannot read
# exactly is left out (the chooser then refuses where it matters).
# run: the commit must be in a real clone. A busy Mac is refused at once: exit 75. Otherwise it queues
# the run under an id of its own (<UTC>-<its PID and 3 random digits>, reserved with a hard link) as
# ~/lk-build/queue/<run-id>.job (job, sha, time, then the build number), prints
# `remote-xcode: run <run-id>: <job> at <sha> on <host>` first, and nudges the LaunchAgent (launchd's
# WatchPaths on the queue starts the runner in the console session anyway). The runner claims the
# job (renames it <run-id>.run) and writes <run-id>.log, then <run-id>.exit. This streams the log
# until the exit file exists, waits (10 s at most) for the runner to free the lock, and exits with the
# exit file's code: the job's own; 130 for a run that was stopped; 74 when its cleanup failed; 70 when
# its runner died. A run claimed while no runner holds the lock (two checks 1 s apart) has lost its
# runner: a new one is kicked, which stops the job's process group and finalizes the run. A run no
# runner claims within 60 s is cancelled: exit 75 when the Mac is locked by then, else 69.
# The connection: stdin stays open while the dispatcher is there (it never sends anything). EOF on
# stdin, or INT, TERM, HUP or PIPE, means it is gone: the run is stopped (cancelled if not claimed),
# as by `stop`, before this exits.
# stop: a queued run is cancelled; a running one gets <run-id>.stop, which the runner acts on. It
# waits for the exit (150 s at most) and for the lock to go (10 s at most) and prints the exit. Exit 0
# once the run has ended for sure; 1 for an unknown run, no answer, or a stop NOT confirmed (its
# record <run-id>.pgid or its pending cleanup <run-id>.cleanup still there).
# fetch screens: only once <run-id>.exit exists, from ~/lk-build/screens/<run-id> (both real
# directories, not symlinks): an uncompressed tar of its regular files named [a-z0-9-]+.png, flat,
# nothing else. Exit 1, with nothing on stdout, for a run not ended or without such files.
set -u

PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

LK_BUILD="$HOME/lk-build"
LK_QUEUE="$LK_BUILD/queue"
LK_CLONE="$LK_BUILD/lidarka"
LK_LOCK="$LK_BUILD/lock"
# The screens job's output, one directory per run (remote-xcode-runner.sh).
LK_SCREENS="$LK_BUILD/screens"
# The runner's confirmed block ("operator recovery needed"): its reason, one line.
LK_BLOCKED="$LK_BUILD/blocked"
LK_LABEL="com.dutchakdev.lidarka.build"
# A queued run older than this (seconds) has nobody waiting for it: it is stale, not busy.
LK_STALE_SECONDS=120
LK_CLAIM_SECONDS=60
LK_STOP_SECONDS=150

LK_ENTRY_ID=""
LK_ENTRY_WATCH=""
LK_ENTRY_DEFERRED=""

# lk_flock <fd> <op> <tries>: flock(2) on the inherited descriptor <fd> through Bun's FFI; <op> is
# LOCK_SH 1 | LOCK_EX 2, plus LOCK_NB 4; tried <tries> times, 0.1 s apart. 0: locked (the lock stays
# with the descriptor's open file after bun exits), 1: not, else bun failed. Arguments are constants.
lk_flock() {
  bun -e "import { dlopen } from 'bun:ffi';
const { symbols: { flock } } = dlopen('/usr/lib/libSystem.B.dylib', { flock: { args: ['i32', 'i32'], returns: 'i32' } });
for (let i = 0; i < $3; i++) { if (flock($1, $2) === 0) process.exit(0); if (i + 1 < $3) Bun.sleepSync(100); }
process.exit(1);"
}

# lk_lock_held: true while a process holds the build lock. A failed check counts as held (closed).
lk_lock_held() {
  local rc=0
  [ -f "$LK_LOCK" ] || return 1
  # A descriptor of the helper's own (its stdin): the shared lock goes when it exits.
  lk_flock 0 5 1 <"$LK_LOCK" >/dev/null 2>&1 || rc=$?
  [ "$rc" != 0 ]
}

# lk_wait_free: the runner frees the lock right after it writes a run's exit; up to 10 s.
lk_wait_free() {
  local polls=0
  while lk_lock_held && [ "$polls" -lt 50 ]; do
    sleep 0.2
    polls=$((polls + 1))
  done
}

# lk_clone_real: ~/lk-build, the build clone and its .git are real directories, not symlinks.
lk_clone_real() {
  [ -d "$LK_BUILD" ] && [ ! -L "$LK_BUILD" ] && [ -d "$LK_CLONE" ] && [ ! -L "$LK_CLONE" ] &&
    [ -d "$LK_CLONE/.git" ] && [ ! -L "$LK_CLONE/.git" ]
}

# lk_hook_ready: the clone's pre-receive hook is as the installer leaves it.
lk_hook_ready() {
  local hooks="$LK_CLONE/.git/hooks"
  [ -d "$hooks" ] && [ ! -L "$hooks" ] && [ -f "$hooks/pre-receive" ] && [ ! -L "$hooks/pre-receive" ] && [ -x "$hooks/pre-receive" ]
}

# lk_fresh_job <file>: a queued run (job, sha, time) younger than LK_STALE_SECONDS.
lk_fresh_job() {
  local job sha epoch rest now re='^[0-9]+$'
  read -r job sha epoch rest <"$1" 2>/dev/null || return 1
  [[ $epoch =~ $re ]] || return 1
  now="$(date +%s)"
  [ $((now - epoch)) -le "$LK_STALE_SECONDS" ]
}

# lk_busy: the Mac builds, or is about to (a fresh run queued), or the runner has blocked it. Only read.
lk_busy() {
  local file
  [ ! -f "$LK_BLOCKED" ] || return 0
  lk_lock_held && return 0
  for file in "$LK_QUEUE"/*.job; do
    [ -f "$file" ] && lk_fresh_job "$file" && return 0
  done
  return 1
}

# lk_exit_code <file>: the code in an exit file (0-255), else 1.
lk_exit_code() {
  local code re='^[0-9]{1,3}$'
  code="$(head -n 1 "$1" 2>/dev/null)"
  if [[ $code =~ $re ]] && [ "$code" -le 255 ]; then echo "$code"; else echo 1; fi
}

# lk_write_exit <run-id> <code>: the run's end, written whole.
lk_write_exit() {
  printf '%s\n' "$2" >"$LK_QUEUE/.$1.exit.tmp" && mv -f "$LK_QUEUE/.$1.exit.tmp" "$LK_QUEUE/$1.exit"
}

lk_kickstart() {
  launchctl kickstart "gui/$(id -u)/$LK_LABEL" >/dev/null 2>&1 || true
}

# lk_stop_run <run-id>: cancels a queued run, or asks the runner to stop a running one and waits for
# its exit. 0 once the run has ended; 1 for an unknown run or no answer in time.
lk_stop_run() {
  local id="$1" deadline
  if [ -e "$LK_QUEUE/$id.exit" ]; then
    lk_stop_confirmed "$id" "already ended"
    return $?
  fi
  # The runner claims a run by renaming it; only one of the two renames can win.
  if mv "$LK_QUEUE/$id.job" "$LK_QUEUE/$id.cancelled" 2>/dev/null; then
    lk_write_exit "$id" 130
    echo "remote-xcode: run $id: stopped before it started (exit 130)"
    return 0
  fi
  if [ ! -e "$LK_QUEUE/$id.run" ]; then
    echo "remote-xcode-entry: stop: no such run on this Mac" >&2
    return 1
  fi
  : >"$LK_QUEUE/$id.stop"
  # No runner holds the lock: the one that ran it died. A new one stops its job and finalizes it.
  lk_lock_held || lk_kickstart
  deadline=$((SECONDS + LK_STOP_SECONDS))
  while [ ! -e "$LK_QUEUE/$id.exit" ]; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "remote-xcode-entry: run $id: the runner did not confirm the stop within $LK_STOP_SECONDS s" >&2
      return 1
    fi
    sleep 0.2
  done
  lk_wait_free
  lk_stop_confirmed "$id" stopped
}

# lk_stop_confirmed <run-id> <how>: a run with an exit is ended for sure only when its job's group is
# gone: no record left (<id>.pgid) and no cleanup pending (<id>.cleanup).
lk_stop_confirmed() {
  local code
  code="$(lk_exit_code "$LK_QUEUE/$1.exit")"
  if [ -e "$LK_QUEUE/$1.pgid" ] || [ -e "$LK_QUEUE/$1.cleanup" ]; then
    echo "remote-xcode: run $1: stop NOT confirmed (exit $code): its job's processes may still run, its cleanup waits for them, and no run starts on this Mac until then"
    return 1
  fi
  echo "remote-xcode: run $1: $2 (exit $code)"
}

# lk_entry_defer <code>: while the run is being queued, a signal is held (the first one kept).
lk_entry_defer() { [ -n "$LK_ENTRY_DEFERRED" ] || LK_ENTRY_DEFERRED="$1"; }

# lk_entry_lost <code>: the dispatcher is gone (stdin EOF) or this was signalled: the run stops
# (cancelled if not yet claimed) before this exits. Nothing more is written to the connection.
lk_entry_lost() {
  trap '' PIPE
  trap ':' INT TERM HUP
  exec >/dev/null 2>&1
  if [ -n "$LK_ENTRY_ID" ] && [ ! -e "$LK_QUEUE/$LK_ENTRY_ID.exit" ]; then lk_stop_run "$LK_ENTRY_ID"; fi
  exit "$1"
}

# lk_entry_exit: the EXIT trap: the stdin watcher (and anything else left in the background) goes.
lk_entry_exit() {
  local pids
  pids="$(jobs -p)"
  if [ -n "$pids" ]; then
    # shellcheck disable=SC2086
    kill $pids 2>/dev/null
  fi
  rm -f "$LK_QUEUE/.$$.tmp" 2>/dev/null
  return 0
}

# lk_connected: the dispatcher's stdin is still open.
lk_connected() {
  [ -z "$LK_ENTRY_WATCH" ] || kill -0 "$LK_ENTRY_WATCH" 2>/dev/null
}

# lk_has <tool>: true or false, as JSON: the tool is on this PATH.
lk_has() {
  if command -v "$1" >/dev/null 2>&1; then echo true; else echo false; fi
}

lk_entry_probe() {
  local json="" xcode free load cores pressure power lowpower re_version re_number re_count
  re_version='^[0-9]+(\.[0-9]+){0,2}$'
  re_number='^[0-9]+(\.[0-9]+)?$'
  re_count='^[1-9][0-9]*$'
  # The three the chooser cannot do without: none missing, or no answer at all.
  load="$(sysctl -n vm.loadavg 2>/dev/null | awk '{ print ($1 == "{") ? $2 : $1 }')"
  cores="$(sysctl -n hw.ncpu 2>/dev/null)"
  case "$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)" in
    1) pressure=normal ;;
    2) pressure=warn ;;
    4) pressure=critical ;;
    *) pressure="" ;;
  esac
  if ! [[ $load =~ $re_number ]] || ! [[ $cores =~ $re_count ]] || [ -z "$pressure" ]; then
    echo "remote-xcode-entry: probe: the load average, the core count or the memory pressure cannot be read" >&2
    return 1
  fi
  xcode="$(xcodebuild -version 2>/dev/null | sed -n '1s/^Xcode //p')"
  if [[ $xcode =~ $re_version ]]; then json="$json,\"xcode\":\"$xcode\""; fi
  json="$json,\"xcodegen\":$(lk_has xcodegen),\"node\":$(lk_has node),\"bun\":$(lk_has bun)"
  # The volume that holds ~/lk-build (its home before the install), in GiB, rounded DOWN to a tenth.
  free="$(df -Pk "$LK_BUILD" 2>/dev/null || df -Pk "$HOME" 2>/dev/null)"
  free="$(printf '%s\n' "$free" | awk 'NR == 2 && $4 ~ /^[0-9]+$/ { printf "%.1f", int($4 * 10 / 1048576) / 10 }')"
  if [[ $free =~ $re_number ]]; then json="$json,\"freeGiB\":$free"; fi
  if lk_busy; then json="$json,\"locked\":true"; else json="$json,\"locked\":false"; fi
  json="$json,\"load1\":$load,\"cores\":$cores,\"memPressure\":\"$pressure\""
  # `Now drawing from 'AC Power'` (or 'Battery Power'); anything else is left out.
  power="$(pmset -g batt 2>/dev/null | sed -n '1p')"
  case "$power" in
    *"'AC Power'"*) json="$json,\"onAC\":true" ;;
    *"'Battery Power'"*) json="$json,\"onAC\":false" ;;
  esac
  # ` lowpowermode 0|1`: exactly one of those, else it is left out (a laptop is then refused).
  if lowpower="$(pmset -g 2>/dev/null)"; then
    lowpower="$(printf '%s\n' "$lowpower" | awk '$1 == "lowpowermode" { print $2; exit }')"
    case "$lowpower" in
      0) json="$json,\"lowPower\":false" ;;
      1) json="$json,\"lowPower\":true" ;;
    esac
  fi
  printf '{%s}\n' "${json#,}"
}

# lk_entry_queue <job> <sha> <build>: reserves a run id of this entry's own and queues the run under it.
lk_entry_queue() {
  local job="$1" sha="$2" build="$3" id tries=0 tmp="$LK_QUEUE/.$$.tmp"
  printf '%s %s %s%s\n' "$job" "$sha" "$(date +%s)" "${build:+ $build}" >"$tmp" || return 1
  while [ "$tries" -lt 5 ]; do
    tries=$((tries + 1))
    id="$(date -u +%Y%m%dT%H%M%SZ)-$$$(printf '%03d' $((RANDOM % 1000)))"
    if [ -e "$LK_QUEUE/$id.run" ] || [ -e "$LK_QUEUE/$id.exit" ] || [ -e "$LK_QUEUE/$id.cancelled" ]; then continue; fi
    # A hard link fails when the name exists: the id is this entry's alone.
    if ln "$tmp" "$LK_QUEUE/$id.job" 2>/dev/null; then
      LK_ENTRY_ID="$id"
      rm -f "$tmp"
      return 0
    fi
  done
  rm -f "$tmp"
  return 1
}

# lk_entry_run <job> <sha> <build> (all checked by the caller).
lk_entry_run() {
  local job="$1" sha="$2" build="$3" id deadline log off=0 size ended="" orphan=0 polls=0
  if [ -f "$LK_BLOCKED" ]; then
    echo "remote-xcode-entry: blocked: operator recovery needed: $(head -n 1 "$LK_BLOCKED" 2>/dev/null)" >&2
    return 75
  fi
  if ! lk_clone_real || [ ! -d "$LK_QUEUE" ]; then
    echo "remote-xcode-entry: this Mac has no real build clone or queue: run remote-xcode-install.sh on it" >&2
    return 1
  fi
  if ! git -C "$LK_CLONE" cat-file -e "$sha^{commit}" 2>/dev/null; then
    echo "remote-xcode-entry: $sha is not in this Mac's build clone: push it first (refs/lk-build/<sha>)" >&2
    return 1
  fi
  if lk_busy; then
    echo "remote-xcode-entry: locked: this Mac is building another run" >&2
    return 75
  fi
  trap lk_entry_exit EXIT
  # Queueing publishes the run; a signal meanwhile is held, and acted on once the id is this entry's.
  LK_ENTRY_DEFERRED=""
  trap 'lk_entry_defer 130' INT
  trap 'lk_entry_defer 143' TERM
  trap 'lk_entry_defer 129' HUP
  trap 'lk_entry_defer 141' PIPE
  if ! lk_entry_queue "$job" "$sha" "$build"; then
    echo "remote-xcode-entry: cannot queue the run in $LK_QUEUE" >&2
    return 1
  fi
  trap 'lk_entry_lost 130' INT
  trap 'lk_entry_lost 143' TERM
  trap 'lk_entry_lost 129' HUP
  trap 'lk_entry_lost 141' PIPE
  if [ -n "$LK_ENTRY_DEFERRED" ]; then lk_entry_lost "$LK_ENTRY_DEFERRED"; fi
  id="$LK_ENTRY_ID"
  printf 'remote-xcode: run %s: %s at %s on %s\n' "$id" "$job" "$sha" "$(hostname -s 2>/dev/null || echo this-mac)"
  lk_kickstart
  # The connection's watcher: it ends when stdin does (the dispatcher is gone).
  cat <&0 >/dev/null 2>&1 &
  LK_ENTRY_WATCH=$!

  deadline=$((SECONDS + LK_CLAIM_SECONDS))
  while [ -e "$LK_QUEUE/$id.job" ]; do
    lk_connected || lk_entry_lost 129
    if [ "$SECONDS" -ge "$deadline" ] && mv "$LK_QUEUE/$id.job" "$LK_QUEUE/$id.cancelled" 2>/dev/null; then
      if lk_lock_held; then
        lk_write_exit "$id" 75
        echo "remote-xcode-entry: locked: this Mac is building another run" >&2
        return 75
      fi
      lk_write_exit "$id" 69
      echo "remote-xcode-entry: no runner took the run within $LK_CLAIM_SECONDS s: is the console session logged in (launchctl print gui/$(id -u)/$LK_LABEL)?" >&2
      return 69
    fi
    sleep 0.2
  done

  # The log, as it grows, byte for byte; the exit file comes after the log's last line.
  log="$LK_QUEUE/$id.log"
  while :; do
    [ ! -e "$LK_QUEUE/$id.exit" ] || ended=1
    if [ -f "$log" ]; then
      size="$(wc -c <"$log" | tr -d ' ')"
      if [ "$size" -gt "$off" ]; then
        tail -c +"$((off + 1))" "$log" | head -c "$((size - off))"
        off="$size"
      fi
    fi
    [ -z "$ended" ] || break
    lk_connected || lk_entry_lost 129
    # Claimed, no exit, and no runner holds the lock (two checks 1 s apart: each check starts bun):
    # its runner died. A new one finalizes it.
    polls=$((polls + 1))
    if [ $((polls % 5)) = 0 ]; then
      if [ -e "$LK_QUEUE/$id.run" ] && [ ! -e "$LK_QUEUE/$id.exit" ] && ! lk_lock_held; then orphan=$((orphan + 1)); else orphan=0; fi
      if [ "$orphan" -ge 2 ]; then
        lk_kickstart
        orphan=0
      fi
    fi
    sleep 0.2
  done
  lk_wait_free
  return "$(lk_exit_code "$LK_QUEUE/$id.exit")"
}

# lk_entry_fetch <run-id> (checked by the caller): the screenshots of an ended `screens` run.
lk_entry_fetch() {
  local id="$1" dir="$LK_SCREENS/$1" file count=0 re_name='^[a-z0-9-]+\.png$'
  local -a names
  if [ ! -e "$LK_QUEUE/$id.exit" ]; then
    echo "remote-xcode-entry: fetch: run $id has not ended on this Mac" >&2
    return 1
  fi
  if [ ! -d "$LK_BUILD" ] || [ -L "$LK_BUILD" ] || [ ! -d "$LK_SCREENS" ] || [ -L "$LK_SCREENS" ] ||
    [ ! -d "$dir" ] || [ -L "$dir" ]; then
    echo "remote-xcode-entry: fetch: run $id left no screenshots" >&2
    return 1
  fi
  cd "$dir" || return 1
  for file in *.png; do
    [[ $file =~ $re_name ]] || continue
    [ -f "$file" ] && [ ! -L "$file" ] || continue
    names[count]="$file"
    count=$((count + 1))
  done
  if [ "$count" = 0 ]; then
    echo "remote-xcode-entry: fetch: run $id left no screenshots" >&2
    return 1
  fi
  tar -cf - -- "${names[@]}"
}

lk_entry_main() {
  local command="${SSH_ORIGINAL_COMMAND:-}" re_run re_tf re_listing re_stop re_fetch
  re_run='^run (build|test|test-full|screens|appstore-check|beta-plan|beta-apply) ([0-9a-f]{40})$'
  re_tf='^run (testflight|appstore|beta-submit|beta-submit-dry) ([0-9a-f]{40}) ([0-9]{12})$'
  re_listing='^run (listing-plan|listing-apply) ([0-9a-f]{40}) ((ai|noai|auto):[0-9]{8}T[0-9]{6}Z-[0-9]{1,10})$'
  re_stop='^stop ([0-9]{8}T[0-9]{6}Z-[0-9]{1,10})$'
  re_fetch='^fetch screens ([0-9]{8}T[0-9]{6}Z-[0-9]{1,10})$'
  case "$command" in
    probe)
      lk_entry_probe
      return $?
      ;;
    "git-receive-pack '~/lk-build/lidarka'" | "git-receive-pack 'lk-build/lidarka'")
      if ! lk_clone_real || ! lk_hook_ready; then
        echo "remote-xcode-entry: refused: the build clone or its pre-receive hook is not as remote-xcode-install.sh leaves it" >&2
        return 2
      fi
      exec git -c core.hooksPath="$LK_CLONE/.git/hooks" receive-pack "$LK_CLONE"
      ;;
  esac
  if [[ $command =~ $re_run ]]; then
    lk_entry_run "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" ""
    return $?
  fi
  if [[ $command =~ $re_tf ]] || [[ $command =~ $re_listing ]]; then
    lk_entry_run "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
    return $?
  fi
  if [[ $command =~ $re_stop ]]; then
    lk_stop_run "${BASH_REMATCH[1]}"
    return $?
  fi
  if [[ $command =~ $re_fetch ]]; then
    lk_entry_fetch "${BASH_REMATCH[1]}"
    return $?
  fi
  echo "remote-xcode-entry: refused: this key runs only probe, run <job> <sha> [<build number> | <variant>:<run-id>], stop <run-id>, fetch screens <run-id> and the build push" >&2
  return 2
}

lk_entry_main
