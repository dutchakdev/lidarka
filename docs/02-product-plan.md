# 02 · Product Plan and Technical Strategy

> Name — **Lidarka** (decision 2026-12-05, [04 · Naming](04-naming.md)). As of 2026-12-05. Foundation: [01 · Competitive Analysis](01-competitive-analysis.md).

## 1. Vision

**The best free 3D scanner for iPhone and iPad.** All core features are free, everything runs on-device, with no accounts and no ads. You capture and get a usable file: for 3D printing, AR, games, or CAD.

We don't compete on price, because ours is zero. Anyone who wants to support the project can do so via a voluntary one-time purchase (P1); as a thank-you, supporters receive early access to experimental features, the first of which will be on-device AI. We don't sell features — we say thank you with them. We compete on **output quality, speed, trust, and respect for user data**.

## 2. Principles

| # | Principle | What It Means in Practice |
|---|---|---|
| P1 | **Free without limits, voluntary support** | For everyone: all modes, all exports, unlimited models. No mandatory subscriptions, sign-in, registration, ads, or watermarks. The only purchases are voluntary "Support the project" contributions in **four tiers** — Patron $0.99, Supporter $4.99, Hero $9.99, Magnate $99 (one-time, lifetime, non-consumable); **every tier gives the same thanks**, only the badge names the highest tier owned. As a thank-you, supporters see the badge (**SUPPORTER ♥**, **HERO ♥** …) and the "For supporters" section (roadmap, "Suggest a feature") and receive **early access to experimental features**: first **on-device AI** (in 1.0 — "AI cleanup": "Cut out object" or "Clean up space", gated by the release switch `ReleaseScope.aiProcessing`, [ai-cleanup](dev/ai-cleanup.md)), followed later by others such as the desktop companion. **We don't sell features — we say thank you with them.** Copy shipping in a build only mentions benefits already present in that build; the roadmap can be shown, but never as what the purchase buys. The purchase is easy to find: the "…" menu in the library and the first section of Settings, plus one dismissible banner ([support-purchase](dev/support-purchase.md#for-supporters)). *Changed 2026-12-05: previously "no IAP". Changed 2026-12-06: SUPPORTER ♥ badge, "For supporters" section, and supporter early access to experimental features. Changed 2026-12-11: four tiers instead of one purchase (≈ $5).* |
| P2 | **Public source** | Source on GitHub under **PolyForm Perimeter 1.0.1**: read, build, and modify for yourself; only the author publishes the app (§9.1). Dependencies are permissive only (MIT/BSD/Apache). Single-command build from source. *Changed 2026-12-05: previously Apache-2.0.* |
| P3 | **Local-first, privacy-first** | Processing happens on-device (or on the user's own Mac). No account, no analytics, App Store label "Data Not Collected". |
| P4 | **Speed and efficiency** | Native Swift 6 + Metal + Neural Engine. Performance budgets enforced in CI (see §8). |
| P5 | **Maximum LiDAR device coverage** | From iPad Pro 2020 and iPhone 12 Pro through the latest models. Where a system API is unavailable, our own pipeline takes over. |
| P6 | **A scan is never lost** | Raw data is preserved and can be reprocessed. Full project export. Open formats. |
| P7 | **Honesty** | We display real accuracy (±mm), clearly note mode limitations, and never overpromise. |
| P8 | **Native iOS** | Liquid Glass, SF Symbols, Dynamic Type, VoiceOver, Shortcuts. Looks and behaves like an Apple app. |

## 3. Users and Scenarios

| Persona | What They Scan | What They Need Out | Priority |
|---|---|---|---|
| **Maker / 3D printing** | spare parts, brackets, figurines, replicas | watertight STL/3MF, accurate scale in mm, flat base | **P0** |
| **Seller / small business** | products for a website or marketplace | USDZ/GLB for AR and web, clean background, lightweight file | **P0** |
| **Collector / heritage / education** | statuettes, artifacts, plants, fossils | textured mesh, archival format, notes | P1 |
| **DIY / renovation** | rooms, furniture, alcoves | floor plan, dimensions, room OBJ/USDZ | P1 |
| **Creator / gamedev / VFX** | props, surfaces, scenes | GLB/FBX-compatible mesh, splat, Raw data for desktop | P1 |
| **Researcher / enthusiast** | anything | raw RGB-D + poses (COLMAP/Nerfstudio) | P2 |

**Primary JTBD (north star):** *"I put an object on the table and within 5 minutes I have a model I can 3D print or show in AR at the right scale."*

## 4. Scanning Modes

| Mode | Use Case | Technology | Processing |
|---|---|---|---|
| **Object** (primary) | objects 5 cm – 1 m | RealityKit Object Capture: guided capture, flip passes for the bottom, LiDAR scale | on-device `.reduced` → optionally Mac `.full/.raw` |
| **Quick LiDAR** | large objects, furniture, people, cars, scenes; **fallback for all LiDAR devices** | custom Metal pipeline: ARKit depth + poses → TSDF fusion → mesh → texture baked from keyframes | on-device, real-time |
| **Area** | terrain, tree trunks, walls, surface patches | Object Capture area mode (no bounding box) | same as Object |
| **From photos** (1.1) | things and places photographed with any camera or drone, old shots | photogrammetry: `PhotogrammetrySession` on photos from the built-in photo camera (slots, hints, real size with LiDAR) or picked ones; size set by two points | on-device `.reduced`, only where iOS supports it |
| **Room** | rooms, apartment, floor plan | RoomPlan (parametric) + parallel LiDAR mesh and frames in the same `ARSession` | on-device |
| **Splat** (v2) | photorealistic scenes for viewing and sharing | frames + poses → 3DGS training (Metal) | on-device or on Mac |
| **TrueDepth** (later) | faces, small objects up close | front-facing depth camera | on-device |

```mermaid
flowchart LR
    U([User]) --> M{What am I scanning?}
    M -->|Object up to 1 m| OBJ[Object]
    M -->|Large / person / scene| LID[Quick LiDAR]
    M -->|Surface / terrain| AREA[Area]
    M -->|Room / apartment| ROOM[Room]
    OBJ --> Q1{Quality}
    Q1 -->|Fast| DEV[On-device]
    Q1 -->|Maximum| MAC[Mac companion]
    LID --> DEV
    AREA --> Q1
    ROOM --> DEV
```

## 5. Device Matrix (Tiers)

All LiDAR hardware supports iOS/iPadOS 26: iPhone 12 Pro+ and iPad Pro 2020+. iOS 27 kept the same iPhone lineup as iOS 26. iPadOS 27 dropped A12/A12X iPads; sources disagree on whether A12Z (iPad Pro 2020) remains supported — verify. **Minimum deployment target is iOS 26**, covering 100% of LiDAR devices. iOS 27 features are enabled via `#available`.

| Tier | Devices | Chip / GPU | What's Available |
|---|---|---|---|
| **A — full** | iPhone 12 Pro … 18 Pro (all Pro/Pro Max); iPad Pro 2021 (M1) … M5 | A14+ / Apple7+ | all modes; on-device Object Capture; on iOS 27 — RealityKit splat rendering |
| **B — LiDAR without Object Capture** | iPad Pro 11″ 2nd gen and 12.9″ 4th gen (2020) | A12Z / Apple5 | Quick LiDAR, Room (verify in a spike); **Object — capture only** (photos + depth) → processing on Mac; splats via MetalSplatter |
| **C — no LiDAR** | other iPhones/iPads (the app will still install: the App Store has no capability key restricting installation to LiDAR devices) | — | **Limited mode:** library, Viewer, import, Export, AR Quick Look, receiving scans via AirDrop. v2: Photo/Splat mode |
| **Mac companion** | Apple Silicon Mac, macOS 26+ | M1+ | `.full/.raw/.custom` processing (up to 16K textures, quad mesh), splat training (msplat), batch processing |

**Memory budget is calculated for the lowest-spec device — 6 GB RAM** (iPhone 12–14 Pro, iPad Pro 2020). We use the `increased-memory-limit` entitlement.

## 6. Scope: MVP → v2

> **1.0 Scope (owner decision 2026-12-06):** the first App Store release = **MVP** below + **On-device AI** as an experimental early-access feature for supporters ([On-device AI](#on-device-ai)). AI in 1.0 is **"Cut out object"** (Spike **S-AI-2**, §11): on-device Vision separates the object from the table, room, and hands so only the object remains in the model. Gate: lab verification on iPhone across 3–5 real scans (≤ 10 s, clean result). Depth refinement (S-AI-1) is deferred: it yields no improvement in the fused model ([report](spikes/s-ai-1-depth-refinement.md)). The "Post-1.0" section below was previously titled "v1.0 — App Store".
>
> **Threshold for AI in 1.0 (owner decision 2026-12-07):** "AI cleanup" ships in 1.0 only if on real iPhone scans ([protocol](dev/device-test-protocol.md)) it cleanly cuts out **4 of 5 objects in ≤ 10 s** and cleans **3 of 3 rooms without losing furniture**. Otherwise, 1.0 ships without AI and the feature moves to 1.1.

### MVP — "Object Done Right" (Public TestFlight Beta)
- **Library:** scan grid, search, sorting, disk usage, Files integration.
- **Object:** complete guided flow with passes, flipping, guidance hints, and background masking.
- **Quick LiDAR:** real-time textured mesh — both as a standalone mode and as the Tier B fallback.
- **Processing:** job queue, progress, background continuation (`BGContinuedProcessingTask` + Live Activity), checkpoints, reprocessing.
- **Viewer:** orbit controls, render modes (textured / matcap / wireframe), bbox dimensions, AR Quick Look.
- **Basic editing:** crop box, plane cut, remove floor, align to ground, scale by reference, rename.
- **Export:** USDZ · OBJ (+MTL+textures) · STL · GLB · PLY. Presets "Print / AR-Web / Game / Raw data".
- **Raw bundle:** images + depth + poses (COLMAP / Nerfstudio `transforms.json`).
- **Onboarding**, device capability check, limited mode for Tier C.
- **Bundled demo model** (≤ 2 MB): so users can immediately try the Viewer and Export, including on non-LiDAR devices and during App Review.
- **Localization:** UK + EN. **Accessibility:** VoiceOver, Dynamic Type, haptics.

### 1.1 — photos, real size, plans
- **Model from photos** (photogrammetry), an object or a place, on the device; a photo camera with slots and hints.
- **Scale by two points** and a tape reading; **align** by three points on the floor.
- **Plan** of any model: top, front, side, cut, dimensions; PDF to scale, PNG, DXF.

Spec: [2026-12-24-photos-and-plans](specs/2026-12-24-photos-and-plans.md).

### 1.2 — better objects from photos

- The object is found in the photos and built alone; plain surfaces are rebuilt from the outlines.
- A choice of camera (0.5×, 1×, 2×, telephoto) in the photo camera, and hints that keep the thing in the frame.

Spec: [2026-12-25-object-from-photos](specs/2026-12-25-object-from-photos.md).

### Post-1.0
- **Room:** RoomPlan + textured mesh, floor plan (PNG/PDF/DXF), dimensions.
- **Area:** area mode.
- **Print Prep:** watertight (manifold), flat base, wall thickness, scale in mm, **3MF**, "Open in Bambu Studio / PrusaSlicer" via the share sheet.
- **Measurements:** point-to-point, bbox, area; **accuracy report** (±mm based on LiDAR confidence and a reference check).
- **Mac companion** (macOS, same repository): pairing via Bonjour and Network.framework, capture transfer, `.full/.raw` processing, returning the model to the phone.
- **Shortcuts / App Intents**, Control Center "New scan" control, Spotlight.

### v1.x
- FBX export (investigate a permissive writer; Autodesk FBX SDK has a proprietary license) and LAS/E57 for point clouds.
- Library backup and sync via iCloud Drive (app container, no custom server).
- Specular reflection detection and guidance hints ("matte the surface / adjust lighting").
- Quick Look Thumbnail / Preview extension: preview `.scan`, PLY, GLB, SPZ right in Files.
- Action button / Camera Control as "New scan" or shutter (investigate API).
- Batch processing on Mac, queue from multiple devices.

### v2
- **Splat mode:** 3DGS training on-device (Metal; PocketGS research shows ~4 min on iPhone 15) and on Mac. Export to SPZ / PLY / glTF `KHR_gaussian_splatting`.
- **Hybrid:** splat + mesh from a single pass.
- **Photo mode for Tier C** (iPhones without LiDAR): photos to 3D shipped in 1.1 only where `PhotogrammetrySession` runs; elsewhere it needs a pipeline of our own.
- **TrueDepth mode.**
- visionOS viewer (same RealityKit code).

### On-device AI
*Added 2026-12-05; positioning and 1.0 scope — owner decision 2026-12-06.*

**Core principle: Lidarka's AI is local.** It runs directly on the iPhone or iPad on the Neural Engine, offline: scans are never uploaded anywhere, with no account and no cloud (P3). User-facing name: "On-device AI" / «AI на пристрої». AI works strictly with what was scanned: it cleans, refines, and completes the scan rather than inventing a model from scratch.

**Who gets it.** Every AI tool launches first as an experimental **early-access feature for supporters**: it is a thank-you for supporting the project, not a paid feature (P1). Whether and when a tool opens to everyone is decided separately by the owner. Copy shipping with a build only mentions AI when AI is present in that build ([rules and ready-to-use copy](dev/support-purchase.md#when-ai-cleanup-ships)).

| Stage | Tool | What It Does |
|---|---|---|
| 1.0 | **Cut out object** | On-device Vision segments the object across keyframes, model triangles "vote," and only the object remains without the table, room, or hands; the output is a new model version, leaving the original untouched. First experimental feature for supporters ([S-AI-2](spikes/s-ai-2-object-cleanup.md)) |
| v1.x | **Cleanup** | remove floating fragments and surface noise |
| deferred | **Depth refinement** | Neural Engine model refines LiDAR depth; produced no gain in the fused model ([S-AI-1](spikes/s-ai-1-depth-refinement.md)) |
| v1.x | **Auto-prep** | "up" orientation, centering, scale from a known object; scan title and tags for search |
| v2 | **Completion** | close holes and fill in parts missing from frames (bottom, occluded areas), accounting for symmetry |
| v2 | **Textures** | remove specular highlights and baked shadows (delighting), inpaint texture where frames were missing, upscale resolution |

How it works:
- **Local only:** Core ML on the Neural Engine, Apple Foundation Models for titles and tags. Heavier models run on the user's own Mac (companion), also without any cloud. Scans and models never leave the device.
- **Honest (P6, P7):** AI output is a separate model version, just like S17 edits. The original stays intact. Generated areas are marked, and "Scan details" shows what was completed by AI.
- **Models** — only with licenses that permit App Store distribution. Weights that don't fit inside the ≤ 50 MB app budget (§8) are downloaded separately, once; afterward everything works offline. That download is the app's first network request outside StoreKit and must be reflected in the privacy policy and App Review notes ([checklist](dev/support-purchase.md#when-ai-cleanup-ships)).
- **Spikes:** **S-AI-2** — "Cut out object" for 1.0, [report](spikes/s-ai-2-object-cleanup.md); **S-AI-1** — depth refinement, deferred, [report](spikes/s-ai-1-depth-refinement.md); **S-AI** — completion for v1.x: candidate models on iPhone 12 Pro and 18 Pro Max (time, memory, quality) and weight delivery method (§11). Voluntary support (P1) goes toward this first.
- **S-AI-1 status (2026-12-06):** first candidate — LiDAR + RGB depth refinement (Prompt Depth Anything) for Quick LiDAR. Phase A on Linux: license allows App Store distribution, but the fused model does not improve; Phase B on-device only measures cost. Deferred.
- **S-AI-3 status (2026-12-06):** the "space" branch of "AI cleanup" for room scans: people (Vision), wall/floor/ceiling classes (ARKit `.meshWithClassification`, recording currently behind an internal toggle), and geometry. No weights needed. On synthetic data, the person is removed by 98–99%, furniture and structure remain untouched, walls are flattened (RMS 4.9 → 0.7 mm), and holes are closed; without ARKit classes — the same. Not yet measured on iPhone: lab is in the internal build (library → wrench → AI space lab). Candidate for 1.0 alongside S-AI-2 ([report](spikes/s-ai-3-space-cleanup.md)).
- **S-AI-2 status (2026-12-06):** "Cut out object" via Vision masks. No weights needed (Vision is built into iOS), app size doesn't grow. On synthetic data with Vision masks, 95% of the object remains and 0% of the background; mesh cleanup takes fractions of a second, Vision ~4–8 s per scan. Not yet measured on iPhone: lab is in the internal build (library → wrench → AI cleanup lab). Candidate for 1.0 (§6).
- **Single "AI cleanup" action (S-AI-2b, 2026-12-06):** the user does not pick a tool. The action decides automatically from keyframes whether it's an **object** scan ("Cut out object") or a **space** scan (room cleanup, S-AI-3). It classifies as an object when a single object appears in at least half of the frames, was kept centered, was orbited (≥ 30°), and the camera stayed outside it. On synthetic data, "Cut out object" works from 5 cm items (at 25 cm distance) up to a sofa against a wall (at 1.7 m), and the router cleanly separates object and room scans ([report](spikes/s-ai-2-object-cleanup.md#s-ai-2b--small-and-large-objects-ai-cleanup-routing)). Next step: owner's real iPhone scans.

### Deliberately Out of Scope
Cloud and a custom backend as the product core · user accounts · social network / feed · text-to-3D or from-scratch 3D generation (AI only cleans and completes what was scanned) · AEC-grade formats like IFC/RVT (at least until v2).

## 7. Architecture

### 7.1 Modules (Swift Package, Local Packages in a Single Repository)

`ScanCore` and `MeshCore` are portable: Foundation and C/C++ only, built and tested on Linux (§9.2). The remaining modules are layers on top of Apple frameworks.

```mermaid
flowchart TB
    subgraph Apps
        IOS["iOS/iPadOS app<br/>SwiftUI"]
        MAC["macOS Companion<br/>SwiftUI"]
        EXT["Widgets · Live Activity · App Intents"]
    end
    subgraph Features
        CO["CaptureObject<br/>ObjectCaptureSession"]
        CL["CaptureLiDAR<br/>ARKit + Metal TSDF"]
        CR["CaptureRoom<br/>RoomPlan"]
        VW["Viewer<br/>RealityKit / MetalSplatter"]
        ED["Editor · PrintPrep · Measure"]
    end
    subgraph Core
        RC["Reconstruction<br/>job queue · checkpoints · BG tasks"]
        MK["MeshCore — portable, Linux<br/>C++ interop: meshoptimizer · manifold · xatlas<br/>writers: PLY · STL · OBJ · 3MF · GLB · COLMAP"]
        EX["ExportKit — Apple<br/>USDZ via USDKit / ModelIO · share · Files"]
        SK["ScanCore — portable, Linux<br/>domain · ScanBundle · scan.json schema"]
        CK["CompanionKit<br/>Bonjour · TLS P2P"]
        DS["DesignSystem<br/>tokens · components"]
    end
    IOS --> CO & CL & CR & VW & ED
    MAC --> RC & VW & CK
    EXT --> SK
    CO & CL & CR --> RC --> SK
    ED --> MK --> SK
    VW --> SK
    IOS --> EX & CK & DS
    EX --> MK
```

### 7.2 Data Pipeline

```mermaid
flowchart LR
    subgraph Capture
        C1["Object / Area<br/>HEIC + LiDAR depth + poses"]
        C2["Quick LiDAR<br/>depth 256x192 + keyframes"]
        C3["Room<br/>RoomPlan + mesh + keyframes"]
    end
    subgraph Bundle["ScanBundle — folder in Files"]
        RAW["raw/ — frames, depth, poses, intrinsics"]
        MOD["models/ — model.usdz, LODs"]
        META["scan.json — metadata, accuracy, pipeline version"]
    end
    subgraph Process
        P1["On-device<br/>PhotogrammetrySession .reduced"]
        P2["On-device<br/>Metal TSDF → Marching Cubes → texture bake"]
        P3["Mac Companion<br/>.full / .raw / .custom · splat training"]
    end
    C1 --> RAW --> P1 --> MOD
    C2 --> P2 --> MOD
    C2 --> RAW
    C3 --> MOD
    RAW -.->|reprocess| P3 -.-> MOD
    MOD --> EXP["Export: USDZ · OBJ · STL · 3MF · GLB · PLY · COLMAP"]
```

**ScanBundle** is a self-contained `<uuid>.scan/` folder in `Documents/`, visible in Files. It contains:
- `scan.json` — versioned schema so any scan can be reprocessed by a newer pipeline;
- `raw/` — HEIC images with embedded depth, `poses.json`, intrinsics, and distortion (iOS 26);
- `models/` — canonical USDZ and LODs;
- `thumb.heic`.

Raw data takes up significant space. Therefore Settings includes a "Keep Raw data" toggle (default: on, showing storage usage), and older scans have a "Free up space" action.

### 7.3 Key Technical Decisions

| Decision | Choice | Why |
|---|---|---|
| Language / UI | Swift 6 (strict concurrency), SwiftUI, Observation | development speed, safe concurrency, native look |
| Rendering | RealityKit (mesh and splats on iOS 27) + MetalSplatter (splats on iOS 26 / Tier B) | system renderer with PBR and AR Quick Look |
| LiDAR fusion | custom Metal compute shaders (TSDF voxel hashing, marching cubes) | works on all LiDAR devices (A12Z+), real-time |
| Background segmentation | Vision foreground instance mask (Neural Engine) + Object Capture masks | accurate object isolation without manual cropping |
| Mesh operations | C++ via Swift–C++ interop: **meshoptimizer** (MIT), **manifold** (Apache-2.0), **xatlas** (MIT) | fast, permissive licenses |
| Export | USDZ (USDKit on iOS 27, otherwise RealityKit/ModelIO) in `ExportKit`. PLY / STL / OBJ / 3MF / GLB (cgltf, MIT) — custom writers in portable `MeshCore` | no GPL, full control, writer tests run on Linux |
| Background processing | `BGContinuedProcessingTask` (iOS 26) + checkpoints | user can leave the app without losing progress |
| Mac companion | Network.framework (Bonjour + TLS with PIN pairing), `PhotogrammetrySession` on macOS | free maximum quality, private, no cloud |
| Storage | files + `scan.json`, library index in SwiftData (cache, rebuilt from files) | files are the source of truth; the index can be lost without losing data |
| Portable core | `ScanCore`, `MeshCore` — Foundation + C/C++ only, builds on Linux | TDD on Linux without a Mac (§9.2) |
| Xcode project | XcodeGen (`project.yml`) | text config, easy to review and merge, no `pbxproj` conflicts |
| Testing | Swift Testing; golden-file export tests; raw bundles as regression fixtures; perf tests in CI | quality and speed as a contract |

**Not using:** CGAL (GPL), OpenSplat (AGPL), INRIA 3DGS (non-commercial license), Apple SHARP weights (research-only). Still to verify: libigl modules, xatlas.

### 7.4 "Maximum from the Hardware"

Role of each compute block:
- **GPU (Metal):** TSDF fusion, marching cubes, texture bake, coverage map, real-time specular reflection and blur detection, rendering.
- **Neural Engine (Vision / Core ML):** object mask, frame quality classification.
- **CPU (P-cores):** C++ mesh operations, export encoding.

Resource management:
- **Thermals:** observe `ProcessInfo.thermalState`. At `.serious`, lower fusion rate and preview quality; at `.critical`, pause capture with an explanation.
- **Memory:** stream frames to disk. Never keep full frame sets in RAM. Read `os_proc_available_memory()`.
- **Display:** ProMotion 120 Hz in the Viewer, 60 Hz during capture to free up GPU headroom for fusion.

## 8. Performance and Quality Budgets (Targets Verified in CI and Device Lab)

| Metric | Target |
|---|---|
| Cold launch → camera ready | ≤ 1.0 s (iPhone 12 Pro) |
| Capture UI | steady 60 fps; guidance hint latency ≤ 100 ms |
| Quick LiDAR: mesh update | ≥ 10 Hz; textured finalization ≤ 5 s for a 1 m object |
| Object `.reduced` (~100 frames) | ≤ 5 min on A17 Pro (refine in Spike S1) |
| Opening a model in the Viewer | ≤ 500 ms |
| STL / GLB export (50k triangles) | ≤ 2 s |
| App size | ≤ 50 MB |
| Crash-free sessions | ≥ 99.5% (TestFlight + opt-in MetricKit) |
| Scale accuracy (Object, 10–50 cm) | error ≤ 1% / ±2 mm on the benchmark set |

There is no analytics, so feedback comes from: TestFlight feedback, MetricKit (only with user consent, no content), support emails, and App Store reviews.

## 9. Code, Distribution, and Development Infrastructure

### 9.1 Source Code and Funding
- **License — [PolyForm Perimeter 1.0.1](../LICENSE)** *(decision 2026-12-05; replaces Apache-2.0)*. Anyone may read, build, modify, and use the code, with one restriction: offering others a product that competes with Lidarka, "even for free." Therefore only the author may publish the app or a derivative on the App Store or another store. This is **source-available**, not open source in the OSI sense, so in the store listing and the app we write "source on GitHub" rather than "open source".
- **Brand** (name, icon, logo) is not licensed alongside the code ([TRADEMARKS](../TRADEMARKS.md)).
- **Contributions** are accepted with a license grant to the author ([CONTRIBUTING](../CONTRIBUTING.md)) so they can be included in the official app.
- **Public GitHub repository:** `README`, [`CONTRIBUTING`](../CONTRIBUTING.md), [`CODE_OF_CONDUCT`](../CODE_OF_CONDUCT.md), [`SECURITY`](../SECURITY.md), issue/PR templates, `docs/`, and a GitHub Pages website ([website](dev/website.md)). Before publication, history needs to be rewritten to strip attribution trailers and decide what to do with the author's email.
- **Funding — voluntary, single path:** in-app purchases "Support the project" in four tiers (non-consumable, one-time: $0.99, $4.99, $9.99, $99; the same thanks for each). Everything is free without limits; as a thank-you, supporters see the badge of their highest tier, roadmap, and "Suggest a feature," and get early access to experimental features (P1). Patreon and supporter codes were removed *2026-12-06*: no alternative payment paths means no anti-steering (3.1.3) or "license key" (3.1.1) issues. Details — [support-purchase](dev/support-purchase.md). Requires Paid Applications Agreement, banking, and tax forms in App Store Connect.
- **Publishing** — through the existing Apple Developer account ✅.

### 9.2 Development Infrastructure: Linux Host + build Mac ✅

- **Development happens on a Linux host.** It holds the repository and worktrees, runs portable core tests, and hosts documentation work.
- **Everything requiring Xcode runs on a build Mac** (one or more, with fallback). A dispatcher sends jobs over SSH. Which Macs are used is configured per clone via git config, not in the repository ([remote-builds](dev/remote-builds.md)).
- **The App Store Connect key lives only on the Mac.** It is neither on the Linux host nor in the repository.

```mermaid
flowchart LR
  subgraph linux["Linux dev host"]
    A[development · worktrees] --> T["swift test — portable core<br/>ScanCore · MeshCore · writers"]
    A --> D[remote-xcode dispatcher]
  end
  D -- "ssh: probe · git push commit · run" --> MM["build Mac<br/>Xcode from config/xcode-version"]
  D -. fallback .-> MB[other build Mac]
  MM --> SIM["build + test<br/>iOS simulators"]
  MM --> TF[(TestFlight)]
  TF --> DEV["physical LiDAR devices<br/>baseline + flagship"]
  GH["GitHub Actions — for contributors<br/>macOS: build/test · Linux: core"] -.-> PR[(Pull requests)]
```

**Components:**

| Element | Lidarka |
|---|---|
| Dispatcher | `scripts/remote-xcode/remote-xcode.sh`: `probe` / `choose` / `run` / `stop`, rejects dirty trees, delivers commits via `git push` over SSH, logs to `build/remote/` |
| On Mac | forced-command entry + LaunchAgent runner in a console session, root `~/lk-build`, dedicated build key and LaunchAgent `com.dutchakdev.lidarka.build`; Perl-free locks (`flock(1)` on Linux, `flock(2)` via Bun FFI on Mac). Details — [remote-builds](dev/remote-builds.md) |
| Xcode project | **XcodeGen** (`project.yml` in repo, MIT) generates `.xcodeproj` on the Mac. Text YAML is edited on Linux with zero `pbxproj` merge conflicts |
| Jobs | `build` (iOS + macOS companion), `test` (unit + UI snapshot on simulators), `testflight` (archive → export → upload, build number reserved under lock), later `device-perf` (via `devicectl` once a device is paired with the Mac) |
| Signing | cloud-managed via ASC API key |
| Toolchain | Xcode pinned in `config/xcode-version`; on Mac — XcodeGen, Node, and Bun (Homebrew); on Linux — Swift 6.4.2 in Docker, matching the version in Xcode |

**Portable core on Linux** is the central architectural adaptation for this setup. Packages depending only on Foundation and C/C++ libraries build and test on Linux without a Mac via `scripts/swift-linux.sh test` (Docker `swift:6.4.2`; the official Linux toolchain via mise does not launch on Arch due to missing system libraries):
- `ScanCore`: ScanBundle format, `scan.json` schema, migrations;
- `MeshCore`: Swift–C++ interop with meshoptimizer, manifold, xatlas, plus PLY / STL / OBJ / 3MF / GLB writers (via cgltf).

Apple-framework layers (RealityKit, ARKit, Metal, USD) live in separate packages and are tested only on Mac. TDD for most geometry and export code runs without a Mac — fast and in parallel.

**Limitations and notes:**
- **build Mac memory.** 8 GB is enough for builds and simulators, but may fall short for Mac companion tests (`.full/.raw` reconstruction): verify in Spike S6 and run on a higher-RAM Mac if needed.
- **Shared Mac.** A build Mac can be shared with other projects: Lidarka touches nothing outside `~/lk-build`, and host selection accounts for load and memory pressure.
- **Simulators have no camera or LiDAR.** Capture and reconstruction are tested **only on physical devices** via TestFlight (internal group). Raw ScanBundles from real devices become fixtures for regression processing tests on Mac.
- **Host configuration** (Mac SSH aliases, which ones are laptops) lives in clone git config (`lidarka.remote.hosts`, `lidarka.remote.laptops`) or env; key path is in env. The repository is public, so it contains no infrastructure details.
- **Contributor workflow:** standard local Xcode + GitHub Actions (macOS runner for build/test, Linux runner for core; free for public repositories).

## 10. Risks

| Risk | Prob. | Impact | Mitigation |
|---|---|---|---|
| Object Capture crashes on iPhone 17 Pro (iOS 26.4–26.5, `sensorFailed`/4004) | med. | high | Spike S1 on iOS 27. Fallback to Quick LiDAR + "process on Mac". File Apple Feedback. |
| On iOS only `.reduced` (<50k triangles, 2K textures) | fact | med. | Mac companion for `.full/.raw`. Honest UI notice. For printing small parts, 50k is usually enough — verify in spike. |
| RoomPlan regressions (−4–6″ on iOS 26.4) | med. | med. | Calibration via reference measurement. Display accuracy margin. Re-verify on every minor iOS release. |
| Thermals and memory on 6 GB devices | high | med. | Stream to disk, adaptive quality, budgets enforced in CI. |
| Raw data size (hundreds of MB per scan) | high | med. | Transparent size display, "Free up space", HEIC. |
| Background processing interrupted (killed from switcher) | med. | med. | Checkpoints, automatic resume on next launch. |
| Tier B (A12Z): TSDF performance | med. | low | Spike S2. Adaptive voxel size. |
| App Review: app on non-LiDAR devices | low | high | Full-featured limited mode (Viewer/import/Export), honest "device capabilities" panel. |
| Public-source contributor capacity (bus factor) | med. | high | Modularity, documentation, "good first issue", CI as a contract. |

## 11. Roadmap

Estimate for a team of 1–2 iOS developers and a designer. Refine after spikes.

```mermaid
flowchart LR
    M0["M0 · Foundation & spikes<br/>~3 wks"] --> D0["Design: concept,<br/>system, key flows<br/>in parallel with M0"]
    M0 --> M1["M1 · 1.0 = MVP<br/>~10 wks<br/>TestFlight beta → App Store<br/>+ AI “Cut out object” (S-AI-2)"]
    D0 --> M1
    M1 --> M2["M2 · Post-1.0<br/>~8 wks<br/>Room · Print Prep · Mac"]
    M2 --> M3["v1.x<br/>iCloud · FBX/E57 · reflections"]
    M3 --> M4["v2<br/>Splats · Photo mode · TrueDepth"]
```

### M0 — Spikes (Technical Answers Before MVP Start)

| # | Spike | Success Criteria |
|---|---|---|
| S0 | Infrastructure: git repo, XcodeGen scaffold, `remote-xcode` dispatcher + build Mac setup, Swift on Linux, first TestFlight build | `run testflight` from the Linux host reaches TestFlight; core tests pass on Linux. **Status:** ✅ completed 2026-12-05 — scaffold, core, dispatcher on build Mac; first build `202612051332` from the Linux host succeeded in TestFlight (VALID) |
| S1 | Object Capture on iPhone 17/18 Pro with iOS 27 + `.reduced` timing on A14 / A17 / A19 | runs reliably; processing time known |
| S2 | Metal TSDF fusion on A12Z and A14 | ≥ 10 Hz, mesh of a 1 m object with error ≤ 1 cm |
| S3 | Export chain USDZ → OBJ / STL / GLB / PLY / 3MF; manifold on Object Capture meshes | valid files open in Blender, PrusaSlicer, Bambu Studio |
| S4 | Memory: 200 capture frames on a 6 GB device | no jetsam, peak < 60% of available |
| S5 | Splats: RealityKit `GaussianSplatComponent` (iOS 27) vs MetalSplatter | fps and splat count limit on A14 / A17 |
| S6 | Mac companion: 500 MB P2P transfer, `.full` on M1 | transfer ≤ 60 s over Wi-Fi, reliable resume |
| S-AI-1 | On-device AI for 1.0: LiDAR depth refinement via Core ML model on Neural Engine, offline (candidate models, licenses, weight sizes) on A14 and A19 | model is more accurate and cleaner on reference objects; scan processing ≤ 10 s; license permits App Store; weights within budget or downloaded once. **Status:** Phase A (Linux) 2026-12-06 — license OK, no improvement in the fused model; deferred, AI for 1.0 is S-AI-2 ([report](spikes/s-ai-1-depth-refinement.md)) |
| S-AI-2 | On-device AI for 1.0: "Cut out object" — Vision masks from keyframes vote on model triangles | across 3–5 real scans, the object remains without table, room, or hands; processing ≤ 10 s; zero weights bundled in the app. **Status:** 2026-12-06 synthetic + Vision on Mac — 95% object kept, 0% background; next — iPhone lab ([report](spikes/s-ai-2-object-cleanup.md)) |
| S-AI-3 | On-device AI: "space" branch of "AI cleanup" — people, moving objects, flat walls/floor/ceiling, small holes and debris in room scans | across 3–5 real rooms, people and debris are gone, walls are flat, and furniture, baseboards, windows, and doors stay intact; recording ARKit mesh costs ≤ 10% frame rate; zero weights. **Status:** 2026-12-06 synthetic — person 98–99%, furniture 0%, wall RMS 4.9 → 0.7 mm, holes 3 / 3; next — iPhone lab ([report](spikes/s-ai-3-space-cleanup.md)) |
| S-AI | On-device AI for v1.x: object segmentation and mesh completion (candidate models, licenses, weight delivery) on A14 and A19 | cleanup ≤ 10 s without losing detail; license permits App Store; weights kept outside the app bundle budget |

### Ideas for later

| Idea | Notes to settle first |
|---|---|
| **Hall of Fame** (owner, 2026-12-11): supporters listed in credits in Settings, each with their tier mark (PATRON ♥ … MAGNATE ♥); a place in it is for life, like the purchase | Local-first, no backend: the list has to come from the owner, not from the app. Opt-in only (a supporter sends the name to show, from the app's mail composer, as "Suggest a feature" does); the owner checks the purchase and adds the name to a list that ships with an update or is read from the website (a static file: no data collected, P3). Moderation of names; removal on request. |
| **Quick plan** (owner, 2026-12-14): rough out a room layout in minutes and take it away as 3D or CAD; proposed as the core of the **Room** mode | [Quick plan](#quick-plan) below. |
| **Scale by two points** (2026-12-14): tap two points on the model and type the real distance | ✅ Built for 1.1 ([spec](specs/2026-12-24-photos-and-plans.md)). |
| **Tape checks** (2026-12-14): "Check accuracy → Calibrate scale" (S18) with readings held out | Some tape readings set the scale, the others only check it; the scale changes only if the checks get better. A single bad spot (drift) is shown as such and not "fixed" by scaling the whole scan. Goes with scale by two points. |
| **Honest accuracy report** (2026-12-14): two numbers instead of one | Today's `accuracyMillimetres` is how closely the model follows the LiDAR data, so camera drift does not show in it. The report (§6) has to keep it apart from the error against real measurements, which only tape checks give. |
| **Wall-to-wall distance** (2026-12-14) for Measure and Room | Split the two facing walls into patches of about 200 mm, take the median of the distances between facing patches, and show the spread: steadier than two points placed by finger. |
| **Room capture tips** (2026-12-14) | Finish the loop at the door you started from; capture partitions from both sides; tape a long distance in each of the two directions. |

#### Quick plan

One editable plan; 3D and CAD are built from it. Nothing is decided yet beyond the idea: a spec comes first.

```mermaid
flowchart LR
    W["Walk the room<br/>RoomPlan, LiDAR"] --> P["Editable plan<br/>walls · doors · windows · height"]
    H["Draw by hand<br/>no LiDAR"] --> P
    S["Existing scan<br/>later"] -.-> P
    P --> D["DXF<br/>CAD"]
    P --> M["USDZ · OBJ · GLB · STL<br/>3D"]
```

1. **Rough out.** Walk the room and RoomPlan finds walls, doors, and windows, or draw by hand. Drawing needs no LiDAR, so Tier C devices get something to make, not only view, import, and export.
2. **Correct.** Drag a wall, type a tape reading, move a door or a window.
3. **Take away.** DXF goes through the writer made for plans in 1.1 (`DXFWriter`), the 3D formats through the existing ones.

- **Proposed first version:** one room, walls at any angle, doors, windows, ceiling height; no furniture. Start with the walk, then drawing by hand in the same editor.
- **Later:** several rooms; a draft from an existing scan (`SpacePlanes` already finds its walls). IFC/RVT stay out until v2.
- **Every dimension is marked** measured, inferred, or assumed, in the plan and in the DXF: a scan does not see an outer wall's thickness.
- **Check first:** RoomPlan under-measures by 4–6″ on iOS 26.4 (§10). Measure 2–3 rooms with a tape on the owner's iPhone; if the error is still there, typing tape readings becomes a required step.
- **Open question:** which way in matters most to the owner, the walk or drawing by hand.

The tape checks, wall distances, dimension marks, and capture tips come from a review of [lidar-to-cad](https://github.com/Bochyn/lidar-to-cad) (MIT): its method is useful, its code is not (one rectangular room, boxes only).

### Process

Major features follow the chain: **spec → plan → implementation → review → release**.
- Code review: code quality and architectural decisions.
- Security review before release, especially for Mac network pairing and file parsers.

## 12. Decisions

| # | Question | Status |
|---|---|---|
| D1 | Final name and brand | ✅ **Lidarka** (App Store Connect record created); brand — monochrome with a LiDAR dot motif ([design v1](05-design-review.md)); remaining: trademark search, domain |
| D2 | License | ✅ *2026-12-05:* **PolyForm Perimeter 1.0.1** (public source, only the author publishes) + brand trademark policy |
| D3 | Developer account | ✅ available, publishing under the existing account |
| D4 | Mac companion | **Post-1.0**, as it is the main cloud-free quality differentiator; may first ship as an experimental early-access feature for supporters (P1). *Changed 2026-12-06: previously "v1.0".* |
| D5 | Launch languages | **UK + EN**, then community contributions via String Catalogs (recommended) |
| D6 | MVP scope | Object + Quick LiDAR + Export; Room — post-1.0. 1.0 scope = MVP + on-device AI "Cut out object" (S-AI-2) after iPhone verification (§6) |
| D7 | Build and release | ✅ Linux host + dispatcher → **build Mac** (with fallback) → TestFlight |
| D8 | Test LiDAR devices | ✅ flagship: **iPhone 18 Pro Max**. ⚠ No baseline device (iPhone 12 Pro / iPad Pro 2020) yet: Tier B and the 6 GB memory budget are unverified — acquire a used unit before public beta |
| D9 | Before making the repo public | ✅ hosts live in clone git config, not in code; internal infrastructure details live in a git-ignored private note; repo contains a general overview, [CONTRIBUTING](../CONTRIBUTING.md), [SECURITY](../SECURITY.md), [TRADEMARKS](../TRADEMARKS.md), issue/PR templates, and [website](dev/website.md). History will not be rewritten |
| D10 | What support gives | ✅ *2026-12-06:* Lidarka is free without limits; support is an in-app purchase only (Patreon and codes removed). Supporters see the badge of their highest tier (**SUPPORTER ♥** …; four tiers with the same thanks since *2026-12-11*) and the "For supporters" section (supporter-only roadmap, "Suggest a feature" via email to lidarka@aws.ci) and get early access to experimental features: first on-device AI (1.0: "Cut out object", S-AI-2). We don't sell features — we say thank you with them (P1, [For supporters](dev/support-purchase.md#for-supporters)) |
