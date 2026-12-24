# 01 · Competitive Analysis — iOS 3D Scanners

> Snapshot as of **2026-12-05**. Prices and ratings are from the US App Store and official pages; items that could not be verified from a primary source are marked *(unverified)*. Reddit is inaccessible to crawlers — pain points were collected from App Store reviews, HN, Apple/Unreal forums, and Prusa/iFixit/Hackaday.

## TL;DR

1. **Market leaders moved to B2B.** Polycam → AEC/insurance (floor plans, ESX, Enterprise), Scaniverse → Niantic Spatial (VPS, robotics, credits), Matterport (CoStar) dropped cheap plans. **Consumers and prosumers scanning objects are left without a focused product.**
2. **The market's primary monetization = its #1 complaint:** export paywalls (Polycam Free is GLTF-only; Qlone charges for all exports), weekly subscriptions (3d Scanner App), and failed cloud jobs burning through quota.
3. **Losing scans is a systemic pain point** (RealityScan, Scaniverse, KIRI, magicplan, Polycam) + platforms shutting down (Luma, Trnio, WIDAR, Capture).
4. **Small objects are poorly served:** LiDAR is too coarse, photo pipelines lose geometry/bottoms, scale is "random," and there is no 3D print prep.
5. **On-device is already proven** (Object Capture, Scaniverse Classic, Scantic, Voxelio) — the cloud is no longer mandatory.
6. **Nobody publishes accuracy numbers**; an independent ISPRS 2026 benchmark showed centimeter-level, uneven errors.
7. **Apple platform risk:** Object Capture crashes on iPhone 17 Pro (iOS 26.4–26.5), RoomPlan since iOS 26.4 under-measures by 4–6″; the new iPhone Duo lacks LiDAR.
8. **The open-source niche is virtually empty:** the only published, polished OSS scanner is RTAB-Map (SLAM, rooms, not objects); the rest (Forma, ObjectScanner, ScanForge) are early prototypes not on the App Store.

**Takeaway for us:** **the best completely free, source-available** scanner. Positioning: *local-first "shoot → get a usable file"*: all features and exports free, no account, no ads, honest scale/accuracy, print readiness, and our own fallback pipeline on top of Apple APIs (maximum LiDAR device coverage). We don't compete on price (ours is 0), but on **quality, speed, and trust** — with public source code as a guarantee that scans will never be held hostage.

## Market Map

```mermaid
quadrantChart
    title Positioning (qualitative assessment)
    x-axis "Cloud and account" --> "Local-first without account"
    y-axis "Consumer" --> "Pro and AEC"
    quadrant-1 "Pro on-device"
    quadrant-2 "Pro cloud platforms"
    quadrant-3 "Cloud consumer"
    quadrant-4 "Our zone"
    Polycam: [0.25, 0.70]
    Scaniverse new: [0.20, 0.55]
    Scaniverse Classic: [0.80, 0.25]
    KIRI Engine: [0.25, 0.40]
    RealityScan: [0.20, 0.30]
    3d Scanner App: [0.75, 0.45]
    Abound Metascan: [0.35, 0.35]
    Qlone: [0.65, 0.15]
    Heges Record3D: [0.90, 0.40]
    Dot3D: [0.80, 0.85]
    SiteScape: [0.55, 0.80]
    Matterport: [0.15, 0.85]
    Voxelio Scantic: [0.90, 0.30]
    RTAB-Map OSS: [0.92, 0.65]
    Our target: [0.88, 0.20]
```

## Segment 1 — Consumer / Prosumer Object Scanners

| App | Modes | Processing / Account | Export (free → paid) | Price (US) | Rating |
|---|---|---|---|---|---|
| **Polycam** | photo, LiDAR, Space Mode (iPhone 13+ without LiDAR), splats, 360, drone, floor plans | photo/splats in cloud; account | Free: GLTF only · Basic: OBJ/FBX/STL/USDZ/PLY/LAS/DXF | Basic $30/mo, $150/yr; Business $400/yr | 4.6 (44K) |
| **Scaniverse** (Niantic Spatial) | on-device splats (Classic), mesh, cloud splats, 360, VPS | Classic — on-device unlimited; new — cloud on credits, **new account** | SPZ, PLY, GLB, FBX, USDZ | Free 20K credits, Plus $20/mo, Pro $50/mo (commercial Pro only) | 4.8 (12K) |
| **KIRI Engine** | photo, featureless (Pro), 3DGS (500 photos / 5 min), LiDAR | photo/3DGS in cloud; sign-up | OBJ/STL/FBX/GLB/USDZ/PLY — free (per website) | Pro $49.99–79.99/yr | 4.4 (1.3K) |
| **RealityScan Mobile** (Epic) | photo: AR/Object/manual, auto-capture; no LiDAR | cloud; trains on scans (opt-out) | OBJ, Sketchfab | free | 3.8 (358) |
| **3d Scanner App** | LiDAR, RoomPlan, TrueDepth, Object Capture, point cloud | on-device | broadest: USDZ/OBJ/GLB/STL/PLY/LAS/DXF/KMZ | **weekly** subscription $2.99–4.99, annual $29.99–69.99 (since 05.2026) | 4.4 (16K) |
| **Abound** (ex-Metascan) | LiDAR, photo, AI (photo/text→3D) | photo on server | USDZ/OBJ/GLTF/FBX/STL | Pro $19.99 / $119.99 | 4.5 (861) |
| **Qlone** | printed mat + AR dome | on-device (mat) / cloud | **all export paid** | one-time $15.99–59.99 | 3.9 (1.6K) |
| **Heges** | TrueDepth, LiDAR, screen streaming to a 2nd device | on-device, no account | PLY/OBJ/USDZ/STL/GLB | one-time $7.99 | 2.8 (309) |
| **Record3D** | RGBD video, point cloud streaming | on-device | FBX/GLB/OBJ/PLY, EXR depth | one-time $2.99–4.99 | 4.2 (64) |
| **Reality Composer** (Apple) | Object Capture | on-device | USDZ only | free | 4.2 — not updated since 10.2023 |
| **Voxelio** (new 2026) | LiDAR, RoomPlan, Object Capture, splats, MultiCam | **on-device, no account** | PLY/SPZ/SOG, COLMAP/Nerfstudio, USDZ, DXF | IAP $2.99–89.99, **lifetime $149.99**; free with watermark | 4.0 (3) |
| **Scantic** (new 08.2026) | splats | completely on-device | — | free | 5.0 (3) |

## Segment 1b — Open-Source on iOS (Our Direct "League")

| Project | What It Is | License | App Store | Modes | Maturity |
|---|---|---|---|---|---|
| **[RTAB-Map iOS](https://github.com/introlab/rtabmap)** | SLAM space scanner (ARKit VIO + loop closure) | BSD | yes, free, 4.8 (43), iOS 15.6+ | LiDAR mesh/point cloud, AprilTag, raw ARKit recording | polished, but C++/non-Swift UI, not for objects |
| **[Forma](https://github.com/RobiiAragon/Forma)** | "local studio" for iPhone/iPad/Mac | MIT | no (on roadmap) | LiDAR + photo, Object Capture, RoomPlan, splats (Metal port of msplat), Mac helper | early, Spanish-only UI |
| **[ObjectScanner](https://github.com/burakSahinkaya/ObjectScanner)** | 4 engines behind a single `ScanEngine` contract | Apache-2.0 | no | Object Capture, turntable, TrueDepth, RoomPlan | serious pet project; on-device `.reduced` detail only, full on Mac |
| **[ScanForge](https://github.com/ma6x9x/ScanForge)** | "3D printing companion" | **no license** | no | LiDAR, RoomPlan, Object Capture, Core ML depth | prototype |
| **[CavernSeer](https://github.com/skgrush/CavernSeer)** | cave surveying: plan/cross-section | MIT | no | LiDAR mesh | hobby, outdated (iOS 14) |
| **[Stray Scanner](https://github.com/strayrobots/scanner)** | raw RGB-D dataset recording | MIT | yes | raw RGB-D + poses | stable, but not a scanner |
| **[StandardCyborgCocoa](https://github.com/StandardCyborg/StandardCyborgCocoa)** | TrueDepth fusion SDK (C++ core) | MIT | — | TrueDepth | company shut down, community-maintained |
| **[MetalSplatter](https://github.com/scier/MetalSplatter)** | Gaussian splat renderer on Metal | MIT | — | PLY/SPZ/.splat rendering | good library, no docs |

**Takeaway:** there is **no** full-featured, polished, localized OSS object scanner on the App Store. Useful as libraries/references: MetalSplatter (splat rendering), RTAB-Map core (loop closure for large spaces), StandardCyborg `scsdk` (TrueDepth fusion), Stray Scanner format (raw RGB-D), and ObjectScanner's `ScanEngine` pattern.

**Dropped out / abandoned:** Luma 3D Capture (pivoted to video, Genie shut down 01.2026), Trnio (~2023), WIDAR (last version 01.2025), Capture: 3D Scan Anything (2019).

### What to Borrow (UX Patterns)
- **RealityScan:** live point cloud with uncovered areas, focus peaking, interval auto-capture, overheating warning, watertight mesh by default in Object mode.
- **Qlone:** AR dome over the object as an intuitive coverage map.
- **Heges:** screen mirroring to a 2nd device for self-scanning.
- **Scaniverse:** metric scale for free, on-device splats.
- **KIRI:** generous free mesh export; "featureless" mode for uniform/glossy objects.
- **Voxelio:** lifetime license, raw package export (COLMAP/Nerfstudio).

### Anti-Patterns (Avoid)
Paywall on basic export · weekly subscriptions · "discount expires in 40 min" countdown timers · mandatory account · deducting quota for failed processing · migration without data transfer (Scaniverse) · 15 GB projects with no size controls.

## Segment 2 — Pro / Spaces (Adjacent, Not MVP Target)

| App | Audience | Export | Price |
|---|---|---|---|
| **SiteScape** (FARO → AMETEK) | AEC | E57, CAD/BIM | Pro $49.99; annual $499 |
| **Twindo** (ex-Canvas) | renovation, architects | 2D/3D CAD as a service | from $0.18/ft² |
| **magicplan** | renovation, insurance claims | reports, Xactimate | $129.99–899.99/yr |
| **Dot3D** | AEC/BIM, forensics | E57/LAS/LAZ/PLY/PTS | $349.99/yr, on-device |
| **PIX4Dcatch** | surveying (RTK) | PIX4D, ArcGIS, IFC in AR | Professional $159 *(billing period unverified)* |
| **Matterport** (CoStar) | real estate | E57/OBJ/RVT/DWG — add-ons | from $90/mo *(unverified)* |
| **RoomScan Pro / BeaverPlot / BIM Scanner** | contractors, scan-to-BIM | DXF/IFC/ESX/PDF | $100–250/yr |
| **Recon-3D** | forensics, crash reconstruction | E57, AprilTag scale | $299–599/yr |

**Takeaway:** a pro seat costs **$250–600/year**; RoomPlan apps already sell DXF/IFC for ~$100/year. Between $0 and $250 there is a gap we can enter later with a "Room/Space" mode.

## Market Dynamics 2025–2026

| Date | Event |
|---|---|
| 2025-02 | CoStar closed acquisition of Matterport ($1.6B); 10.2026 — cheap plans removed |
| 2025-03 | Niantic sold games division to Scopely; Scaniverse → Niantic Spatial; 04.2026 — relaunch on credits |
| 2025-06 | RealityCapture → RealityScan 2.0 (Epic); mobile app free, training on scans enabled by default |
| 2025-07 | AMETEK closed acquisition of FARO (SiteScape) |
| 2025-11 | Luma — $900M Series C, pivoted to video; Meta SAM 3D Objects (3D from a single photo) |
| 2026-01 | Polycam Space Mode without LiDAR (iPhone 13+, ~800M devices) |
| 2026-01…03 | Bambu MakerWorld integrated generative 3D (PrintU, Meshy-6 → STL/3MF) |
| 2026-05 | 3d Scanner App switched to a weekly subscription — wave of 1★ reviews |
| 2026-06 | Object Capture crashes on iPhone 17 Pro (iOS 26.4–26.5), no fix |
| 2026-08 | Scantic: fully offline splats; PocketGS — ~4 min training on iPhone 15 |
| 2026-09 | KIRI — Series A (hundreds of millions of CNY); iPhone Duo without LiDAR |
| 2026-10 | RoomPlan (iOS 26.4) under-measures by 4–6″ |

**Trends:** on-device Gaussian splats have become table stakes, but printing and CAD still require a mesh. Generative 3D is taking over "decorative" scenarios (figurines), not functional ones (replacement parts, measurements, documentation).

Overall 3D scanning market: **$4.8B (2026, GMI)** / **$7.75B (2025, Technavio)** — methodologies differ. There is no separate estimate for mobile scanning apps; proxies: Polycam 10M+ users, KIRI 2M+.

## Jobs-to-be-Done (by Mention Frequency, Qualitative)

| # | Job | Main Pain Point | Our Focus |
|---|---|---|---|
| 1 | Room measurements, floor plans | dimensions drift, floor plans paywalled | v2 |
| 2 | **Object → STL for 3D printing** (spare parts, replicas, figurines) | hole on bottom, no flat base, random scale, paid export | **MVP** |
| 3 | As-built / scan-to-BIM | accuracy, E57/IFC, overheating | out of scope |
| 4 | Real estate, virtual tours | per-space pricing | out of scope |
| 5 | Insurance claims | legally defensible measurements | out of scope |
| 6 | Forensics / crash reconstruction | evidentiary reliability, on-device | out of scope |
| 7 | Cultural heritage / collections | incomplete models, archive format | v1 (mesh + splat) |
| 8 | Game / VFX assets | splat→mesh, topology, slow cloud | v1–v2 |
| 9 | **Products for e-commerce / AR** | glossy products, 10–15 min per SKU | **MVP** (USDZ/GLB, AR Quick Look) |
| 10 | People, busts, pets, "3D memories" | subject movement | v2 (TrueDepth / splats) |

## Market Gaps → Our Opportunities

| Gap (Evidence) | Our Answer |
|---|---|
| Export paywall (Polycam, Qlone, Hackaday case) | **All formats free, no watermarks, no limits** |
| Subscription fatigue (3d Scanner App, Polycam) | **Completely free and source-available** — no subscriptions, nothing behind a paywall, no ads; only optional one-time support purchases |
| No polished open-source scanner on the App Store | The first product-grade public-source scanner: design, localization, docs, stable releases |
| Lost scans, disappearing platforms | **Local-first:** raw frames + poses preserved, reprocessing, backup to Files/iCloud, "Raw data" bundle export |
| 8–18 hr cloud queues | Everything on-device; cloud only optional in the future |
| Small objects poorly served (coarse LiDAR, bottom, scale) | Hybrid: detail from photos (Object Capture), scale from LiDAR, flip for bottom, automatic background masking |
| Scale and measurements behind a paywall | Metric scale + ruler + accuracy display "±X mm" for free |
| Splat ≠ usable asset | One pass → mesh (printing/AR) + optional splat (sharing) |
| Glossy/dark surfaces | Specular highlight detection during capture + tips (matting, lighting) |
| Privacy (Niantic LGM, Epic EULA) | No account, no training on scans, no content analytics |
| Dependency on Apple APIs (iPhone 17 Pro bugs, RoomPlan) | Own fallback pipeline (LiDAR TSDF/mesh) + Raw data for reprocessing |
| Printing requires manual prep (Prusa) | **Print Prep:** watertight, flat base, scale in mm, wall-thickness check, 3MF/STL → Bambu/Prusa |

## Head-to-Head at 1.0 Launch — Voxelio and Reality Proof

> Snapshot as of **2026-12-12**, from the Ukrainian App Store pages (prices in USD as shown there; they differ slightly from the US figures in Segment 1). Both apps are by the same developer, Lagodish Tech.

**Voxelio** is the closest direct competitor: local-first, no required account, LiDAR + splats. **Reality Proof** is a different product: it proves a capture is authentic (App Attest, SHA-256, a public verification link). The 3D model is secondary there, so it competes for a different job and is listed only for completeness.

| | **Lidarka 1.0** | **Voxelio** 2.0.2 | **Reality Proof** |
|---|---|---|---|
| Job | LiDAR scan → model for printing, AR, 3D | 3D scans, Gaussian splats, floor plans, datasets for desktop | Proof that a capture is real |
| Pricing | Everything free, no limits; four one-time support purchases $0.99 / 4.99 / 9.99 / 99 | Free + Pro $3.99 / 9.99 / 99.99 (apparently subscriptions), lifetime $179.99 | Subscription $11.99/mo or $99.99/yr |
| Free limits | none | weekly scan limit, watermark on floor plans and video | not stated |
| Privacy label | **Data Not Collected** | **tracking** (purchases, identifiers, usage); linked email, name, photos/video, "Surroundings"; analytics | precise location, identifiers, analytics |
| Account | none | optional sign-in | not stated |
| Capture modes | Object, Quick LiDAR, Area | Object, rooms (RoomPlan), point cloud, **splats**, **camera-only (no LiDAR)**, MultiCam | photo/video, RoomPlan, Object Capture |
| Export | USDZ, OBJ, STL, 3MF, GLB, PLY; raw data for COLMAP / Nerfstudio | splats (PLY, SPZ, SOG, SPLAT), RoomPlan USDZ/JSON, **2D plan + DXF**, datasets (Nerfstudio, COLMAP, Postshot) | verification link, QR |
| Print readiness | mesh check and closing, STL/3MF | not mentioned | — |
| AI | on-device cleanup: cut out the object, remove clutter | not mentioned | — |
| Mac | no (1.x) | Voxelio Studio, transfer over Nearby | — |
| Devices | iOS 26+, LiDAR only (non-LiDAR: view, import, export) | iOS 18+, Mac, Vision Pro; works without LiDAR | iOS 18.6+, iPhone only |
| Languages | en, uk | 12 | en |
| Size | ~10 MB | 248 MB | 4.5 MB |
| Source | public on GitHub | closed | closed |

**Where we lead Voxelio:** privacy (Data Not Collected vs tracking — a strong argument for an app that films people's homes); free without limits or watermarks, and a one-time thank-you instead of a subscription or a $180 lifetime; print-ready mesh and on-device AI cleanup; 10 MB vs 248 MB; public source.

**Where Voxelio leads:**
1. **Gaussian splats and camera-only capture** — the current trend, and it works on every iPhone, not only Pro models. Ours: v2.
2. **Floor plans (RoomPlan, DXF).** Ours: 1.1 draws a plan of any model with a cut, dimensions, PDF to scale and DXF ([spec](specs/2026-12-24-photos-and-plans.md)); walls, doors and windows as objects come with the Room mode in 1.x.
3. **12 languages vs 2** — the cheapest gap to close.
4. **Device reach:** iOS 18+ and no LiDAR required vs iOS 26+ with LiDAR.
5. **A Mac companion already exists.** Ours is planned.

**Decisions after 1.0:**
- **First:** localize the app and the App Store listing to at least es, zh-Hans, de, fr, ja, pt, pl. The site already has es and zh; every new language adds App Store search queries.
- **Listing:** say "no tracking, no limits, no watermarks" more plainly — that is our difference.
- **Roadmap:** raise the Room mode with floor-plan export (DXF); keep splats and camera-only capture in v2.

## Sources

**Consumer:** [Polycam App Store](https://apps.apple.com/us/app/polycam-3d-scanner-lidar-360/id1532482376) · [poly.cam/pricing](https://poly.cam/pricing) · [Polycam Space Mode 2026](https://poly.cam/press-release/space-mode-access-expanded-2026) · [Scaniverse App Store](https://apps.apple.com/us/app/scaniverse-3d-scanner/id1541433223) · [nianticspatial.com/pricing](https://nianticspatial.com/pricing) · [Niantic LGM](https://www.nianticspatial.com/blog/largegeospatialmodel) · [KIRI App Store](https://apps.apple.com/us/app/kiri-engine-3d-scanner-lidar/id1577127142) · [kiriengine.app/pricing](https://www.kiriengine.app/pricing) · [RealityScan App Store](https://apps.apple.com/us/app/realityscan-mobile/id1584832280) · [RealityScan EULA](https://www.realityscan.com/eula-mobile) · [3d Scanner App](https://apps.apple.com/us/app/3d-scanner-app/id1419913995) · [Abound/Metascan](https://apps.apple.com/us/app/metascan-3d-scanner/id1472387724) · [Qlone](https://apps.apple.com/us/app/qlone-3d-scanner/id1229460906) · [Heges](https://apps.apple.com/us/app/heges-3d-scanner/id1382310112) · [Record3D](https://apps.apple.com/us/app/record3d-3d-videos/id1477716895) · [Reality Composer](https://apps.apple.com/us/app/reality-composer/id1462358802) · [Voxelio](https://apps.apple.com/us/app/voxelio-3d-lidar-scanner/id6764829442) · [Voxelio (UA)](https://apps.apple.com/ua/app/voxelio-3d-lidar-scanner/id6764829442) · [Reality Proof (UA)](https://apps.apple.com/ua/app/reality-proof-3d-scanner/id6771166803) · [Scantic](https://apps.apple.com/us/app/scantic/id6795293934) · [Luma (radiancefields)](https://radiancefields.com/luma-ai)

**Pro:** [SiteScape](https://apps.apple.com/app/id1524700432) · [Twindo/Canvas](https://www.prnewswire.com/news-releases/canvas-is-now-twindo-ushering-in-a-new-standard-for-spatial-intelligence-302679486.html) · [magicplan](https://apps.apple.com/us/app/magicplan/id427424432) · [Dot3D](https://apps.apple.com/us/app/dot3d-lidar-3d-scanning/id1641016966) · [PIX4Dcatch](https://apps.apple.com/us/app/pix4dcatch/id1511483044) · [Matterport plans](https://matterport.com/plans) · [RoomScan Pro](https://apps.apple.com/us/app/-/id1504050801) · [BeaverPlot](https://apps.apple.com/app/beaverplot/id6759852722) · [BIM Scanner](https://apps.apple.com/app/id6740094405) · [Recon-3D](https://apps.apple.com/us/app/recon-3d/id1594797748)

**Market & risks:** [ISPRS 2026 accuracy test](https://isprs-archives.copernicus.org/articles/XLIX-M-1-2026/1/2026/isprs-archives-XLIX-M-1-2026-1-2026.pdf) · [RoomPlan regression](https://developer.apple.com/forums/thread/849917) · [Object Capture iPhone 17 Pro](https://developer.apple.com/forums/thread/828928) · [iPhone Duo without LiDAR](https://macrumors.com/2026/09/11/iphone-duo-is-missing-these-features) · [CoStar/Matterport](https://www.businesswire.com/news/home/20250228873241/en) · [Niantic/Scopely](https://techcrunch.com/2025/03/12/pokemon-go-maker-niantic-is-selling-its-games-division-to-scopely-for-3-5b) · [Niantic Spatial](https://www.geekwire.com/2026/from-pokemon-go-to-physical-ai-niantic-spatial-unveils-its-global-3d-mapping-platform/) · [RealityScan 2.0](https://www.cgchannel.com/2025/06/epic-games-releases-realityscan-2-0-and-realityscan-mobile-1-7/) · [AMETEK/FARO](https://www.faro.com/en/News-Library/2025/AMETEK-Completes-Acquisition-of-FARO-Technologies) · [Luma Series C](https://www.businesswire.com/news/home/20251119678010/en/) · [SAM 3D](https://ai.meta.com/blog/sam-3d/) · [Meshy × MakerWorld](https://3dprintingindustry.com/news/meshy-and-makerworld-team-up-to-put-ai-3d-model-generation-in-bambu-lab-users-hands-250281/) · [KIRI Series A](https://dealroom.co/news/149301-kiri-raises-hundreds-of-millions-of-yuan-to-turn-the-real-world-into-3d/) · [Splats on iPhone](https://digitalproduction.com/2026/08/20/gaussian-splats-on-the-iphone/) · [PocketGS](https://arxiv.org/abs/2601.17354v1) · [GMI](https://www.gminsights.com/industry-analysis/3d-scanning-market) · [Technavio](https://technavio.com/report/3d-scanner-market-industry-analysis)

**Pain points:** [ARKit limitations](https://developer.apple.com/forums/thread/650184) · [HN](https://news.ycombinator.com/item?id=42815995) · [Hackaday](https://hackaday.com/2024/06/25/3d-scanning-phone-edition) · [Prusa](https://blog.prusa3d.com/photogrammetry-2-3d-scanning-simpler-better-than-ever_29393/) · [iFixit](https://www.ifixit.com/Wiki/Dare_to_Repair_Scanning) · [Shopify](https://www.shopify.com/au/blog/shopify-app-3d-scanner) · [RealityScan lost scans](https://forums.unrealengine.com/t/realityscan-1-6-release-notes/2307066)
