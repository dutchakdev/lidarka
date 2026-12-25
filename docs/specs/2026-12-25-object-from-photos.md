# A better object from photos, a choice of camera (1.2)

> 2026-12-25 · owner's request after 1.1.0 on an iPhone 18 Pro Max: "the object's quality is very poor, it can surely be better" and "add a choice of camera".

## What went wrong

Twenty photos of a nail polish bottle, 8 cm tall, on a full table. Taken apart on a Mac with the same `PhotogrammetrySession`:

| Cause | What it did |
|---|---|
| The session's own masking kept the whole table | A model 32 × 7 × 28 cm; the bottle, 3% of the frame, got a few hundred triangles and lost its top |
| The main camera at arm's length | The bottle took a third of the frame's height |
| The camera shot what the phone pointed at, not the thing | In 2 of 20 photos the bottle was beside the middle or out of the frame; in one the focus was behind it |
| The bottle was turned after the first photos | Those photos contradict the rest: a second label on its front |
| Plain red surfaces | Nothing to match by: dents. More detail (`.medium`, `.full` on macOS) gives the same dents, so `.reduced` isn't the limit |

## Decisions

| Question | Decision | Why |
|---|---|---|
| How to build only the thing | Two passes on one session: poses and points without masking, then the model in a box | The box takes all triangles and the whole texture; the alignment isn't done twice |
| How to find it | Where the cameras look + Vision's instance in every photo → voxels most photos have inside the outline | One wrong outline is outvoted. Exact masks given to the session (`objectMask`) made it fail |
| Photos that show it elsewhere | Left out, and the places found again | They spoil both the shape and the texture; the count goes to the model's notes |
| Up | The plane it stands on | Photos from a library may have no gravity note; the box then cut the foot at an angle |
| Dents | The surface rebuilt from outlines and textured places: a smooth signed distance ([Calakli and Taubin, 2011](https://doi.org/10.1111/j.1467-8659.2011.02058.x)) | Outlines are sharp where texture is missing. Taken only when it fills them clearly better |
| Which cameras | Those of the phone, named as Camera names them; 2× is the main sensor's middle | The LiDAR camera is the main lens: only it can carry distances |
| Where to begin | An object at 2×, a place at 1×; the person's choice is remembered | The same photos cropped to 2× gave a better shape in a third of the time |
| Glints | Texture at the bottom of a dent, below the sunk surface round it, sinks with it | A reflection passes for texture and held the dent open; a label is the other way round, it stands out |
| Seams | A photo takes over a whole side when that is worth the quality it costs (greedy expansion moves after [Boykov et al., 2001](https://doi.org/10.1109/34.969114)) | Photos meet to within half a millimetre, and a seam through a label breaks its words. Rooms keep the old way |
| Many photos | The surface and the texture take 48 at most, evenly picked | Memory and time grow with every one; 48 outlines all round say all there is |
| Blur | 1/100 s at most, focus on the thing, no automatic shot beside it | The person walks while the camera shoots |

## Measured

The owner's 20 photos on a Mac (M2, 8 GB), through the app's own code:

| | 1.1.0 | 1.2 |
|---|---|---|
| Model | the table, 32 × 7 × 28 cm, the bottle without its top | the bottle, 3.5 × 7.9 × 2.2 cm |
| The label | unreadable | readable, down to the small print's lines |
| Agreement with the outlines (intersection over union) | n/a | 83% after photogrammetry, 95% after the outlines |
| Time | 73 s | 150 s (a photo was left out, so three passes) |

The same photos as upright 3 MP JPEGs without depth or gravity: 66% → 95%, 44 s.

The session gives another mesh on every run of the same photos, now and then with a deep dent in a plain side. The result held at 95% on six runs; one good run proves nothing.

On Linux, a synthetic bottle with one side sunk by a third: 89% → 95%, the round side restored to within 1.5 mm. A bowl is never filled in.

## Not checked

On a real iPhone: which cameras carry distances (the LiDAR camera at 2× in particular), how the framing hints feel, whether the focus follows without hunting, heat with Vision running, the time of the two passes. The report's `photo_lenses`, `photo_camera` and `object_photos` records answer most of it.

## Not in this step

Slots for the bottom of a thing; a closer crop of photos picked from the library; several exposures.
