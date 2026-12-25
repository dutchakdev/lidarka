# Changelog

All notable changes to Lidarka. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) under the policy in
[docs/dev/releasing.md](docs/dev/releasing.md). `scripts/release/release.sh` writes each section from the
conventional commits since the previous release; the TestFlight builds of a version are the git tags
`build/<N>` on its commits.

## [1.2.0] - 2026-12-25

### Added

- **photos:** find the thing in the photos and build it alone (bb0fab5)
- **photos:** a choice of camera, and hints that keep the thing in the frame (71376b5)

## [1.1.0] - 2026-12-24

### Added

- **support:** four support tiers with the same thanks and a badge of the highest owned (5c24a74)
- **photos:** models from photos, two-point scale, align, and plans (c15baac)
- **photos:** a photo camera with slots and hints, real size from LiDAR (b419792)

### Fixed

- **release:** read beta group membership from the group's builds (d3aedbe)
- **support:** tier rows' VoiceOver labels from resolved strings (867f8e1)
- **support:** restore finishes what the sync brought before reading the entitlements (b857bc0)
- **support:** tier rows' separators run from the row's leading edge (8159a26)
- **release:** a purchase name App Store Connect won't let the API change is the owner's (45a1cb4)
- **release:** a purchase review screenshot ASC won't let the API replace is the owner's (7986eee)
- **release:** the review notes offer the AI screen recording on request instead of attaching it (9c01d56)
- **library:** give the files back when a scan can't be created (cd4e9a0)
- **units:** English lengths read m and in, not meters and inches (3523dd5)
- **plan,photos:** floor area only for rooms, whole imports, exports that wait (41efd59)
- **library:** tell abandoned staging by its launch, not by file dates (21f26e8)
- **plan:** keep the drawing off the title block's line (7a7d68f)

## [1.0.0] - 2026-12-11

### Added

- **support:** four support tiers, Patron, Supporter, Hero and Magnate, with the same thanks and the badge of the highest tier (5c24a74; added after the v1.0.0 tag, before the App Store build: that build is tagged `build/<N>` "App Store 1.0.0 (<N>)")
- **release:** TestFlight public beta synced to App Store Connect by the beta job (cd5e38c)
- **remote:** run beta plan, apply and submit on the build Mac (4920b71)

### Changed

- **ci:** let the App Store Connect client print under its caller's name (c2e4010)

### Fixed

- **release:** send the beta review notes with the contact in one request (9837f5a)

## [0.16.0] - 2026-12-11

### Added

- **release:** sync the App Store listing to App Store Connect (d889a22)

### Fixed

- **ai:** the AI cleanup sheet is as tall as its content (3e566dd)
- **release:** read an app price schedule without manual prices as unset (64d99ca)
- **release:** leave Korea's GRAC classification number out of the age rating answers (56cd2f2)
- **release:** put iPhone 6.9-inch screenshots in APP_IPHONE_67, the API's only slot for them (cd02717)

## [0.15.0] - 2026-12-07

### Added

- **texture:** even out keyframe exposure and level seams in the Quick LiDAR atlas (7412805)
- **screens:** App Store screenshots for both 1.0 variants (be6b5fa)
- **diag:** the report prints the texture colour step's gains and seam errors (773eccb)
- **screens:** the AI screen shows the sofa above the cleanup sheet (fe77425)

### Fixed

- **ci:** the VALID wait retries network errors and HTTP 429/5xx (fc75850)
- **viewer:** the AI cleanup sheet shows its model the first time it opens (16fa7aa)
- **details:** version rows' separators start at the row's edge (c9e8a04)
- **screens:** raise the sofa above the AI sheet without the view's size (036f1cc)

## [0.14.0] - 2026-12-07

### Added

- **ci:** appstore-check job runs the App Store path up to the upload (90c3180)
- **core:** model versions, AI cleanup availability and cut-out texture privacy (660b6e3)
- **ai:** AI cleanup runner with cancellation (a2c107e)
- **app:** AI cleanup action, model versions in details, supporter toggle (91790d3)
- **mesh:** check meshes for printing and close cuts, crop corners and small holes (f2e6682)
- **export:** the 3D print preset writes a closed copy and says what is left open (0a22f2d)
- **about:** links to the public repository, contributors and problem reports (1aea638)
- **site:** home page redesign after design v1, interactive sections without JavaScript (0ad5bbb)

### Fixed

- **release:** internal-tools scan counts menu lines only as whole strings (24458e5)
- **app:** say every core feature is free and what works without LiDAR (ef97549)
- **support:** roadmap's 1.0 item names Area, editing and the real export formats (a106acf)
- **app:** read a version's size without a timestamp API; check AI and Versions copy (44ad0f6)
- **site:** show only the 1.0 scope: no Mac processing, no Room mode, no accuracy figures, source on GitHub (0951683)
- **export:** name the print check's log helper so it doesn't hide log() (ac825f6)
- **mesh:** caps take nearly collinear rim vertices last, so no cap triangle flattens in the file (896ef91)

## [0.13.0] - 2026-12-07

### Added

- **diag:** lidarka-replay plans the texture and prints the untextured share (dd07bf4)
- **app:** promise only what this release ships (3c4f97c)
- **processing:** keep the screen on while a job runs in the foreground (3657c61)
- **fusion:** hold fusion after pose jumps, bound the final extraction by memory (d4baef4)
- **quick-lidar:** hold-still chip, stop on low memory, 10 Hz live mesh (1db10ed)
- **diag:** report pose-jump holds, memory stops and the final extraction (55eff84)
- **capture:** spread keyframes over the whole scan with a replacing budget (668e9f7)
- **quick-lidar:** texture by coverage with fallback and diffusion, accuracy against LiDAR (a0da0eb)
- **diag:** report texture, accuracy and keyframe budget anomalies (a96fdcc)
- **app:** show Quick LiDAR's number as a match with LiDAR, not accuracy (27d1b40)

### Fixed

- **diagnostics:** log a cancelled Object Capture session as info (210de13)
- **processing:** hand the measured accuracy to the manifest write as a constant (f8f4359)

## [0.12.0] - 2026-12-06

### Added

- **ai:** cut out small and large objects, route AI processing to object or space (5f227ae)

### Fixed

- **ai:** a piece far from a small subject is another thing, whatever its size (6a882ac)

## [0.11.0] - 2026-12-06

### Added

- **ai:** space cleanup for room scans with ARKit labels, planes and Vision people (S-AI-3) (21bef9f)

### Fixed

- **cli:** list --tolerance in the space lab replay's usage (8fe59d8)

## [0.10.0] - 2026-12-06

### Added

- **ai:** self-diagnosing, replayable object cleanup lab; no single subject is an outcome (628211c)

## [0.9.0] - 2026-12-06

### Added

- **fusion:** object-only cleanup from keyframe masks (spike S-AI-2) (0920218)
- **ai:** LidarkaAI package with Vision masks for the object cleanup (7f2e974)
- **internal:** AI cleanup lab for Quick LiDAR scans (60ac549)

## [0.8.0] - 2026-12-06

### Added

- **app:** PREMIUM badge for supporters, easy-to-find support entries, premium gate (e388794)
- **capture:** live mesh goes coarser instead of dropping triangles (ab02aab)
- **fusion:** remove the room a flat mirror shows behind its wall (1527c0e)
- **app:** check the finalize for mirrors with the capture's camera poses (5652c8f)
- **scripts:** mirrors in the report reader's finalize and reprocess lines (8baf485)
- **capture:** a Quick LiDAR tip on mirrors and glass (821200e)
- **fusion:** lidarka-ml-eval, the S-AI-1 fusion A/B of raw LiDAR and refined keyframe depth (df01085)
- **tools:** depth refinement tooling for spike S-AI-1 (Prompt Depth Anything, Linux, CPU) (e22b675)
- **capture:** honest shot counter, equal pass choice and lasting hints (7ee702f)
- **app:** supporters' section with experimental features, feature requests and the roadmap (bcd2b3a)

### Changed

- **Breaking:** support is the in-app purchase only; remove supporter codes and Patreon (e4db7db)
- **Breaking:** **app:** the supporter badge reads SUPPORTER ♥ (b31276e)

### Fixed

- **support:** say every core feature stays free, not every feature (368acba)

## [0.7.0] - 2026-12-05

### Added

- **screens:** the support screen with its price, the In-App Purchase's review screenshot (48f8a15)
- **core:** diagnostics journal, record format and developer report plan (5e54542)
- **fusion:** pose-jump detector and lidarka-replay for raw captures (fde7e18)
- **app:** on-device journal, MetricKit and logging across the app (8bed9cc)
- **app:** report for the developer (e2178e7)
- **scripts:** developer report reader and Linux replay (4b78b70)

### Changed

- **app:** set the report summary and header one by one (1673193)

### Fixed

- **capture:** turn the Quick LiDAR thumbnail by the keyframe's pose (4bb71ac)
- **capture:** one shared triangle budget for the Quick LiDAR live mesh (8b0833f)

## [0.6.0] - 2026-12-05

### Added

- **internal:** screenshot mode with a fixture library and start screens (e100c12)
- **remote:** screens job and `fetch screens <run-id>` (2bf980d)
- **core:** the support prompt rule, one gentle banner and never a nag (0e8132e)
- **ui:** iPad widths for lists, full-width buttons and interrupt states (59723c6)
- **library:** three or four columns on iPad (e8af3bf)
- **viewer:** keep the viewer's and the editor's controls in a centred column on iPad (636cbf8)
- **capture:** readable-width bottom controls and review on iPad (5409373)
- **core:** offline supporter codes, Crockford base32 with an Ed25519 signature (4383e6d)
- **ui:** a banner can be closed with × (011f966)
- **app:** the voluntary supporter purchase, supporter codes and the library's one prompt (784697b)
- **app:** source-available licence copy, PolyForm Perimeter 1.0.1 (992d409)
- **support:** the owner's signing key 1 in the supporter-code key table (6c1c142)

### Fixed

- **processing:** keep the background banner in the queue's column (50f1500)
- **screens:** no internal tools menu in screenshots, upright landscape PNGs (e4a0055)
- **app:** pass purchase options explicitly; StoreKit Test ids convert to the API's integer type (0ac6108)
- **app:** keep the licences intro on one line for the catalog check (530c779)

## [0.5.0] - 2026-12-05

### Added

- **fusioncore:** TSDF fusion reference with voxel blocks and marching cubes (7ee7026)
- **fusioncore:** projective texture atlas from keyframes (af96c58)
- **fusioncore:** raw LiDAR capture format, replay and camera export (e7a9ac1)
- **scancore:** offer Quick LiDAR and let it finish ready with its model (bbe5a42)
- **capture:** Metal TSDF fusion and the live mesh for Quick LiDAR (186d561)
- **capture:** ARKit LiDAR camera for Quick LiDAR (7df440f)
- **processing:** write the Quick LiDAR model and rebuild it from raw data (2101dbc)
- **capture:** Quick LiDAR screen (S12) and the mode hand-off (2c9ed41)
- **export:** Quick LiDAR raw data with COLMAP and Nerfstudio cameras (2b12f35)

### Fixed

- **capture:** metallic literal, scene-limit string and unused result (7e5bed7)
- **capture:** isolate the capture engine enum to the main actor (02aeed8)
- **capture:** a late Quick LiDAR start loses to a cancel (75874a9)
- **fusion:** keep the object when the model is simplified (49a8fa2)

## [0.4.0] - 2026-12-05

### Added

- **scancore:** scan origin, adding imported scans and edited model versions (85bbcc2)
- **meshcore:** stream a stored ZIP from files for the raw-data export (abf317b)
- **meshcore:** portable DEFLATE and ZIP readers (f952bf4)
- **meshcore:** GLB, STL and PLY readers for import (2510e83)
- **meshcore:** mesh edits, floor detection, demo vase, PNG encoder (777752d)
- **meshcore:** portable USDZ writer (2d6de9f)
- **meshcore:** mesh raycast and unit correction for the viewer (c09a099)
- **ui:** viewer controls (4db946e)
- **remote-xcode:** build Macs from per-clone git config, no hosts in the code (7eec33c)
- **viewer:** model viewer, editing, export, AR and import (0127af6)
- **viewer:** match the design sheets for export, edit, import and about (a1ef934)
- **site:** static website for GitHub Pages, English and Ukrainian (a3d7812)

### Fixed

- **meshcore:** read a ZIP source's size without the timestamp API (d897e6a)

## [0.3.0] - 2026-12-05

### Added

- **scancore:** processing queue journal, policy, failure codes, ETA and model transitions (dead28a)
- **scancore:** fallback processing stage from the request fraction (49e6770)
- **processing:** on-device reconstruction queue, S15 and background processing (95d5c3c)
- **release:** privacy manifest and App Store listing, privacy and review notes (d346015)

### Fixed

- **processing:** rename the engine's event type apart from the lab's (a822aa4)

## [0.2.0] - 2026-12-05

### Added

- **scancore:** scan bundle layout, scan status, capture stats and model metrics (ad6576e)
- **app:** shared settings keys and the capture flow's contract placeholder (6721fd9)
- **scancore:** scan library over the bundles on disk (152df86)
- **scancore:** capture decisions as plain types (e459018)
- **ui:** InterruptState with a screen's own content; public captureGlass (bc2a7a8)
- **ui:** queued status badge and layout widths for iPhone and iPad (3c904e7)
- **app:** app shell with onboarding, library, details, settings, storage and about (0b4bf49)
- **meshcore:** vendor meshoptimizer 1.3 as a C target (5802f42)
- **meshcore:** portable export core — OBJ, PLY, GLB, 3MF, options, sizes, decimation (c3c54de)
- **capture:** capture model on Object Capture with device monitors (bf43bd9)
- **capture:** camera permission, HUD, tips, passes and review screens (5586049)

### Changed

- **scancore:** rename LibraryItem to LibraryScan (c12a7e5)

### Fixed

- **app:** drop unused-result warnings in the library model (67c04cf)
- **meshcore:** GLB type identifier as found on macOS; test only system UTIs (9382c5e)
- **scancore:** stable reasons for unreadable scans (00718ed)
- **capture:** plural strings show their number, as Xcode requires (714d288)
- **capture:** split the failure and banner expressions for the type checker (4798aea)
- **capture:** the review's stat word helper is nonisolated (3f732c5)

## [0.1.0] - 2026-12-05

The first internal version, on TestFlight as builds 202612051332 (at edf3f16) and 202612051437
(at 79097ff, the tagged commit): the S0 infrastructure (app skeleton, portable core, the Mac jobs, the
`remote-xcode` dispatcher, TestFlight), the brand and app icon from design v1, the design system's
first step (tokens and `LidarkaUI`) and the Object Capture lab of spike S1. Alongside: the competitive
analysis, product plan, design brief, naming and the design v1 review (`docs/`).

### Added

- app skeleton, portable core and Mac job scripts (S0) (9fcfbba)
- **remote-xcode:** remote Xcode dispatcher for the build Macs (5ec2bde)
- **brand:** monochrome accent, app icon and launch screen from design v1 (58c1f69)
- **internal:** internal tools menu with gallery and lab placeholders (c1feee9)
- **brand:** designer's Icon Composer app icon replaces the generated one (cbef4a2)
- **tokens:** DesignTokens target with palette, metrics and WCAG contrast (e4b2753)
- **lab:** Object Capture lab for spike S1 (31934d7)
- **ui:** LidarkaUI package with token mapping, components and gallery (8f7f147)

### Fixed

- **lab:** count the images of an interrupted capture on the run screen (0d2fb90)
- **ui:** string catalog keys are extracted, not manual (71aaf83)
