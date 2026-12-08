# Spec · MVP Step 3: Object and Area Capture

> 2026-12-05 · design: [03 §7 F2, §8 S03, S06–S11, S29, §10.8](../03-design-brief.md), [05 · edit 1](../05-design-review.md), [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) sheets 2, 7–10, 17 · API: [Spike S1](../spikes/s1-object-capture.md) · developer reference: [`docs/dev/capture.md`](../dev/capture.md).

**Goal.** Production capture flow built on `ObjectCaptureSession`: from the "Scan" button to a scan bundle that survives a crash and is picked up by processing (step 4). Supported modes are **Object** and **Area**. Quick LiDAR and Room will come later, with no teasers.

## What We Are Building

| Screen | Contents |
|---|---|
| S03 | Camera pre-prompt before the system permission dialog; "denied" state → Settings / Back to Library |
| S06 | Camera; switcher showing only currently available modes (`DeviceCapabilities.availability == .available` among Object · Area); "what this mode is for" card on first visit; Auto/Manual; "?" → S07 |
| S07 | 4 tips: background, lighting, movement, flipping. Shown automatically on first entry, then via "?"; "Don't show again" |
| S08 | Bounding box: "Adjust the box", "No box — it's an area" → Area mode, "Start capture" |
| S09 | HUD: single chip chosen by priority, "Pass N of 3", "84 / max", Auto/Manual (manual uses shutter `requestImageCapture()`), pause, progress, "Finish"; §10.8 haptics with a setting |
| S10 | After a pass: Flip (recommended, N more) / Can't be flipped (lap from higher up) / Finish; `objectNotFlippable` dims "Flip" |
| S11 | Capture review before `finish()`: point cloud (`ObjectCapturePointCloudView`), frames/passes, "On device" → `.processing`, "Later" → `.captured`, name, Add shots / Process |
| S29 | Single interruption pattern: backgrounding and phone call, thermal `.serious` / `.critical` (no timer), battery ≤ 10%, storage < 1 GB / < 300 MB, camera in use, tracking lost, session failure |

**Data.** The `<UUID>.scan` bundle is created when the camera session starts (`status = .capturing`); frames and checkpoint are written inside. `capture` is updated during capture (a crash leaves a recoverable bundle). At the end: `capture`, name, 512 px `thumbnail.jpg`, final status, `onClose(id)`. Canceling asks for confirmation, deletes the bundle, and calls `onClose(nil)`.

**Out of scope.** "Maximum on Mac" (companion does not exist yet), coverage percentage and "too few frames from below" (not exposed by the API), coverage audio tones (no coverage signal), "area > 2 m" warning (no scene size), thumbnail of the last scan in S06.

## Acceptance Criteria

1. `scripts/swift-linux.sh test` and `remote-xcode run test` are green; `run build` exits 0.
2. All decision logic lives in pure, tested types: chip priority, passes and flipping, storage/battery/thermal thresholds, pauses, naming, status transitions, thumbnail frame selection. The flow (`CaptureModel`) is tested in Simulator with a fake session: bundle, statuses, cancel, failure, interruptions.
3. In Simulator, the flow shows the "Capture unavailable" state without crashing (tested).
4. Strings live in String Catalog `App/Capture/Capture.xcstrings`, source `en`, `uk` from the PDF; coverage test included.
5. VoiceOver announces chips, passes, and progress in 25% steps; HUD scales up to XXXL; Reduce Motion disables springs.
6. `docs/dev/capture.md`: state diagram, interruption table, data contract, on-device checklist.

## Plan

1. **ScanCore `Capture*.swift` + Linux tests:** `CaptureIssue`/`CaptureFeedback`/`CaptureFeedbackFilter` (priority, chip hold ≥ 1 s, haptics ≤ 1 / 2 s); `CapturePasses` (passes, flipping, S10 plan, progress estimate); `CaptureLimits`/`CapturePauses` (thresholds and pauses); `CaptureNaming`; `CaptureReviewChoice` + `ScanManifest` transitions (`newCapture`, `recordCaptureProgress`, `finishCapture`); `CaptureFrames` (frames on disk, thumbnail frame, empty leftovers); `CaptureModeMenu`.
2. **LidarkaUI (additive):** `InterruptState` with custom content (failure, "unavailable", "out of storage"); public `captureGlass`.
3. **App/Capture:** `CaptureSessionDriving` protocol (device-only `ObjectCaptureSession` adapter, fake in tests) → `CaptureModel` (steps, pauses, chips, bundle) → monitors (thermal, battery, storage, calls, camera interruptions) → screens S03–S11, S29 → strings and accessibility.
4. **AppTests `Capture*`:** model with fake session, strings, screen rendering, "unavailable" state in Simulator.
5. **Documentation** and verification: Linux tests, `run build`, `run test`.

API verified against Apple documentation (JSON docs `developer.apple.com/tutorials/data/documentation/…`), 2026-12-05: `pause()` / `resume()` / `isPaused` (iOS 17), `isAutoCaptureEnabled` and `shouldPlayHaptics` (iOS 18), `requestImageCapture()` + `canRequestImageCapture`, `ObjectCapturePointCloudView` ("review the captured 3D model before finishing"), `ObjectCaptureView` can be removed and recreated with the same session, `beginNewScanPass*` is only available in Object mode.
