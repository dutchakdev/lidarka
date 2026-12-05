# Changelog

All notable changes to Lidarka. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) under the policy in
[docs/dev/releasing.md](docs/dev/releasing.md). `scripts/release/release.sh` writes each section from the
conventional commits since the previous release; the TestFlight builds of a version are the git tags
`build/<N>` on its commits.

## [0.5.0] - 2026-12-05

### Added

- **fusioncore:** TSDF fusion reference with voxel blocks and marching cubes (87c7e38)
- **fusioncore:** projective texture atlas from keyframes (2acec84)
- **fusioncore:** raw LiDAR capture format, replay and camera export (0d44ff8)
- **scancore:** offer Quick LiDAR and let it finish ready with its model (e07a6a3)
- **capture:** Metal TSDF fusion and the live mesh for Quick LiDAR (71b7e48)
- **capture:** ARKit LiDAR camera for Quick LiDAR (f95849d)
- **processing:** write the Quick LiDAR model and rebuild it from raw data (f927861)
- **capture:** Quick LiDAR screen (S12) and the mode hand-off (ba12459)
- **export:** Quick LiDAR raw data with COLMAP and Nerfstudio cameras (519dd43)

### Fixed

- **capture:** metallic literal, scene-limit string and unused result (c8a4f14)
- **capture:** isolate the capture engine enum to the main actor (1a2640f)
- **capture:** a late Quick LiDAR start loses to a cancel (c260c44)
- **fusion:** keep the object when the model is simplified (7d86b02)

## [0.4.0] - 2026-12-05

### Added

- **scancore:** scan origin, adding imported scans and edited model versions (d8aaa89)
- **meshcore:** stream a stored ZIP from files for the raw-data export (c43acc5)
- **meshcore:** portable DEFLATE and ZIP readers (8601e53)
- **meshcore:** GLB, STL and PLY readers for import (8123e26)
- **meshcore:** mesh edits, floor detection, demo vase, PNG encoder (cea4580)
- **meshcore:** portable USDZ writer (7b790ed)
- **meshcore:** mesh raycast and unit correction for the viewer (fc445b3)
- **ui:** viewer controls (1d763a5)
- **remote-xcode:** build Macs from per-clone git config, no hosts in the code (2a00fe6)
- **viewer:** model viewer, editing, export, AR and import (0d106de)
- **viewer:** match the design sheets for export, edit, import and about (3bd127e)
- **site:** static website for GitHub Pages, English and Ukrainian (9251808)

### Fixed

- **meshcore:** read a ZIP source's size without the timestamp API (55407ae)

## [0.3.0] - 2026-12-05

### Added

- **scancore:** processing queue journal, policy, failure codes, ETA and model transitions (cd05c5f)
- **scancore:** fallback processing stage from the request fraction (8cca604)
- **processing:** on-device reconstruction queue, S15 and background processing (95373dc)
- **release:** privacy manifest and App Store listing, privacy and review notes (4fc908a)

### Fixed

- **processing:** rename the engine's event type apart from the lab's (510da32)

## [0.2.0] - 2026-12-05

### Added

- **scancore:** scan bundle layout, scan status, capture stats and model metrics (b5f4244)
- **app:** shared settings keys and the capture flow's contract placeholder (6c1473d)
- **scancore:** scan library over the bundles on disk (05e63cf)
- **scancore:** capture decisions as plain types (94e1017)
- **ui:** InterruptState with a screen's own content; public captureGlass (f925924)
- **ui:** queued status badge and layout widths for iPhone and iPad (61a3d1a)
- **app:** app shell with onboarding, library, details, settings, storage and about (e2ce14b)
- **meshcore:** vendor meshoptimizer 1.3 as a C target (b046106)
- **meshcore:** portable export core — OBJ, PLY, GLB, 3MF, options, sizes, decimation (57a032b)
- **capture:** capture model on Object Capture with device monitors (d39f286)
- **capture:** camera permission, HUD, tips, passes and review screens (ea36f48)

### Changed

- **scancore:** rename LibraryItem to LibraryScan (b2d0961)

### Fixed

- **app:** drop unused-result warnings in the library model (bd567fa)
- **meshcore:** GLB type identifier as found on macOS; test only system UTIs (18af781)
- **scancore:** stable reasons for unreadable scans (d4cd075)
- **capture:** plural strings show their number, as Xcode requires (96cfcfc)
- **capture:** split the failure and banner expressions for the type checker (b0ed497)
- **capture:** the review's stat word helper is nonisolated (25593e6)

## [0.1.0] - 2026-12-05

The first internal version, on TestFlight as builds 202612051332 (at edf3f16) and 202612051437
(at 79097ff, the tagged commit): the S0 infrastructure (app skeleton, portable core, the Mac jobs, the
`remote-xcode` dispatcher, TestFlight), the brand and app icon from design v1, the design system's
first step (tokens and `LidarkaUI`) and the Object Capture lab of spike S1. Alongside: the competitive
analysis, product plan, design brief, naming and the design v1 review (`docs/`).

### Added

- app skeleton, portable core and Mac job scripts (S0) (4e490c8)
- **remote-xcode:** remote Xcode dispatcher for the build Macs (e2a45b0)
- **brand:** monochrome accent, app icon and launch screen from design v1 (6ee7801)
- **internal:** internal tools menu with gallery and lab placeholders (e911487)
- **brand:** designer's Icon Composer app icon replaces the generated one (a6b3c10)
- **tokens:** DesignTokens target with palette, metrics and WCAG contrast (18b91e6)
- **lab:** Object Capture lab for spike S1 (dece535)
- **ui:** LidarkaUI package with token mapping, components and gallery (4ebb6ea)

### Fixed

- **lab:** count the images of an interrupted capture on the run screen (d4e2cf4)
- **ui:** string catalog keys are extracted, not manual (5fcd274)
