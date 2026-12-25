# A photo camera with slots and hints (1.1)

> 2026-12-24 · owner's request: besides picking photos, a camera built into the app, with photo slots and hints. Follows the capture screens of [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), sheets 7 and 8 (X · hint · "?", counters, shutter in the middle). The strip of slots and the dial of heights are new: the PDF has no such screen.

> Changed on 2026-12-25: a choice of camera, framing hints, 1/100 s ([2026-12-25-object-from-photos](2026-12-25-object-from-photos.md)).

## Why

A model from photos fails for two reasons the app can remove: too little overlap (the person doesn't know where to stand next) and no size (photos don't tell it). A camera that knows where it is and measures distances fixes both.

Object Capture already guides a scan, but as a session of its own. This camera makes ordinary photos that mix with picked ones, wait as long as needed, and can each be looked at and retaken.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Where the phone is | Its attitude (Core Motion). The person keeps the thing in the middle, so the direction the camera looks gives the place on the circle and the height | No ARKit session: it would take the camera away from full-size photos |
| Slots of an object | 16 at 0–25° down, 12 at 25–52°, 6 at 52–82° | Neighbours are 17–25° apart and repeat about two thirds; Apple asks for 70% ([Capturing photographs](https://developer.apple.com/documentation/realitykit/capturing-photographs-for-realitykit-object-capture)) |
| Slots of a place | One after another; the next at 50–75% overlap with the last photo | A facade has no circle. Measured on 64 × 48 grey copies, so it costs little |
| Who shoots | The first photo is the person's; the rest are automatic: still for 0.3 s, sharp, lit, at an empty slot. "Auto" turns it off | The first press says "this is the thing". The setting is the capture's own |
| After a break | The last photo as a faint overlay and one press to mark the spot | Core Motion's heading starts from a new zero each time |
| Size | LiDAR's depth map in every HEIC | "If your source images contain depth data, RealityKit uses it to calculate the real-world size" ([PhotogrammetrySession](https://developer.apple.com/documentation/realitykit/photogrammetrysession)) |
| When the size counts as known | At least half of the photos carry distances | Measured below |
| Camera settings | Main lens, up to 12 MP, no flash, white balance locked after the first photo | Apple asks for the same settings throughout; the on-device model is `.reduced` anyway |
| Unfinished photos | Kept on the device; × asks | Photos of the app's camera exist nowhere else |
| Devices | The button is where photo reconstruction runs; elsewhere the sheet explains, as before | Nothing appears or disappears silently |

## Checked

**Depth gives the size.** The same `PhotogrammetrySession` on macOS 27.2, 36 rendered photos of a scene of known size:

| Photos with depth | Model ÷ real size |
|---|---|
| none | 1.298 (arbitrary) |
| every other one | 1.0003 |
| all | 0.99999 |
| all, background masked out | 0.975 |

So the size of a masked object can be about 2.5% off; where it matters, "Scale" by two points still corrects it.

**The guide** on Linux: a simulated person who only follows the hints fills all 34 slots, one photo each, from the lowest ring up, without a single step back.

## Not checked

The camera itself needs a real iPhone: that the photos carry depth, that the arrows point the right way, how the automatic shots feel, the real size against a tape, heat after 100 photos. The list is in [processing](../dev/processing.md#tests).

## Not in this step

Slots at the bottom of an object (turning it over), a bracket of exposures, RAW.
