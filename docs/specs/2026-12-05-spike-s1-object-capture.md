# Spec · Spike S1: Object Capture on iPhone 18 Pro Max (iOS 27)

> 2026-12-05 · product plan: [02 §11, S1](../02-product-plan.md). Test device: iPhone 18 Pro Max (`iPhone19,7`), iOS 27.3. The first TestFlight build reported Tier **Full** and all 4 modes on it.

**Goal:** before starting step 3 (object capture), know what Object Capture is capable of on our flagship device. The answers drive the UX of screens S06–S11 and S15, the Mac companion decision, and the budgets in plan §8.

## Questions

| # | Question | How we answer it |
|---|---|---|
| Q1 | Is `ObjectCaptureSession` stable on iOS 27? iPhone 17 Pro on iOS 26.4–26.5 had known `sensorFailed` / 4004 errors | 5+ captures without failure; every state and error is logged |
| Q2 | Which `PhotogrammetrySession` detail levels does iOS 27 accept on device? | Try every level (`.preview`, `.reduced`, `.medium`, `.full`, `.raw` — whatever exists in the SDK) and record whether it is supported or the error |
| Q3 | How long does `.reduced` reconstruction take on A19 Pro? | Time from request to output file at ~100 and ~200 frames |
| Q4 | What does the output look like? | Triangles, textures (count × resolution), USDZ size, dimensions in cm; scale error against a tape measure |
| Q5 | What is the resource cost? | Peak `phys_footprint` during capture and reconstruction, `thermalState` transitions over time, battery drain |
| Q6 | Area mode | Whether it is available in the SDK and works the same way (verify if present in the API) |
| Q7 | Backgrounding (optional) | What happens to reconstruction when the app enters the background. Whether `BGContinuedProcessingTask` works **without new entitlements**. We **do not** add new capabilities or entitlements in the spike: that stays an open question |

## What We Are Building — Lab (Internal Tool)

- Screen `App/Lab/ObjectCaptureLabScreen.swift`. Opened from the internal tools menu (`App/Internal`), visible only in Debug and TestFlight. Simple system UI in English via `Text(verbatim:)`; requires no custom design.
- **Run list.** Each run shows date, mode, frame count, status, and reconstruction time. From here — "New capture" with object / area selection.
- **Capture.** Full-screen `ObjectCaptureView` + minimal overlay:
  - session state, feedback, shot counter;
  - state-dependent buttons (Continue → Start capture → Finish), and after a pass — new pass with/without flip, or finish;
  - Cancel.
- **Run detail.** Reconstruction at a chosen level with progress and ETA. "Ruler size, mm" field — manual tape-measure reading of the largest dimension used to compute scale error. Also Quick Look preview of the model and actions:
  - **Copy report** — compact JSON to clipboard so the owner can paste it into chat;
  - **Share** — USDZ and `report.json`;
  - **Delete**.
- **Run data** — `Documents/Lab/<run-id>/`: `Images/`, `Checkpoint/`, models, `report.json`. Exposed in Files via `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`. Raw frames will also be reused for Spike S6 (Mac processing).
- **Report** `report.json`:
  - device, iOS, mode, configuration;
  - state timestamps;
  - frames and passes;
  - verbatim errors;
  - every reconstruction attempt: level, outcome or error, duration, output metrics;
  - resource summary: peak memory, thermal changes, battery at start and finish.

  The report model and metric aggregation are pure types with unit tests in `AppTests`.
- **Info.plist:**
  - `NSCameraUsageDescription` (en + uk via `InfoPlist.xcstrings`; meaning: "camera and LiDAR for capture; frames do not leave the device");
  - file-sharing keys.
- **Simulator:** Object Capture is not supported there. The lab surfaces this clearly and tests pass.

## Acceptance Criteria

1. `run build` and `run test` exit 0. Unit tests for the report model and metrics are green.
2. The lab opens from the menu. In Simulator it shows an "unsupported" state without crashing.
3. [`docs/spikes/s1-object-capture.md`](../spikes/s1-object-capture.md) contains:
   - questions;
   - how to run it;
   - **owner protocol**: 3 objects — ~10 cm mug, shoe, small-detail object; 3 passes each with flips; reconstruction at every level; tape-measure check; Copy report → chat;
   - empty results table to fill in after TestFlight;
   - conclusions.
4. The TestFlight build is produced by the integrator after merging with step 1, not by the implementer.

## Plan

Filled in by the implementer before coding. RealityKit / Object Capture APIs are verified against current documentation (Context7 / Apple), not from memory.

**Filled in 2026-12-05.** APIs verified against Apple's JSON documentation (`developer.apple.com/tutorials/data/documentation/realitykit/…`, `…/backgroundtasks/…`) and Context7 (`/websites/developer_apple_realitykit`, `/websites/developer_apple_realitykit_photogrammetrysession`). Details are in the [spike document](../spikes/s1-object-capture.md#api-notes).

- **Pure lab core** (`App/Lab/Model/`, no RealityKit, tested in `AppTests` on Simulator):
  - `LabReport` — `report.json` schema. Timeline timestamps are stored as seconds since run creation so durations do not change after decoding. Includes a compact chat export (omitting timeline and resource samples) and an `interrupted` marker for runs cut short by a crash or process kill;
  - metrics: state durations, resource summary (peak `phys_footprint`, minimum `os_proc_available_memory`, time in each `thermalState`, battery), scale error against the tape measure;
  - `USDZInspector` reads the USDZ zip directory and PNG/JPEG headers to obtain texture count, resolution, and size without RealityKit.
- **Device** (`#if !targetEnvironment(simulator)`, files import both RealityKit and SwiftUI):
  - capture: `ObjectCaptureSession` + `ObjectCaptureView`; logging from `stateUpdates`, `feedbackUpdates`, `numberOfShotsTakenUpdates`, `userCompletedScanPassUpdates`. `cameraTracking` is observed directly: `Tracking` is not `Sendable`, so `cameraTrackingUpdates` cannot be iterated in Swift 6;
  - area: `startCapturing()` directly from `.ready` (documented freeform capture) and `hideObjectReticle(true)`; reconstruction with `isObjectMaskingEnabled = false`;
  - Q2: `Request.Detail` is `RawRepresentable`. In iOS code (SDK 27.2), only `.reduced` compiles: docs list `.raw` as iOS 17+, yet the compiler rejects it, while `.preview`, `.medium`, `.full`, and `.custom` are macOS-only. Therefore the lab probes every value the runtime constructs via `init(rawValue:)` and attempts each one. The report is flushed before starting each attempt: if an attempt crashes the app, it remains recorded as `interrupted`;
  - each attempt runs its own `PhotogrammetrySession` in a nonisolated task (the type is not `Sendable`). Only `Sendable` events cross out. Model metrics come from `Entity(contentsOf:)` (triangles, extents) and `USDZInspector`.
- **Q7** — observation only: scene phases and progress during reconstruction are logged. `BGContinuedProcessingTask` requires `BGTaskSchedulerPermittedIdentifiers`, and background GPU requires entitlement `com.apple.developer.background-tasks.continued-processing.gpu`. We do not enable those in the spike; the question remains open.
- **Info.plist:** `NSCameraUsageDescription` (en + uk in `App/InfoPlist.xcstrings`), `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`. No new entitlements or dependencies.
