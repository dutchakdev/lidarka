# Export: formats, units, presets (`MeshCore`)

The portable export core lives in `Packages/LidarkaCore/Sources/MeshCore`. It depends only on Foundation and vendored meshoptimizer, so it builds and tests on Linux (`scripts/swift-linux.sh test`). The Apple layer (step 5, design sheet 15, screen S20) does three things: loads the scan's USDZ into a `TriangleMesh`, downscales the texture if needed, calls `MeshExporter.export`, and hands the files to the share sheet or Files. MeshCore writes all six formats, including USDZ, so output is identical on iOS 26 and 27 and verified on Linux. Mesh editing before export (crop, floor cut, scale) is documented in [mesh-editing.md](mesh-editing.md).

```mermaid
flowchart LR
  U["scan model.usdz"] -->|"Apple layer: Model I/O"| M["TriangleMesh<br/>meters · Y-up<br/>normals · UV · MeshMaterial"]
  M -->|"MeshSimplifier.welded"| W["welded mesh"]
  W --> E["MeshExporter.export"]
  E -->|"targetTriangleCount"| S["MeshSimplifier<br/>(meshoptimizer)"]
  S --> T["ExportTransform<br/>center → axis → units"]
  E -->|"no decimation"| T
  T --> F["OBJ · PLY · GLB · 3MF · STL · USDZ"]
  F --> X["[ExportFile]: name + bytes"]
  X -->|"Apple layer"| SH["Share · Files · AirDrop"]
  W -.->|"MeshStatistics"| EST["ExportSizeEstimator<br/>'120,000 ▲ · 11.2 MB'"]
```

## Quick start (for step 5)

```swift
import MeshCore

// 1. After loading USDZ, weld vertices once (Model I/O often returns per-corner vertices).
let mesh = MeshSimplifier.welded(try TriangleMesh(
    positions: positions, indices: indices, normals: normals, uvs: uvs,
    material: MeshMaterial(name: "scan", baseColorTexture: try MeshTexture(encoded: jpegData))))

// 2. Export sheet: preset → options → live readout.
let preset = ExportPreset.print3D
var options = preset.defaultOptions                  // mm, Z-up, centered at origin
options.targetTriangleCount = 120_000                // "Detail" slider
let stats = MeshStatistics(mesh)                     // retain while the slider moves
let bytes = ExportSizeEstimator.bytes(for: stats, format: .threeMF, options: options, title: "Керамічна ваза")

// 3. "Share".
let files = try MeshExporter.export(mesh, format: .threeMF, options: options, title: "Керамічна ваза")
// [keramichna-vaza.3mf] — write to a temporary directory and pass to UIActivityViewController
```

MeshCore does not apply texture sizing (`options.textureSize`) because it does not decode pixels. The Apple layer resizes the image to `TextureSize.targetPixelSize(width:height:)` and places the new bytes into `MeshMaterial` before calling `export`.

## Coordinate system and units

- **Input** — capture space: **meters, Y-up, right-handed** (ARKit, USD, glTF). Triangles are wound counter-clockwise when viewed from outside.
- **UV** — OBJ/USD convention: (0, 0) is the bottom-left corner of the image, with v increasing upward. The GLB writer flips v itself (`1 − v`), since glTF places the origin at the top.
- **`ExportTransform`** is applied in this order: translation (if "Centre at origin" is enabled, the bbox center moves to 0), axis rotation, scaling to target units.
- **Y → Z** — a +90° rotation around X: `(x, y, z) → (x, −z, y)`. The old "up" (+Y) becomes +Z, and the old "front" (+Z, toward the viewer) becomes −Y, which matches Blender's "front". The rotation preserves handedness, so triangle winding and normals remain valid without flipping.
- **Units** (`ExportUnit`, raw values matching the `units` setting): `mm` ×1000, `cm` ×100, `m` ×1, `in` ×1/0.0254. Text formats write coordinates to ~1 µm precision (m: 6 digits, cm: 4, mm: 3, inches: 5) with trailing zeros stripped. Numbers are formatted identically on all platforms and in all locales, making output byte-deterministic.

Some formats lock units or up-axis. `ExportOptions.resolved(for:)` substitutes those values, and the UI displays them while disabling the corresponding controls:

| Format | Units | Axis | Why |
|---|---|---|---|
| GLB | meters | Y | required by the glTF 2.0 specification |
| USDZ | meters | Y | AR Quick Look displays the model at 1:1 scale |
| 3MF | user choice (`unit` attribute) | Z | the 3MF print volume is Z-up |
| OBJ · STL · PLY | user choice | user choice | the format has no unit or axis metadata |

## Formats

| Format | Files | Contents | Notes |
|---|---|---|---|
| **OBJ** | `<name>.obj` + `<name>.mtl` + `<name>-texture.jpg/png` | `v` / `vt` / `vn`, `usemtl`, `f v/vt/vn` (shared index) | MTL: diffuse material (`Kd 1 1 1`, `Ks 0 0 0`, `illum 1`) with `map_Kd`. Files reference each other by relative filenames, so they live side by side. Without a material, produces a single `.obj` |
| **PLY** | `<name>.ply` | binary little-endian 1.0: `x y z`, `nx ny nz` (when present), `red green blue` (point cloud), faces `list uchar uint vertex_indices` | header comments state units and up-axis. UV and texture are omitted: PLY here is a raw geometry format |
| **GLB** | `<name>.glb` | glTF 2.0 binary: POSITION (with min/max), NORMAL, TEXCOORD_0, UInt32 indices, `pbrMetallicRoughness` (metallic 0, roughness 1) with embedded `baseColorTexture`, `asset.generator = "Lidarka"` | every bufferView is 4-byte aligned; JSON is padded with spaces, BIN with zeros. Node name is the scan title (UTF-8) |
| **3MF** | `<name>.3mf` | ZIP (OPC): `[Content_Types].xml`, `_rels/.rels`, `3D/3dmodel.model` with `unit`, one object, and one build item | core specification only: geometry without color or textures. Vertices are welded by position before writing so a closed scan arrives manifold in the slicer. Triangles with repeated vertices are dropped (forbidden by the spec) |
| **STL** | `<name>.stl` | binary: 80-byte header, count, 50 bytes per triangle | face normal is computed from vertex positions. Unavailable for point clouds |
| **USDZ** | `<name>.usdz` | ZIP of stored entries, each entry's data 64-byte aligned: `<name>.usda` (root layer, first in the package) + `<name>-texture.png/jpg`. Layer: `metersPerUnit = 1`, `upAxis = "Y"`, `defaultPrim`; `Xform` (kind `component`) → `Mesh` (points, faceVertexCounts/Indices, per-vertex normals and `primvars:st`, extent, `subdivisionScheme = "none"`) → `Materials/<material>`: `UsdPreviewSurface` (metallic 0, roughness 1) ← `UsdUVTexture` (sRGB, repeat) ← `UsdPrimvarReader_float2` (`st`) | `USDZWriter`, zero Apple frameworks. The scan title goes into `doc`; prim names are sanitized identifiers (`keramichna_vaza`). Without a texture, uses grey `diffuseColor` (0.75). Numbers match OBJ: ~1 µm, deterministic. Padding uses extra field `0x1986`, as in OpenUSD |

A point cloud (`PointCloud`: positions, optional sRGB colors and normals) exports to PLY only. For all other formats, `MeshExporter` throws `ExportError.formatNeedsMesh(format)`, and the export sheet disables those chips with a note that STL, 3MF, and other mesh formats require a mesh while point clouds export as PLY.

`ZipArchive.stored(_:alignment:)` (stored entries + CRC-32, deterministic timestamps 1980-01-01; `alignment: 64` for USDZ, unaligned by default) is also exposed directly so OBJ+MTL+texture can be bundled into a single file.

### File types (UTI)

| Format | `typeIdentifier` | MIME |
|---|---|---|
| USDZ | `com.pixar.universal-scene-description-mobile` | `model/vnd.usdz+zip` |
| GLB | `org.khronos.glb` * | `model/gltf-binary` |
| OBJ | `public.geometry-definition-format` | `model/obj` |
| STL | `public.standard-tesselated-geometry-format` | `model/stl` |
| 3MF | `org.3mf.3mf` * | `model/3mf` |
| PLY | `public.polygon-file-format` | `application/octet-stream` |

\* The system does not declare these types, so the app declares them in `UTImportedTypeDeclarations` (`project.yml` → Info.plist) with these identifiers, extensions, and MIME types. `TypeIdentifierTests` (Apple platforms only) verifies that USDZ, OBJ, STL, and PLY match the system-declared types. For GLB and 3MF it only logs what it finds, as that depends on installed apps. On the build Mac it found `org.khronos.glb` (which we adopted) and `com.shapr3d.3d-manufacturing.3mf` (a third-party app's type, so we keep our own).

## Presets (S20)

| `ExportPreset` | Card | Formats (first is default) | Default options |
|---|---|---|---|
| `print3D` | 3D printing | 3MF · STL | mm, Z, center, texture — N/A |
| `arWeb` | AR and web | USDZ + GLB | m, Y, center, 2K texture |
| `gameEditor` | Game, 3D editor | GLB · OBJ + textures | m, Y, center, 4K texture |
| `pointCloud` | Point cloud | PLY | m, Z, center |
| `rawData` | Raw data | — (frames + poses, COLMAP / Nerfstudio — separate export, not MeshCore) | — |

Preset raw values (`print`, `ar-web`, `game`, `point-cloud`, `raw`) are stored in the `export.preset` setting. The UI may overlay the user's global units preference on top of the preset defaults.

## Printing: watertight model (`PrintRepair`)

A slicer (PrusaSlicer, Bambu Studio, Cura, OrcaSlicer) reliably prints only a **watertight** (closed) model. That means four things: no holes in the surface; every edge is shared by exactly two triangles; adjacent faces point the same way, outward; and volume is positive.

A scan is almost never watertight out of the box:
- the bottom resting on the table is never seen by the camera;
- "Floor" and cropping leave an open cut;
- hard-to-reach crevices leave holes.

Therefore, the "3D printing" preset closes a **copy** of the model before writing STL or 3MF. The saved scan is untouched: the viewer, other formats, and subsequent exports see it exactly as it was. Units and axes stay the same as without closing: mm, Z-up, 1:1.

```mermaid
flowchart LR
  M["saved model"] --> W["weld positions<br/>(UV seams → single vertex)"]
  W --> C["remove degenerate<br/>and duplicate triangles"]
  C --> O["orient faces consistently"]
  O --> H{"each boundary loop"}
  H -->|"flat: Floor, Crop"| CAP["flat cap"]
  H -->|"crop corner"| CORNER["cap on each face"]
  H -->|"small hole"| FILL["patch"]
  H -->|"open bottom"| BOTTOM["bottom cap"]
  H -->|"large or curved"| LEFT["left open<br/>and counted"]
  CAP & CORNER & FILL & BOTTOM & LEFT --> OUT["faces outward, volume > 0"]
  OUT --> D["Detail: simplify<br/>and close again"]
  D --> F["3MF · STL"]
  OUT -.-> L["status line in export sheet"]
```

### What gets closed

| Hole | How it is recognized | How it is closed |
|---|---|---|
| "Floor" or crop cut | the loop lies in a plane: deviation ≤ 5 µm, and for large loops ≤ 1e-5 of their span. Coplanar loops are processed together | flat cap. A loop nested inside another becomes a cutout in the cap: a sliced pipe closes as an annulus |
| Crop corner | the loop lies on two or three faces of the crop box | two faces: a separate cap on each face meeting along the shared crease. Three faces: a single oblique cap |
| Small hole | perimeter ≤ 15% of the model bounding-box diagonal and ≤ 2,000 edges | patch in the hole's plane. If the projected hole self-intersects, a minimum-area patch is built instead (up to 200 vertices) |
| Uncut open bottom | loop is nearly horizontal (≤ 30°), sits at the bottom of the model, and deviates from a plane by ≤ max(3 mm, 3% of its span) | flat downward cap. If a piece of mesh already occupies that plane (a leftover table surface in the scan), no cap is added so it is not duplicated |

No new vertices are added, so the cap stitches cleanly to the boundary. Slicing across flat mesh quads places a vertex on every diagonal, nearly collinear with its neighbors; a triangle formed on three such vertices can collapse to a line when converted to millimeters and be rejected by a slicer. Triangulation therefore defers nearly collinear vertices until last.

### Line in the export sheet

While the copy is being prepared, the sheet shows `"Checking the model for printing…"`. Afterward, a single status line appears:

| Line | When |
|---|---|
| `"The model is closed and ready to print."` | the model was already watertight |
| `"N holes closed — the model is ready to print."` | all holes were closed |
| `"N holes left — the slicer may not print it"` | something remained open. Hint: if a hole is at the bottom — `"The bottom is open: cut it flat in Edit → Floor, and the export closes the cut."`; otherwise — `"Rescan those spots or repair the model in your slicer."` |
| `"Some edges join three or more triangles — the slicer may not print it"` | no holes remain, but the mesh has non-manifold spots |

The status line is computed at full detail. If the "Detail" slider decimates the model, the simplified copy is closed again, and after export the line reflects what was actually written to the file.

### If holes remain

1. **Hole on the bottom.** Open "Edit" → "Floor" and cut slightly above the ragged edge. Export will cap the flat cut.
2. **Large hole on the side.** Rescan that area: patching a hole that big would be guessing the shape.
3. **Or repair the model in a slicer or 3D editor**: most include automatic mesh repair.

### Limitations

- Large (over 15% of the diagonal) and curved side holes are not closed. They remain open, and the sheet reports their count.
- Caps are always flat. A cut across an uneven surface is closed only if it qualifies as a "small hole" or an "open bottom".
- Self-intersections (two parts of a scan passing through each other) are not detected. Slicers usually union them automatically.
- A closed shell nested inside another is treated as an internal cavity and stays inward-facing. Nesting is determined by bounding box.
- Wall thickness is not checked: a scanned wall may be thinner than the printer nozzle.

### API and performance

```swift
let report = MeshTopology.check(mesh)          // boundaryEdges, boundaryLoops, nonManifoldEdges, …, isPrintable
let closed = PrintRepair.close(mesh)           // .mesh, .report, .cappedLoops, .filledHoles, .remainingHoles
let written = PrintRepair.prepared(closed, targetTriangles: 120_000)  // "Detail" slider
```

Both passes are linear: welding uses a spatial hash grid, edge matching uses counting sort. Caps are triangulated by grid-accelerated ear clipping (`PolygonTriangulation`); the same algorithm patches wall holes in `SpaceHoles` (FusionCore).

Sample measurement: a 929,338-triangle sphere with a cut producing 83 loops (Linux, Docker, release) checks in 0.09 s and closes in 0.22 s. In debug this takes 1.7–2 s and 3.9–4.3 s.

Tests:
- `MeshTopologyTests`, `PolygonTriangulationTests`, `PrintRepairTests` (Linux and Mac).
- `printPresetFilesAreClosed` reads back STL and 3MF across nine scenes: sphere, cube, cylinder, pipe, and demo vase with a cut, crop corner, small holes, open bottom, and large hole. Every closed case has 0 boundary and 0 non-manifold edges, positive volume, and the exact triangle count of the closed copy. The large hole stays open and is counted.
- `aMillionTrianglesClose` (`.heavy` tag, Linux only).
- In the app: `PrintExportTests` (the pipeline writes the closed copy, including after slider decimation) and `ExportStringsTests`.

## Filenames

`ExportFileName.make(from:)` converts a scan title into a safe filename: `"Керамічна ваза"` → `keramichna-vaza`.

- Ukrainian is transliterated according to the official table (Cabinet of Ministers of Ukraine Resolution No. 55 of 2010-01-27). `Є`, `Ї`, `Й`, `Ю`, `Я` at the start of a word produce `Ye`, `Yi`, `Y`, `Yu`, `Ya`, and in other positions `ie`, `i`, `i`, `iu`, `ia`. `"зг"` → `zgh`. `Ь` and apostrophes (`'`, `’`, `ʼ`) are dropped, and an apostrophe does not start a new word: `"Знам'янка"` → `znamianka`.
- Letters exclusive to the Russian alphabet: `ё` → `yo`, `ъ` → dropped, `ы` → `y`, `э` → `e`. All other Cyrillic letters follow the Ukrainian table (`и` → `y`).
- Latin characters lose diacritics (`é` → `e`). Everything else (spaces, punctuation, emoji) becomes a hyphen.
- Result: `[a-z0-9-]` only, no leading/trailing or doubled hyphens, up to 64 characters (trimmed on a word boundary). Windows reserved device names (`con`, `nul`, `com1`…) receive a `-scan` suffix. An empty result becomes `scan`. The function is idempotent.
- `make(from:format:)` appends the extension: `keramichna-vaza.usdz`. An OBJ texture is named `<name>-texture.<png|jpg>`.

## Size estimation

`ExportSizeEstimator.bytes(for:format:options:title:)` sums the byte sizes of all export files from a `MeshStatistics`. The struct is lightweight, so it can be retained and recalculated on every slider tick. When `options.targetTriangleCount` is set, the vertex count scales proportionally to the triangle count.

- **STL, PLY** — exact calculation from the same constants used by the writers.
- **GLB** — exact binary buffer size plus an approximate JSON chunk (±a few hundred bytes).
- **OBJ, 3MF, USDZ** — formatted number lengths are derived from the bbox in target units, assuming coordinates are uniformly distributed within the bbox. For a sphere surface this is exact (Archimedes' theorem), and scans are close to it. 3MF accounts for position welding (`V ≈ T/2 + 2`). For USDZ, the static layer boilerplate comes from the same templates as `USDZWriter`, plus ZIP headers and average alignment padding.
- **Texture** — encoded file size; scaled by area for a smaller `textureSize`.

Accuracy on a test "scan" (bumpy sphere, 39,600 ▲, 20,301 vertices, normals, UV with a seam, 1.5 MB texture):

| Format | full detail (mm/m/in, centered and uncentered) | 20,000 ▲ | 5,000 ▲ |
|---|---|---|---|
| STL | 0% | 0% | 0% |
| PLY | 0% | −1% | −6% |
| GLB | 0% | −0.3% | −0.7% |
| OBJ | +3.3…+3.4% | +2.3% | +0.1% |
| 3MF | −0.1…+0.2% | +0.1% | +0.4% |
| USDZ | +2.8…+3.1% | +1.6% | −0.3% |

Tests require ±10%. For PLY and GLB, heavy decimation slightly underestimates size because UV seams simplify less aggressively than interior surfaces, leaving proportionally more vertices. 3MF does not suffer from this because it welds vertices by position. Golden tests pass on both Linux x86_64 and the iOS simulator (arm64), confirming byte-for-byte identical output on both platforms.

## Decimation ("Detail" slider)

`MeshSimplifier` wraps **meshoptimizer** 1.3 (MIT), vendored in `Sources/CMeshOptimizer`.

1. `welded(_:)` merges bitwise-identical vertices (position + normal + UV) and removes unused ones. Without this, a per-corner mesh has no connectivity.
2. `simplify(_:targetTriangles:options:)` collapses edges by quadric error. Normals (weight 0.5) and UVs (weighted by inverse average triangle UV area, per meshoptimizer's recommendation) are part of the error metric. **UV seams are preserved**: a seam vertex is stored twice (same position, different UVs), and meshoptimizer only collapses such vertices along the seam, never across it. A unit test checks that no triangle crosses a seam after decimation.
3. Triangles are reordered for the GPU vertex cache, and unused vertices are discarded.

`Options`: `maxRelativeError` (`nil` means uncapped, since the slider requests a triangle count), `lockBorder` (keep hole and cut boundaries fixed), `pruneSmallParts` (allow dropping tiny disconnected components). The result reports `relativeError` as a fraction of mesh extent. The target count may not be reached if topology prevents further collapses or the error limit triggers. `simplify(_:targetPoints:)` thins a point cloud on a spatial grid (accounting for color), so the resulting point count is at or slightly below the target.

**Why a C interface instead of Swift–C++ interop.** The `CMeshOptimizer` target compiles as C++, while Swift imports `meshoptimizer.h` as a C module (the header uses `extern "C"`). Swift C++ interop is "contagious": every module importing MeshCore — including the app target — would have to enable C++ interop. Using the C interface requires no flags anywhere, and SwiftPM and Xcode link the C++ standard library automatically.

## Readers (import)

Portable readers for import (S28) and the viewer: they open both our own exports and files from other tools. Coordinates are returned verbatim as stored in the file. glTF specifies meters and Y-up, whereas STL, PLY, and OBJ carry no units, so the app decides scaling. USDZ and OBJ are read by the Apple layer (Model I/O).

| API | What it reads | What it returns |
|---|---|---|
| `GLBReader.read(_:) -> TriangleMesh` | glTF 2.0 binary. Reads every triangle primitive from the default scene's node tree; if no scene is specified, traverses all root nodes. Node transforms (`matrix` or TRS, down the entire hierarchy) are baked into positions, and into normals via inverse-transpose. Mirrored transforms flip winding back to counter-clockwise. Modes 4 (triangles), 5 (strip), and 6 (fan); u8/u16/u32 indices or non-indexed; `byteStride` and accessor byte offsets; `TEXCOORD_0` as float or normalized u8/u16, with v flipped back to OBJ convention. Buffers from BIN chunk or `data:` URI (base64) | material: when all primitives share one material, its name and base-color texture (PNG or JPEG from a bufferView or `data:` URI); when materials differ, the first material's name without texture. Normals and UVs are kept only if present on all primitives |
| `STLReader.read(_:) -> TriangleMesh` | binary is recognized by file size (84 + 50 · n), even when the header starts with `solid`; trailing bytes after the triangles are tolerated. ASCII: arbitrary case and whitespace, multiple `solid` blocks in one file, polygons with more than three vertices are fan-triangulated | non-indexed mesh, 3 vertices per triangle. Face normals are recomputed from positions (normals stored in STL files are frequently zero). Degenerate triangles and triangles containing NaN are discarded |
| `PLYReader.read(_:) -> ImportedGeometry` | `ascii`, `binary_little_endian`, `binary_big_endian` 1.0; all scalar types and aliases (`int8`…`float64`). Vertices: `x y z`, `nx ny nz`, `red green blue` (integers 0–255, 16-bit scaled down, floats 0–1), UV as `s t`, `u v`, or `texture_u texture_v`. Faces: `vertex_indices` or `vertex_index` list of any integer type, polygons fan-triangulated. Unknown elements and properties, including lists, are skipped in every encoding | has faces → `.mesh` (vertex colors are dropped: `TriangleMesh` has no vertex color); no faces → `.pointCloud` with colors and normals. Points with NaN are discarded |
| `ZipReader` | `entries(in:)` reads the central directory; EOCD is searched from the end, so archive comments do not interfere. `contents(of:in:)` returns stored or deflate entries and verifies CRC-32. For entries with a data descriptor (bit 3), sizes come from the central directory. `safeRelativePath(_:)` returns `nil` for absolute paths, `..`, `\`, empty components, and `C:` drive prefixes | filenames decoded as UTF-8 |
| `Inflate.decompress(_:expectedSize:)` | raw DEFLATE (RFC 1951) without zlib wrapper: stored, fixed, and dynamic Huffman blocks. Output is capped at `expectedSize` (zip-bomb defense), or 4 GiB if omitted | |

**Errors** (`ModelReadError`):
- `unrecognizedFormat` — the file is not in this format;
- `malformed("…")` — truncated or inconsistent file; the string is a stable English reason for logs, not UI copy;
- `unsupported("…")` — `draco`, `meshopt`, `quantization`, `sparse`, `external-buffer`, `gltf-version-1`, `points`, `lines`, `ply-encoding`, `zip64`, `zip-multi-disk`, `zip-encrypted`, `zip-method-<n>`, `too-many-vertices`;
- `empty` — contains zero triangles (or points).

**Robustness.** Every read performs bounds checks, so corrupt files return an error instead of crashing. Header counts (PLY vertices, glTF accessor `count`) never reserve more memory than the file itself can hold. Linux tests (`GLBReaderTests`, `STLReaderTests`, `PLYReaderTests`, `ZipReaderTests`, `InflateTests`) cover:
- round-trips of our own writers (GLB, STL, PLY, ZIP);
- hand-crafted third-party files: ASCII PLY with quads, CRLF, and extra elements; big-endian PLY with `double` and `int` list counts; ASCII STL; GLB with u16 indices, TRS hierarchy, interleaved `byteStride`, and normalized UVs; Draco in `extensionsRequired`;
- Python 3 `zlib` / `zipfile` fixtures: stored, fixed, and dynamic blocks, back-references at distance 32,133 bytes, data descriptors, UTF-8 filenames;
- fuzzing: every prefix of valid files and bit-flipped bytes.

A 250,000-triangle binary STL reads in under one second even in a debug build.

**Limitations.** glTF: `TEXCOORD_0` and base color only. Textures with `texCoord` ≠ 0, `KHR_texture_transform`, animations, skins, and morph targets are ignored; `.gltf` with external files is not read; WebP and KTX2 textures are skipped. PLY: per-corner UVs (`texcoord` lists from MeshLab) and mesh vertex colors are not read. ZIP: ZIP64, encryption, and compression methods other than stored and deflate are unsupported. CP437 filenames with non-ASCII bytes decode with replacement characters; `__MACOSX/` metadata entries are filtered out by the app layer.

## Verification

- **MeshCore tests** (Swift Testing, `scripts/swift-linux.sh test`, and `remote-xcode run test` on Mac) parse the output of every writer using independent readers in `Tests/MeshCoreTests/Readers.swift`: OBJ line-by-line; PLY header and binary payload; GLB header, JSON chunk via `JSONSerialization`, BIN chunk, min/max, alignment; 3MF ZIP central directory, per-entry CRC, XML via `XMLParser`; USDZ entry order (`.usda` first), 64-byte data alignment per entry (checked from local headers), CRC, layer prims and attributes, arrays read back into a mesh, texture present only with UVs. The PNG encoder is verified by an independent decoder (chunks, CRC, zlib header, stored blocks, Adler-32).
- **Golden files**: a cube in every format (`Tests/MeshCoreTests/Golden/`) is compared byte-for-byte. When an output change is intentional, regenerate golden files and inspect the diff:

  ```sh
  docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e LK_UPDATE_GOLDEN=1 \
    -v "$PWD/Packages/LidarkaCore:/work" -w /work swift:6.4.2 \
    swift test --scratch-path /work/.build/linux --filter GoldenFileTests
  ```

- **External validators.** With `LK_EXPORT_SAMPLES=/work/.build/samples`, tests write sample files (cube, textured sphere at full detail and decimated to 2,000 ▲, and demo vase) into `Packages/LidarkaCore/.build/samples`. Results as of 2026-12-05:

  | Check | Result |
  |---|---|
  | Khronos glTF-Validator 2.0.0-dev.3.10 (npm `gltf-validator`) on `cube.glb`, `sphere-full.glb`, `sphere-2000.glb` | 0 errors, 0 warnings, 0 info, 0 hints |
  | `unzip -t` on all `.3mf` | No errors |
  | lib3mf 2.5.0, strict mode, on all `.3mf` | reads with zero warnings; units match; `IsManifoldAndOriented` = true |
  | trimesh: OBJ, PLY, STL, GLB | all load; dimensions match; OBJ and GLB textures are picked up |
  | Pixar `UsdUtils.ComplianceChecker(arkit=True)` (same check as `usdchecker --arkit`) on `cube.usdz`, `sphere-full.usdz`, `sphere-2000.usdz`, `demo-vase.usdz` | 0 errors, 0 warnings, 0 failed checks |
  | OpenUSD UsdValidation (usd-core 26.11): all validators in Core, Geom, Shade (including `ShaderSdrCompliance`), Utils/Usdz (`UsdzPackageValidator`, `RootPackageValidator`, `FileExtensionValidator`), Skel, Lux, Media | 0 issues |
  | `Usd.Stage.Open` + read-back | `metersPerUnit` 1, `upAxis` Y, `kind` component, all faces are triangles, `extent` matches computed bounds, material bound, texture resolves inside the package |
  | Negative control: the same cube repacked by Python `zipfile` (stored, unaligned) | both checkers flag `ByteAlignment` / `ByteMisalignment` — confirming the check is real |
  | Python `zlib` on `demo-vase-texture.png` (`PNGEncoder` output) | all chunk CRCs and Adler-32 match; 512 × 256 RGB, 393,472 scanline bytes |

  How to reproduce the USDZ check. The `usd-core` 24.11 wheel still ships `ComplianceChecker` but omits the `usdShaders` plugin, so `ShaderPropertyTypeConformanceChecker` always fails with "invalid shader node". Version 26.11 includes the plugin but removed `ComplianceChecker` in favor of UsdValidation. Running the 24.11 checker (pure Python, `pxr/UsdUtils/complianceChecker.py`) on top of 26.11 works with two rename shims (`Usd.ZipFile` → `Sdf.ZipFile`, `Sdr.ShaderNode.GetInputNames` / `GetInput` → `GetShaderInputNames` / `GetShaderInput`):

  ```python
  # pip install usd-core==26.11; complianceChecker.py copied from usd-core==24.11
  from pxr import Usd, Sdf, Sdr, UsdValidation
  Usd.ZipFile = Sdf.ZipFile
  Sdr.ShaderNode.GetInputNames = Sdr.ShaderNode.GetShaderInputNames
  Sdr.ShaderNode.GetInput = Sdr.ShaderNode.GetShaderInput
  from complianceChecker import ComplianceChecker
  checker = ComplianceChecker(arkit=True)
  checker.CheckCompliance("cube.usdz")          # GetErrors(), GetWarnings(), GetFailedChecks()
  context = UsdValidation.ValidationContext(keywords=["UsdCoreValidators", "UsdGeomValidators",
      "UsdShadeValidators", "UsdUtilsValidators", "UsdzValidators", "UsdSkelValidators",
      "UsdLuxValidators", "UsdMediaValidators"])
  errors = context.Validate(Usd.Stage.Open("cube.usdz"))
  ```

  Final verification is AR Quick Look on a physical device (step 5).

## Limitations

- One material per mesh and base color only. Normal/roughness maps are not written.
- USDZ embeds a text layer (USDA) rather than binary USDC: ≈ 55 B per triangle without texture (demo vase, 31,104 ▲ → 1.7 MB layer), estimated ~2× larger than USDC and slower to parse than binary. For scans with hundreds of thousands of triangles, use decimation (the slider) or add a USDC writer later. The ZIP is uncompressed, as required by USDZ.
- USDZ: `doubleSided = 0` — open edges (an uncapped cut) are invisible from the inside. Untextured meshes get 0.75 grey; vertex colors (point clouds) are not written to USDZ.
- 3MF uses the core specification without the Materials extension, so there is no color or texture. Its ZIP uses uncompressed stored entries, making `.3mf` files roughly 3–5× larger than necessary (≈ 65 B per triangle). Future improvement: vendor deflate (`miniz`, MIT).
- Textured OBJ consists of three files. The share sheet must pass them together, or the Apple layer can bundle them via `ZipArchive.stored`.
- PLY meshes do not include UVs or textures.
- GLB, individual ZIP entries, and total ZIP size are capped at 4 GiB (no ZIP64), and ZIP archives at 65,535 entries (`ExportError.fileTooLarge`).
- An empty mesh (0 triangles after decimation) throws `ExportError.emptyMesh`.

## Third-party code and licenses

| Component | Version | License | Location |
|---|---|---|---|
| meshoptimizer | 1.3 (tag `v1.3`, commit `9e1f07b`) | MIT | `Packages/LidarkaCore/Sources/CMeshOptimizer/` — unmodified copy of upstream `src/`, `LICENSE.md`, `VENDORED.md` (source and update steps) |

Only the five files called by `MeshSimplifier` are compiled: `allocator`, `indexgenerator`, `simplifier`, `vcacheoptimizer`, `vfetchoptimizer` (`sources:` in `Package.swift`). The remaining files stay untouched so updates are a plain copy. If Swift starts calling another function, add its file to `sources:` (a linker error will catch any omission).

The full license text lives in [`THIRD_PARTY_NOTICES.md`](../../THIRD_PARTY_NOTICES.md). There are no other dependencies: all writers, ZIP, and CRC-32 are written from scratch. The dependency policy (MIT/BSD/Apache/zlib only; no GPL/LGPL/CGAL) is described in [02 · Product plan, §9.1](../02-product-plan.md).
