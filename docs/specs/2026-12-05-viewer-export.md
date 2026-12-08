# Spec · Viewer, Edit, Export, AR, Import (MVP Step 5)

> 2026-12-05 · sources: [Brief](../03-design-brief.md) S16, S17, S20, S21, S27, S28; [05 · Design v1](../05-design-review.md); [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), sheets 13 (Viewer), 14 (Edit), 15 (Export), 17 (Import); [export in MeshCore](../dev/export-formats.md); [app shell](2026-12-05-app-shell.md).

**Goal:** a finished scan opens in our own Viewer rather than Quick Look. The user can orbit the model, inspect it as texture, clay, or wireframe, crop and scale it without losing the original, share the desired format in two taps, and preview it in AR at real-world scale. Any model from Files can be imported and used the same way.

**Out of scope (v1.0):** "Measure" (S18), "Print" (S19), "Accuracy" view mode (no per-vertex accuracy data yet), "Plane cut" tool with rotation gizmo and "Align", hole filling, iPad inspector, `.scan` and SPZ import, camera poses for COLMAP / Nerfstudio (capture does not write them yet).

## Decisions

| Question | Decision | Why |
|---|---|---|
| Who writes USDZ | **Portable writer in MeshCore**: USDA layer + texture in a 64-byte-aligned stored ZIP | `Entity.write(to:)` writes only `.reality`; `MDLAsset.canExportFileExtension("usdz")` returns `false` on iOS (verified by a Simulator test); USDKit requires iOS 27 while our minimum is iOS 26. Single path for iOS 26 and 27, deterministic output, validated with `usdchecker --arkit` on Linux |
| Model loading | USDZ and OBJ — Model I/O → `TriangleMesh` (UVs, normals, base color bytes); GLB, PLY, STL — portable MeshCore readers | Matches the brief; readers are tested on Linux |
| Viewer rendering | USDZ — `Entity(contentsOf:)` (full material fidelity); all other formats — `MeshDescriptor` from `TriangleMesh` | RealityKit does not open GLB / PLY / STL |
| "Wireframe" mode | True wireframe: `UnlitMaterial.triangleFillMode = .lines` (iOS 18+) | Renders actual triangle edges with no workarounds |
| "Clay" mode | `SimpleMaterial` neutral gray, roughness 0.8, non-metallic | Neutral geometry inspection without texture |
| Camera | Custom orbit camera (`PerspectiveCamera`, 60° vertical FOV) with UIKit gestures | Required for "reset view", turntable, and 3D → screen projection for crop handles |
| S17 handles | SwiftUI overlay above RealityView: box corners and face handles are projected with the same camera matrix | Reliable 44 pt touch targets, axis colors with letters, no 3D hit-testing |
| Editing | `MeshEdit` chain (crop / cut / scale) over an immutable source, undo/redo = cursor; "Done" writes a **new** model `models/<quality>-N.usdz` + `ModelEntry` (`pipelineVersion` = `<source>+edit`) | The original is never lost |
| Import | New bundle via staging directory and a single atomic rename; model converted to USDZ (USDZ copied as-is); manifest gets a new optional `origin` field | Library, AR, and Export behave uniformly for all models; older builds ignore the key |
| Point cloud (PLY without faces) | Stored as `models/imported.ply`; Viewer renders points as tiny tetrahedra colored via a palette texture | RealityKit does not render point primitives or vertex colors |
| "Save to Files" | `UIDocumentPickerViewController(forExporting:asCopy:)` | `fileExporter` for multiple files of different types depends on `Transferable` types; the picker preserves exact filenames |
| "Raw data" | ZIP of `capture/images`, streamed from files (`ZipFileWriter`) | Hundreds of megabytes of frames cannot be buffered in memory |

## Plan

1. **ScanCore:** `ScanOrigin` (`origin` field in the manifest, open set of kinds), `ScanLibrary.addScan` (staging + rename), `addModel` (new model version). Linux tests.
2. **MeshCore (two parallel branches):** GLB / PLY / STL readers, `ZipReader` + portable `Inflate`; `clipped` / `cropped` / `scaled` operations, `MeshEdit`, `EditHistory`, `FloorDetector`, `USDZWriter`, `PNGEncoder`, `RGBAImage`, `PointCloud(vertices:texture:)`, `DemoModel.vase()`; `ZipFileWriter`. Linux tests, `usdchecker --arkit`.
3. **Apple layer:** `ModelIOLoader` (USDZ / OBJ → `TriangleMesh`), `ModelFileLoader` (all formats + ZIP), `ImageCoding` (decode, downscale, texture encoding), `SceneFactory` (entity from `TriangleMesh`, materials, lighting).
4. **S16** `ModelViewerScreen` + `ViewerModel`, orbit camera, info chip, toolbar, "…" menu.
5. **S17** `EditScreen`: crop with X/Y/Z handles, floor (auto-detect + height), scale (single side), undo/redo, saving a new version.
6. **S20** `ExportSheet`: presets, "Advanced", live size estimate, "Share · N MB", "Save to Files".
7. **S21** AR Quick Look with content scaling disabled, first-entry hint.
8. **S28** import: Library toolbar, S27 button, "Open in Lidarka", progress and error cards; "Try the viewer" demo.
9. **S25** "Third-party licenses": Apache-2.0 and meshoptimizer (MIT) from `THIRD_PARTY_NOTICES.md`.
10. `en` + `uk` strings, VoiceOver / Dynamic Type / Reduce Motion, app tests (export pipeline on a generated model), documentation `docs/dev/viewer-export.md`.
