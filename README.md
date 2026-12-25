<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/readme/hero-dark.png">
    <img alt="Lidarka: free 3D scanner for iPhone and iPad with LiDAR. Library, viewer and export screens." src=".github/readme/hero-light.png" width="960">
  </picture>
</p>

<h1 align="center">Lidarka</h1>

<p align="center">
  <a href="CHANGELOG.md"><img alt="Version" src="https://img.shields.io/github/v/tag/dutchakdev/lidarka?filter=v*&sort=semver&label=version&style=flat-square&color=171717"></a>
  <img alt="iOS and iPadOS 26+" src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-26%2B-171717?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-171717?style=flat-square&logo=swift&logoColor=white">
  <a href="https://dutchakdev.github.io/lidarka/privacy/"><img alt="Privacy: Data Not Collected" src="https://img.shields.io/badge/privacy-Data%20Not%20Collected-171717?style=flat-square"></a>
  <a href="LICENSE"><img alt="License: PolyForm Perimeter 1.0.1" src="https://img.shields.io/badge/license-PolyForm%20Perimeter%201.0.1-61615F?style=flat-square"></a>
</p>

<p align="center">
  <b>A free 3D scanner for iPhone and iPad with LiDAR.</b><br>
  An object on a table → a true-to-scale model for 3D printing or AR in minutes.<br>
  <a href="https://dutchakdev.github.io/lidarka/">Website</a> · <a href="https://dutchakdev.github.io/lidarka/support/">Support</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

## What it does

- **Three capture modes:** Object (things on a table), Quick LiDAR (furniture, cars, whole rooms, live mesh as you walk), Area (reliefs, murals, facades and other large surfaces).
- **Models from photos:** take them with the built-in photo camera, or pick shots from any camera or drone, and the device finds the thing in them and builds it alone (photogrammetry), where iOS allows it ([details](docs/dev/processing.md#from-photos)).
- **A photo camera that guides you:** photo slots all round the thing at three heights, a hint for the next step, a choice of 0.5×, 1×, 2× and telephoto, shots by themselves; with LiDAR the model comes out in its real size ([details](docs/dev/processing.md#the-photo-camera)).
- **Plans:** any model from above, the front or the side, cut at any height, with dimensions; PDF to scale, PNG, DXF for CAD ([details](docs/dev/viewer-export.md#plan)).
- **Free without limits:** every mode, every export, unlimited models; no subscriptions, sign-in, ads, or watermarks. An optional one-time in-app purchase in one of four tiers (Patron $0.99, Supporter $4.99, Hero $9.99, Magnate $99) supports the project. Every tier gets the same thanks: a badge with the highest tier owned (`SUPPORTER ♥`, `HERO ♥` …), the roadmap, "Suggest a feature" and early access to experimental features: in 1.0 that is on-device **AI cleanup**, which cuts out an object or cleans up a room, offline ([ai-cleanup](docs/dev/ai-cleanup.md)). We don't sell features; we thank supporters with them ([support-purchase](docs/dev/support-purchase.md#for-supporters)).
- **Local-first:** processing runs on the device; no account, no analytics, nothing uploaded.
- **Edit and export:** crop, floor removal, leveling by three points, scale by two points and a tape reading, print-ready closed meshes; USDZ · OBJ · STL · 3MF · GLB · PLY, plus raw data (COLMAP / Nerfstudio); place models in AR.
- **Native and fast:** Swift 6 · SwiftUI · RealityKit · ARKit · Metal · Vision.
- **All LiDAR devices:** iPhone 12 Pro and newer, iPad Pro 2020 and newer (iOS/iPadOS 26+). Without LiDAR the app opens in a limited mode: view, import, export, AR.

> **Status:** preparing 1.0 for the App Store; builds ship to TestFlight ([CHANGELOG](CHANGELOG.md), [1.0 plan](docs/release/1.0-plan.md)).

## Documentation

| Document | Contents |
|---|---|
| [01 · Competitive Analysis](docs/01-competitive-analysis.md) | 30+ apps (consumer, pro, open source), 2025–2026 market, JTBD, gaps |
| [02 · Product Plan](docs/02-product-plan.md) | principles, modes, device matrix, MVP → v2 scope, architecture, performance budgets, risks, roadmap, open decisions |
| [03 · Design Brief](docs/03-design-brief.md) | brand, principles, IA, flows, spec for 29 screens + Mac, components, visual system, accessibility, copywriting, deliverables |
| [04 · Naming](docs/04-naming.md) | shortlist and decision: **Lidarka** |
| [05 · Design v1](docs/05-design-review.md) | mockup review ([PDF](design/lidarka-design-v1.pdf)): brief coverage, tokens, revisions, MVP implementation order |
| [Dev: Remote Builds](docs/dev/remote-builds.md) | build dispatcher for build Mac, hosts in git config, jobs, first-time setup |
| [Dev: Versioning & Releases](docs/dev/releasing.md) | semver from commits, `CHANGELOG.md`, `vX.Y.Z` and `build/<N>` tags, TestFlight |
| [Dev: Export Formats](docs/dev/export-formats.md) | OBJ · PLY · GLB · 3MF · STL, units and axes, presets, size estimation, decimation (meshoptimizer); [third-party notices](THIRD_PARTY_NOTICES.md) |
| [Dev: App Structure](docs/dev/app-structure.md) | screens, modules, data flow, how to add a screen |
| [Dev: Capture](docs/dev/capture.md) | Object/Area/Quick LiDAR modes, switcher and handoff, tiers, session states, scan bundle, on-device checklist |
| [Dev: Quick LiDAR](docs/dev/quick-lidar.md) | S12: Metal TSDF, live mesh, pose jumps, finalization (and its memory), mirrors, raw data (format, COLMAP / Nerfstudio), memory and thermals, limitations; design departures |
| [Dev: On-Device Processing](docs/dev/processing.md) | reconstruction queue, background tasks and their limits, GPU entitlement, failure codes |
| [Dev: Viewer, Export, Import](docs/dev/viewer-export.md) | S16 viewer, S17 edit, S20 export, S21 AR, S28 import, library licenses; design departures |
| [AI Cleanup & Model Versions](docs/dev/ai-cleanup.md) | On-device "Cut out object" / "Clean up space", early access for supporters, versions in Details, room-free texture, release toggle |
| [Dev: Mesh Editing](docs/dev/mesh-editing.md) | crop, floor removal, scale, demo model, format readers |
| [Dev: Diagnostics](docs/dev/diagnostics.md) | on-device journal (JSONL, categories & events), Quick LiDAR flight recorder, MetricKit, "Report for the developer" (ZIP, short report), `scripts/diag/report.cjs` reader, Linux replay and AI cleanup lab replay (`scripts/diag/ai-lab.sh`) |
| [On-Device iPhone Verification](docs/dev/device-test-protocol.md) | manual test protocol: Object, Quick LiDAR (objects & rooms), AI labs, tape-measure verification, how to send a report; threshold for AI in 1.0 |
| [Dev: Design System](docs/dev/design-system.md) | tokens (with PDF sources), `LidarkaUI` components → screens, rules, gallery |
| [Dev: Screenshots](docs/dev/screenshots.md) | screenshot mode (fixture, routes), UI tests, `screens` job (iPhone + iPad, uk/en, light/dark), App Store sizes |
| [Release 1.0 Plan](docs/release/1.0-plan.md) | remaining work for 1.0: engineering (AI cleanup, printing, review), owner tasks, G1/G2 gates and AI threshold |
| [App Store Release](docs/release/app-store.md) | en/uk listing, privacy (privacy manifest, nutrition label), App Review notes, submission checklist |
| [TestFlight Public Beta](docs/release/testflight-beta.md) | public beta of 1.0 through TestFlight: Test Information, Beta App Review, the "Public beta" group and public link, submitting an App Store candidate build |
| [Dev: Website](docs/dev/website.md) | static website on GitHub Pages (`site/`, en/uk/es/zh): home, privacy, support; deployment and base URL |
| [Spike S1 · Object Capture](docs/spikes/s1-object-capture.md) | on-device lab, test protocol, results |
| [Spike S2 · Metal TSDF](docs/spikes/s2-metal-tsdf.md) | Quick LiDAR on device: frame rates, finalization, dimensional error, memory; protocol and results table |
| [Spike S-AI-1 · Depth Refinement](docs/spikes/s-ai-1-depth-refinement.md) | Prompt Depth Anything (LiDAR + RGB) for Quick LiDAR: licenses, A/B fusion on Linux ([`tools/ml`](tools/ml/README.md)), verdict, phase B on-device plan |
| [Spike S-AI-2 · "Cut Out Object"](docs/spikes/s-ai-2-object-cleanup.md) | AI cleanup of Quick LiDAR scans with Vision masks from keyframes: algorithm (`ObjectCleanup`), synthetic tests, Vision on Mac / Simulator, on-device lab, verdict, integration sketch; S-AI-2b — small and large objects and AI cleanup routing (object vs space, `AIProcessingKind`) |
| [Spike S-AI-3 · Room AI Cleanup](docs/spikes/s-ai-3-space-cleanup.md) | "space" branch: people (Vision) and moving objects (LiDAR), flat walls, floor and ceiling (1 cm tolerance, relief preserved), small holes, clutter (`SpaceCleanup`); ARKit classes (internal mesh recording) and geometry fallback; model licenses; recording cost and iPhone protocol; verdict |

## How We Develop

```sh
scripts/swift-linux.sh test                     # portable core on Linux (Docker, swift:6.4.2)
bash scripts/ci/build.sh                        # on Mac: core + app (generic iOS, unsigned)
bash scripts/ci/test.sh [--full]                # on Mac: Vision natively, scheme on dedicated simulator (without heavy tests; --full includes them)
bash scripts/remote-xcode/remote-xcode.sh run test   # from Linux: job on build Mac (docs/dev/remote-builds.md)
```

The Xcode project is generated from `project.yml` (XcodeGen), so `.xcodeproj` is not committed to the repository: run `LK_VERSION="$(cat VERSION)" xcodegen generate`, then open `Lidarka.xcodeproj` (internal tools are included only in Debug; to enable them in Release, add `LK_INTERNAL_CONDITION=LIDARKA_INTERNAL`). The version lives only in `VERSION` (semver); releases and tags are handled by `scripts/release/release.sh` ([docs/dev/releasing.md](docs/dev/releasing.md)).

- **Code and tests** live on the Linux development host. The portable core (`ScanCore`, `MeshCore`) builds and tests there via `swift test`.
- **Everything requiring Xcode** (app builds, simulator tests, TestFlight) runs on a remote Mac. Jobs are dispatched over SSH and only operate on committed code.
- **Capture and reconstruction** are verified only on physical LiDAR devices via TestFlight: the simulator has no camera or LiDAR.
- **Contributors** work in regular Xcode on a Mac (Apple Silicon, Xcode from `config/xcode-version`): [CONTRIBUTING](CONTRIBUTING.md).

Details — [Product Plan, §9.2](docs/02-product-plan.md#92-development-infrastructure-linux-host--build-mac-).

## License

**[PolyForm Perimeter 1.0.1](LICENSE)** ([NOTICE](NOTICE)). You may read, build, modify, and use the code for yourself. You may not provide a product that competes with Lidarka — including publishing it or a derivative on the App Store or another store. Only the author publishes the app. This is source-available, not open source in the OSI sense ([Product Plan §9.1](docs/02-product-plan.md#91-source-code-and-funding)). The name, icon, and logo are not licensed with the code — [TRADEMARKS](TRADEMARKS.md). Third-party code carries its own licenses — [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES.md).

## Contributing

[CONTRIBUTING](CONTRIBUTING.md) (contributions include a license grant to the author) · [Code of Conduct](CODE_OF_CONDUCT.md) · [report vulnerabilities privately](SECURITY.md) · [issues](https://github.com/dutchakdev/lidarka/issues)
