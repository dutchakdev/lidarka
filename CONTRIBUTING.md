# Contributing to Lidarka

Thanks for helping. Lidarka is a free, local-first LiDAR 3D scanner for iPhone and iPad, written in Swift. Its code is public under the PolyForm Perimeter License 1.0.1. The project docs (`docs/`) are in Ukrainian; code, comments, commit messages, issues and pull requests are in English.

## Ways to help

- **Report a bug or ask for a feature:** [open an issue](https://github.com/dutchakdev/lidarka/issues/new/choose). For bugs, include the device, the iOS version and the build number (Settings › About in the app).
- **Security problems:** never in a public issue. See [SECURITY.md](SECURITY.md).
- **Code, docs, translations:** a pull request. For anything bigger than a small fix, open an issue first so we can agree on the approach.

## Build

You need a Mac with Apple Silicon, Xcode at the version in [`config/xcode-version`](config/xcode-version), and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Xcode project is generated, so there is no `.xcodeproj` in the repository.

```sh
brew install xcodegen
LK_VERSION="$(cat VERSION)" xcodegen generate   # writes Lidarka.xcodeproj
open Lidarka.xcodeproj
```

From the command line:

```sh
bash scripts/ci/build.sh   # the core packages and the app for generic iOS (Debug, unsigned)
bash scripts/ci/test.sh    # core tests, then the app's scheme tests on a simulator
```

Scanning and reconstruction need a physical device with LiDAR: the Simulator has no camera and no LiDAR. To sign for your own device, put your own `LK_BUNDLE_ID` and `LK_TEAM_ID` in `config/app-ids.local.conf` (git-ignored; the scripts read it after [`config/app-ids.conf`](config/app-ids.conf)), or generate by hand and pick your team in Xcode. Never commit your ids.

### The portable core on Linux

`ScanCore` and `MeshCore` (in `Packages/LidarkaCore`) depend only on Foundation and vendored C/C++, so they build and test on Linux too, in the official Swift Docker image:

```sh
scripts/swift-linux.sh test    # needs Docker; uses swift:<the version of the pinned Xcode>
```

Most geometry and export work can be done this way, test first, without a Mac.

### Your own build Mac (optional)

If you develop on Linux and have a Mac, `scripts/remote-xcode/remote-xcode.sh` sends committed work to it over SSH (build, test, TestFlight). Name your Mac once per clone with `git config lidarka.remote.hosts "<ssh alias>"`. Setup, protocol and troubleshooting: [docs/dev/remote-builds.md](docs/dev/remote-builds.md) (Ukrainian).

## Pull requests

- Branch from `main`; keep a PR to one topic.
- **Conventional commits**: `feat(scope): …`, `fix(…)`, `perf`, `docs`, `test`, `refactor`, `build`, `ci`, `chore`. Breaking changes use `type!:` or a `BREAKING CHANGE:` line. Versions and the changelog are computed from these ([releasing](docs/dev/releasing.md)), so the type matters.
- Add or update tests with behaviour changes. Run `scripts/swift-linux.sh test` and, on a Mac, `bash scripts/ci/test.sh` before you ask for review.
- Update the docs in the same PR when behaviour changes.
- Screens use only the design system's tokens and components ([docs/dev/design-system.md](docs/dev/design-system.md)).
- No network code, analytics, trackers or third-party SDKs: the app is local-first and collects no data. New dependencies need a permissive licence (MIT, BSD, Apache-2.0; no GPL/AGPL) and an entry in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Licence of contributions

Lidarka's code is under the [PolyForm Perimeter License 1.0.1](LICENSE), and only its author, Roman Dutchak, publishes the app. So that your contribution can ship in the official app, by submitting it (a pull request, a patch or code in an issue) you confirm that you wrote it or have the right to submit it, and you grant Roman Dutchak a perpetual, worldwide, non-exclusive, royalty-free, irrevocable licence to use, copy, change, distribute and sublicense it, including in the App Store and under any licence terms. You keep your copyright. Everyone else gets your contribution under the same PolyForm Perimeter terms as the rest of the code.

The name «Lidarka», the icon and the logo are not covered by the code licence: see [TRADEMARKS.md](TRADEMARKS.md).

## Conduct

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
