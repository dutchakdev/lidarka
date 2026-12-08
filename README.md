# Lidarka

A **free**, source-available 3D scanner for iPhone and iPad with LiDAR. An object on a table → a true-to-scale model for 3D printing or AR in 5 minutes. Also supports large objects, surface areas, and rooms.

- **Free without limits:** every mode, every export, unlimited models; no required subscriptions, sign-in, ads, or watermarks. You can support the project with an optional one-time in-app purchase. As a thank-you, supporters see a `SUPPORTER ♥` badge, the roadmap, "Suggest a feature", and early access to experimental features: in 1.0 this is on-device **AI cleanup** — cut out an object or clean up a room, completely offline ([ai-cleanup](docs/dev/ai-cleanup.md)). We don't sell features; we thank supporters with them ([support-purchase](docs/dev/support-purchase.md#for-supporters)).
- **Local-first:** all processing runs on-device, with no account and no analytics. Maximum quality runs on the user's own Mac via a free companion app.
- **Native and fast:** Swift 6 · SwiftUI · RealityKit · ARKit · Metal · Neural Engine.
- **All LiDAR devices:** iPhone 12 Pro and newer, iPad Pro 2020 and newer (iOS/iPadOS 26+).
- **Open formats:** USDZ · OBJ · STL · 3MF · GLB · PLY + raw data (COLMAP / Nerfstudio).

> **Status:** MVP in progress (TestFlight, semver — [CHANGELOG](CHANGELOG.md)). Done: design system, library, Object/Area capture, on-device processing, viewer, editing, export, AR, import, Quick LiDAR (awaiting on-device verification — [spike S2](docs/spikes/s2-metal-tsdf.md)). Next — App Store release preparation ([05 · Design v1](docs/05-design-review.md)).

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
