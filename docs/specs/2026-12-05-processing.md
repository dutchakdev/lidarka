# Spec · On-Device Processing (MVP Step 4)

> 2026-12-05 · sources: [Brief](../03-design-brief.md) F2, S15, §13, [`design/lidarka-design-v1.pdf`](../../design/lidarka-design-v1.pdf) sheets 3, 12, [Spike S1](../spikes/s1-object-capture.md) (`PhotogrammetrySession` API, backgrounding), [app structure](../dev/app-structure.md).

**Goal:** a scan in `processing` status turns into a model on its own. The queue survives app termination, continues in the background where iOS allows it, and reports progress honestly: screen S15, a ring in the Library toolbar, progress on the scan card, system Live Activity, and notifications.

**Out of scope:** Mac companion ("On Mac instead", "Try on Mac" are hidden), custom Live Activity (widget extension: `BGContinuedProcessingTask` displays the system one automatically), adding shots to the same scan (no capture contract for this; "Add more shots" starts a new capture), deep linking from notifications.

## Data Contract (No Schema Changes)

| Manifest state | Set by | Meaning for the queue |
|---|---|---|
| `processing`, no active job | capture ("Process"), "Reprocess", "Try again" | queued |
| `processing`, active job running | queue | processing |
| `ready` + new `ModelEntry` (`on-device`, `oc-reduced-ios<major>`) | queue | done |
| `failed` + `failure.code` | queue | failed, raw data intact |
| `captured` (or `ready` if a model already existed) | "Cancel" | removed from queue |

Queue state that does not belong in the manifest (FIFO order, start and interruption counters) lives in the journal at `Application Support/Processing/journal.json`. The journal can be deleted: the queue rebuilds from manifests.

## Architecture

```mermaid
flowchart LR
  subgraph Core["ScanCore (Linux + iOS)"]
    J["ProcessingJournal<br/>FIFO · starts · crash recovery"]
    P["ProcessingPolicy<br/>pauses · error codes"]
    E["ETAEstimator · ProcessingETA<br/>ProgressAnnouncements"]
    O["ScanLibrary+Processing<br/>done · failed · cancelled"]
    U["USDZArchive<br/>textures from zip"]
  end
  subgraph App["App/Processing (iOS)"]
    R["ProcessingRunner<br/>@MainActor @Observable"]
    EN["ReconstructionEngine<br/>PhotogrammetrySession / Simulator"]
    BG["BackgroundProcessingHost<br/>BGContinuedProcessingTask"]
    N["ProcessingNotifier<br/>UserNotifications"]
    S["S15 ProcessingScreen<br/>toolbar ring · cards"]
  end
  Core --> R
  R --> EN
  R --> BG
  R --> N
  R --> S
```

## Decisions

1. **One job at a time, FIFO.** Order is the timestamp when the queue first saw the scan in `processing` (journal). Reconstruction uses `.reduced` (the only level iOS documents), input `capture/images`, `checkpointDirectory = capture/checkpoint`, output `ScanBundle.newModelPath(.onDevice, "usdz")`. For Area mode, `isObjectMaskingEnabled = false` (same as the spike).
2. **Recovery.** At launch, the journal knows which job was running when the app died. It restarts from the checkpoint. Three consecutive foreground terminations → `interrupted`; two with a memory warning → `out-of-memory` (crash-loop protection). Background terminations do not count.
3. **Pauses.** `critical` thermal state or Low Power Mode: new jobs do not start, and a running job stops at a stage boundary (the checkpoint saves progress). Low Power Mode can be overridden via "Continue anyway".
4. **Backgrounding.** One `BGContinuedProcessingTask` per queue run (DTS recommends a single task reporting progress across multiple items). Identifier `<bundle id>.processing.<UUID>`, handler registered before every submit (re-registering the same ID crashes the app). GPU is requested only when `BGTaskScheduler.supportedResources` includes it; rejection with GPU → retry without it. Per DTS (2025), background GPU is only available on M3+ iPads, not iPhone, so background processing on iPhone may pause: a background failure without GPU is treated as a pause, not a failure, and resumes from the checkpoint in the foreground.
5. **Errors.** Stable codes: `reconstruction-failed`, `not-enough-images`, `out-of-memory`, `interrupted`, `insufficient-storage`, `unsupported` (Simulator, device without `PhotogrammetrySession`). System messages go verbatim into `failure.message`.
6. **Success.** The USDZ is inspected: triangle count and extents (RealityKit, mm), largest texture (zip headers, `USDZArchive`). `ModelEntry(quality: .onDevice, pipelineVersion: "oc-reduced-ios<major>")`, `status = .ready`.
7. **UI.** S15 per sheet 12: stages Frames · Reconstruction · Textures · Saving, %, ETA, "Cancel"; error view with a human-readable reason, "Add more shots" / "Try again", and "Raw data is saved — nothing is lost."; background banner (honest about whether background GPU is available). Library: toolbar ring with the number of scans in processing → S15; live % on cards.
8. **Notifications.** Permission is requested once when the first job starts, without blocking on the response. "Model ready" / "Couldn't process" are delivered only when the app is not in the foreground.
9. **Accessibility.** VoiceOver announces stage changes and 25/50/75% milestones at most once every 15 s, plus the final outcome. Dynamic Type up to AX5, Reduce Motion disables animations.

## Plan

1. `ScanCore`: journal and FIFO, policy and error codes, ETA and announcements, manifest transitions, `USDZArchive` + Linux tests.
2. `App/Processing`: protocols for engine, inspector, background host, and notifier; device and Simulator implementations; `ProcessingRunner`.
3. UI: S15, toolbar ring, card progress (minimal edits in `App/Library`), `en` / `uk` strings.
4. `project.yml`: `BGTaskSchedulerPermittedIdentifiers`, `App/Lidarka.entitlements` (GPU) via `CODE_SIGN_ENTITLEMENTS`.
5. App tests: runner with fake engine, honest `unsupported` failure in Simulator.
6. Documentation: `docs/dev/processing.md`.
