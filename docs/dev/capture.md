# Capture: Object, Area, Quick LiDAR (`App/Capture`)

The flow from the **Scan** button to a scan bundle. It covers screens S03, S06–S12, and interruptions S29. There are three modes: **Object** and **Area** on `ObjectCaptureSession` (RealityKit), and **Quick LiDAR** on ARKit + Metal. This document describes the shared flow and Object Capture; Quick LiDAR (S12, fusion, raw data) is in [quick-lidar](quick-lidar.md). Spec: [2026-12-05-capture-flow](../specs/2026-12-05-capture-flow.md). Design: [03 §8](../03-design-brief.md) and [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf), sheets 2, 7–10, 17. API verified against [spike S1](../spikes/s1-object-capture.md).

```mermaid
flowchart LR
  LIB["Library<br/>Scan button"] -->|"CaptureFlowView(libraryRoot:onClose:)"| GATE
  GATE["CaptureGate<br/>unavailable · S03 permission · camera"] --> SCREEN["CaptureScreen<br/>mode engine · monitors · idle timer · haptics"]
  SCREEN --> MODEL["CaptureModel<br/>Object · Area<br/>steps · pauses · chip · bundle"]
  SCREEN --> QL["QuickLidarModel<br/>Quick LiDAR (quick-lidar.md)"]
  MODEL <-->|"hand-off in switcher"| QL
  MODEL --> DRIVER["CaptureSessionDriving<br/>ObjectCaptureDriver (device)<br/>FakeCaptureSession (tests)"]
  MODEL --> CORE["ScanCore Capture*<br/>chip priority · guidance · counter · passes · thresholds · names · statuses"]
  MODEL -->|"&lt;UUID&gt;.scan"| BUNDLE[("scan bundle")]
  MON["CaptureMonitors<br/>thermal · battery · storage · call · camera"] --> MODEL
  MON --> QL
```

## Where things live

| File | Responsibility |
|---|---|
| `CaptureFlowView.swift` | Entry point and contract for the library. Contains `CaptureGate` (unavailable → S03 → camera), permission screen S03, and the “Capture unavailable” state. |
| `CaptureScreen.swift` | Selects the mode engine (`CaptureEngine`: Object Capture or Quick LiDAR), creates the model and monitors, and hands off the camera between engines. Owns the idle timer (reason `.capture` in `IdleTimerGuard`, [processing](processing.md#keeping-the-screen-awake)), haptics, Magic Tap, cancel dialog, pause screens, and failure states. |
| `CaptureCameraOverlays.swift` | Camera overlays: S06 (switcher, mode card, shutter, Auto/Manual), S08 (bounding box), S09 (HUD), feedback chip, guidance card, banners. |
| `CaptureTipsSheet.swift` | S07, four tips. |
| `CaptureReviewViews.swift` | S10 “between passes” and S11 **Capture review**. |
| `CaptureModel.swift` | Flow state machine (`@MainActor @Observable`). |
| `CaptureSessionDriving.swift` | Session protocol, states, failures, and events. |
| `ObjectCaptureDriver.swift` | `ObjectCaptureSession` adapter. Device-only: unavailable in the Simulator. |
| `CaptureMonitors.swift` | Watches thermal state, battery, free storage, phone calls, and camera interruptions. Reports to any model via `CaptureMonitorReporting`. |
| `QuickLidar/` | Quick LiDAR: ARKit camera, Metal fusion, pipeline, model, and screen S12 ([quick-lidar](quick-lidar.md)). |
| `CaptureEnvironment.swift` | Device info, available modes (Object Capture, ARKit depth), camera permission, VoiceOver, haptics, thumbnail generation. |
| `CaptureL10n.swift`, `Capture.xcstrings` | Copy: `Capture` table, source `en`, `uk` translation. |
| `Packages/LidarkaCore/Sources/ScanCore/Capture*.swift` | UI-free decision logic, tested on Linux. |

## Modes and engines

The S06 switcher (sheet 7) shows only the modes the device actually supports. **Object** and **Area** share one Object Capture session, while **Quick LiDAR** runs its own ARKit session.

| Device | Switcher | Initial mode |
|---|---|---|
| Tier A: LiDAR + Object Capture (A14+) | “Object · Quick LiDAR · Area” | Last used (`capture.lastMode`), otherwise **Object** |
| Tier B: LiDAR without Object Capture (iPad Pro 2020, A12Z) | None, Quick LiDAR only | **Quick LiDAR** |
| No LiDAR, Simulator | — | “Capture unavailable” |

Modes can be switched by tapping the switcher or swiping on the camera, but only before capture starts: in Object Capture during `aiming`, in Quick LiDAR during `ready`. Switching between Object and Area stays in the same session. Switching to the other engine is a **hand-off**:

```mermaid
sequenceDiagram
  actor U as User
  participant OC as CaptureModel (Object Capture)
  participant S as CaptureScreen
  participant QL as QuickLidarModel (ARKit)
  U->>OC: switcher → Quick LiDAR
  OC->>OC: cancel() session, delete empty bundle, step = closed
  OC->>S: onHandOff(.quickLidar)
  S->>S: tearDown(): monitors, idle timer
  S->>QL: open(.quickLidar): new model, start()
  Note over QL: bundle is created only on Record
  U->>QL: switcher → Object / Area
  QL->>QL: stop() ARKit
  QL->>S: onHandOff(.object)
  S->>OC: open(.object): new Object Capture session
```

Two cameras never run simultaneously: the old session stops before the new one starts. Hand-off does not close the flow (`onClose` is not called), and `capture.lastMode` remembers the new mode.

## States

```mermaid
stateDiagram-v2
  [*] --> Gate
  Gate --> Unsupported: no supported modes (Simulator, no LiDAR)
  Gate --> Permission: camera not authorized
  Permission --> Gate: granted / returned from Settings
  Gate --> starting: camera authorized
  starting --> noRoom: free space < 300 MB
  noRoom --> starting: Try again
  starting --> aiming: session .ready (bundle already created)
  aiming --> detecting: shutter, Object (startDetecting)
  detecting --> aiming: No box — it's an area
  detecting --> capturing: Start capture
  aiming --> capturing: shutter, Area (startCapturing)
  capturing --> betweenPasses: pass completed / Finish (Object)
  capturing --> review: Finish (Area)
  betweenPasses --> aiming: Another lap, flip (beginNewScanPassAfterFlip)
  betweenPasses --> capturing: Another lap from higher up / Can't be flipped? (beginNewScanPass)
  betweenPasses --> review: Done — quick / full model
  review --> capturing: Add shots
  review --> betweenPasses: Add shots after a completed lap
  review --> saving: Process / Save (finish)
  saving --> closed: bundle finalized, onClose(id)
  capturing --> failed: session failure
  failed --> review: Save what was captured (frames exist)
  aiming --> closed: X / cancel → bundle deleted, onClose(nil)
  capturing --> closed: cancel with confirmation
  closed --> [*]
```

`starting`, `aiming`, `detecting`, and `capturing` are camera steps. A pause screen can sit on top of them (next section). In `betweenPasses` and `review`, the camera is hidden and the session is `pause()`d: Apple recommends pausing the session whenever `ObjectCaptureView` is off screen.

Sequence of Object Capture calls made by the model:

| Step | Call | What we wait for |
|---|---|---|
| start | `start(imagesDirectory:configuration:)` once per session: `checkpointDirectory`, `isOverCaptureEnabled = false` | `.ready` |
| S06 → S08 | `startDetecting()`; `false` means there is no surface under the reticle (“Point at the object” chip) | `.detecting` |
| S08 → S09 | `startCapturing()` | `.capturing` |
| Area | `startCapturing()` straight from `.ready` | `.capturing` |
| S10 | `beginNewScanPassAfterFlip()` (back to `.ready`, new box) or `beginNewScanPass()` | — |
| manual capture | `requestImageCapture()` when `canRequestImageCapture`; `isAutoCaptureEnabled = false` | `numberOfShotsTaken` |
| S11 “Process” | `finish()`: valid only in `.capturing`; after a flip the model calls `startCapturing()` first | `.finishing` → `.completed` |
| cancel | `cancel()` | `.failed(.cancelled)`, capped at 3 s |

`shouldPlayHaptics = false`: the flow drives haptics itself (§10.8), respecting the “Frame haptics” setting.

## Interruptions (S29)

Each pause has its own reason (`CapturePauseReason`). Multiple reasons can be active at once. The screen displays the highest-priority one, and the session resumes only when none remain. Priority: storage → thermal → camera busy → call → background → user pause → inactive → tips.

| Event | Source | What the user sees | Session | How we exit |
|---|---|---|---|---|
| Pause | ⏸ button, Magic Tap | S09 “Paused · pass N of 3 · K frames saved”: Continue / End pass / Cancel capture | `pause()` | “Continue” |
| Control Center, notification banner | `scenePhase == .inactive` | nothing | `pause()` | automatically once `.active` again |
| Backgrounding | `scenePhase == .background` | pause screen on return | `pause()`, progress written | “Continue” |
| Phone call | `CXCallObserver` + `scenePhase` | “Call” · Continue | `pause()` | “Continue” |
| Thermal `.serious` | `ProcessInfo.thermalState` | banner “Device is hot. Preview quality is reduced.” · Got it | running | dismissible; disappears automatically at `.fair` |
| Thermal `.critical` | same, or `videoDeviceNotAvailableDueToSystemPressure` | “Let the device cool down” with no timer | `pause()` | automatically once state drops to `.fair` or lower; `.serious` does not lift the pause |
| Battery ≤ 10% | `UIDevice.batteryLevel` every 5 s, unplugged | banner “Battery N%” · Finish | running | plugging in or “Finish” → S11 |
| Storage < 1 GB | `volumeAvailableCapacityForImportantUsage` every 5 s | banner “Low storage” | running | — |
| Storage < 300 MB | same; on launch — “Not enough space” screen | “Out of space · K frames saved” · Finish capture | `pause()`, progress written | S11 only; “Add shots” disabled |
| Camera in use | `AVCaptureSession.wasInterruptedNotification` (`videoDeviceInUseByAnotherClient`, Split View) | “Camera in use” · Try again | `pause()` | “Try again”; after `interruptionEnded`, becomes a regular pause |
| Tracking lost | `cameraTracking != .normal` | blocking chip “Go back to where you stopped” | running | automatically |
| Session failure | `.failed(error)` | “Capture interrupted” / “Camera stopped” / “Tracking lost” · K frames saved | ended | “Save what was captured” → S11 without point cloud, or “Cancel capture” |

Only one chip is shown at a time, ordered by `CaptureIssue` priority: tracking → too dark → moving too fast → too close/too far → out of frame → low light → object not detected → enough shots. A chip stays up for at least 1 s; a higher-priority chip replaces it immediately. Warning/error haptics fire at most once every 2 s. VoiceOver announces every new chip (blocking ones at high priority), end of pass, and 25% progress milestones (Area only). If an issue persists, the chip yields to [guidance](#guidance-captureguidance).

## Capture HUD (S09): counter and ring

| Element | What it shows | Why |
|---|---|---|
| Counter (`CaptureShotCounter`) | “16 frames”; from 80% of the limit — “30 left before the limit”; at the limit — “200 frames — the limit” and the “Enough shots” chip. Near the limit, VoiceOver reads both: “170 frames, 30 left before the limit” | `maximumNumberOfInputImages` is a ceiling, not a target. “16 / 200” was being misread as “you need 200 frames” |
| Ring (`CaptureProgress.ring`) | Object: no ring, slot stays empty so buttons do not shift. Area: fraction of the limit | Object Capture's dial around the object fills by viewing angle rather than frame count, and only exposes “lap completed” (`userCompletedScanPass`). The old estimate (“one third of the limit per pass”) disagreed with the dial and also looked like a frame quota. There is no honest “frames per lap” number, so Object progress is the dial alone. Area has no dial, so the limit is the measure |

## Between passes (S10): equal options

There is no quality tier selection before capture. After each pass, two equal rows appear with no “recommended” label, so the user stops whenever the model is good enough. “Pass N of 3” remains: three passes yield a full model.

| Row | Subtitle | Action |
|---|---|---|
| “Done — quick model” (after 3 passes — “Done — full model”) | what is missing (`gap`): “No bottom: it stays open” (no flipped pass with frames yet) · “Less detail” · “All three laps are in” | `.finish` → S11 |
| “Another lap — more accurate model” | what it adds: “Lay it on its side: the model gets a bottom” · “Lay it on another side: more detail”; after `objectNotFlippable` — “A lap from higher up: too little texture to flip” | `lap`: `.flip`, after `objectNotFlippable` — `.higher` |
| text link | “Can't be flipped? Do a lap from higher up” · “Flip it anyway” | `otherLap` |

Logic: `CapturePasses.betweenPasses` → `BetweenPassesPlan` (`lap`, `otherLap`, `gap`, `isPlanDone`). Title: “Lap done! What next?”; if the pass was ended early — “What next?”; after three laps — “All laps done”.

## Guidance (`CaptureGuidance`)

A chip is an instant signal and flickers with session feedback. When an issue persists, a card replaces the chip below the counters: what to do and why. Only one card is shown, active in S08 and S09.

```mermaid
stateDiagram-v2
  state "nothing (chip only)" as idle
  state "card: what to do and why" as hint
  state "No shots are being taken + action" as stalled
  [*] --> idle
  idle --> hint: issue lasts ≥ 3 s (gaps < 1.5 s do not reset it)
  hint --> hint: higher-priority issue lasts ≥ 3 s, and card has shown ≥ 4 s
  hint --> idle: issue absent ≥ 1.5 s
  idle --> stalled: auto capture, ≥ 10 s without a new frame
  hint --> stalled: ≥ 10 s without a new frame
  stalled --> hint: new frame, issue still present
  stalled --> idle: new frame, no issues
```

| # | `CaptureIssue` | Headline | Explanation |
|---|---|---|---|
| 1 | `trackingLost` | “Go back to where you stopped” | “Aim at what you shot last and hold still for a moment.” |
| 2 | `tooDark` | “More light” | “Too dark to take shots: turn on a lamp or move to a window.” |
| 3 | `lowLight` | “More light” | “In dim light the model comes out worse: …” |
| 4 | `tooClose` | “Move back to 30–50 cm” | “Too close: the camera can't see the whole object.” |
| 5 | `tooFar` | “Move closer” | “Too far: the object should fill most of the frame.” |
| 6 | `movingTooFast` | “Slow down” | “Shots blur: move smoothly, a step at a time.” |
| 7 | `outOfFrame` | “Aim at the object” | “Keep the object in the middle of the frame as you walk.” |
| 8 | `objectNotDetected` | “Aim the box at the object” | “Shots are taken only while the camera sees the object.” |

- **Priority order** intentionally differs from chips: light first, then distance, motion, and aiming. An earlier issue often causes a later one: in the dark the object is not detected, and too close it spills out of frame.
- **`objectNotDetected` in S09.** There is no chip for it there because the bounding box is already placed, yet shots stop if the object leaves view. Real logs showed exactly this: a full minute of `objectNotDetected` with `lowLight`, `tooClose`, and `movingTooFast` flickering over it, only 16 frames taken, and zero explanation.
- **Stall.** Triggered when auto capture is on, frame count is below the limit, and ≥ 10 s pass with no new frame. Shows the card “No shots are being taken” plus the action for the underlying issue, or — if the session reports nothing — “Walk slowly around the object: each shot needs a new angle.” Stalls never fire in Manual mode.
- Pause, S10, and S11 reset the guidance card and timer.
- While a card is on screen, the chip is hidden. Only a blocking chip for a different issue (tracking, darkness) stays visible.
- VoiceOver announces new cards and the start of a stall (stalls at high priority).
- Logging: `capture_hint` (`issue`, `stalled`, `shots`; stall logged as `warning`) and `capture_hint_end` ([diagnostics](diagnostics.md)).
- Thresholds are configured in `CaptureGuidanceTracker`: `persistAfter` 3 s, `gapTolerance` 1.5 s, `minimumDisplay` 4 s, `stallAfter` 10 s.

## Data contract

A `<UUID>.scan` bundle is created in `libraryRoot` as soon as the camera session starts: Object Capture needs its folders in `start`. Layout is defined by `ScanBundle`.

| Moment | `status` | Bundle contents |
|---|---|---|
| session start | `.capturing` | `manifest.json` (name “Scan Dec 5, 14:32”, mode, device); empty `capture/images/` and `capture/checkpoint/` |
| capturing | `.capturing` | frames written by Object Capture; `capture` (frames, passes, duration) updated on capture start, every 25 frames, end of pass, pause, and backgrounding |
| S11 “On device” | `.processing` | final `capture` and name, `thumbnail.jpg` (frame #4, 512 px long edge, JPEG 0.8); bundle picked up by the processing queue |
| S11 “Later” | `.captured` | same, processed manually later |
| after session failure | S11 choice | same + `failure = {code: "capture-interrupted", message}`; checkpoint cleared because it may be incomplete |
| cancel | — | bundle deleted, `onClose(nil)` |
| crash, killed in background | `.capturing` | frames on disk; library sees an incomplete capture with `capture` stats |

- A bundle with zero frames saves nothing. Closing the camera before the first frame deletes the bundle without prompting. Empty `.capturing` leftovers from crashes are cleaned up on the next flow launch (`CaptureLeftovers`).
- The default name is written at start, pre-filled as placeholder/default in S11, and capped at 80 characters.
- The default choice in S11 comes from `AppSettings.Key.processingQuality`: `on-device` / `later`. If unset, defaults to “On device”.
- Flow-specific keys (`CaptureFlowKeys`): `capture.lastMode` — mode opened on next launch; `capture.modeCardsDismissed` — modes whose “what this mode is for” card was dismissed; `capture.quickLidarDetail` — last Quick LiDAR detail level (“Normal” / “High”). Shared keys from `AppSettings`: `capture.auto`, `capture.shotHaptics`, `capture.tipsDismissed`.

## Deviations from the design

- **No “Maximum on Mac”:** the companion app does not exist yet. No coverage %, no “few frames from underneath”, and no coverage audio tones: the API does not expose coverage. Instead, S11 warns about “Few frames” (< 30) and “One pass: the bottom stays open”.
- **Counter** (sheet 8) displays “16 frames” instead of “84 / 200”. The limit appears only from 80% onward (see [HUD](#capture-hud-s09-counter-and-ring)).
- **Progress ring** (sheet 8) appears only in Area. In Object the slot stays empty and progress is shown by `ObjectCaptureView`'s dial. Consequently, VoiceOver 25% announcements (brief §11) fire only in Area, and the pause screen (sheet 9) shows ⏸ instead of “64%” in Object. In Manual mode, the shutter replaces the ring.
- **S10** (sheet 10, brief S10). Instead of “Flip” (white, recommended) · “Can't flip” · “Finish capture”, there are two equal rows (“Done — quick model” / “Another lap — more accurate model”) and a text link for the alternative lap type. Headline is “Lap done! What next?” instead of “Lap done! Lay the object on its side.” Product owner's decision: equal choices instead of picking a tier before capture.
- **Guidance card** below the counters is absent from the PDF. Styled after `Banner`, matching S29 banners.
- **No “medium” haptic tick per arc segment:** the session does not report segments.
- **No “area > 2 m” warning:** scene size is unavailable. No last-scan thumbnail in S06.
- **Thermal `.critical` without a timer:** capture resumes automatically as soon as `thermalState` returns to `.fair` (fix 1 from [05](../05-design-review.md)).
- **S11 before `finish()`:** review displays the live session's point cloud, so “Add shots” works before saving. After a session failure, review works without the point cloud.
- **Auto/Manual** applies only to the current capture: initial value comes from Settings and is not written back.

## Verification

- `scripts/swift-linux.sh test` — `ScanCore` `Capture*` decision tests: chip priority and dwell time, guidance (persistence, gaps, hold duration, stall, minute-long log replay), counter, ring, S10 options, passes and flip logic, thresholds, pauses, naming, status transitions, thumbnail frame selection, leftovers.
- `bash scripts/remote-xcode/remote-xcode.sh run test`. `AppTests/Capture*` suites:
  - model against a fake session: bundle, statuses, passes, quick model after one pass, counter, ring, guidance and stall, Area, cancellation, failure, storage, interruptions;
  - rendering of all steps up to `accessibility5`;
  - “unavailable” state in the Simulator;
  - String Catalog: `uk` coverage, plurals, code keys = catalog keys;
  - 512 px thumbnail.
- Quick LiDAR and engine hand-off — `QuickLidar*`, `LidarReplayEngineTests` suites ([quick-lidar § Verification](quick-lidar.md#verification)).

### On-device checklist (LiDAR iPhone, iOS 26)

The Simulator cannot verify this because Object Capture is absent there.

1. **Permission.** Fresh install → **Scan** → S03 → **Continue** → system prompt → camera. Deny → “No camera access” → **Open Settings** → enable → return: camera opens.
2. **Tips.** First entry: S07 opens automatically while camera waits. **Don't show again** → next launch skips tips; “?” reopens them.
3. **Modes.** Switcher “Object · Quick LiDAR · Area”, swiping on the camera switches modes (selection haptic). Dismissing the “what this mode is for” card via × hides it permanently. Close and reopen camera: mode is remembered. Object → Quick LiDAR → Object: camera switches cleanly without leaving an empty scan in the library. S12 checks — [spike S2](../spikes/s2-metal-tsdf.md).
4. **Object.** Shutter → bounding box (S08) → **Start capture** → chips “Slow down”, “More light”, “Move closer”/“Move back” appear one at a time. Counter reads “N frames” without “/ 200”, no ring. Haptic tick per frame (and silent when disabled in Settings). Lap → success haptic → S10: two equal rows → **Another lap — more accurate model** → new box → lap → **Can't be flipped? Do a lap from higher up** → lap → “All laps done” → **Done — full model** → S11 with point cloud. **Process** → library shows a `processing` scan with thumbnail.
5. **Quick model.** One lap → **Done — quick model** (“No bottom”) → S11 with “One pass: the bottom stays open”.
6. **Not flippable.** Glossy or plain object: after the lap, “Another lap” directs higher (“A lap from higher up: too little texture to flip”), and the link reads “Flip it anyway”.
7. **Guidance.** Dim room → after ~3 s, “More light” card. Move right up to the object → “Move back to 30–50 cm”. Point camera away for 10 s → “No shots are being taken · Aim the box at the object”. Card does not flicker and clears ~1.5 s after fixing the issue. Near the limit, counter shows “N left before the limit”.
8. **Area.** **No box — it's an area** from S08 → 70% overlap hint → shutter → capture → **Finish** → S11 → **Later** → `captured` scan.
9. **Manual.** Switch to **Manual** → frames capture only on shutter tap; “N frames” counter increments; “No shots are being taken” card never appears.
10. **Pause and VoiceOver.** ⏸ → pause screen → **Continue**. With VoiceOver: chips, guidance cards, “Pass 1 done”, and 25% progress milestones (Area) are announced; Magic Tap (two-finger double tap) pauses.
11. **Backgrounding and phone call.** Mid-lap background → return → pause screen, frames intact. Call the phone → call screen → **Continue**.
12. **Camera in use.** iPad: Split View with another camera app → “Camera in use”. *Unverified:* whether the Object Capture stack posts `AVCaptureSession.wasInterruptedNotification`. If not, the session fails and triggers the session failure branch.
13. **Thermal.** Extended capture in sunlight or under load: `.serious` → banner; `.critical` → “Let the device cool down”; resumes automatically after cooling.
14. **Battery and storage.** Battery ≤ 10% unplugged → “Finish” banner. Fill disk to < 1 GB → banner; < 300 MB → “Out of space” → **Finish capture**.
15. **Crash.** Force-quit mid-capture from the app switcher → relaunch: library shows an incomplete capture with frames, `status = capturing`.
16. **Cancellation.** X after taking frames → “Cancel the capture?” → **Delete capture**: bundle removed. X before the first frame closes immediately with no prompt and no bundle.
17. **Large text.** Text size XXXL and Accessibility: HUD does not obscure the camera; S10/S11 scroll cleanly. Reduce Motion: chips animate without springs.
