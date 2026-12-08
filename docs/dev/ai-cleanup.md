# AI cleanup and model versions

**AI cleanup** is a single action in the viewer that automatically recognizes the scan and applies what fits:

- **object** — **Cut out object**: keeps only the object itself, without the table, surrounding room, or hands;
- **room** — **Clean up space**: removes people and anything that moved during scanning, straightens walls and the floor, fills small holes, and removes loose fragments.

The result is a **new model version**, which becomes the current one. The original is never modified; you can return to it anytime in **Details › Model versions**.

Everything runs **on-device**, on the Neural Engine, offline: nothing is uploaded, with no account and no cloud. No model weights need to be bundled because Vision is built into iOS.

In 1.0, AI cleanup is **early access for supporters**: a thank-you for [voluntary support](support-purchase.md#for-supporters), not a paid feature. Every core feature stays free.

## How to run

1. Open a **Quick LiDAR** scan in the viewer.
2. At the bottom, tap **AI cleanup** → **Start**. The sheet sizes itself to fit only the current step so the model remains visible; drag up to expand.
3. Recognition runs: “Recognising the scan: frame 12 of 48”, then “Cutting out the object…” or “Cleaning up the space…”, followed by “Saving the new version…”. The screen stays awake. **Cancel** stops processing at the next frame, leaving the model untouched.
4. At the end, the sheet summarizes what was done: “Object cut out” and the share of the model removed, or a list of changes in the room. The viewer immediately displays the new version.

If there is nothing to do, no new version is created and the screen explains why: “Nothing to clean up” (the room has no people, moving objects, or uneven surfaces) or “Nothing recognised” (neither a single object nor a room's walls and floor were found).

```mermaid
flowchart TD
  A["Viewer › AI cleanup"] --> G{"Supporter?"}
  G -->|no| E["Early access for supporters<br/>what it is, and About support"]
  G -->|yes| C{"Quick LiDAR scan<br/>with raw data?"}
  C -->|no| W["One sentence explaining why not"]
  C -->|yes| S["Start: Vision on every frame"]
  S --> K{"Object or space?"}
  K -->|object| O["Cut out object"]
  K -->|space| P["Clean up space"]
  O --> V["New model version, set as current<br/>original stays"]
  P --> V
  O -.->|nothing found| N["Model untouched"]
  P -.->|nothing to clean up| N
```

**Object vs. space** is decided by the routing rules ([S-AI-2b](../spikes/s-ai-2-object-cleanup.md#routing-object-or-space)): object when a single object appears in at least half of the frames, was kept centered, was walked around (≥ 30°), and the camera stayed outside it. Otherwise, space.

## Visibility and when it cannot run

| Who | What appears in the viewer |
|---|---|
| Not yet a supporter | The **AI cleanup** button is shown on every model; tapping it opens an explanation, “Early access for supporters”, and **About support** (the **Support the project** screen). Nothing runs |
| Supporter | The button runs cleanup if the scan is eligible; otherwise it explains in one sentence why not |
| Supporter, toggle off | The button is hidden. The **AI cleanup** toggle is in **For supporters › Experimental features** and stays on until switched off |

| Why it cannot run | What to do |
|---|---|
| Not a Quick LiDAR scan from Lidarka (Object, import, demo) | AI cleanup requires the keyframes and LiDAR depth that only Quick LiDAR captures |
| Raw data deleted | Cannot run without it; **Delete raw data** in Details also disables AI cleanup |
| Scan is still processing | Wait until processing finishes |
| Original model is missing | AI cleanup always starts from the original model |

AI cleanup **always starts from the scan's original model**, because only the original aligns exactly with the raw data. Editor changes (crop, scale) do not carry over into a new AI version; an AI version can be edited separately, producing another version.

## Model versions

Every edit in the editor and every AI cleanup run saves a new version alongside the original. The viewer displays the current version, the editor modifies it, and export writes it.

**Scan details › Model versions** (shown when more than one version exists):

- listed from oldest to newest: “Original”, “Edited”, “AI: object cut out”, “AI: space cleaned up” (with “, edited” if an AI version was later edited), date, and triangle count; the active one is labeled **Current**;
- tapping a version offers **Make current** or **Delete version** (with a confirmation dialog showing the file size);
- **Restore original** — shown when the current version is not the original.

The original cannot be deleted on its own: to remove it, delete the entire scan. If the current version is deleted, the newest highest-quality version becomes current again. The viewer subtitle shows which version is on screen: “On device · AI: object”, “… · edited”.

## Privacy of cut-out objects

A Quick LiDAR scan's texture atlas contains the entire room. Therefore, the new version receives its **own texture**, rebuilt solely from the surviving triangles (`CutOutTexture`):

1. only texels sampled by the model's triangles are kept (with a 1.5 px margin for bilinear filtering);
2. a 4 px bleed margin around the edges replicates edge colors so mipmaps do not blend the object with the background fill;
3. everything else is filled with a single neutral color; no pixels from the room remain;
4. when possible, the atlas is cropped to the used region and UVs are remapped.

As a result, USDZ, OBJ, and GLB exports of a cut-out object contain no room pixels, and cleaned-up rooms contain no pixels of removed people. If the texture cannot be read, the new version is saved without a texture rather than with the full atlas. Tests: `FusionCoreTests/CutOutTextureTests.swift` (pixels across every export format, Linux) and `LidarkaAITests/AICleanupTextureTests.swift` (via ImageIO, on Mac).

## Release toggle

`ReleaseScope.aiProcessing` (`Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift`): enabled in 1.0, decided by gate G2 in the [1.0 plan](../release/1.0-plan.md). When turned off, every mention of AI cleanup disappears from the UI: the viewer button, the toggle in **For supporters**, the early-access line, and AI version names (which then read as “Edited”). The roadmap then shows “On-device AI, experimental” instead of “AI cleanup, early access” (`"with"` / `"without": "aiProcessing"` in `App/Support/Roadmap.json`). `AppTests/ReleaseScopeTextTests` verifies both states and prevents AI cleanup copy from leaking outside `App/AI`. A single `screens` run captures screenshots for both variants: the no-AI variant passes `-LKScreenshotAI no`, which disables the flag only in Debug screenshot mode ([screenshots](screenshots.md#two-variants-with-ai-and-without-ai)).

## Developer reference: where things live

| What | File |
|---|---|
| Who sees the action and why it may be unavailable (`AICleanupAvailability`) | `Packages/LidarkaCore/Sources/ScanCore/AICleanup.swift` |
| Versions: `+edit` · `+ai-object` · `+ai-space` steps (`ModelStep`), current version (`ScanManifest.currentModelPath`), Make current, Restore original, Delete version | `Packages/LidarkaCore/Sources/ScanCore/ModelVersions.swift` |
| Factual cleanup summary (`AICleanupSummary`) and room-free texture (`CutOutTexture`) | `Packages/LidarkaCore/Sources/FusionCore/` |
| Single Vision pass, routing, object or space cleanup, texture (`AICleanupRunner`); cancellation in `ObjectCleanupRunner` and `SpaceCleanupRunner` | `Packages/LidarkaAI/Sources/LidarkaAI/` |
| Run state, stages, cancellation, `IdleTimerGuard.Reason.aiCleanup` (`AICleanupModel`) | `App/AI/AICleanupModel.swift` |
| On-device execution, saving the version, logging (`DeviceAICleanupEngine`) | `App/AI/DeviceAICleanupEngine.swift` |
| Sheet UI (`AICleanupSheet`) and viewer button | `App/AI/AICleanupSheet.swift`, `App/Viewer/ModelViewerScreen.swift` |
| Copy (`AIText`, `AI` table; exists only when the toggle is on) | `App/AI/AIText.swift`, `App/AI/AI.xcstrings` |
| **Model versions** in Details (copy in the `Versions` table) | `App/Details/ScanDetailsSheet.swift`, `App/Details/VersionsL10n.swift`, `App/Details/Versions.xcstrings` |
| Toggle in **For supporters** (`ExperimentalFeature`) | `App/Support/SupportersSection.swift` |

Logging: `ai_run` (numeric summary of what was done), `ai_cancelled`, `ai_failed` — [diagnostics](diagnostics.md#categories-and-events). Internal builds also record the run in the scan's raw data (`capture/ai-lab/<timestamp>`), just like the labs. The labs (🔧 › **AI cleanup lab**, **AI space lab**) remain internal tools and save through the same code path.

Tests: `ScanCoreTests/ModelVersionsTests.swift`, `FusionCoreTests/CutOutTextureTests.swift` (Linux); `LidarkaAITests/AICleanupTextureTests.swift` (Mac); `AppTests/AICleanupTests.swift`, `ReleaseScopeTextTests`, `SupportersTests` (Simulator). On iPhone — [protocol, Blocks B and C](device-test-protocol.md).
