# On-device processing: queue, background, errors

How a scan becomes a model on iPhone or iPad (MVP step 4). Decisions and scope boundaries are documented in the spec [2026-12-05-processing](../specs/2026-12-05-processing.md), and the overall app layout in [app-structure](app-structure.md).

## At a glance

- **The queue consists of scans with `processing` status.** The queue invents no state of its own — it reads scan manifests. FIFO order and launch counters are persisted in the journal at `Application Support/Processing/journal.json`. If the journal is deleted, the queue rebuilds from manifests.
- **One job at a time.** `PhotogrammetrySession` runs at `.reduced` detail. Input is `capture/images`, `checkpointDirectory` is `capture/checkpoint`. Output writes to `models/on-device.usdz` (or `on-device-2.usdz` if the name is taken). For `Area` mode, object masking is disabled.
- **Models from photos** (`photos` mode) go through the same queue: `capture/images` holds the taken and picked photos instead of captured frames ([below](#from-photos)).
- **The result** is added to the manifest as `ModelEntry(quality: on-device, pipelineVersion: oc-reduced-ios<major>)` with triangle count, dimensions in mm, and largest texture dimension. Status becomes `ready`.
- **Quick LiDAR** normally arrives already with a model (`ready`). It enters the queue only after "Reprocess" in the library. If on-device finalization failed, the scan remains `captured` with failure `quick-lidar-finalize-failed`, and "Process" puts it in the queue. `ProcessingRunner` then hands it to `LidarReplayEngine`, which fuses `capture/lidar` from scratch on the CPU and writes the model using the same code as finalization (`pipelineVersion` `lidar-tsdf-1`).
- **Nothing is lost.** On cancellation, error, or pause, raw frames remain untouched and any incomplete model file is deleted.

## From photos

"+" in the library → **Model from photos**: a model out of ordinary photos (photogrammetry), taken with the [app's own camera](#the-photo-camera), any other camera or a drone. The three sources mix freely in one set.

```mermaid
flowchart LR
  CAM["The photo camera<br/>slots, hints, LiDAR distances"] --> IN
  PK["Photos picker · Files<br/>(a folder too)"] --> IN["PhotoIntake<br/>copies, skips repeats<br/>and what is no picture"]
  IN --> D[("draft<br/>until the model is made")]
  D --> SC["scan, mode photos<br/>capture/images/photo-NNNN"]
  SC --> Q["queue → PhotogrammetrySession"]
  Q -->|"half the photos or more<br/>carry distances"| R["model in its real size"]
  Q -->|"otherwise"| M["model, scale: unknown<br/>“Size not set”"]
  M --> E["Align · Scale<br/>in the editor"]
```

- **Object or Place.** "Object" masks the background out. "Place" (a facade, a room, a plot of land) turns masking off and sets `ignoreBoundingBox`, so everything in the photos is kept, the sky too: crop it afterwards.
- **How many.** At least 10; 20 or more give a better model; at most `PhotogrammetrySession.limits.maximumNumberOfInputImages`, which is up to the device.
- **Which devices.** Only where `PhotogrammetrySession.isSupported`, asked at run time. The menu item is there on every device; where iOS can't do it, the sheet and "Device capabilities" say so.
- **Size.** Photos alone don't tell how big a thing is: `ModelEntry.scale` is `unknown` until two points are given a real distance ([viewer-export](viewer-export.md#editing-a-new-version-not-an-overwrite)). Photos of the app's camera carry LiDAR's distances; when at least half of the set does (`PhotoSet.knowsSize`, `photosWithDepth` in the manifest), the model comes out in its real size and says so. Photos the reconstruction turned down count against it. Picked photos count too when their depth map is in metres; a portrait's blur map is not.
- **Unfinished sets wait.** Photos and their list (`draft.json`, `ScanCore/PhotoDraft.swift`) lie in `Application Support/PhotoDraft`, saved after every change and left out of the backup. A photo that is there but not in the list (the app was stopped in between) is kept, without its slot. The sheet opens with them next time, after a crash too; × asks whether to keep or delete them, and making the model empties the folder.
- **When it fails** for too little overlap, the queue says so in terms of photos and offers no camera: there is nothing to add shots to.
- **Privacy.** The system picker needs no access to the library; the app gets only what was picked, copies it into the scan under names of its own and uploads nothing.

### The photo camera

"Take photos" in the sheet opens a camera that says where to stand and shoots by itself. Spec: [2026-12-24-photo-camera](../specs/2026-12-24-photo-camera.md).

```mermaid
flowchart LR
  S["LiDAR camera + motion sensors<br/>PhotoCameraSession"] -->|"20 readings a second"| G["PhotoGuide<br/>which slot, which hint,<br/>shoot or not"]
  G -->|hint| H["chip · arrow · dial · slots"]
  G -->|"still, sharp, at an empty slot"| T["photo: HEIC + distances"]
  T --> A["the set, saved at once"]
  A --> G
```

- **An object has 34 slots** round it at three heights: 16 low, 12 higher, 6 from above. The person keeps the thing in the middle of the frame and walks round it; the phone's attitude alone tells which slot that is, so there is nothing to set up. The rings round the shutter are those slots seen from above, the person at the bottom.
- **A place has slots one after another.** The next photo is taken when it repeats 50 to 75% of the last one, measured on small grey copies of the live picture (`PhotoOverlap`). Before a bare wall there is nothing to measure: the hint says so, and the person presses the shutter.
- **The first photo is the person's**, by the shutter; the rest come by themselves when the phone is still, the picture sharp and the slot empty. "Auto" switches that off; the shutter works anywhere, always.
- **After a break** (another app, heat, the sheet closed) the sensors count from a new zero. The last photo shows faintly over the picture: stand there, press once, and the slots go on. That press takes no photo.
- **Tap a taken slot** to look at the photo and take it again.
- **What is in a photo:** HEIC up to 12 MP from the main lens, no flash, one white balance for the whole set, LiDAR's depth map inside. A photo whose depth map can't be read back is saved without one. Without LiDAR the same camera works, without the size.
- **When it can't run** (no permission, another app has it, too hot, no space) it says so in the same screens as the capture; photos taken so far stay.

Code: `App/Photos/` (sheet, intake, strings), `App/Photos/Camera/` (session, model, screen), `ScanCore/PhotoGuide.swift` and `PhotoOverlap.swift` (slots, hints, overlap), `ScanCore/PhotoSet.swift` (counts, file types, names, size). `PhotogrammetrySession` reads only `.heic`, `.jpg`, `.jpeg` and `.png` from a folder, so HEIF is renamed and TIFF and DNG (ProRAW) become JPEG with their metadata. Spec of the whole: [2026-12-24-photos-and-plans](../specs/2026-12-24-photos-and-plans.md).

## States

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Waiting: "Process" · "Reprocess" · "Try again"<br/>(status = processing)
  Waiting --> Running: queue free, no pause
  Waiting --> Held: thermal critical · Low Power Mode · background without task
  Held --> Waiting: cooled down · "Continue anyway" · app reopened
  Running --> Ready: model written → status = ready
  Running --> Failed: error → status = failed + failure.code
  Running --> Captured: "Cancel" → captured (ready if a model already existed)
  Running --> Waiting: pause at stage boundary · background task ended ·<br/>app terminated → from checkpoint
  Waiting --> Captured: "Remove from queue"
  Failed --> Waiting: "Try again"
  Ready --> [*]
  Captured --> [*]
```

Progress advances through the four design stages: **Frames · Reconstruction · Textures · Saving**. Session stages (`preProcessing`, `imageAlignment`, `pointCloudGeneration`, `meshGeneration`, `textureMapping`, `optimization`) are mapped onto those four. When the session does not report a stage, it is inferred from the completed fraction. Percentage only increases and holds at 99% until the file is written. Remaining time comes from the system's estimate, smoothed across samples; when unavailable, it is derived from observed throughput after at least 15 s and 3%. Display format: `"<1 min"`, `"~3 min"`, and above 10 min in 5-minute steps.

## Pauses

| Reason | When | What the user sees | What happens next |
|---|---|---|---|
| Thermal `critical` | before start and at stage boundaries | `"Paused: the device is hot"` | resumes automatically once it cools down |
| Low Power Mode | same | `"Paused: Low Power Mode"` and `"Continue anyway"` | either tapping the button or turning off Low Power Mode |
| Background without task | app moved to background without a `BGContinuedProcessingTask` | `"Continues when Lidarka is open"` | resumes as soon as the app is opened |

An already running job pauses only at a stage boundary. At that point the checkpoint preserves completed work, so the next run picks up from there.

## Keeping the screen awake

While a job runs in the foreground, the screen stays awake and does not lock: on iPhone, Object Capture reconstruction only runs in the foreground, and locking the screen would interrupt it. `ProcessingRunner` holds the `.processing` reason in `IdleTimerGuard` (`App/Shared/IdleTimerGuard.swift`), the sole owner of `UIApplication.isIdleTimerDisabled`:

- **acquires** when a job starts in the foreground, or when the app returns to the foreground while a job is still running or restarting;
- **releases** immediately on pause (thermals, background without task), on cancellation (even before the engine finishes stopping), on failure, when the queue empties, and when the app enters the background even if the job keeps running there;
- does not release between consecutive queued jobs, so the screen does not flicker.

Capture holds its own `.capture` reason, and the Object Capture lab holds `.labCapture` and `.labReconstruction`. The idle timer is re-enabled only when zero reasons remain, so closing capture never cancels processing's wake lock, and vice versa.

## Background

```mermaid
sequenceDiagram
  participant P as User
  participant R as ProcessingRunner
  participant S as BGTaskScheduler
  participant E as PhotogrammetrySession
  P->>R: "Process" (app open)
  R->>E: start job immediately
  R->>S: register(<bundle id>.processing.<UUID>) + submit(.fail, GPU if available)
  S-->>R: launch handler → BGContinuedProcessingTask
  R->>S: progress (1000 units per scan), title and "stage · % · ~min"
  Note over P,S: System Live Activity: Lock Screen, Dynamic Island
  P->>P: leaves the app
  alt background GPU available (iPad with M3+)
    E-->>R: work continues
  else CPU only (iPhone)
    E-->>R: continues while system allows; error = pause, not failure (up to 3 times)
  end
  alt system or user stopped the task
    S-->>R: expirationHandler → stop at checkpoint, resumes in foreground
  else queue empty
    R->>S: setTaskCompleted(success:)
    R->>P: notification "Model ready" / "Couldn't process" if app is not on screen
  end
```

- **One task for the entire queue run.** This follows Apple DTS guidance. Its Live Activity shows combined progress: completed scans plus the fraction of the current scan.
- **Requested only from the foreground** and only once work has already started. Job startup does not wait for it: if the system declines the request, processing simply runs while the app stays open.
- **Identifiers.** `Info.plist` permits the `$(PRODUCT_BUNDLE_IDENTIFIER).processing.*` wildcard. Each request gets a fresh `…processing.<UUID>`, and its handler is registered before each submission: re-registering the same ID crashes the app.
- **API.** Uses `submitTaskRequest(_:)` on iOS 27+ and `submit(_:)` on iOS 26 (deprecated in 27). Strategy is `.fail`: start now or fail immediately, without queueing in the system.
- **Force quit** from the app switcher cancels the task without firing a callback. The journal records that the app was in the background, so such termination is not counted as a crash. On the next launch, the job resumes from its checkpoint.

### iOS limitations

| Device | Background | What S15 says |
|---|---|---|
| iPad with M3 and newer (`supportedResources` contains `.gpu`) | background GPU, processing keeps running | `"Processing continues in the background — progress on the Lock Screen."` |
| iPhone (per DTS, Dec 2025: no iPhone supports background GPU) | CPU only: the system may throttle or stop work | `"Keep Lidarka open for the fastest result…"` |
| Simulator | neither `BGContinuedProcessingTask` nor `PhotogrammetrySession` is available | queue immediately returns `unsupported` |

The banner never promises what the device cannot do: copy is chosen based on `BGTaskScheduler.supportedResources`.

## Background GPU entitlement

`App/Lidarka.entitlements` contains two keys:

```xml
<key>com.apple.developer.background-tasks.continued-processing.gpu</key>
<true/>
<key>com.apple.developer.kernel.increased-memory-limit</key>
<true/>
```

The second raises the memory ceiling for Quick LiDAR's pool and finalization on 6 GB devices ([quick-lidar § Finalization memory](quick-lidar.md#finalization-memory)). It is a standard App ID capability ("Increased Memory Limit"): no special Apple approval is required, and automatic signing enables it on the App ID automatically, just like background GPU. The code does not hard-depend on it either: budgets are computed from `os_proc_available_memory`, so without the key they are simply smaller. The key can be removed independently without touching the first one.

The file is wired in via a single line in `project.yml` (target `Lidarka` › `settings.base`):

```yaml
CODE_SIGN_ENTITLEMENTS: App/Lidarka.entitlements
```

**How to disable.** If signing, provisioning, or App Store Connect rejects it ("Background GPU Access" not enabled on the App ID or requiring an Apple request), delete that line and run `xcodegen generate`. The code does not depend on the entitlement: GPU is only requested when the system advertises it, a GPU-rejected submission is retried without GPU, and without the entitlement the background task runs on CPU. Local `run build` and `run test` compile unsigned, so entitlement issues only surface when archiving for TestFlight.

## Failure codes

`failure.code` is stable and relied on by the UI and tests. The system error text is preserved verbatim in `failure.message` but is never shown to the user.

| Code | When | What the user sees | Actions |
|---|---|---|---|
| `not-enough-images` | no frames; `stitchingIncomplete`; half or more frames unusable | `"Not enough overlapping shots. Add more?"` | `"Add more shots"` (new capture) |
| `out-of-memory` | error after a memory warning; killed twice by the system after warnings | `"This scan needs more memory than the device could give."` | `"Try again"` |
| `insufficient-storage` | `PhotogrammetrySession.Error.insufficientStorage` | `"Not enough free space to build the model."` | `"Try again"` |
| `interrupted` | app terminated during foreground processing three times in a row | `"Processing kept stopping before it finished."` | `"Try again"` |
| `unsupported` | device without `PhotogrammetrySession`, Simulator | `"This device can't build models."` | — (raw data is for Mac) |
| `reconstruction-failed` | any other reconstruction error | `"Couldn't build a model from these frames."` | `"Try again"` |

`"Try again"` simply puts the scan back in the queue (`ScanLibrary.markForReprocessing`).

## Journal and crash-loop protection

The journal is a small JSON file written atomically on every state transition (progress updates on stage changes or every 15 s). For each job it records: enqueue timestamp (FIFO key), launch count, whether a run is active and where (foreground or background), whether a memory warning occurred, termination count, last stage, and last fraction.

On app launch, a job still marked as "running" means the app terminated mid-job:

- foreground termination: +1; after **3** in a row → `interrupted`;
- of those, after a memory warning: +1; after **2** → `out-of-memory`;
- background termination does not count (the OS is entitled to kill backgrounded apps);
- otherwise the job resumes from its checkpoint, and S15 shows `"Resumed from 42%"`.

A corrupted journal or one from a newer schema version is treated as empty; the queue is then reconstructed from scan manifests ordered oldest-first.

## Notifications and accessibility

- **Permission** for notifications is requested once in the app's lifetime when the first job starts, without waiting for the response. Notifications (`"Model ready"`, `"Couldn't process “…”"`) are delivered only when the app is not on screen.
- **VoiceOver** announces stage transitions and the 25 / 50 / 75% thresholds at most once every 15 s, plus the final outcome. The toolbar ring reads `"Processing queue, 2 scans"`. Queued cards can be removed via a VoiceOver custom action.
- **Dynamic Type** up to AX5: error action buttons stack vertically. **Reduce Motion:** only the ring (`ProgressRing`) animates, and it respects the setting; stage indicators (`ProgressStages`) do not animate.

## Where the code lives

| File | Contents |
|---|---|
| `ScanCore/ProcessingQueue.swift` | `ProcessingJournal` (FIFO, launches, recovery), `ReconstructionStage` |
| `ScanCore/ProcessingPolicy.swift` | pauses, `ProcessingFailureCode`, error classification |
| `ScanCore/ProcessingProgress.swift` | progress, `ETAEstimator`, `ProcessingETA`, announcements |
| `ScanCore/ProcessingTransitions.swift` | manifest transitions: prepare, ready, failed, cancelled |
| `ScanCore/USDZArchive.swift` | USDZ inspection and texture sizes without RealityKit |
| `App/Processing/ProcessingRunner.swift` | `@MainActor` queue: startup, pauses, background, journal, results |
| `App/Processing/ReconstructionEngine.swift` | `PhotogrammetrySession` (device) / `unsupported` (Simulator) |
| `App/Processing/LidarReplayEngine.swift` | engine for Quick LiDAR scans: raw `capture/lidar` → CPU model, `pipelineVersion` `lidar-tsdf-1` ([quick-lidar](quick-lidar.md)) |
| `App/Processing/BackgroundProcessing.swift` | `BGContinuedProcessingTask`, log `com.dutchakdev.lidarka` / `processing` |
| `App/Processing/ProcessingNotifier.swift` | local notifications |
| `App/Processing/ProcessingScreen.swift` | S15 screen and library toolbar ring |

## Tests

| What | Where | Command |
|---|---|---|
| Journal, pauses, codes, ETA, announcements, manifest transitions, USDZ | `Packages/LidarkaCore/Tests/ScanCoreTests/Processing*Tests.swift`, `USDZArchiveTests.swift` | `scripts/swift-linux.sh test` |
| Photos to 3D: picking, repeats, limits, the queued scan, the draft, the size | `Packages/LidarkaCore/Tests/ScanCoreTests/PhotoSetTests.swift`, `AppTests/PhotoImportTests.swift` | both commands |
| Photo camera: slots, hints, automatic shots, breaks, overlap; the model over a stand-in camera | `Packages/LidarkaCore/Tests/ScanCoreTests/PhotoGuideTests.swift`, `AppTests/PhotoCameraTests.swift` | both commands |
| Runner with fake engine: FIFO, failures, cancellation, thermals, Low Power Mode, background, post-launch recovery, idle timer; `unsupported` on Simulator | `AppTests/ProcessingRunnerTests.swift`, `AppTests/IdleTimerGuardTests.swift` | `bash scripts/remote-xcode/remote-xcode.sh run test` |

**On-device verification** (Simulator cannot exercise these):

1. Process an Object scan: stages, %, ETA on S15, ring and % on the card, model metadata in Details (triangles, dimensions, texture). Screen stays awake throughout processing, and returns to the system "Auto-Lock" behavior once done.
2. Leave the app during processing: Live Activity appears on the Dynamic Island and Lock Screen; notification arrives upon completion.
3. Stop the task from the Live Activity: the scan stays queued and resumes from its checkpoint once the app is reopened.
4. Kill the app during foreground processing: on relaunch, `"Resumed from N%"` appears.
5. Enable Low Power Mode: job pauses with `"Continue anyway"`.
6. From photos: 50, 100 and 200 photos of an object; a facade and a room as "Place": time, memory, heat. Set the size by two points, then compare another distance with a tape.
7. The photo camera: all 34 slots round an object without touching the screen; a facade as "Place"; the arrow points the right way; a call and a trip to another app in the middle; the model's size against a tape; heat after 100 photos.
8. Logs: Console, subsystem `com.dutchakdev.lidarka`, category `processing` — check whether the system granted the task and whether GPU was included.
