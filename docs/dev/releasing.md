# Releases and versioning

Lidarka follows [semver](https://semver.org/). The version lives in a single file, `VERSION`. Releases are created by `scripts/release/release.sh`: it computes the next version from conventional commits, prepends to `CHANGELOG.md`, commits, and creates a `vX.Y.Z` tag. Every TestFlight build accepted by App Store Connect (VALID) receives a `build/<N>` tag on its commit. Nobody edits the version by hand.

| What | Where | Written by |
|---|---|---|
| Version (`CFBundleShortVersionString`) | `VERSION`: single line `MAJOR.MINOR.PATCH`, digits only | `release.sh` only |
| Build number (`CFBundleVersion`) | reserved by the dispatcher; latest in `~/.lk-build/testflight-last-build` | `remote-xcode.sh run testflight` ([remote builds](remote-builds.md)) |
| Changelog | `CHANGELOG.md`, one section per version | `release.sh` |
| Release | annotated tag `vX.Y.Z` on commit `chore(release): vX.Y.Z` | `release.sh` |
| TestFlight build | annotated tag `build/<N>`, message `TestFlight <version> (<N>)`; an App Store candidate's: `App Store <version> (<N>)` | `remote-xcode.sh` after VALID |

All tags are local. Only the owner publishes them (`git push`); scripts never push anything.

## Semver policy

The release bump is the highest level among commits since the last `v*` tag. Merge commits are ignored; commits from merged branches are counted.

| Commit | Before 1.0 (0.x) | From 1.0 |
|---|---|---|
| `feat` | minor | minor |
| `fix`, `perf` | patch | patch |
| breaking: `type!:` or a `BREAKING CHANGE:` (`BREAKING-CHANGE:`) line in the body | minor | major |
| `docs`, `test`, `chore`, `ci`, `refactor`, `build`, `style`, `revert`, non-conventional | no release | no release |

- **0.x** — until there is a public App Store release. Before 1.0, APIs and formats still break, so breaking changes only bump minor.
- **1.0.0** is cut deliberately, together with the public release: `release.sh major`.
- **Forced bump** (`major`, `minor`, `patch`) applies regardless of what the commits say — for example, a release containing only `refactor` or `docs`. If there are no commits since the last tag, no release is created either way.
- The release commit itself is `chore(release)`, so it is excluded from the next release.

## App Store constraints

- **Three numbers only.** `CFBundleShortVersionString` accepts up to three dot-separated integers, with no `-beta` or `-rc`. That is why `VERSION` has no suffixes. Our pre-release channel is TestFlight.
- **Version increases after every App Store release.** Once a version is released, App Store Connect rejects any new build with that version: the next build must carry a higher version. Therefore, cut a release (`release.sh`) before submitting for review, and move on to the new version afterward.
- **Monotonic build numbers.** The dispatcher allocates a number strictly greater than both the current UTC minute (`YYYYMMDDHHmm`) and the last issued number. Build numbers are independent of version and are never reused, even after a failed run.
- **Every TestFlight build has a version of its own.** Whatever a tester gets with something new in it is a new version: cut the release first (`release.sh --testflight` or `--appstore` does both). The dispatcher refuses a `testflight` or `appstore` job for a commit with `feat`, `fix`, `perf` or breaking changes that no release has (`release.cjs released <commit>`), before it touches a Mac. Two builds share a version only when nothing in the app changed: a retry, or the same code with and without the internal tools.

## How the version reaches the build

1. `scripts/ci/common.sh` reads `VERSION` and validates its format. The value is exported as `LK_VERSION`, and the job log prints `<job>: version X.Y.Z (VERSION)`.
2. `project.yml` holds no duplicate copy of the version: `MARKETING_VERSION: "${LK_VERSION}"`. After `xcodegen generate`, the job verifies that `Lidarka.xcodeproj` carries that exact version. If another value is present (e.g., someone hardcoded a number in `project.yml`), the job fails.
3. Every `xcodebuild` invocation (build, test, testflight) additionally receives `MARKETING_VERSION="$LK_VERSION"`.
4. Post-build check: `build` and `test` read `CFBundleShortVersionString` from the built `Lidarka.app`, logging `Lidarka.app is version X.Y.Z (CFBundleShortVersionString = VERSION)`. `testflight` checks the archive **before** upload: if the version does not match `VERSION`, nothing is uploaded.

If you generate the project manually for Xcode, pass the version: `LK_VERSION="$(cat VERSION)" xcodegen generate`. Without it, the version in Xcode will be blank.

The **commit** flows into the build the same way: `common.sh` exports `LK_COMMIT` (`git rev-parse --short=7 HEAD`, logged as `<job>: commit abc1234`), `project.yml` writes it into Info.plist as `LidarkaCommit`, and `build`, `test`, and `testflight` log the key from the built app (a mismatch is a warning only). Without these scripts, the app reports `unknown`. Where it appears — [diagnostics](diagnostics.md#build-commit).

## Commands

```sh
bash scripts/release/release.sh --dry-run          # plan: versions, bump, CHANGELOG section; changes nothing
bash scripts/release/release.sh                    # auto: release if feat / fix / perf / breaking are present
bash scripts/release/release.sh --testflight       # release, then a TestFlight build of the release commit
bash scripts/release/release.sh --appstore         # release, then an App Store build (without internal tools)
bash scripts/release/release.sh minor              # forced bump: major | minor | patch
git push origin main v0.2.0                        # publish the release — manual
git push origin 'refs/tags/build/*'                # build tags — optional
node --test scripts/release/*.test.cjs            # tests for version/changelog logic, release.sh, App Store checks
```

`release.sh` **refuses** (exit 1, nothing changed) if:
- the working tree is dirty (modified or untracked files);
- HEAD is detached or the current branch is not `main`;
- no `vMAJOR.MINOR.PATCH` tag is reachable from HEAD;
- `VERSION` does not match the latest tag;
- the new tag already exists.

`LK_RELEASE_ALLOW_BRANCH=1` bypasses the branch check. This is **only for testing the script itself**, e.g. `LK_RELEASE_ALLOW_BRANCH=1 bash scripts/release/release.sh --dry-run` on a feature branch. Real releases are only cut from `main`.

Exit codes: 0 — release created or nothing to release; 1 — refusal or error; 2 — invalid arguments (including `--testflight` combined with `--appstore`). With `--testflight` or `--appstore`, the exit code is the dispatcher's exit code (see [exit codes](remote-builds.md#exit-codes)). If the TestFlight run fails, the release (commit and tag) stays in place: the build can be retried with `bash scripts/remote-xcode/remote-xcode.sh run testflight`.

## Flow

```mermaid
flowchart LR
  C["commits on main<br/>feat · fix · perf · breaking · …"] --> R["release.sh<br/>latest v* tag, commits since,<br/>bump per policy"]
  R -->|nothing to release| X["exit 0, no changes"]
  R --> W["VERSION + CHANGELOG.md<br/>commit chore(release): vX.Y.Z"]
  W --> T["tag vX.Y.Z<br/>(annotated, changelog section)"]
  T -->|--testflight| D["remote-xcode.sh run testflight<br/>reserves build number N"]
  D --> M["Mac: archive<br/>MARKETING_VERSION = VERSION, build N<br/>Info.plist check → upload"]
  M -->|VALID| B["tag build/N on commit<br/>TestFlight X.Y.Z (N)"]
  D2["remote-xcode.sh run testflight<br/>directly"] --> U{"changes no<br/>release has?"}
  U -->|yes| X4["refused on Linux:<br/>release.sh first"]
  U -->|no| M
```

A build started directly (`remote-xcode.sh run testflight`) takes the released commit, or one with only docs, tests and the like on top; it carries the current `VERSION` and likewise receives a `build/<N>` tag.

## App Store build

Internal tools (`App/Internal`: component gallery, labs, screenshot mode) are compiled only when `LIDARKA_INTERNAL` is set. `project.yml` does not hardcode it; it reads `${LK_INTERNAL_CONDITION}`. `scripts/ci/common.sh` sets that variable before `xcodegen generate`:

| Build | `LK_INTERNAL_CONDITION` | Internal tools |
|---|---|---|
| `build`, `test`, `screens`, `testflight` | `LIDARKA_INTERNAL` | included, just like every team TestFlight build |
| `appstore` (`testflight.sh --appstore`, `LK_APPSTORE=1`) | empty | excluded |
| manual `xcodegen generate`, without the variable | empty | Debug only (`#if DEBUG \|\| LIDARKA_INTERNAL`) |

An App Store build is `bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore` or `release.sh --appstore`. It follows the exact same pipeline as TestFlight (build number, archive, upload, VALID, `build/<N>` tag, here with the message `App Store <version> (<N>)`), and likewise submits nothing for review. Such a build is also the only one the [TestFlight public beta](../release/testflight-beta.md) takes (`run beta submit <N>`). The owner chooses which build to submit for review in App Store Connect. Three safeguards, each halting before upload:

1. **On Linux, before touching a Mac.** The dispatcher inspects the commit's `project.yml` (`scripts/release/internal-scan.cjs --spec`). If `LIDARKA_INTERNAL` appears outside a comment, the run is rejected with exit 1. No build number is spent.
2. **Generated project.** After `xcodegen generate`, `common.sh` searches `project.pbxproj` for `LIDARKA_INTERNAL`. If found — `App Store build refused`, nothing is built.
3. **Binary.** After archiving, `internal-scan.cjs` scans the app binary for internal type names (`ObjectCleanupLabScreen`, `SpaceCleanupLabScreen`, `ScreenshotFixture`, `FixtureLibrary`, `QuickLidarDiagnosticsView`) and menu strings (“AI cleanup lab”, “AI space lab”, “Internal tools”). Swift stores type names in metadata of any build that includes the type, making them a reliable signal. Short strings (up to 15 bytes) can be inlined by the compiler, so they serve only as a secondary check and match only as whole C strings: “Lidarka AI cleanup lab” in the PLY header of a lab run (in FusionCore, present in every build) is not a menu item. Before this refinement (v0.13.0), that string caused false rejections on every App Store build. If anything matches — `App Store build refused`, nothing is uploaded.

Every TestFlight build log includes `internal tools in Lidarka: …`, and `test` prints the same line for the simulator Debug build. Markers are expected to match there, proving that the scanner sees the tools when they are present.

### Checking without uploading

`bash scripts/remote-xcode/remote-xcode.sh run testflight --appstore --check` (job `appstore-check`) runs the App Store path up to upload and stops. Nothing reaches App Store Connect, no build number is reserved, and no tag is created. Run this before a release and after changes to `project.yml`, `App/Internal`, or signing.

1. The same safeguards 1–3 as above.
2. Exports the archive signed for the App Store (`ExportOptions.plist`: `method` = `app-store-connect`, `destination` = `export`). The `.ipa` stays on the Mac.
3. Verifies the `.ipa`: bundle id, version, build number, `ITSAppUsesNonExemptEncryption=false`, privacy manifest, zero internal-tool markers, **Apple Distribution** signature, and `get-task-allow` = false. The `.ipa` is then deleted.

In the log (the dispatcher echoes these in its summary `remote-xcode: App Store check: …`):

```
appstore-check: internal tools in Lidarka: none (0 of 8 markers)
appstore-check: internal tools: excluded (App Store candidate: the project without LIDARKA_INTERNAL, none in the binary)
appstore-check: the .ipa is signed by Apple Distribution: …
appstore-check: OK: version X.Y.Z, build N checked through the export; nothing uploaded (a check)
```

```mermaid
flowchart LR
  A["run testflight --appstore"] --> S{"commit's project.yml<br/>mentions LIDARKA_INTERNAL?"}
  S -->|yes| X1["exit 1 on Linux<br/>build number not spent"]
  S -->|no| G["Mac: xcodegen with empty<br/>LK_INTERNAL_CONDITION"]
  G --> P{"flag in pbxproj?"}
  P -->|yes| X2["refused, nothing built"]
  P -->|no| AR["archive (Release)"]
  AR --> B{"markers in binary?"}
  B -->|yes| X3["refused, nothing uploaded"]
  B -->|no| U["upload → VALID → tag build/N"]
```

### App Store listing

Copy, questionnaires, pricing, in-app purchase, and screenshots for App Store Connect come from `config/app-store/` via the `listing` job: `bash scripts/remote-xcode/remote-xcode.sh run listing plan`, then `run listing apply` ([app-store](../release/app-store.md#syncing-with-asc-the-listing-task)). The version string in ASC is `version` in `listing.json` (`1.0.0`): it must equal `VERSION` of the build that `release.sh major --appstore` submits for review. The job never attaches a build or submits anything; tests live in `node --test scripts/ci/*.test.cjs`.

## How to read `CHANGELOG.md`

- **One section per version**, newest on top: `## [X.Y.Z] - YYYY-MM-DD` (release date, UTC). Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
- **Groups:**
  - **Added** — `feat`;
  - **Changed** — breaking changes (first, labeled **Breaking:** with the `BREAKING CHANGE:` text if present), followed by `refactor`;
  - **Fixed** — `fix`;
  - **Performance** — `perf`.
  Other commit types do not appear in the changelog.
- **Each entry** has the form `- **scope:** subject (hash)`. The subject is taken verbatim from the commit in English. The hash is abbreviated: `git show <hash>` displays the change.
- **“Maintenance release: no user-facing changes.”** — a forced release with no user-facing commits.
- **No “Unreleased” section:** sections are generated at release time. Run `release.sh --dry-run` to see what will go into the next release.
- **Builds for a version:** `git tag -n1 -l 'build/*'` lists lines like `build/<N>  TestFlight <version> (<N>)` (`App Store <version> (<N>)` for a build made with `--appstore`; tags made before 2026-12-11 say `TestFlight` for both). To get a build's commit: `git rev-list -n1 build/<N>`.
- Section prose may be edited in a regular commit. Do not alter the version heading or date.

**0.1.0 backfill.** Tag `v0.1.0` sits on `79097ff` — the commit of TestFlight build `202612051437`. Tag `build/202612051332` sits on `edf3f16`, and `build/202612051437` sits on `79097ff`. The sha ↔ build-number mapping was recovered from `build/remote/*-testflight.log`, since `~/.lk-build/history.tsv` does not record shas. Commits after `79097ff` (scan bundle, settings keys, etc.) go into the next release.
