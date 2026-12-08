# iPhone test protocol

What we are checking: the core flows on real scans and the release threshold for AI in 1.0 ([product plan, §6](../02-product-plan.md)). Button labels are in English, matching the UI.

What you need: a TestFlight build (**Settings → About → version**), battery > 50%, even lighting, and a tape measure. Keep the phone at room temperature before starting, as heat degrades results.

Blocks B and C require **AI cleanup**, which is for supporters. Once: **Library → … → Support the project** → purchase (free in TestFlight). Verify that in **For supporters → Experimental features**, the **AI cleanup** toggle is enabled.

## How to send a report

1. **Settings → Report for the developer**.
2. Turn on **Add raw scan data** and select the scan you want to send.
3. **Share report** → AirDrop or **Save to Files** → send the ZIP.

Each report includes the raw data of one scan. The session log across all sessions is attached to every report.

## Dimensions

In the viewer, the dimensions line reads `X × Y × Z mm`: **the middle number is height**. Measure the height of the object or ceiling with a tape measure and record both numbers.

## Block A. Object, 5 objects

A mug, a shoe, a bottle or vase, a toy or figurine, and a bag or backpack.

1. Place the object on a matte surface — not glass or glossy — in the middle of an open space.
2. **Scan → Object**. Walk one slow lap around it at object height.
3. On **What next?**, select **Another lap — more accurate model** and do a lap from above.
4. **Finish** → wait for processing. The screen stays awake during processing; do not lock the phone.
5. Open the model and record its height.

Send a report only for failed scans.

## Block B. Quick LiDAR, 5 objects, plus AI

Here we verify **Cut out object** using the actual **AI cleanup** action.

| # | Object | Detail | How to capture |
|---|---|---|---|
| B1 | small (mug, figurine) | High | circle from 20–40 cm |
| B2 | medium (shoe, backpack on the floor) | Normal | circle from 0.5–0.8 m |
| B3 | chair in the middle of a room | Normal | circle from 1–1.5 m |
| B4 | sofa or armchair against a wall | Normal | arc from the front, at 1.5–2 m |
| B5 | something large of your choice: table, bicycle | Normal | circle or arc |

After each scan:

1. Open the scan → at the bottom, tap **AI cleanup** → **Start**. Time it from **Start** to the result.
2. Take a screenshot of the result (**Object cut out** and the share removed, or why it did not run).
3. **Done** → the viewer displays the new version, with **AI: object** in the subtitle. Take a screenshot of the model.
4. **…** → **Details** → **Model versions**: verify **Original** and **AI: object cut out** are listed, with the active one marked **Current**.
5. Send a report for this scan.

Once, on B1: tap **AI cleanup** → **Start** again and almost immediately tap **Cancel**. It should show “AI cleanup cancelled. The model is untouched.”, with no new version added to **Model versions**. Then on the same scan, tap **Restore original** in **Model versions** — the viewer should show the original again (close Details to verify).

Once, on B2: export the AI version to **OBJ** or **USDZ** and open the texture image (in Files or on a computer). It should show only the object on a grey background, with nothing from the room.

**Threshold:** at least 4 of 5 objects cut out cleanly — without the table, floor, wall, or hands — in ≤ 10 s.

## Block C. Quick LiDAR, 3 rooms, plus AI

1. Once: **🔧 → AI space lab** → turn on **Record ARKit's classified mesh** (so the scan records the wall and floor classes used by AI cleanup).
2. Capture each room at **Detail: Normal**, for **2–3 min**: sweep slowly around the perimeter, covering walls, floor, ceiling, and corners.

| # | Room | Special condition |
|---|---|---|
| C1 | bathroom | mirror |
| C2 | living room | someone **walks through** the frame and leaves |
| C3 | any room with a window | a person stands in frame for the entire scan |

3. After each room: record the ceiling height in the viewer, then **AI cleanup** → **Start** → screenshot the result (**Space cleaned up** with the list of changes, or **Nothing to clean up**) → **Done** → screenshot the model (subtitle **AI: space**).
4. Send a report for each room.
5. **Overhead check:** turn off **Record ARKit's classified mesh** and repeat C1 along the same route. No separate report is needed; the log will arrive with the next one.

**Threshold:** in 3 of 3 rooms, people and clutter are removed while furniture, doors, and windows stay intact.

If AI cleanup picked the wrong path (cut out a room as an object or vice versa), note it on that scan's line. The labs (**🔧 → AI cleanup lab** / **AI space lab**) remain available for investigation: you can select the route manually there.

## What to send back

One line per scan:

```
B3 chair: AI clean/no · 6 s · height 820/815 mm · grey patches: few/many · other: …
```

For Block A — “model yes/no · processing time · height tape/Lidarka”. For Block C — “people removed yes/no · furniture intact yes/no · double walls yes/no · grey few/many · Stop takes N s · AI N s”.
