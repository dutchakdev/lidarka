#!/usr/bin/env bash
# Makes this Mac a build host for the remote Xcode dispatcher. Run it ON the Mac, as the user
# logged in at its console, from a checkout or from a directory holding remote-xcode-entry.sh and
# remote-xcode-runner.sh beside it:
#   bash scripts/remote-xcode/remote-xcode-install.sh [--authorize <public key file>]
# From the Linux dev host, without a checkout on the Mac (docs/dev/remote-builds.md, First-time install):
#   git archive --add-file="$HOME/.ssh/lk_build_ed25519.pub" HEAD scripts/remote-xcode |
#     ssh <build-mac> 'd="$(mktemp -d)" && tar -xf - -C "$d" &&
#       bash "$d/scripts/remote-xcode/remote-xcode-install.sh" --authorize "$d/lk_build_ed25519.pub"; rc=$?;
#       rm -rf "$d"; exit $rc'
# It installs, and running it again updates:
# - ~/lk-build/bin/remote-xcode-entry.sh and remote-xcode-runner.sh: COPIES, so the build key's
#   forced command never runs code from a commit being built;
# - ~/lk-build/queue/ (0700): the runs, their logs and exit codes;
# - ~/lk-build/screens/ (0700): the screens job's PNGs, a directory per run (the entry's fetch reads it);
# - ~/lk-build/lidarka: the persistent clone (git init on the first run; the dispatcher pushes each
#   commit into it). Its hooks are its own (core.hooksPath; the entry also passes it on git's command
#   line), receive.fsckObjects and receive.denyDeletes are on, and its pre-receive hook takes only
#   refs/lk-build/<sha> pointing at <sha> itself;
# - ~/lk-build, the clone, its .git and .git/hooks must be real directories: a symlink among them stops
#   the install (exit 1);
# - ~/Library/LaunchAgents/com.dutchakdev.lidarka.build.plist: the runner, in the console session,
#   started when ~/lk-build/queue changes (WatchPaths), at load, and every 5 minutes (StartInterval);
#   its PATH holds Homebrew and the system; LANG and LC_ALL are en_US.UTF-8. It is loaded now
#   (launchctl bootout, enable, bootstrap gui/<uid>); without a console session it loads at the next
#   login. Its own output goes to ~/lk-build/runner.out.
# Bun (Homebrew) is required: the locks are flock(2) through Bun's FFI; a self-test checks that a lock
# taken on a descriptor outlives the helper and refuses a second taker.
# --authorize <file>: the build key's public key (one `ssh-ed25519 <key> [comment]` line). Its forced-
# command line is appended to ~/.ssh/authorized_keys (after a copy, authorized_keys.bak-<UTC>) unless
# that exact line is there already; a key already present with other options refuses (exit 1). Other
# lines are never changed. Without --authorize it prints the line to add.
set -euo pipefail

PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH

LK_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LK_BUILD="$HOME/lk-build"
LK_BIN="$LK_BUILD/bin"
LK_QUEUE="$LK_BUILD/queue"
LK_SCREENS="$LK_BUILD/screens"
LK_CLONE="$LK_BUILD/lidarka"
LK_LABEL="com.dutchakdev.lidarka.build"
LK_PLIST="$HOME/Library/LaunchAgents/$LK_LABEL.plist"
LK_ENTRY="$LK_BIN/remote-xcode-entry.sh"

say() { echo "remote-xcode-install: $*"; }
die() {
  echo "remote-xcode-install: $*" >&2
  exit 1
}

authorize=""
case "${1:-}" in
  "") ;;
  --authorize)
    [ $# -eq 2 ] && [ -n "$2" ] || die "usage: remote-xcode-install.sh [--authorize <public key file>]"
    [ -f "$2" ] || die "--authorize: the public key file does not exist"
    authorize="$2"
    ;;
  *) die "usage: remote-xcode-install.sh [--authorize <public key file>]" ;;
esac

[ "$(uname -s)" = Darwin ] || die "run this on the build Mac"
for tool in git launchctl bun; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is missing on this Mac (bun: brew install oven-sh/bun/bun)"
done
for tool in xcodegen node xcodebuild; do
  command -v "$tool" >/dev/null 2>&1 || echo "remote-xcode-install: warning: $tool is missing: the probe reports this Mac ineligible until it is there" >&2
done
for file in remote-xcode-entry.sh remote-xcode-runner.sh; do
  [ -f "$LK_SOURCE/$file" ] || die "$file is not beside this script"
done
case "$LK_ENTRY" in *[!A-Za-z0-9/._-]*) die "the entry's path ($LK_ENTRY) holds characters an authorized_keys command= cannot carry plainly" ;; esac

# lk_flock <fd> <op> <tries>: as in the entry and the runner.
lk_flock() {
  bun -e "import { dlopen } from 'bun:ffi';
const { symbols: { flock } } = dlopen('/usr/lib/libSystem.B.dylib', { flock: { args: ['i32', 'i32'], returns: 'i32' } });
for (let i = 0; i < $3; i++) { if (flock($1, $2) === 0) process.exit(0); if (i + 1 < $3) Bun.sleepSync(100); }
process.exit(1);"
}

# The lock self-test: a lock taken on descriptor 8 through bun stays after bun exits; a second open
# of the file is refused, shared or exclusive; once descriptor 8 closes, it is free.
lk_lock_selftest() {
  local file rc ok=1
  file="$(mktemp "${TMPDIR:-/tmp}/lk-lock-selftest.XXXXXX")"
  exec 8>>"$file"
  rc=0; lk_flock 8 6 1 || rc=$?
  [ "$rc" = 0 ] || ok=0
  rc=0; lk_flock 0 6 1 <"$file" || rc=$?
  [ "$rc" = 1 ] || ok=0
  rc=0; lk_flock 0 5 1 <"$file" || rc=$?
  [ "$rc" = 1 ] || ok=0
  exec 8>&-
  rc=0; lk_flock 0 6 1 <"$file" || rc=$?
  [ "$rc" = 0 ] || ok=0
  rm -f "$file"
  [ "$ok" = 1 ]
}
lk_lock_selftest || die "the lock self-test failed (bun's FFI flock on an inherited descriptor): nothing installed"
say "lock self-test: flock(2) through bun $(bun --version) holds and refuses as it must"

# lk_install_file <source> <target> <mode>: a copy, swapped in whole (a running copy is never edited).
lk_install_file() {
  cp "$1" "$2.tmp.$$"
  chmod "$3" "$2.tmp.$$"
  mv -f "$2.tmp.$$" "$2"
}

# lk_xml <text>: the text escaped for a plist string.
lk_xml() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# Real directories only: the entry and the runner refuse a symlinked clone, so the install does too.
for path in "$LK_BUILD" "$LK_BIN" "$LK_QUEUE" "$LK_SCREENS" "$LK_CLONE" "$LK_CLONE/.git" "$LK_CLONE/.git/hooks"; do
  if [ -L "$path" ]; then
    die "$path is a symlink: it must be a real directory (move it aside, then run this again)"
  fi
done
mkdir -p "$LK_BIN" "$LK_QUEUE" "$LK_SCREENS" "$HOME/Library/LaunchAgents"
chmod 700 "$LK_BUILD" "$LK_QUEUE" "$LK_SCREENS"
lk_install_file "$LK_SOURCE/remote-xcode-entry.sh" "$LK_ENTRY" 755
lk_install_file "$LK_SOURCE/remote-xcode-runner.sh" "$LK_BIN/remote-xcode-runner.sh" 755
say "$LK_BIN: remote-xcode-entry.sh, remote-xcode-runner.sh"

if [ ! -d "$LK_CLONE/.git" ]; then
  git init -q "$LK_CLONE"
  say "$LK_CLONE: a new clone (the first push fills it)"
fi
git -C "$LK_CLONE" config core.hooksPath "$LK_CLONE/.git/hooks"
git -C "$LK_CLONE" config receive.fsckObjects true
git -C "$LK_CLONE" config receive.denyDeletes true
git -C "$LK_CLONE" config advice.detachedHead false
mkdir -p "$LK_CLONE/.git/hooks"
cat >"$LK_CLONE/.git/hooks/pre-receive.tmp.$$" <<'HOOK'
#!/bin/bash
# The remote Xcode dispatcher's build clone (remote-xcode-install.sh): a push may only create
# refs/lk-build/<sha>, pointing at <sha> itself. Anything else refuses the whole push; the name pushed
# is never printed back.
re='^[0-9a-f]{40}$'
rc=0
while read -r old new ref; do
  name="${ref#refs/lk-build/}"
  if [ "$name" = "$ref" ] || ! [[ $name =~ $re ]] || [ "$new" != "$name" ]; then
    echo "remote-xcode: refused: this clone takes only refs/lk-build/<sha> pointing at <sha>" >&2
    rc=1
  fi
done
exit "$rc"
HOOK
chmod 755 "$LK_CLONE/.git/hooks/pre-receive.tmp.$$"
mv -f "$LK_CLONE/.git/hooks/pre-receive.tmp.$$" "$LK_CLONE/.git/hooks/pre-receive"
say "$LK_CLONE: pre-receive takes refs/lk-build/<sha> only"

agent_path="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
{
  printf '%s\n' \
    '<?xml version="1.0" encoding="UTF-8"?>' \
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    '<plist version="1.0">' \
    '<dict>' \
    '  <key>Label</key>' \
    "  <string>$LK_LABEL</string>" \
    '  <key>ProgramArguments</key>' \
    '  <array>' \
    '    <string>/bin/bash</string>' \
    "    <string>$(lk_xml "$LK_BIN/remote-xcode-runner.sh")</string>" \
    '  </array>' \
    '  <key>WatchPaths</key>' \
    '  <array>' \
    "    <string>$(lk_xml "$LK_QUEUE")</string>" \
    '  </array>' \
    '  <key>RunAtLoad</key>' \
    '  <true/>' \
    '  <key>StartInterval</key>' \
    '  <integer>300</integer>' \
    '  <key>ProcessType</key>' \
    '  <string>Interactive</string>' \
    '  <key>ExitTimeOut</key>' \
    '  <integer>120</integer>' \
    '  <key>EnvironmentVariables</key>' \
    '  <dict>' \
    '    <key>PATH</key>' \
    "    <string>$(lk_xml "$agent_path")</string>" \
    '    <key>LANG</key>' \
    '    <string>en_US.UTF-8</string>' \
    '    <key>LC_ALL</key>' \
    '    <string>en_US.UTF-8</string>' \
    '  </dict>' \
    '  <key>StandardOutPath</key>' \
    "  <string>$(lk_xml "$LK_BUILD/runner.out")</string>" \
    '  <key>StandardErrorPath</key>' \
    "  <string>$(lk_xml "$LK_BUILD/runner.out")</string>" \
    '</dict>' \
    '</plist>'
} >"$LK_PLIST.tmp.$$"
plutil -lint "$LK_PLIST.tmp.$$" >/dev/null || die "the LaunchAgent plist does not lint"
mv -f "$LK_PLIST.tmp.$$" "$LK_PLIST"
say "$LK_PLIST"

uid="$(id -u)"
launchctl bootout "gui/$uid/$LK_LABEL" >/dev/null 2>&1 || true
launchctl enable "gui/$uid/$LK_LABEL" >/dev/null 2>&1 || true
if launchctl bootstrap "gui/$uid" "$LK_PLIST"; then
  say "$LK_LABEL loaded in gui/$uid"
else
  echo "remote-xcode-install: warning: $LK_LABEL is not loaded now (no console session?): it loads at the next login" >&2
fi

LK_OPTIONS="command=\"$LK_ENTRY\",restrict"

# lk_authorize <public key file>: the build key's forced-command line in ~/.ssh/authorized_keys
# (header). Key material is never printed.
lk_authorize() {
  local line type key comment want ak="$HOME/.ssh/authorized_keys" backup re_key re_comment
  re_key='^[A-Za-z0-9+/]+={0,3}$'
  re_comment='^[A-Za-z0-9@._-]{1,64}$'
  line="$(sed -n '/[^[:space:]]/{p;q;}' "$1")"
  read -r type key comment <<<"$line"
  [ "$type" = ssh-ed25519 ] && [[ $key =~ $re_key ]] || die "--authorize: not an ssh-ed25519 public key line"
  [ -n "${comment:-}" ] || comment=lidarka-build
  [[ $comment =~ $re_comment ]] || die "--authorize: the key's comment is not [A-Za-z0-9@._-]"
  want="$LK_OPTIONS ssh-ed25519 $key $comment"
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  if [ -f "$ak" ] && grep -qxF -- "$want" "$ak"; then
    say "$ak: the build key's line is there already (unchanged)"
    return 0
  fi
  if [ -f "$ak" ] && grep -qF -- " $key" "$ak"; then
    die "$ak holds this key already with other options: fix that line by hand (nothing changed)"
  fi
  if [ -f "$ak" ]; then
    backup="$ak.bak-$(date -u +%Y%m%dT%H%M%SZ)"
    cp -p "$ak" "$backup"
    say "$ak: copied to $backup"
    # A last line without its newline gets one, so the new line stands alone.
    if [ -s "$ak" ] && [ -n "$(tail -c 1 "$ak")" ]; then printf '\n' >>"$ak"; fi
  fi
  printf '%s\n' "$want" >>"$ak"
  chmod 600 "$ak"
  say "$ak: appended the build key's line ($LK_OPTIONS ssh-ed25519 … $comment)"
}

if [ -n "$authorize" ]; then
  lk_authorize "$authorize"
  say "done."
else
  say "done. The build key's line for ~/.ssh/authorized_keys (or run again with --authorize <file.pub>):"
  echo "$LK_OPTIONS <the dev host's ~/.ssh/lk_build_ed25519.pub>"
fi
