# Viewer, Edit, Export, AR, and Import (MVP step 5)

How screens S16 (Viewer), S17 (basic editing), S20 (Export), S21 (AR), S28 (Import), and S25 ("Third-party licenses") work. Design decisions and the implementation plan are in the [spec](../specs/2026-12-05-viewer-export.md). File formats and presets are covered in [export-formats.md](export-formats.md), and mesh operations in [mesh-editing.md](mesh-editing.md).

## Screens

```mermaid
flowchart TD
  LIB["S04 / S27 Library"] -->|"tap: ready scan · context menu · Details › Open model"| V["S16 Viewer<br/>(push on Library stack)"]
  LIB -->|"Import (toolbar, S27) · “Open in Lidarka”"| IMP["S28 Import<br/>(progress card in Library)"]
  LIB -->|"empty library: Try the viewer"| DEMO["demo vase"]
  IMP --> V
  DEMO --> V
  V -->|Edit| E["S17 Edit<br/>(full screen)"]
  V -->|AR| AR["S21 AR Quick Look<br/>true scale"]
  V -->|Export| X["S20 Export (sheet)"]
  V -->|"… › Details"| DET["S05 Details (sheet)"]
  E -->|"Done: new model version"| V
  X -->|"Share · N MB"| SH["share sheet"]
  X -->|folder| FILES["Files"]
  SET["S25 About"] --> LIC["Third-party licenses"] --> MO["meshoptimizer · MIT"]
```

| Screen | Capabilities | Code |
|---|---|---|
| **S16 Viewer** | Orbit (1 finger), zoom (pinch), pan (2 fingers), double-tap focuses on the hit point on the model (or resets the view outside the model), "Reset view" button, turntable animation on entry (disabled with Reduce Motion). Display modes: "Texture" / "Clay" / "Wireframe"; for point clouds — "Colours" / "Clay". Info chip: dimensions in the user's units, expanding on tap to triangle (or point) count, file size, and for Quick LiDAR a dedicated line "Matches LiDAR within ±N mm" (see [app-structure](app-structure.md#matches-lidar)). Toolbar: "Edit", "AR", "Export". Title is the scan name; subtitle is the quality ("Maximum · Mac", "Imported · OBJ", "Demo", plus "edited" after an edit). "…" menu: rename, details, delete | `App/Viewer/` |
| **S17 Edit** | "Crop": bounding box (occluded edges dashed) with handles on camera-facing faces: an axis-colored grip bar, arrow, and X/Y/Z disc label. Drag along the axis or adjust via VoiceOver (±5%); rotate the model to reach opposite faces. "Floor": automatic detection (`FloorDetector`), cut-height slider, "Remove floor". "Scale": axis + new size, scaling the other axes proportionally. Undo / redo. "Done" saves a **new** model version while keeping the original intact | `App/Edit/` |
| **S20 Export** | Two pages in one sheet. **"Export"**: four presets in a 2 × 2 grid (initial selection from `export.preset`), full-width "Raw data" card, "Advanced ⌄" row, size summary at the bottom ("USDZ 18.4 MB · GLB 16.9 MB", "1:1, mm"), "Share" button, and folder button → "Files" (individual files). **"Advanced"**: format, detail slider with live "N ▲ · M MB", texture 1K/2K/4K/Orig. (disabled when the format carries no texture), units, up axis, center at origin, filename with extension; "Share · N MB" at the bottom; "⌄" in the header returns to presets. Sharing OBJ bundles OBJ + MTL + texture into a single ZIP. "Raw data" streams frames into a ZIP with progress. "3D printing" repairs a copy for STL and 3MF and displays one status line: `"The model is closed and ready to print."` or `"N holes left — the slicer may not print it"` with a hint ([export-formats § Print](export-formats.md#printing-watertight-model-printrepair)) | `App/Export/` |
| **S21 AR** | AR Quick Look with `allowsContentScaling = false` (model locked to true scale). Before first launch, shows a "True scale" hint. Available for USDZ meshes | `App/Viewer/ARQuickLook.swift` |
| **S28 Import** | USDZ, OBJ (standalone or ZIP with MTL and textures), GLB, PLY (mesh or point cloud), STL. Progress card showing format and texture count; error card ("Format not supported", "No model in the archive", "Not supported yet: Draco", "Couldn't read the file"). Opens Viewer automatically after import | `App/Import/` |
| **S25 Licenses** | Lidarka's license (PolyForm Perimeter 1.0.1) and full third-party license texts (`App/Settings/<name>-LICENSE.txt`) | `App/Settings/ThirdPartyLicensesScreen.swift` |

## Pipeline

```mermaid
flowchart LR
  subgraph In["File"]
    U["Scan / imported USDZ"]
    O["OBJ · ZIP"]
    G["GLB · PLY · STL"]
  end
  U -->|"Entity(contentsOf:)"| RK["RealityKit entity<br/>(original materials)"]
  U -->|"Model I/O (background)"| TM["TriangleMesh / PointCloud"]
  O -->|Model I/O| TM
  G -->|"MeshCore readers"| TM
  TM -->|"SceneFactory: MeshDescriptor"| RK
  RK --> VP["ModelViewport<br/>RealityView · orbit camera"]
  TM --> ED["EditModel<br/>MeshEdit + EditHistory"]
  ED -->|"USDZWriter → addModel"| NEW["models/&lt;quality&gt;-N.usdz<br/>pipelineVersion …+edit"]
  TM --> EX["ExportPipeline"]
  EX -->|"“3D printing”: PrintRepair (copy)"| PR["watertight copy<br/>for STL · 3MF"]
  PR --> F
  EX -->|"MeshExporter / USDZWriter"| F["files"]
  F --> FH["FileHandoff<br/>share sheet · Files"]
  U -->|"QLPreviewController"| ARQ["AR Quick Look"]
```

- **USDZ** loads through two paths in parallel. RealityKit displays it immediately with full original materials, while Model I/O reads the geometry in the background for the info chip, double-tap focus, editing, and export. When the file's `metersPerUnit` is not 1, RealityKit applies the scale while Model I/O does not, so the Model I/O geometry is scaled via `BoundingBox.uniformScale(to:)` to match RealityKit's bounds.
- **Other formats** are first parsed into `TriangleMesh` / `PointCloud`, from which `SceneFactory` builds a RealityKit entity. Textures are decoded off the main thread, capped at 4096 px.
- **Point clouds** are rendered as tiny tetrahedra (up to 150,000 points; excess points are thinned via meshoptimizer). Colors are mapped through a palette texture because RealityKit does not render point primitives or vertex colors directly.

## API facts this relies on

| Feature | Approach | Rationale |
|---|---|---|
| Writing USDZ (edits, OBJ/GLB/STL import, export) | `USDZWriter` in MeshCore: USDA layer + texture in an uncompressed (stored) ZIP with 64-byte data alignment | `Entity.write(to:)` writes only `.reality`. `MDLAsset.canExportFileExtension("usdz")` returns `false` on iOS (tested by `modelIOCannotExportUSDZOnIOS`). USDKit requires iOS 27+, whereas our deployment target is iOS 26 |
| "Wireframe" mode | `UnlitMaterial` with `triangleFillMode = .lines` (iOS 18+) | renders true triangle edges |
| Camera | `content.camera = .virtual` + dedicated entity with `PerspectiveCameraComponent` (60° vertical FOV) | outside AR, RealityKit requires an explicit camera; the same projection (`OrbitProjection`) aligns S17 crop handles accurately on the model |
| Lighting | 2400 lux key light + 700 lux fill light + IBL from a generated sky gradient (`EnvironmentResource.generate(fromEquirectangular:)`); contact shadow is a plane with radial alpha | even studio lighting on a dark backdrop with no external HDR assets |
| Double-tap focus | ray from `OrbitProjection.ray(through:)` + `MeshRaycast.nearestHit` (CPU Möller–Trumbore) | identical behavior across all formats; unit-tested on Linux |
| True-scale AR | `ARQuickLookPreviewItem.allowsContentScaling = false` | disables pinch-to-scale in AR |
| Import thumbnail | `QLThumbnailGenerator` on the USDZ, composited onto `bg.capture` | matches captured scan thumbnails |
| "Save to Files" | `UIDocumentPickerViewController(forExporting:asCopy: true)` | preserves exact filenames and handles multiple file types at once |

## Formats

| Format | Import (S28) | Storage in bundle | Export (S20) |
|---|---|---|---|
| USDZ | Model I/O + RealityKit | copied as-is, `models/imported.usdz` | `USDZWriter` |
| OBJ / ZIP | Model I/O; ZIP extracted (`ZipReader` + `Inflate`), MTL and textures alongside | `USDZWriter` → `models/imported.usdz` | MeshCore; sharing bundles OBJ + MTL + texture into `<name>-obj.zip` |
| GLB | `GLBReader` (without Draco / meshopt compression: shows "Not supported yet" card) | `USDZWriter` → `models/imported.usdz` | MeshCore |
| PLY | `PLYReader`: mesh or point cloud | mesh → USDZ; point cloud → `models/imported.ply` | MeshCore (point cloud — PLY only) |
| STL | `STLReader` | `USDZWriter` → `models/imported.usdz` | MeshCore (meshes only) |
| 3MF | — | — | MeshCore |
| Raw data | — | — | streaming ZIP of `capture/images` (`ZipFileWriter`), no camera poses yet for Object Capture |

An imported scan receives status `ready`, mode `object`, quality `onDevice`, `pipelineVersion = import-<format>`, and an optional manifest field `origin` (`imported`: filename, format, byte size; or `demo`). Older builds ignore this field. In Library, the card shows an "Imported" or "Demo" badge.

"Open in Lidarka" from Files, Mail, or AirDrop works via `CFBundleDocumentTypes` in `project.yml` (USDZ, OBJ, GLB, PLY, STL; `LSHandlerRank = Alternate`). GLB (`org.khronos.glb`) and 3MF (`org.3mf.3mf`) are declared under `UTImportedTypeDeclarations` because iOS does not define them natively.

## Editing: a new version, not an overwrite

```mermaid
sequenceDiagram
  participant U as User
  participant E as EditModel
  participant H as EditHistory
  participant L as ScanLibrary
  U->>E: crop / floor / scale
  E->>H: push(MeshEdit)
  E->>E: history.apply(to: source).compacted() — background
  U->>E: Undo / Redo
  E->>H: undo() / redo() → recompute
  U->>E: Done
  E->>E: USDZWriter.archive(result)
  E->>L: addModel(to:moving:entry:)
  L-->>U: models/on-device-2.usdz, pipelineVersion on-device-1+edit
```

- The source mesh is never mutated: every edit replays from the original mesh.
- Any cut that leaves no geometry is rejected and displays `"Nothing would be left"`.
- The new model becomes the current one (`currentModel` in `scan.json`), so Library, Viewer, and Export pick it up automatically; earlier versions remain available under Details › Model versions ([ai-cleanup](ai-cleanup.md#model-versions)). Dimensions and triangle count are recomputed, and accuracy is multiplied by the scale factor. The `+edit` suffix is appended at most once.

## Strings and accessibility

- All step 5 copy lives in a dedicated `Viewer` String Catalog (`App/Viewer/Viewer.xcstrings`, source `en`, translated to `uk` with plural forms), accessed through `ViewerL10n`. Every new string must be added to `ViewerL10n`, `ViewerL10n.all`, and the catalog, or `ViewerStringsTests` fails.
- The print-readiness status line in the Export sheet has its own `Export` table (`App/Export/Export.xcstrings`, `ExportL10n`, tested by `ExportStringsTests`) following the same convention.
- **VoiceOver:** the viewport is exposed as a single element with a summary (`"3D model “…” : size, mode"`). It is adjustable (30° rotation steps) and provides custom actions `"Zoom in"`, `"Zoom out"`, and `"Reset view"`. Crop handles are labeled (`"Left side"`, …), announce dimensions, and are adjustable. Import progress uses `updatesFrequently`, and save, import, and export completions post accessibility announcements.
- **Dynamic Type:** panels and sheets reflow up to AX5. At accessibility text sizes, the Viewer and Editor toolbars (`ActionBar`) show icons only, with labels available via Large Content Viewer.
- **Reduce Motion:** disables the entry turntable and animated camera transitions.

## Tests

| What | Where | Command |
|---|---|---|
| Readers, edits, floor detection, USDZ, raycast, `uniformScale` | `Packages/LidarkaCore/Tests/MeshCoreTests/` | `scripts/swift-linux.sh test` |
| `ScanOrigin`, `addScan`, `addModel` | `Packages/LidarkaCore/Tests/ScanCoreTests/` | same as above |
| Export pipeline on the demo vase, raw data, Model I/O ↔ `USDZWriter`, STL and demo import into a temp library, import error mapping, saving edits, orbit-camera math, license texts | `AppTests/ViewerExportTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |
| `Viewer` string catalog: en / uk, plural forms, placeholders | `AppTests/ViewerStringsTests.swift` | same as above |

## Deviations from the design

Screens are built from `design/lidarka-design-v1.pdf`: sections, order, copy (uk from the PDF, en alongside), and controls match the design. Everything that differs is listed below with its rationale.

| Screen (PDF page) | Deviation | Rationale |
|---|---|---|
| S16 Viewer (13) | No "Measure" or "Print" buttons and no "Accuracy" display mode | S18, S19, and accuracy maps are outside MVP step 5 (see "Limitations") |
| S16 Viewer (13) | "Back" uses the system navigation bar button | preserves the edge-swipe back gesture, VoiceOver behavior, and native iOS styling |
| S17 Edit (14) | Tools are limited to "Crop", "Floor", and "Scale"; "Slice" and "Align" are absent | not included in v1.0 |
| S17 Edit (14) | Handles appear only on camera-facing faces. From the design sheet's angle three handles are visible just as drawn; rotate the model to reach the opposite faces | handles on rear faces would overlay the model and intercept drag gestures |
| S17 Edit (14) | "Done" always saves a new version; there is no "Overwrite" option | prevents losing the original; old versions are removed when the scan is deleted |
| S17 Edit (14) | Icons: "Floor" uses SF Symbol `mountain.2`, "Scale" uses `arrow.up.left.and.arrow.down.right` (diagonal mirrored relative to the mockup) | SF Symbols lacks exact matches; custom icons are a separate task |
| S20 Export (15) | For Object Capture scans, the "Raw data" card subtitle reads `"Frames · ZIP, no camera poses yet"` instead of `"Frames + poses · COLMAP, Nerfstudio"`. Quick LiDAR scans use the design sheet text | Object Capture does not expose camera poses, so promising COLMAP / Nerfstudio for it would be misleading. Quick LiDAR does record poses ([quick-lidar § Raw data](quick-lidar.md#raw-data)). The component gallery renders the card with the design sheet text |
| S20 Export (15) | Preset icons use SF Symbols (`aqi.medium` for point cloud, `doc.text` for raw data) | same reason as the S17 icons |
| S21 AR | No custom sheet: uses system AR Quick Look | Apple does not allow customizing its UI. Only our "True scale" hint before first entry is custom |
| S28 Import (17) | "Format not supported" omits `.scan`: `"…GLB, PLY or STL."` | `.scan` / SPZ import is not in step 5, so we must not promise it |
| S28 Import (17) | "Try the viewer" card (demo vase) in an empty library | not shown on the design sheet; lets users open the viewer without scanning |
| S28 Import (17) | Uses a `cube` icon instead of an object photo on the import progress card | the thumbnail is only available once the file has been parsed |
| S25 Licenses (16) | Design sheet only showed the "Third-party licenses" row (after "Open source on GitHub", now "Source on GitHub"). The license list itself is a standard system list showing full license texts | there was no dedicated design sheet for the list. The "License" row now shows PolyForm Perimeter 1.0.1: the source code is public to read, not open source |

## Limitations

- **Not in v1.0:** "Measure" (S18), "Print" (S19), "Accuracy" mode, "Plane slice" with a rotation gizmo, "Align", two-point scaling, and three-finger undo.
- **"Done" always saves a new version.** There is no "Overwrite" button; older versions are deleted together with the scan.
- **AR** is available only for USDZ meshes; the button is disabled for point clouds.
- **ZIP** archives can only be opened through the file picker. "Open in Lidarka" does not register for `.zip`, otherwise Lidarka would appear as an option for every archive on the device.
- **"Open in Lidarka" during onboarding** is ignored: imports are handled by Library.
- **GLB files using Draco or meshopt compression** are not readable and display the "Not supported yet" card.
- **USDZ is written as text USDA** (≈55 B per triangle). Reducing detail is recommended for large scans.
- **Open edges after a cut** remain open in the saved model, and USDZ is single-sided (`doubleSided = 0`), so openings are invisible from the inside. Only the "3D printing" preset closes them, and only on the exported copy for STL and 3MF. Large or irregular holes are left open and counted in the status line ([export-formats § Print](export-formats.md#printing-watertight-model-printrepair)).
- **Raw data** for Object Capture scans contains only frames: that capture mode does not record camera poses for COLMAP / Nerfstudio, and the Export sheet states this explicitly. A Quick LiDAR ZIP includes keyframes, camera poses (Nerfstudio `transforms.json`, COLMAP `sparse/0`), and raw depth.
