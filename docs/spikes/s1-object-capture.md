# Spike S1 · Object Capture on iPhone 18 Pro Max (iOS 27)

> 2026-12-05 · spec: [2026-12-05-spike-s1-object-capture](../specs/2026-12-05-spike-s1-object-capture.md) · product plan: [02 §8, §10, §11](../02-product-plan.md).
> **Status:** the in-app lab is ready. Awaiting an on-device run from the TestFlight build: iPhone 18 Pro Max (`iPhone19,7`), iOS 27.3.

The answers drive the UX of screens S06–S11 and S15, the Mac companion decision, and the budgets in plan §8.

## Questions

| # | Question | What the lab provides |
|---|---|---|
| Q1 | Is `ObjectCaptureSession` stable on iOS 27? iPhone 17 Pro on iOS 26.4–26.5 had `sensorFailed` / 4004 errors | Log of every state, feedback, tracking state, and pass; verbatim error (`String(describing:)`, domain, code, description) |
| Q2 | Which `PhotogrammetrySession` detail levels does iOS 27 accept on device? | Attempt on every level the runtime constructs; result: `completed`, `rejected` (immediate refusal), or `failed` / `interrupted` with error |
| Q3 | How long does `.reduced` take on A19 Pro with ~100 and ~200 frames? | Time from request to output file, frame ingest separately, processing stages, first ETA from the session |
| Q4 | What does the output look like? | Triangles, textures (count × resolution), USDZ size, dimensions in mm, error against a tape measure |
| Q5 | What is the resource cost? | Peak `phys_footprint`, minimum headroom before jetsam, time in each `thermalState`, battery at start and finish, memory warnings |
| Q6 | Area mode | Separate capture without a bounding box: `startCapturing()` directly from `.ready` |
| Q7 | Backgrounding (optional) | App scene phases and progress during reconstruction are logged. `BGContinuedProcessingTask` is not enabled (see [notes](#api-notes)) |

## How to Open the Lab

1. Install the TestFlight build. Internal tools are available in Debug and TestFlight, and excluded from App Store builds.
2. Home screen → wrench icon at the top right → **Object Capture lab**.
3. The **This device** section shows model, iOS version, Object Capture and `PhotogrammetrySession` support, image limits, and the list of detail levels discovered by the runtime.
4. **+** → **New object capture** or **New area capture**.

In Simulator (and on devices without Object Capture), the lab displays "Object Capture is not supported on this device" along with the reason. No capture button is shown.

```mermaid
flowchart LR
  L["Lab: run list"] -->|+ object / area| C["Capture<br/>ObjectCaptureView + overlay"]
  C -->|completed| R["Run: reconstruction,<br/>tape measure, report"]
  C -->|Cancel| L
  C -->|failed| E["verbatim error → Close"] --> R
  R -->|Reconstruct · level / every level| P["progress · stage · ETA"] --> R
  R -->|Copy report| CH["chat"]
  R -->|Share| F["USDZ + report.json"]
```

**Capture buttons by session state:**

| State | Object | Area |
|---|---|---|
| `ready` | **Continue** (`startDetecting()`) | **Start capture** (`startCapturing()`, no box) |
| `detecting` | **Reset box** · **Start capture** | — |
| `capturing` | **Finish**; once a pass completes — also **New pass, flipped** (`beginNewScanPassAfterFlip()`) and **New pass** (`beginNewScanPass()`) | **Finish** |
| `finishing` | "Saving…" | "Saving…" |
| `failed` | verbatim error + **Close** | same |

**Cancel** at the top left cancels the session at any time. While the lab is capturing or reconstructing, the screen stays awake.

## What Each Run Writes

Directory `Documents/Lab/<run-id>/`. Visible in Files under **On My iPhone › Lidarka › Lab**. `run-id` is the local timestamp and mode, e.g. `20261205-153012-object`.

| Path | Contents |
|---|---|
| `Images/` | HEIC frames from `ObjectCaptureSession`. Needed for Spike S6 (Mac processing), so keep runs instead of deleting them |
| `Checkpoint/` | Capture checkpoint; reconstruction uses it when "Use the capture's checkpoint" is enabled |
| `Models/<level>-<n>.usdz` | Model from each successful attempt |
| `report.json` | Report: flushed continuously (at least every 5 s) and right before every attempt |

### `report.json` (schema `lidarka.lab.s1`, version 1)

All timestamps are seconds since run creation (`t`, two decimal places). Fields marked *derived* are recomputed on every save.

| Field | Contents |
|---|---|
| `runID`, `createdAt`, `label`, `notes`, `mode` | Run metadata and subject |
| `app`, `device` | App version and build; model, iOS, Tier, `objectCaptureSupported`, `photogrammetrySupported`, `captureMaximumImages`, `reconstructionMaximumImages`, `reconstructionMaximumImageDimension`, `detailLevels` |
| `capture` | `configuration`, `outcome`, `startedT`/`finishedT`, `shotsTaken`, `passes[]` (`index`, `flipped`, start/end shot counts, `completedT`), `imagesOnDisk`, `imagesBytes`, `checkpointBytes`, `error`; *derived*: `durationSeconds`, `stateSeconds`, `resources` |
| `reconstructions[]` | Attempt: `level`, `levelRawValue`, `configuration`, `outcome`, `requestedT`, `inputCompleteT`, `finishedT`, `fraction`, `etaSeconds`, `stages[]`, `progress[]`, `warnings`, `error`, `output` (`fileBytes`, `triangles`, `meshParts`, `extentsMM`, `textures[]`, `layers`, `inspectionErrors`); *derived*: `durationSeconds`, `ingestSeconds`, `firstEstimateSeconds`, `stageSeconds`, `resources`, `scale` |
| `rulerMM` | Largest dimension by tape measure, mm |
| `events[]` | Event timeline: `state`, `feedback`, `tracking`, `pass`, `action`, `scene`, `thermal`, `memory`, `reconstruction` |
| `errors[]` | All errors verbatim: `context`, `description`, `localizedDescription`, `domain`, `code` |
| `resourceSamples[]` | Sampled every second while active: `footprintMB`, `availableMB`, `thermal`, `batteryPercent`, `phase` |
| `resources` | *derived*: peak memory and timestamp, minimum headroom, `thermalSeconds`, `thermalChanges`, `maxThermal`, battery |

`outcome` takes the values `pending` · `running` · `completed` · `failed` · `rejected` (session or `process(requests:)` refused immediately) · `cancelled` · `interrupted`. The last means the process terminated mid-work: crash, jetsam, or force-quit from the app switcher. It is stamped on the next app launch.

**Copy report** puts a compact single-line JSON on the clipboard — the same report without `events`, `resourceSamples`, and `progress`, keeping summaries, stages, outputs, and errors. **Share** exports `report.json` and all USDZ files.

## Owner Test Protocol

**Setup (once):**
1. Battery ≥ 80%, Low Power Mode off, no heat-trapping case on the phone.
2. Diffused light with no harsh shadows. Matte, textured background (wood, fabric), not glossy.
3. Tape measure or ruler.
4. Three objects:
   - **A** — ~10 cm mug;
   - **B** — shoe;
   - **C** — object with fine details (figurine, plant, mechanism).

**For each object (A, B, C):**
1. Lab → **+** → **New object capture**. Grant camera access on first use.
2. Place the object in the center of the frame → **Continue**. Adjust the box to enclose the object → **Start capture**.
3. **Pass 1:** slowly orbit the object while keeping it in frame until the ring fills. When the pass buttons appear → **New pass, flipped**.
4. Lay the object on its side → **pass 2** → **New pass, flipped**.
5. Lay it on the other side → **pass 3** → **Finish**. If `objectNotFlippable` appears, continue without flipping (**New pass**) and note this in Notes.
6. **Frames:** target ~100 for A and ~200 for B (counter at top right). If the frame limit is below 200, simply capture up to the limit — that is also an answer.
7. Wait for "Saving…": the run screen opens.
8. **Label:** e.g. `A cup 10 cm`.
9. **Ruler size, mm:** largest dimension measured with a tape measure.
10. **Reconstruct at every level.** Do not leave the app. A slow level may be canceled (**Cancel reconstruction**) — record that in Notes.
11. **Quick Look** each model. Record impressions (underside, fine details, texture) in **Notes**.
12. **Copy report** → paste into chat.

**Additional:**
- **Area (Q6):** **+** → **New area capture** → **Start capture**. Scan a wall section, tree trunk, or flowerbed → **Finish** → **Reconstruct · reduced** → **Copy report**.
- **Stability (Q1):** need ≥ 5 captures total. Repeat A twice more. If capture fails (`sensorFailed`, 4004, etc.) → **Close** → **Copy report**.
- **Background (Q7, once):** during **Reconstruct · reduced** for A, go to the Home Screen for ~60 s, then return. Note whether reconstruction continued, failed, or stalled → **Copy report**.
- **Crash:** if the app terminates on its own, reopen it → Lab → the run (status `interrupted`) → **Copy report**.
- Do not delete runs: their `Images/` will feed into S6.

## Results

To be filled in from copied reports after the test run.

**Detail levels (Q2)**

| Level | `rawValue` | iOS 27.3 on A19 Pro | Verbatim error |
|---|---|---|---|
| | | | |

**Runs (Q1, Q3–Q6)**

| # | Subject | Mode | Frames / passes | Level | Outcome | Ingest / total, min | First ETA | Triangles | Textures | USDZ, MB | Extent, mm: model / ruler / error | Peak memory, MB | Thermal (max) | Battery, % | Notes |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | A mug | object | | | | | | | | | | | | | |
| 2 | B shoe | object | | | | | | | | | | | | | |
| 3 | C details | object | | | | | | | | | | | | | |
| 4 | area | area | | | | | | | | | | | | | |
| 5 | A repeat | object | | | | | | | | | | | | | |
| 6 | A repeat | object | | | | | | | | | | | | | |

**Background (Q7):**

## API Notes

Verified 2026-12-05 against Apple's JSON documentation (`https://developer.apple.com/tutorials/data/documentation/realitykit/<symbol>.json`, `…/backgroundtasks/…`) and Context7 (`/websites/developer_apple_realitykit`, `/websites/developer_apple_realitykit_photogrammetrysession`). Build verified with Xcode 27.2 (iOS SDK 27.2).

**`ObjectCaptureSession`** (iOS 17+, `@MainActor`, `Observable`, `Sendable`):
- `start(imagesDirectory:configuration:)` — once per session. The images directory must be empty or absent, and `checkpointDirectory` too; otherwise state becomes `.failed`.
- Controls: `startDetecting() -> Bool`, `resetDetection() -> Bool`, `startCapturing()`, `beginNewScanPass()`, `beginNewScanPassAfterFlip()`, `finish()`, `cancel()`.
- Readable properties: `numberOfShotsTaken`, `userCompletedScanPass`, `maximumNumberOfInputImages` (the session stops capturing at this limit unless `isOverCaptureEnabled` is on; it is off in the lab).
- `CaptureState`: `initializing`, `ready`, `detecting`, `capturing`, `finishing`, `completed`, `failed(Error)`.
- `ObjectCaptureSession.Error`: `cancelled`, `directoryNotEmpty`, `insufficientStorage`, `sensorFailed`, `trackingFailed`.
- `Feedback`: `environmentLowLight`, `environmentTooDark`, `movingTooFast`, `objectNotDetected`, `objectNotFlippable`, `objectTooClose`, `objectTooFar`, `outOfFieldOfView`, `overCapturing`.
- Streams: `stateUpdates`, `feedbackUpdates`, `numberOfShotsTakenUpdates`, `userCompletedScanPassUpdates`.
- **Swift 6:** `cameraTrackingUpdates` cannot be iterated because `Tracking` is not `Sendable` (compiler error). The lab reads tracking by observing `cameraTracking`.
- The type is only visible where both RealityKit and SwiftUI are imported (cross-import overlay).

**Area mode.** There is no separate API mode switch. The `startCapturing()` docs describe it as freeform capture: calling it directly from `.ready` transitions the session into `.capturing` without a bounding box. `ObjectCaptureView.hideObjectReticle(_:)` (iOS 18+) hides the reticle. For area reconstruction, the lab disables `isObjectMaskingEnabled`. `ObjectCapturePointCloudView` (iOS 17+) also exists for reviewing the point cloud between passes; it is not used in the lab.

**`PhotogrammetrySession`** (iOS 17+, **not** `Sendable`; `Output` is `Sendable`):
- `init(input:configuration:)`, `process(requests:)` (throws if a request is invalid), `outputs` (`AsyncSequence`), `cancel()`, `isSupported`, `limits` (`maximumNumberOfInputImages`, `maximumInputImageDimension`).
- `Output`: `inputComplete`, `requestProgress`, `requestProgressInfo` (`ProgressInfo.estimatedRemainingTime`, `processingStage`: `preProcessing`, `imageAlignment`, `pointCloudGeneration`, `meshGeneration`, `textureMapping`, `optimization`), `requestComplete`, `requestError`, `invalidSample`, `skippedSample`, `automaticDownsampling`, `stitchingIncomplete`, `processingComplete`, `processingCancelled`.
- `Configuration`: `checkpointDirectory`, `isObjectMaskingEnabled`, `featureSensitivity`, `sampleOrdering`, `ignoreBoundingBox`. `customDetailSpecification` and `meshPrimitive` are macOS-only.

**Detail levels (`Request.Detail`, `RawRepresentable`).**
- Documentation: "On iOS, only one detail level – `.reduced` – is currently supported".
- Availability metadata: `.preview`, `.medium`, `.full`, `.custom` are macOS / Mac Catalyst only. `.raw` claims iOS 17+.
- **SDK 27.2 surprise:** `.raw` does not compile in iOS code ("type `Detail?` has no member `raw`"). Only `.reduced` compiles for iOS.
- Therefore the lab constructs detail levels from raw values (`Detail(rawValue:)` for `0…15` and string names) and attempts every value the runtime accepts. The list appears in **This device › Detail levels** and in `device.detailLevels`.
- Apple triangle targets: `.preview` < 25k, `.reduced` < 50k, `.medium` < 100k, `.full` < 250k, `.raw` < 30M.
- Texture targets: 1K / 2K / 4K / 8K / 8K × up to 16.

**Model metrics.**
- `Entity(contentsOf:withName:)` (async, iOS 18+), `ModelComponent.mesh.contents.models[].parts[].triangleIndices` (`MeshBuffer.count`), `visualBounds(recursive:relativeTo:excludeInactive:).extents` (meters → mm).
- The lab inspects textures itself: USDZ is an uncompressed zip, so resolutions are read from PNG/JPEG headers (`USDZInspector`).

**Resources.**
- `task_info(TASK_VM_INFO).phys_footprint` via `task_self_trap()`: the global `mach_task_self_` is not concurrency-safe in Swift 6.
- `os_proc_available_memory()`, `ProcessInfo.thermalState`, `UIDevice.batteryLevel`, `UIApplication.didReceiveMemoryWarningNotification`.

**Background (Q7).**
- `BGContinuedProcessingTask` / `BGContinuedProcessingTaskRequest` (iOS 26+) starts from the foreground on user action and displays a Live Activity.
- Its identifier must be listed in `BGTaskSchedulerPermittedIdentifiers` (`Info.plist`). The handler must be registered before app launch finishes; re-registering the same identifier crashes the app.
- Background GPU requires `requiredResources = .gpu` and the `com.apple.developer.background-tasks.continued-processing.gpu` entitlement ("Background GPU Access" capability).
- `PhotogrammetrySession` runs on the GPU, so background reconstruction is unlikely to work without the new capability. We do not add it in the spike: the protocol simply records what happens to reconstruction in the background.

## Open Questions and Run Risks

- **Raw-value detail levels.** iOS may reject them (`rejected`), fail with an error, or kill the process. The report is flushed before each attempt, so a crash stays in the log as `interrupted`.
- **`.raw` or `.full` on a phone** may run very long or hit jetsam. Canceling is fine — just note it in Notes.
- **Image limit.** If `maximumNumberOfInputImages` < 200, that answers the "~200 frames on device" part of Q3. The rest belongs to S6 (Mac, `isOverCaptureEnabled`).
- **Units and extents.** Extents are read in meters as RealityKit loads the USDZ. A ×10 or ×100 discrepancy would indicate a different USD unit, which the tape measure will catch. The bounding box is axis-aligned to the model, so measure that same largest extent with the tape measure.
- **`sensorFailed` / 4004** — captured verbatim with domain and code. Repeat to distinguish a transient glitch from a systematic bug.
- **Background without capability** — we expect a pause or GPU error. Confirm on device.

## Conclusions

To be filled in after the TestFlight run:
- Q1 —
- Q2 —
- Q3 —
- Q4 —
- Q5 —
- Q6 —
- Q7 —
