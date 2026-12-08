# Mesh editing, floor removal, demo model (`MeshCore`)

Portable geometry for the viewer (S16), basic editing (S17), and export (S20). Code lives in `Packages/LidarkaCore/Sources/MeshCore`, depends only on Foundation, and runs tests on Linux (`scripts/swift-linux.sh test`). The Apple layer draws the mesh and displays the crop box and cutting plane, while MeshCore computes the actual edits. Export formats are described in [export-formats.md](export-formats.md).

## Non-destructive edits

The scan's source mesh is never modified. `EditHistory` stores a list of `MeshEdit` entries, and the result is always produced by replaying the applied edits on top of the source mesh. Undo and redo simply move the cursor.

```mermaid
flowchart LR
  SRC["source TriangleMesh<br/>(meters, Y-up)"] --> H["EditHistory.apply(to:)"]
  H -->|"edits[0..<cursor]"| E1[".crop(BoundingBox)"] --> E2[".cut(Plane)"] --> E3[".scale(factor:pivot:)"]
  E3 --> R["result → viewer, export"]
  U["undo / redo"] -.->|"cursor ∓ 1"| H
  P["push(edit)"] -.->|"drops undone edits"| H
```

| API | What it does |
|---|---|
| `Plane(normal:distance:)`, `Plane(normal:point:)`, `signedDistance(_:)` | plane `dot(n, p) = d`, normal is normalized. The positive side (the direction the normal points) is kept |
| `mesh.clipped(keeping: plane)` | Sutherland–Hodgman clipping per triangle. New vertices interpolate normals (with renormalization) and UVs and are shared by triangles on both sides of an edge. Copies of a vertex along a UV seam yield bitwise-identical cut points, so a welded mesh stays welded. A vertex lying directly on the plane becomes the cut point itself, avoiding sliver triangles. The cut is left open (uncapped), and unused vertices are dropped |
| `mesh.cropped(to: box)` | six plane clips against the box faces. An inverted box (`min > max`) produces an empty mesh |
| `mesh.scaled(by:about:)` | uniform scaling around a pivot point. A negative factor mirrors the mesh: triangle winding and normals flip so the surface still faces outward |
| `mesh.translated(by:)` | translates all vertices |
| `mesh.withComputedNormals()` | area-weighted smooth normals. Vertices sharing a position (UV seams) get a shared normal |
| `mesh.compacted()` | removes unused vertices, renumbering by first use |
| `MeshEdit` (`Codable`) | `.crop`, `.cut`, `.scale(factor:pivot:)`; `apply(to:)`. `BoundingBox` and `Plane` are also `Codable`: `{"min": [x, y, z], "max": [x, y, z]}` |
| `EditHistory` | `push`, `undo`, `redo`, `canUndo`, `canRedo`, `isEmpty`, `applied`, `apply(to:)` |

`NaN` or `∞` in a plane, scale factor, or translation returns the mesh unchanged.

## Floor: "Remove floor" (S17)

`FloorDetector.floorHeight(in:) -> Float?` finds the floor elevation beneath an object. The Apple layer then proposes `.cut(Plane(normal: [0, 1, 0], distance: floor + margin))`.

1. Triangles whose normal deviates from +Y by at most 15° and whose centroid lies in the bottom 30% of the height are accumulated into an area-weighted height histogram. Bin width is `height / 500`, clamped to 0.5…5 mm.
2. The densest triple of adjacent bins wins. The floor height is the area-weighted average centroid height of its triangles (so the answer is not quantized to bin centers).
3. It qualifies as a floor only if (a) its area is ≥ 2% of total surface area, (b) it spans ≥ 90% of the mesh extent along both X and Z, and (c) almost nothing sits below it: triangles below `max(2 mm, 3 bins)` total ≤ 10% of its area.

Condition (b) rejects the inner bottom of a cup or vase (it does not reach the outer wall), and (c) rejects an inner floor with an outer bottom underneath. When there is no floor (an Object Capture model, sphere, or demo vase), the result is `nil`. Tests: a sphere resting on a floor at −12.3 mm and a cube on a floor with ±1.5 mm noise are detected within < 1 mm error; a small square "pedestal", a plane tilted by 30°, a sphere, a cube, and the vase all return `nil`.

## Point cloud from a mesh (S20 "Point cloud")

`PointCloud(vertices: mesh, texture: RGBAImage?)` extracts mesh vertices as points:

- deduplicated positions (bitwise identical, so seam copies collapse into a single point), in order of first appearance;
- normals — normalized average of the copies' normals (if copies oppose and cancel out, the first copy's normal is used);
- colors — sampled from `texture` at the first copy's UV, when both UVs and `texture` are present.

`RGBAImage` holds 8-bit RGBA pixels in top-down row order (matching `CGContext`). `color(atUV:)` uses OBJ convention ((0, 0) at bottom-left) and performs bilinear sampling between pixel centers with edge repeat, matching the renderer.

## Demo model: "Try the viewer" (S04/S27)

`DemoModel.vase()` builds a ceramic vase procedurally in code so the app ships no binary assets: 246 mm tall, 144 mm at its widest point, open top with a 4 mm rim, closed 6 mm base. That is 31,104 triangles across 96 radial segments, with the profile defined by a cubic Hermite spline. The mesh is watertight: after welding by position, every edge belongs to exactly two triangles with opposite winding. Normals are smooth from the profile, and UVs map u around the circumference and v upward. The texture is a procedural glaze, `DemoModel.glaze()` (512 × 256): cream glaze with a shoulder band and speckles, and unglazed terracotta below a wavy line. It is encoded with `PNGEncoder` (material `glaze`). The output is byte-identical on every run.

`PNGEncoder.encode(_:)` writes an 8-bit PNG: RGB if all pixels are opaque, otherwise RGBA; filter 0, non-interlaced; zlib stored blocks (≤ 65,535 B), Adler-32, and per-chunk CRC-32. It is simple and deterministic, though uncompressed: ≈ 3 B per pixel for RGB and 4 for RGBA (the demo texture is 394 KB). Accordingly, it is used only for the demo model; scan textures are encoded by Apple's system encoders (JPEG/PNG). Python `zlib` decodes its output without error (CRCs and Adler-32 match).

## Limitations

- Cutting and cropping do not cap the opening: a saved model after a floor cut is open at the bottom. For printing, the "3D printing" export caps the cut on a copy of the model. It detects the cut plane directly from geometry because edit history is not persisted ([export-formats § Printing](export-formats.md#printing-watertight-model-printrepair)).
- The floor detector looks only for a horizontal plane at the bottom (Y-up, tilt ≤ 15°) and does not remove walls or a tilted tabletop.
- `withComputedNormals` smooths everything; sharp edges (like a cube) receive averaged corner normals.
