# Changelog

All notable changes to Lidarka. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) under the policy in
[docs/dev/releasing.md](docs/dev/releasing.md). `scripts/release/release.sh` writes each section from the
conventional commits since the previous release; the TestFlight builds of a version are the git tags
`build/<N>` on its commits.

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
