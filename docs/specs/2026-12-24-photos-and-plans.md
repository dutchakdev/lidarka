# Photos to 3D, true scale, and plans (1.1)

> 2026-12-24 · owner's request: improve what exists, and add the method that makes models and plans straight from photos. That method is **photogrammetry**. Design: [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), sheets 14 (S17 Edit), 18 (S18 Measure), 19 (S14 plan).

## One chain

```mermaid
flowchart LR
  P["Photos<br/>any camera, drone, old shots"] --> M["3D model<br/>PhotogrammetrySession, on the device"]
  L["LiDAR scans"] --> A
  I["Imported models"] --> A
  M --> A["Align<br/>3 points on the floor"]
  A --> S["Scale<br/>2 points + a tape reading"]
  S --> PL["Plan<br/>top · front · side"]
  PL --> X["PDF to scale · PNG · DXF"]
```

A model from photos has no real size (Apple: *"RealityKit can also create objects from images without depth data, but you may have to scale the object"*) and may stand at an angle. So photos ship together with the two editor tools that fix that; without them a plan from photos would be wrong.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Where it runs | Only where `PhotogrammetrySession.isSupported`, asked at run time | Apple: "select iOS devices with LiDAR capabilities". The entry is visible on every device and says why when it can't run: nothing appears or disappears silently |
| Detail | `.reduced` | The only detail in the iOS SDK (27.2) |
| Object or place | The person picks. Object: masking on. Place (facade, room, terrain): masking off, `ignoreBoundingBox` on | Masking keeps one subject per frame and would cut a facade away |
| Number of photos | At least 10, 20 or more recommended, at most the session's own limit | Fewer rarely overlap enough |
| Photo access | System picker and Files, no permission | The app never sees the library; "Data Not Collected" stays true |
| Size until it is set | `ModelEntry.scale = unknown`: no millimetres anywhere, "Size not set" instead | P7, honesty |
| Scale | Two points on the surface and the real distance; the shown distance also works as a ruler | S17 "known distance", S18 |
| Align | Three points on the floor, or 90° turns | Photos carry no reliable "down" |
| Plan | From any mesh: an orthographic picture, the outline, the cut at a chosen height, overall sizes; the floor area only when the cut closes round a room | One tool for scans, photos and imports; the RoomPlan "Room" mode stays separate |
| DXF | R12, 1 unit = 1 mm, layers `SECTION`, `OUTLINE`, `DIMENSIONS` | Opens everywhere. Without a known size the export says so |

## Checked so far

- **Photos to a model on the build Mac** (the same `PhotogrammetrySession`, `.reduced`, "place" settings): 11 photos of a castle facade, 38 s, 25,000 triangles. The facade, the roof and the wall's cut come out right; the sky becomes a surface behind the roof, so a place needs a crop.
- **DXF** opens in `ezdxf` without a single audit error.

## Not in this step

~~A guided photo camera~~ (done the same day: [2026-12-24-photo-camera](2026-12-24-photo-camera.md)), several plans on one sheet, doors and windows as objects, a slice tool with a gizmo, IFC/RVT, splats. The [quick plan](../02-product-plan.md#quick-plan) (RoomPlan or drawing by hand) is still a separate idea.

## To check on a real iPhone

Time and memory for 50, 100 and 200 photos; a facade and a room as "place"; the error of a plan after two-point scale against a tape.
