# Remote builds: the `remote-xcode` dispatcher

Lidarka is developed on a Linux dev host: that is where the repository, worktrees, and portable-core tests (`scripts/swift-linux.sh test`) live. Everything that requires Xcode — building the app, simulator tests, TestFlight — runs on a build Mac (one or more). Jobs are dispatched there over SSH by `scripts/remote-xcode/remote-xcode.sh`. If you work directly on a Mac in Xcode, you do not need the dispatcher: see [CONTRIBUTING](../../CONTRIBUTING.md).

```mermaid
flowchart LR
  subgraph dev["Linux dev host"]
    D["remote-xcode.sh<br/>probe · choose · run · stop · fetch"]
    S[("~/.lk-build<br/>testflight.lock · testflight-last-build · history.tsv")]
    L["build/remote/UTC-job.log<br/>build/screens/run-id/*.png"]
    D --- S
    D --> L
  end
  subgraph mac["build Mac (one or more, SSH aliases from git config)"]
    E["entry<br/>forced command of the build key"]
    C[("~/lk-build/lidarka<br/>clone + pre-receive hook")]
    Q[("~/lk-build/queue")]
    R["runner<br/>LaunchAgent in the console session"]
    E --> Q --> R --> C
  end
  D -- "ssh probe" --> E
  D -- "git push refs/lk-build/sha" --> C
  D -- "ssh run job sha [N]<br/>log streams back" --> E
  D -- "ssh fetch screens run-id<br/>tar of PNGs" --> E
  R --> TF[(TestFlight)]
```

Key properties:
- **The Mac only builds commits.** A dirty working tree (including untracked files) is rejected by the dispatcher. The commit is delivered via `git push` to a persistent clone on the Mac; the Mac has no GitHub access.
- **The build key is restricted.** Its line in `authorized_keys` sets `command=` to entry and `restrict`. Entry only accepts `probe`, `run` (job, sha, and for `testflight`/`appstore`/`beta-submit*` a build number; for `listing-*`, `<variant>:<screens run id>`), `stop`, `fetch screens`, and pushes to its own clone; everything else is rejected with exit 2.
- **Builds run in the Mac's console session.** The runner is a LaunchAgent: the login keychain is unlocked there (required for signing) and the window server is available for the simulator.
- **One run per Mac.** Enforced by the build lock. Each job runs in its own process group. After completion, interruption, or crash, the runner cleans up after the job.
- **The App Store Connect API key lives only on the Mac** (`~/.appstoreconnect/lidarka.env`). `testflight.sh`, `listing.sh` and `beta.sh` mask its values in output (`lk_asc_env`, `lk_mask` in `scripts/ci/common.sh`).

## Commands

```sh
bash scripts/remote-xcode/remote-xcode.sh probe                      # status of every Mac, one JSON line each
bash scripts/remote-xcode/remote-xcode.sh choose test                # which Mac would take the job
bash scripts/remote-xcode/remote-xcode.sh run build                  # HEAD on the best Mac
bash scripts/remote-xcode/remote-xcode.sh run test --host build-mac  # that specific Mac (if eligible)
bash scripts/remote-xcode/remote-xcode.sh run test --sha 1a2b3c4     # another commit (4–40 hex)
bash scripts/remote-xcode/remote-xcode.sh run test --full            # everything: heavy synthetic tests and all Vision scenes
bash scripts/remote-xcode/remote-xcode.sh run screens                # iPhone + iPad screenshots → build/screens/<run-id>/
bash scripts/remote-xcode/remote-xcode.sh run testflight             # archive → upload → VALID
bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore  # App Store candidate: no internal tools
bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check  # same path up to upload, uploads nothing
bash scripts/remote-xcode/remote-xcode.sh run listing plan           # App Store listing: diff against ASC (read-only)
bash scripts/remote-xcode/remote-xcode.sh run listing apply --variant noai --screens 20261207T203528Z-10379363  # apply; no submit
bash scripts/remote-xcode/remote-xcode.sh run beta plan              # TestFlight public beta: diff against ASC (read-only)
bash scripts/remote-xcode/remote-xcode.sh run beta submit 202612111547 --dry-run  # submit checks, read-only; without --dry-run: owner's OK only
bash scripts/remote-xcode/remote-xcode.sh stop build-mac 20261205T120651Z-18496348   # stop an orphaned run
bash scripts/remote-xcode/remote-xcode.sh fetch build-mac 20261205T120651Z-18496348  # fetch PNGs from a screens run manually
```

| Job | On the Mac, in the clone root (`LK_DERIVED_DATA=~/lk-build/DerivedData`) |
|---|---|
| `build` | `bash scripts/ci/build.sh`: core for macOS and the app for generic iOS (Debug, unsigned) |
| `test` | `bash scripts/ci/test.sh`: `swift test` for `Packages/LidarkaAI` (Vision on Mac, `S-AI-2 Vision (Mac)` lines, four of ten scenes), then scheme tests on simulator “LK iPhone 18 Pro Max” without heavy synthetic tests (Linux runs those). At the end, a summary from the result bundle: `test: N/N scheme tests passed (M skipped: …)`, one line per suite, and the ten slowest. Screenshot UI tests are excluded. Details — [Tests on Mac](#tests-on-mac) |
| `test-full` | `bash scripts/ci/test.sh --full` (or `run test --full`): the same, but including heavy tests on the simulator and all ten Vision scenes |
| `screens` | `bash scripts/ci/screens.sh` with `LK_SCREENS_OUT=~/lk-build/screens/<run-id>`: `LidarkaScreenshots` UI tests on “LK iPhone 18 Pro Max” and “LK iPad Pro 13-inch”, PNGs with dimension checks. The dispatcher fetches them straight into `build/screens/<run-id>/` ([screenshots](screenshots.md)) |
| `testflight` | `bash scripts/ci/testflight.sh --build-number <N>`: N is reserved by the dispatcher (see below), version comes from `VERSION` ([releases and versioning](releasing.md)). Internal tools are included |
| `appstore` | `bash scripts/ci/testflight.sh --build-number <N> --appstore` (or `run testflight --appstore`): App Store candidate without internal tools. Fails and uploads nothing if `LIDARKA_INTERNAL` remains in the generated project or markers appear in the binary. Even before contacting a Mac, the dispatcher refuses if the commit's `project.yml` mentions the flag directly ([releases and versioning](releasing.md#app-store-build)). Everything else matches `testflight`: lock, build number, tag |
| `appstore-check` | `bash scripts/ci/testflight.sh --appstore --check` (or `run testflight --appstore --check`): the `appstore` path up to upload and no further. Archives, runs the same checks, then exports an App Store–signed `.ipa` (`destination` = `export`, not `upload`) on the Mac and verifies it again: internal tools, Apple Distribution signature, `get-task-allow` = false. **Nothing is uploaded**; ASC is read-only (verifying the app record exists). No TestFlight lock, no build number, no tag; the `.ipa` is deleted immediately. Final line: `appstore-check: OK: … nothing uploaded` ([releases and versioning](releasing.md#checking-without-uploading)) |
| `listing-plan`, `listing-apply` | `bash scripts/ci/listing.sh plan\|apply [--variant ai\|noai] --screens ~/lk-build/screens/<run-id>` (or `run listing [plan \| apply]`, defaulting to `plan`): syncs the listing from `config/app-store/` to App Store Connect ([app-store](../release/app-store.md#syncing-with-asc-the-listing-task)). `plan` is read-only; `apply` writes changes and **never submits for review**. `--variant` defaults to what the code defines (`ReleaseScope`). `--screens` names a `screens` run still retained on that Mac (the last three are kept), defaulting to the newest in `build/screens/` of this checkout; the Mac refuses (exit 1) if that folder is missing. The ASC key is loaded and masked just like `testflight`. No TestFlight lock, build number, or tag. Final line: `asc-listing: OK: plan … N change(s) to make` / `OK: apply … nothing submitted` |
| `beta-plan`, `beta-apply` | `bash scripts/ci/beta.sh plan\|apply` (or `run beta [plan \| apply]`, defaulting to `plan`): the TestFlight public beta from `config/app-store/testflight.json` (Test Information, Beta App Review information with the contact copied from the App Store version, the group "Public beta"). `plan` is read-only; `apply` never submits and never touches a build ([TestFlight public beta](../release/testflight-beta.md)). No TestFlight lock, build number, or tag. Final line: `asc-beta: OK: plan: N change(s) to make` / `OK: apply: … nothing submitted` |
| `beta-submit`, `beta-submit-dry` | `bash scripts/ci/beta.sh submit <N> --yes-this-is-an-appstore-build [--dry-run]` (or `run beta submit <N> [--dry-run]`): build N's What to Test, the build into "Public beta", the Beta App Review submission; `--dry-run` only reads. Before any Mac, the dispatcher refuses (exit 1) unless `node scripts/ci/asc-beta.cjs candidate <N>` finds N is an App Store candidate (tag `build/<N>` "App Store …", or a `build/remote/*-appstore.log`); `--yes-this-is-an-appstore-build` on the dispatcher covers a build nothing here knows, never one tagged "TestFlight …". The Mac's clone has no tags, so it always gets the flag. Run only with the owner's OK |

`test-full`, `appstore`, `appstore-check`, `listing-*`, and `beta-*` were added after the original jobs. A Mac recognizes them only after reinstalling the Mac-side scripts ([below](#initial-mac-setup)); an older installation rejects them with exit 2 without running anything.

In the examples, `build-mac` is your Mac's SSH alias from `~/.ssh/config`.

### Which Macs: clone git config

Mac hostnames are never stored in the repository. Each clone configures them once in its local git config (shared across all worktrees of the clone and never committed):

```sh
git config lidarka.remote.hosts "build-mac laptop-mac"   # space-separated SSH aliases; order breaks ties
git config lidarka.remote.laptops "laptop-mac"           # optional: those that may run on battery
```

With no hosts configured, the dispatcher exits with code 2 and prints these commands. Environment variables on the Linux dev host override git config:

| Variable | Default | Meaning |
|---|---|---|
| `LK_REMOTE_HOSTS` | `git config lidarka.remote.hosts` | space-separated Mac SSH aliases; order breaks ties |
| `LK_REMOTE_LAPTOPS` | `git config lidarka.remote.laptops`, otherwise none | laptops among them: must be on AC power with Low Power Mode off |
| `LK_BUILD_SSH_KEY` | `~/.ssh/lk_build_ed25519` | build key, passed via `-i` with `IdentitiesOnly=yes`. Path and contents are never printed |
| `LK_BUILD_HOME` | `~/.lk-build` | dispatcher state: TestFlight lock, last build number, history |

## What `run` does

1. **Validation.** Validates the job name, `--host`, and `--sha` first; invalid values are never echoed back. Dirty working tree → exit 1. Reads the pinned Xcode version from `config/xcode-version` of **the commit being built**.
2. **Log** is written to `build/remote/<UTC>-<job>.log` (git-ignored). The file is created exclusively, so a second run in the same second gets `-2.log`. The first line names the sha. If an `origin` remote exists and none of its branches contain the commit, a warning is printed, but the build proceeds.
3. **Mac selection.** All Macs are probed in parallel, each with an 8 s timeout. Each Mac's verdict and the chosen host are printed (rules in [Eligibility and selection](#eligibility-and-selection)). Jobs `testflight` and `appstore` first acquire the **TestFlight lock** `~/.lk-build/testflight.lock` (shared across all worktrees on the Linux host). While another TestFlight run holds it, the dispatcher reports that once and waits (Ctrl-C aborts the wait without having started anything). `build` and `test` do not acquire this lock.
4. **Push:** `git push <mac>:lk-build/lidarka <sha>:refs/lk-build/<sha>` using the same key.
5. **Build number** (`testflight` and `appstore` only, under lock). Strictly greater than both the current UTC minute (`YYYYMMDDHHmm`) and the last issued number (`~/.lk-build/testflight-last-build`). The file is overwritten **before** starting the run, so a failed run's build number is also considered spent. Two builds can never share a `CFBundleVersion`, regardless of which Mac built them. If the file does not contain 12 digits, the run is refused: write the highest build number already present in App Store Connect into it.
6. **Execution:** `ssh <mac> run <job> <sha> [N]`. Output from the Mac streams to both the terminal and the log. The exit code matches the job's exit code. On success, `host<TAB>job<TAB>seconds` is appended to `~/.lk-build/history.tsv`.
7. **Build tag** (`testflight` and `appstore` only, only on exit 0 and `testflight: OK: build <N>`, meaning VALID). Creates a local annotated tag `build/<N>` on the built commit with the message `TestFlight <version> (<N>)`, or `App Store <version> (<N>)` for `appstore` (what `run beta submit` looks for). The version is extracted from the `testflight: archived …` line. The tag is never pushed. Failure to create the tag is a warning only.
8. **Screenshots** (`screens` only, on any exit code except 69, 71, 75, and 255: PNGs from a failed run show what went wrong). The dispatcher runs the same fetch step as `fetch`: `ssh <mac> fetch screens <run-id>` streams a tar archive. The dispatcher reads it completely into a temp directory and accepts only a flat set of regular files matching `[a-z0-9-]+.png`, each at most once. It then unpacks them into `build/screens/<run-id>/` (git-ignored; fails if the directory already exists) and prints the count and dimensions for each device (read from the PNG header). A failed fetch is a warning only: the Mac keeps the three most recent runs, so `fetch <mac> <run-id>` can be retried.

**Ctrl-C / TERM / HUP** (exit 130 / 143 / 129) stops the run on the Mac. The dispatcher sends `stop <run-id>`; the Mac kills the job's process group, cleans up, releases the lock, and writes the exit file. The dispatcher waits up to 30 s for this. **Death of the dispatcher** (even `kill -9`) also stops the run: ssh's stdin is a FIFO whose sole write end is held by the dispatcher. When the dispatcher dies, entry on the Mac sees EOF and stops the run. After `kill -9`, a `lk-remote-xcode.*` directory may remain in `/tmp` and can be deleted.

### Exit codes

| Exit | Meaning |
|---|---|
| job exit code | the job ran to completion; 0 = success |
| 130, 143, 129 | interrupted on the Linux host (INT, TERM, HUP); the run on the Mac was stopped |
| 1 | dirty working tree; commit missing `config/xcode-version`; `appstore` on a commit whose `project.yml` names `LIDARKA_INTERNAL` itself; push failed; no eligible Mac (per-host reasons printed to stderr); TestFlight lock or build number unavailable; missing build key |
| 2 | usage error, no Macs configured, or `--sha` is not a commit in this repo; nothing was started |
| 75 | Mac is busy with another run or blocked pending operator recovery (in the log: “operator recovery needed”) |
| 74 | the job completed, but cleanup on the Mac failed (the log names the failing path). Treated as failure; no row is added to history |
| 71 | the job was not started: failed to read the boot session id or write the process-group record. Nothing was checked out |
| 70 | the run's runner died (a subsequent runner finalized the run), or job processes failed to terminate |
| 69 | no runner picked up the run within 60 s: no logged-in console session on the Mac |
| 255 | ssh failed or the connection dropped. If the run id is known, the dispatcher asks the Mac once to stop the run |

## Eligibility and selection

A Mac is eligible when all conditions pass. The first failing condition becomes its rejection reason:

| Reason | Check |
|---|---|
| `unreachable` | SSH answered `probe` within 8 s and reported load average, core count, and memory pressure |
| `xcode-mismatch` | `xcodebuild -version` exactly matches `config/xcode-version` (currently 27.2) |
| `toolchain` | `xcodegen`, `node`, and `bun` are on the Mac's PATH (Homebrew first) |
| `disk` | at least 23 GiB free on the `~/lk-build` volume (20 GiB threshold + 3 GiB margin) |
| `locked` | build lock (`~/lk-build/lock`) is free, no fresh run is queued, and the Mac is not blocked (`~/lk-build/blocked`) |
| `battery` | laptops (`lidarka.remote.laptops`) must be on AC power. Any Mac running on battery is rejected |
| `low-power` | laptops must have Low Power Mode definitively off. Any Mac with Low Power Mode enabled is rejected |

Among eligible Macs, the winner has the lowest expected duration: median job time from `history.tsv` × `max(1, load1/cores)` × 1.5 if memory pressure is critical. On ties or with no history yet, the first eligible Mac in `lidarka.remote.hosts` order wins. Put your desktop Mac first so the laptop stays free. `--host` skips selection, but never skips eligibility checks.

## Tests on Mac

Each test target runs on the Mac **once**. Linux runs the entire portable core (`Packages/LidarkaCore`) via `scripts/swift-linux.sh test`, so the Mac only covers what Linux cannot:

| Where | What | How |
|---|---|---|
| Linux | entire core: ScanCore, MeshCore, FusionCore (including heavy synthetic scenes), DesignTokens, LidarkaMLEval | `scripts/swift-linux.sh test` |
| Mac, native | `LidarkaAITests`: Vision on the Neural Engine. Vision models do not run in the simulator, so this target is not in the scheme | `swift test --package-path Packages/LidarkaAI` |
| Mac, simulator | `LidarkaTests` (app, including Metal fusion vs CPU reference), `LidarkaUITests`, and light core tests on iOS | `Lidarka` scheme |

**Heavy tests** are synthetic FusionCore scenes taking seconds to a minute each: space cleanup, cutting out objects of every size, masks, mirrors, object-vs-space routing, pose-jump replays (with and without fusion hold), and surface extraction from a nearly full pool under a memory budget. This also includes closing a one-million-triangle mesh for printing in MeshCore (`aMillionTrianglesClose`). The threshold is roughly 10 s on Linux. They are tagged `.tags(.heavy), .heavyRuns` (`Packages/LidarkaCore/Tests/FusionCoreTests/Heavy.swift` and a copy in `MeshCoreTests/Heavy.swift`). `test.sh` passes `TEST_RUNNER_LIDARKA_SKIP_HEAVY=1` to the simulator, where they report as `skipped`. Linux does not set the variable, so they always run there. Tag any new heavy test the same way.

**Vision.** `visionOnEverySize` defaults to four of the ten scenes: mug, vase, sofa, and a panorama in front of the sofa (routed to space). All ten run when `LIDARKA_TEST_FULL=1` is set, i.e., `run test --full`.

`run test --full` runs everything as before: heavy tests on the simulator and all Vision scenes. Run it before a release and after FusionCore changes that Linux exercised but iOS did not.

**Time limit.** Because the Mac is shared, a hang must fail its test rather than hold the queue for half an hour. App suites that await async state (processing queue, library and storage, capture, viewer, Object Capture lab, diagnostics, StoreKit) set `.timeLimit(.minutes(1))` on each test. The limit only cancels the test task, so waits inside tests must honor cancellation: `ProcessingRunner.waitUntilSettled()` cancels the task it is awaiting and returns. Add the same trait to any new suite that awaits async state.

| `run test` on build Mac | Before (v0.12.0) | After (with streams B and C, more tests) |
|---|---|---|
| `swift test` of core on macOS | ~8 min (FusionCore 469 s) | — (Linux, ~2 min) |
| `swift test` LidarkaAI | 263 s, 10 scenes | 125 s, 4 scenes |
| `xcodebuild test`, scheme | 1445 s, 843/843 | 516 s, 825/825 + 64 heavy `skipped` |
| Full run | **2261 s (~38 min)** | **699 s (~12 min)** |

The slowest suites are now the app's Quick LiDAR tests on the simulator (capture model ~97 s, Metal vs CPU ~79 s, replay from raw data ~71 s, summed per-test times): Linux cannot replace those. `test.sh` prints the ten slowest after every run.

## On the Mac

```mermaid
sequenceDiagram
  participant D as remote-xcode.sh (Linux)
  participant E as entry (forced command)
  participant Q as ~/lk-build/queue
  participant R as runner (LaunchAgent)
  D->>E: git-receive-pack → refs/lk-build/sha (pre-receive hook)
  D->>E: run job sha [N]
  E->>Q: id.job (75 if Mac is busy)
  Q-->>R: WatchPaths starts runner
  R->>R: flock ~/lk-build/lock, job in its own process group (after writing id.pgid and signaling via pipe)
  R->>Q: id.log (grows)
  E-->>D: log streams back
  R->>R: finalize under lock, signals deferred: group stopped, cleanup, simulator, prune
  R->>Q: id.exit, then lock released
  E-->>D: exit code
```

| Path on Mac | Purpose |
|---|---|
| `~/lk-build/bin/remote-xcode-entry.sh` | forced command of the build key. This is an installed **copy** written by the installer, never executed from the commit being built |
| `~/lk-build/bin/remote-xcode-runner.sh` | runner, LaunchAgent `com.dutchakdev.lidarka.build` (WatchPaths on the queue, at load, and every 5 min) |
| `~/lk-build/lidarka` | persistent clone. Its `pre-receive` hook accepts only `refs/lk-build/<sha>` pointing to `<sha>` itself. Ref deletions are rejected; the 10 most recent refs are kept |
| `~/lk-build/queue/` | `<id>.job` → `<id>.run`, `<id>.log`, `<id>.exit`, plus internal `<id>.pgid`, `<id>.stop`, `<id>.cleanup`. Files older than 14 days are pruned |
| `~/lk-build/screens/<run-id>/` | PNGs from the `screens` job (0700, real directories; a symlink fails the job and fetch). Entry serves them only after `<id>.exit` exists. The 3 most recent runs are kept |
| `~/lk-build/lock`, `~/lk-build/blocked` | build lock and block reason |
| `~/lk-build/DerivedData` | job DerivedData. Deleted after every run; a symlink here fails the job |
| `~/lk-build/runner.out` | the runner's own stdout/stderr |

**Each job** starts with `git checkout --force --detach <sha>`, followed by `git clean -ffd`. Ignored files stay intact: `build/ci/` logs and the SwiftPM cache `build/ci/swiftpm`. Then the job script runs.

**Finalize** (under lock, signals deferred):
- terminates and verifies nothing remains of the job's process group;
- deletes:
  - generated `Lidarka.xcodeproj` and `App/Info.plist`;
  - `build/ci/DerivedData`, `build/testflight/*/DerivedData`, and `*.xcarchive`, plus verification `.ipa` outputs (`build/testflight/check-*/export`, `unpacked`);
  - `test-*.xcresult` except the 5 newest, and `screens-*.xcresult` except the 4 newest (two runs);
  - `~/lk-build/DerivedData`;
- shuts down simulators “LK iPhone 18 Pro Max” and “LK iPad Pro 13-inch” if the job left them running (on low-RAM Macs they hurt subsequent jobs);
- prunes: queue files older than 14 days; runs in `~/lk-build/screens` except the 3 newest; build refs except the 10 newest;
- writes the exit file.

It **never** touches `~/Library/Developer/Xcode` or anything outside `~/lk-build`, so a Mac can be shared with other projects. Every path is deleted only if its physical parent directory lies inside the root (the clone or `~/lk-build`). A symlink is removed itself, never its target.

**Leftovers** after a runner crash are reconciled by the next runner invocation before any checkout. The process-group record `<id>.pgid` stores the pgid and `kern.bootsessionuuid`. Depending on the group's state:
- **gone** (different boot, no live processes in the group, or another process now leads the group): the record is removed;
- **ours** (same boot, led by `remote-xcode-runner.sh --job <id>`): the group is terminated and verified;
- **uncertain**: no signal is sent to the group and the Mac is **blocked**. Probe reports `locked`, and entry returns 75 with the reason.

Operator recovery when blocked:
1. terminate that process group;
2. remove `~/lk-build/queue/<id>.pgid`;
3. run `launchctl kickstart gui/$(id -u)/com.dutchakdev.lidarka.build`. The block clears once nothing else is blocking.

### Locks (without Perl)

- **Linux host:** `flock -n 8` from util-linux. `flock(1)` places the lock on shell fd 8, so the lock stays bound to the open file even after `flock` exits.
- **Mac:** libc `flock(2)` via Bun FFI (`/opt/homebrew/bin/bun`) on an inherited file descriptor. The runner holds `LOCK_EX` on fd 9. Entry probes the lock with a non-blocking shared `LOCK_SH|LOCK_NB` on its own fd, which closes when bun exits.

The lock belongs to the open file description rather than the helper process. It therefore remains held as long as the shell keeps the fd open, and any second contender is refused. The installer verifies this with a self-test. If the check cannot run (bun missing), the lock is treated as busy.

## Initial Mac setup

**Prerequisites on the Mac** (one-time):
- Xcode matching `config/xcode-version` exactly, selected with `xcode-select`, license accepted.
- `brew install xcodegen node oven-sh/bun/bun`.
- **Automatic login** for the build user: the agent lives in the console session; without it, runs fail with exit 69.
- **Remote Login** (System Settings › General › Sharing › Remote Login) and an SSH alias for the Mac in the Linux host's `~/.ssh/config` (`Host build-mac`, `HostName …`, `User …`). How the Linux host reaches the Mac — LAN, VPN, or mesh network — is up to your infrastructure.
- **sshd keepalive** (`ClientAliveInterval 15`, `ClientAliveCountMax 4`) so the Mac closes a dead connection within a minute and stops the run. Verify with: `sudo sshd -T | grep -i clientalive`.
- For TestFlight: `~/.appstoreconnect/lidarka.env` (mode 600) containing `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`, and the `.p8` file at that path.

**On the Linux host**, generate a build key if you do not have one yet:

```sh
ssh-keygen -t ed25519 -N '' -C "lidarka-build@$(hostname)" -f ~/.ssh/lk_build_ed25519
```

**Install the Mac side** from committed HEAD. This command uses your normal SSH login to the Mac, not the build key:

```sh
git archive --add-file="$HOME/.ssh/lk_build_ed25519.pub" HEAD scripts/remote-xcode |
  ssh build-mac 'd="$(mktemp -d)" && tar -xf - -C "$d" &&
    bash "$d/scripts/remote-xcode/remote-xcode-install.sh" --authorize "$d/lk_build_ed25519.pub"; rc=$?;
    rm -rf "$d"; exit $rc'
```

The installer:
1. runs the bun lock self-test;
2. copies entry and runner into `~/lk-build/bin`;
3. creates the queue directory, `~/lk-build/screens`, the clone, and the hook;
4. writes and loads the LaunchAgent in `gui/<uid>`;
5. with `--authorize`, backs up `~/.ssh/authorized_keys` (`authorized_keys.bak-<UTC>`) and **appends** the build-key line. Existing lines are untouched. Re-running does not duplicate it. If the same key already exists with different options, the installer stops.

Line format:

```
command="/Users/<you>/lk-build/bin/remote-xcode-entry.sh",restrict ssh-ed25519 AAAA… lidarka-build@<dev-host>
```

Without `--authorize`, the installer only prints the line to add. Re-run this exact command after every change to `remote-xcode-entry.sh` or `remote-xcode-runner.sh`: the Mac only executes the installed copies.

**Verify:** add the Mac to `git config lidarka.remote.hosts` (see [above](#which-macs-clone-git-config)); `bash scripts/remote-xcode/remote-xcode.sh probe` should show `reachable: true`, and `choose build` should select it. A laptop without that key simply reports `unreachable`.

## First TestFlight build

1. **App Store Connect record** (created by the owner): Apps → + → New App, platform iOS, Name `Lidarka`, Bundle ID `com.dutchakdev.lidarka`, SKU e.g. `lidarka`. Until the record exists, `testflight.sh` stops with “create the App Store Connect app record for com.dutchakdev.lidarka first”. Nothing is built or uploaded.
2. **Bundle ID.** Archiving with `-allowProvisioningUpdates` (as `testflight.sh` does) registers the bundle ID automatically if missing. However, the New App form only lists already-registered IDs, and `testflight.sh` checks for the record **before** archiving. So if `com.dutchakdev.lidarka` is not in the list, register it manually: developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → + → App IDs → App, Explicit `com.dutchakdev.lidarka`.
3. **API key** must have the Admin role; otherwise cloud distribution certificates are unavailable (403, “Cloud signing permission error”).
4. Run: `bash scripts/remote-xcode/remote-xcode.sh run testflight`. The script reserves a build number, archives (Release) with the version from `VERSION`, verifies the archive (bundle id, version, build number, `ITSAppUsesNonExemptEncryption=false`, app icon), uploads, and waits up to 1 hour for VALID. Transient network or ASC errors (`fetch failed`, HTTP 429/5xx) are retried during the wait: up to 10 retries, 30 s apart. If waiting still fails after “Upload succeeded”, the build is already in ASC. Do not rebuild: wait for VALID in TestFlight and tag manually (`git tag -a build/<N> -m "TestFlight <version> (<N>)" <commit>`). After VALID, the dispatcher creates tag `build/<N>`. Cutting a new release (version, changelog, `vX.Y.Z` tag) is handled by `release.sh --testflight` ([releases and versioning](releasing.md)). Configure testers and internal testing groups in App Store Connect yourself: the script never touches them and never submits anything for review.

## Troubleshooting

| Symptom | What to do |
|---|---|
| `no build Macs configured` | `git config lidarka.remote.hosts "<ssh-alias> …"` in this clone (see [above](#which-macs-clone-git-config)) |
| `build-mac: unreachable` | `ssh -i ~/.ssh/lk_build_ed25519 -o IdentitiesOnly=yes build-mac probe`. Exit 255 means the key is not authorized, the Mac is asleep, or it is unreachable on the network. Exit 1 means entry could not read load / cores / memory pressure |
| `xcode-mismatch` | on the Mac: `xcodebuild -version`, `xcode-select -p`. The pinned version is in the commit's `config/xcode-version` |
| `toolchain (missing: …)` | on the Mac: `brew install xcodegen node oven-sh/bun/bun` |
| stuck in `locked` | on the Mac: `cat ~/lk-build/blocked` (block reason); `ls -t ~/lk-build/queue \| head`; operator steps are in “Leftovers” above |
| exit 69 | no console session: enable automatic login. Agent status: `launchctl print gui/$(id -u)/com.dutchakdev.lidarka.build` |
| exit 74 | the run log names the path that failed cleanup (symlink or permissions) |
| runner is silent | check `~/lk-build/runner.out` on the Mac |
| suspected corrupt SwiftPM cache | when nothing is running: `rm -rf ~/lk-build/lidarka/build/ci/swiftpm` on the Mac |
| dispatcher killed, run still hanging | `bash scripts/remote-xcode/remote-xcode.sh stop build-mac <run-id>`. The run id is on the `remote-xcode: run <id>:` line of the log |
| screenshots did not arrive | `bash scripts/remote-xcode/remote-xcode.sh fetch build-mac <run-id>`. Exit 1 with “has not ended” means the run is still active; “left no screenshots” means the job failed before the tests (check the log) |

**Uninstall from Mac:**
1. `launchctl bootout gui/$(id -u)/com.dutchakdev.lidarka.build`;
2. `rm ~/Library/LaunchAgents/com.dutchakdev.lidarka.build.plist`;
3. `rm -rf ~/lk-build`;
4. manually remove the `lidarka-build@…` line from `~/.ssh/authorized_keys`.

**Trust boundary.** Sending a commit to build means running that commit's code (`scripts/ci/*`) as the Mac's console user. That user has access to the App Store Connect API key. The build key is therefore trusted to the exact same extent as the Linux dev host and the commits it dispatches.

## Design rationale

- **Full isolation:** root `~/lk-build`, label `com.dutchakdev.lidarka.build`, refs `refs/lk-build/*`, key `lk_build_ed25519`, state `~/.lk-build`. A Mac can be shared with other projects: builds compete only for CPU and memory, and host selection accounts for load and memory pressure.
- **Locks without Perl:** `flock(1)` on the Linux host, Bun FFI `flock(2)` on the Mac. Entry polls the lock once per second (two consecutive free reads = runner died) since each check spawns bun.
- **Xcode pin** is read from the commit's `config/xcode-version`, not a hardcoded constant. Probe also reports `xcodegen` / `node` / `bun` (`toolchain` reason).
- **Hosts** live in clone git config, not in source control. Battery / Low Power rules apply to laptops listed in `lidarka.remote.laptops`, as well as to any Mac that itself reports battery power or Low Power Mode.
- **`authorized_keys`:** uses `restrict` (stricter than listing `no-*` flags, including `no-user-rc`). The installer appends the line (`--authorize`) after making a backup.
- **“Not on origin” warning** only appears when an `origin` remote exists.
