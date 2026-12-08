# 03 · Design Brief — Screens and Design System

> For the designer (UI/UX + brand). Before starting, read [01 · Competitive Analysis](01-competitive-analysis.md) and [02 · Product Plan](02-product-plan.md). The name is **Lidarka** (decision 2026-12-05); the brand will be finalized during the concept phase.

## 0. Summary: Deliverables

1. **Brand concepts (3 directions)**: placeholder name, logo, app icon, key visual. We pick one.
2. **Design system** in Figma: variables (light / dark / capture), typography, grid, components with variants and states.
3. **iPhone screens** for MVP and v1.0 (§8) with all states: empty, loading, errors, device limitations.
4. **iPad adaptation**: split view, inspector, landscape.
5. **Mac companion**: 4 screens + menu bar.
6. **System surfaces**: app icon (Icon Composer, all variants), Live Activity / Dynamic Island, widgets, Control Center control.
7. **Clickable prototype** of three key flows: first launch, object scan, export for printing. Plus a usability test.
8. **Marketing**: App Store screenshots, README hero, social preview.
9. **Handoff**: motion and haptics specs, tokens, icon exports.

## 1. Product Context (in One Paragraph)

A completely free, source-available 3D scanner for iPhone and iPad with LiDAR (public source under PolyForm Perimeter 1.0.1). The primary scenario is **an object on a table → a true-to-scale model for 3D printing or AR in 5 minutes**. It also includes modes for large objects, surface areas, and rooms. Everything is processed on-device, with no accounts and no ads. Maximum quality is delivered by the free Mac companion. Competitors (Polycam, Scaniverse, KIRI, 3d Scanner App) make money through paywalls and subscriptions, so our design must communicate **from the very first screen**: *honest, fast, yours*.

## 2. Design Goals and How We Measure Them

| Goal | Metric (usability test / TestFlight survey) |
|---|---|
| A beginner completes their first successful scan unassisted | ≥ 4 of 5 participants; time ≤ 5 min from first launch |
| The user knows what to do during capture | ≤ 1 "stuck" moment per session; every prompt is clear without tapping "Learn more" |
| Task-based export without knowing file formats | ≥ 4 of 5 pick the right preset ("Print", "AR / Web") on the first try |
| Trust | In the open-ended question "why would you recommend it", responses mention "free / no ads / private" |
| Overall usability | SUS ≥ 80 |
| Accessibility | A VoiceOver user completes an object scan (tested with 1–2 participants) |

## 3. Brand

### 3.1 Attributes
**Precise** (a tool, not a toy) · **Open** (public source, transparency) · **Calm** (no marketing noise) · **Approachable** (clear to a beginner) · **Fast**.

**We are NOT:** "AI magic", gaming neon, corporate CAD, or "Pro" pretension.

> **Decision (2026-12-05):** Design v1 chose **monochrome** — black/white, a LiDAR dot motif, and a silver hero object; color is strictly semantic. Tokens and revisions are documented in [05 · Design v1](05-design-review.md).

### 3.2 Concept Directions (designer presents all three; A is recommended; the name "Lidarka" fits A naturally: LiDAR dots)

| Direction | Idea | Visual markers |
|---|---|---|
| **A · "Laser" (recommended)** | LiDAR dots assembling into a form. A tool that glows | dark-first; one vivid "laser" accent (within the cyan → lime range); point-cloud motif; clean geometry |
| B · "Studio" | tabletop product photo studio, gallery | light neutral background, soft shadows, the object as the hero |
| C · "Blueprint" | technical drawing, precision | grid, dimension lines, technical blue accent |

**Accent requirements:** contrast ≥ 3:1 against backgrounds in both light and dark modes for UI elements. The accent must not clash with semantic colors (success / warning / error) or coverage colors (§10.1).

### 3.3 Brand Deliverables
- Logo: mark + wordmark; Cyrillic and Latin variants if the name calls for them.
- **App icon**: Icon Composer `.icon` with layers; Default / Dark / Clear / Tinted variants; legible at 29 pt.
- Key visual for onboarding and marketing. Preferably a **3D scene**: a live RealityKit render of a real scan rather than a flat illustration.
- Mini brand guide: clear space, minimum sizes, prohibited uses. Needed for the public-source trademark policy.

## 4. Design Principles

1. **The camera is the main stage.** During capture, only what helps you capture stays on screen. Everything else gets out of the way.
2. **One prompt at a time.** During capture, show the single most important issue: "too dark" takes priority over "slow down".
3. **Haptics on the front line.** The user is looking at the object, not the screen, so every meaningful event has tactile feedback (§10.8).
4. **Progressive disclosure.** Beginners see "Print / AR / Game". Experts expand formats, LOD, axes, and units.
5. **Data honesty.** Show file size, triangle count, ±mm accuracy, and mode limitations. Never hide where a file is stored.
6. **We sell nothing.** No "Pro" badges, locks, teasers, countdown timers, or "rate us" prompts while working.
7. **Native iOS.** Liquid Glass, system gestures, SF Symbols, Dynamic Type. If Apple has a standard pattern, use it.
8. **Recoverability.** Every data-modifying action has undo or confirmation. A scan is never lost, even if the app crashes.

## 5. Platform and Guidelines

- **iOS / iPadOS 26+, Liquid Glass design language.** Floating glass controls over camera and 3D views, concentric radii, system sheets. Reference: Apple HIG.
- **Orientation:**
  - iPhone: portrait. Capture is portrait-only. Viewer supports portrait + landscape.
  - iPad: all orientations, Stage Manager, resizable windows.
- **Base frames (pt):**

| Device | Size | Purpose |
|---|---|---|
| iPhone 16/17 Pro | 402 × 874 | **primary frame** |
| iPhone 12–14 Pro | 390 × 844 | lower bound check for LiDAR iPhones |
| iPhone Pro Max | 440 × 956 | large-screen check |
| iPhone SE (3rd gen) | 375 × 667 | **limited mode** (non-LiDAR devices) |
| iPad Pro 11″ | 834 × 1194 | iPad base |
| iPad Pro 13″ | 1032 × 1376 | iPad large |

- **System elements we integrate rather than redraw:**
  - `ObjectCaptureView`: system point cloud and capture dial in `Object` mode;
  - AR Quick Look;
  - system permission prompts;
  - share sheet;
  - document picker.

  Our chrome (buttons, panels, prompts) must feel like part of the same system.
- **Mac companion:** macOS 26+, SwiftUI, sidebar pattern, menu bar extra.

## 6. Information Architecture

```mermaid
flowchart TD
    L[Library — root] --> SC[Scan — camera mode switcher]
    L --> V[Model viewer]
    L --> Q[Processing queue]
    L --> ST[Settings]
    L --> IMP[Import file]
    SC --> OBJ[Object]
    SC --> LID[Quick LiDAR]
    SC --> AREA[Area]
    SC --> ROOM[Room]
    OBJ & AREA --> REV[Capture review] --> Q
    LID & ROOM --> V
    Q --> V
    V --> ED[Edit]
    V --> ME[Measure]
    V --> PP[Print prep]
    V --> EX[Export]
    V --> AR[AR Quick Look]
    V --> DT[Scan details]
    DT --> MAC[Process on Mac]
    ST --> STO[Storage]
    ST --> MACS[Mac companion]
    ST --> ABT[About · Public source · Privacy]
    ST --> HLP[Scanning tips]
```

**Navigation model (recommendation):**
- **No tab bar.**
- Root is `Library` (`NavigationStack`). A large floating glass **"Scan"** button sits at the bottom center.
- In the toolbar: processing queue indicator (visible when jobs exist) and the Settings gear.
- iPad: `NavigationSplitView` — sidebar with filters, grid, inspector.
- Fast entry to the camera:
  - Action button / Control Center / "New Scan" Shortcut;
  - option in Settings: "Open directly to camera".

## 7. Key Flows

### F1 · First Launch
```mermaid
flowchart LR
    A[Launch] --> B["Onboarding 1: Scan anything"]
    B --> C["Onboarding 2: Free · No account · Public source"]
    C --> D["Onboarding 3: Device capabilities"]
    D -->|Has LiDAR| E["Library: empty state + demo model"]
    D -->|No LiDAR| E2["Library: limited mode + demo model"]
    E --> F[Scan] --> G[Camera pre-prompt] --> H[System prompt] --> I["Camera: Object mode"]
    H -->|Denied| J["No camera access state + Open Settings"]
```

### F2 · Object Scan (Primary Flow)
```mermaid
flowchart TD
    A[Object mode] --> B{First time?}
    B -->|Yes| C["Tips: surface · light · distance"]
    B -->|No| D
    C --> D["Detection: bounding box around object"]
    D --> E["Pass 1: walk around in a circle"]
    E --> F{Pass complete}
    F --> G{Can the object be flipped?}
    G -->|Yes| H["Turn on its side → Pass 2 → Pass 3"]
    G -->|No| I["Pass from a different height"]
    H --> K[Capture review]
    I --> K
    F -->|Finish early| K
    K --> L{Quality}
    L -->|On-device| M["Background processing + Live Activity"]
    L -->|Max on Mac| N[Send to Mac]
    L -->|Later| O[Save raw data]
    M & N --> P["Viewer: model ready"]
```

### F3 · Model → Print / Export
```mermaid
flowchart LR
    V[Viewer] --> E1{Goal}
    E1 -->|3D print| PP["Print prep: checks → auto-fix → scale in mm"] --> X1["3MF/STL → Bambu / Prusa / Files"]
    E1 -->|AR / Web| EX["Export: AR / Web preset"] --> X2["USDZ + GLB → Share"]
    E1 -->|Other| EX2["Export: Advanced — format · LOD · textures · axes"] --> X3["Share / Files / AirDrop"]
```

### F4 · Mac Companion
```mermaid
sequenceDiagram
    participant P as iPhone
    participant M as Mac
    P->>M: Discovery (Bonjour) — "Nearby Mac"
    M-->>P: PIN code on Mac screen
    P->>M: Enter PIN → paired (one-time)
    P->>M: Send capture (transfer progress)
    M-->>P: Processing progress (visible on both)
    M-->>P: Finished "Max" model → badge in Library
```

## 8. Screen Specifications

Template for every screen: **Goal · Elements · States · Interactions / haptics · iPad · Edge cases**. Every screen is designed in light and dark modes. Capture screens use the capture theme only (§10.1). Priority is **MVP**, **v1.0**, or **v2** (see the product plan).

---

### S01 · Launch — MVP
- **Goal:** instant startup (≤ 1 s to a ready camera).
- **Elements:** system launch screen: background + logo mark. No splash animation.
- **Edge cases:** cold launch after a crash shows a "Restored unfinished processing" banner in `Library`.

### S02 · Onboarding (3 Cards) — MVP
- **Goal:** communicate the value and exact capabilities of this device in 15 seconds.
- **Card 1 "Scan anything":** live 3D render of a demo scan slowly rotating. Beneath it, three items: objects, large items, rooms.
- **Card 2 "Yours — forever":** "Free. No account. No ads. Everything on-device. Public source." Five icon-backed lines, one line each.
- **Card 3 "Your device":** device capability table with ✓ / partial / —: `Object`, `Quick LiDAR`, `Room`, Mac quality. Plain-language explanation, e.g.: "iPad Pro 2020: objects are captured here and processed on Mac."
- **Interactions:** swipe, "Next" / "Get Started", "Skip" on cards 1–2. Onboarding does not repeat, but remains accessible from `Settings`.
- **States:** device without LiDAR — Card 3 presents limited mode honestly and without drama.
- **iPad:** centered cards with a maximum width of ~560 pt.

### S03 · Permission Pre-Prompts — MVP
- **Goal:** explain why access is needed **before** the system prompt appears.
- **Camera:** shown on the first tap of "Scan". Illustration + "Camera and LiDAR are needed for scanning. Frames never leave your device."
- **Local network:** shown only during first-time Mac pairing. Explanation: "to find your nearby Mac".
- **"Denied" state:** empty state in place of the camera. Explanation + "Open Settings" button.
- **Photos:** no separate permission required; use `PHPicker`.

### S04 · Library (Home) — MVP
- **Goal:** find, open, and continue work. Convey the feeling that "my scans are safe".
- **Elements:**
  - title (large title);
  - search;
  - filter chips: All · Objects · Large · Areas · Rooms;
  - sort: date, name, size;
  - card grid (`S04-card`);
  - floating **"Scan"** button;
  - toolbar: queue indicator (progress ring with job count) and `Settings`.
- **Scan card:**
  - preview: live rotation on long-press or hover on iPad;
  - name;
  - date;
  - mode icon;
  - status badges: "Processing 42%" / "Error" / "Max (Mac)" / "Raw data only";
  - size on disk (secondary text).
- **States:**
  - **empty**: illustration, "Make your first scan", and a demo model "Try the viewer";
  - **index loading** (skeleton);
  - **low storage**: banner with "Free up space";
  - **recovered after crash**: banner;
  - **limited mode**: see S27.
- **Interactions:**
  - tap — open `Viewer`;
  - context menu (long-press): Rename, Share, Export, Duplicate, Show in Files, Delete;
  - multi-select for batch export or deletion;
  - pull-to-refresh is not needed.
- **iPad:** sidebar with filters and "Recently Deleted", 3–5 columns, inspector with details of the selected scan, drag & drop of models into other apps.
- **Edge cases:** 500+ scans (grid performance, lazy previews), very long names, scan without a preview.

### S05 · Scan Details (Sheet) — MVP
- **Goal:** the complete truth about a scan and all actions for it.
- **Elements:**
  - mode, date, device, frame and pass counts;
  - bounding-box dimensions;
  - triangle count;
  - textures;
  - **±mm accuracy** with an explanation of the method;
  - pipeline version;
  - **storage**: model · raw data · total.
- **Actions:**
  - Reprocess (with quality selector);
  - Process on Mac;
  - Delete raw data (with warning: "reprocessing will no longer be possible");
  - Export raw package;
  - Notes (text field).
- **States:** raw data deleted — "Reprocess" is disabled with an explanation.

### S06 · Camera: Mode Switcher — MVP
- **Goal:** mode selection that feels familiar, just like the system Camera app.
- **Elements:**
  - bottom horizontal switcher: **`Object` · `Quick LiDAR` · `Area` · `Room`**; Splat in v2;
  - primary action for the current mode above it;
  - top bar: close, "?" tips, thermal or battery indicator (only when critical).
- **States:**
  - mode unavailable on device: shown dimmed; tapping opens an explanation and alternative;
  - **first entry into a mode**: compact "What this mode is for" card with examples.
- **Interactions:** swipe left/right on the camera view to switch modes (selection haptic). The selected mode is remembered.

### S07 · Object — Preparation (First Time / via "?") — MVP
- **Goal:** eliminate the three main causes of poor scans: background, lighting, and movement.
- **Elements:** 3–4 steps with short looped videos (≤ 3 s, HEVC) or 3D animations:
  1. Place the object on a matte, contrasting surface.
  2. Use even, diffused light with no harsh shadows.
  3. Move around slowly; keep the object still.
  4. Shiny or transparent items — apply a matte coat or choose another mode.
- **Interactions:** "Got it" and "Don't show again".

### S08 · Object — Detection — MVP
- **Goal:** confirm exactly what the user is about to scan.
- **Elements:**
  - system reticle / bounding box (`ObjectCaptureView`);
  - our prompt: "Aim at the object" → "Adjust the box" → "Start";
  - **"Start capture"** button (primary);
  - toggle "No box — this is an area" leading to `Area` mode.
- **States:**
  - object not found (`objectNotDetected`): prompt + animation;
  - not enough light: blocking prompt;
  - too close / too far.
- **Interactions:** bounding-box handles are draggable (haptics at bounds). Double-tap resets the box.

### S09 · Object — Capture — MVP (Key Screen)
- **Goal:** guide the user around the object without needing to stare at the screen.
- **Elements:**
  - system capture dial and point cloud;
  - **feedback chip** — single, top-center, with icon (§10.1): "Slow down" · "More light" · "Move closer" · "Move back" · "Return to the object" · "Enough frames for this height";
  - frame counter "84 / 200" (monospaced digits);
  - pass indicator "Pass 1 of 3";
  - buttons: Pause, Finish pass;
  - optional "Auto capture / Manual" toggle: manual mode displays a large shutter button.
- **States:**
  - capturing;
  - paused;
  - **thermal `.serious`**: banner "Device is warm — preview quality lowered";
  - **thermal `.critical`**: modal pause "Let the device cool down", with a timer and guidance;
  - **interruption**: phone call, app backgrounding; resumes in the exact same state without losing frames;
  - **low storage**: warning at ~500 MB remaining;
  - **tracking lost**: "Return to where you stopped" with a visual marker.
- **Haptics:**
  - light tick on each frame (toggleable);
  - medium — when an arc segment fills;
  - success — when a pass finishes;
  - warning — on a new issue (no more than once every 2 s).
- **Accessibility:** VoiceOver announces progress every 25% and every new issue; optional audio tones that shift in pitch with coverage.
- **Edge cases:** device frame limit reached ("Ready for this device; extra frames are for Mac"), battery < 10%.

### S10 · Object — Between Passes — MVP
- **Goal:** explain flipping so the model has a closed underside.
- **Elements:** illustration or 3D guide "turn on its side" and three choices:
  - **"Flip"** (recommended);
  - "Can't flip: shoot from another height";
  - "Finish capture".

  Hint: "3D printing? Flipping gives you a closed bottom."
- **States:** `objectNotFlippable` (low-texture surface) — "Flip" is dimmed with an explanation.

### S11 · Capture Review — MVP
- **Goal:** decide the next step with full visibility into capture quality.
- **Elements:**
  - point cloud preview;
  - stats: frames, passes, coverage;
  - warnings: "few frames from underneath", "blurry frames: 6 — will be excluded";
  - **quality choice**:
    - **On-device** — "~3–5 min, up to 50k triangles";
    - **Max on Mac** — "requires a nearby Mac" (unpaired state → "Set up");
    - **Later** — "saves raw data";
  - name field pre-filled with an auto-name such as "Scan Dec 5 14:32".
- **Interactions:** "Process" (primary) or "Add more shots" (returns to S09).

### S12 · Quick LiDAR — Capture — MVP
- **Goal:** instant mesh of large objects and scenes; fallback for iPad Pro 2020.
- **Elements:**
  - live mesh over the camera, colored by confidence/coverage (§10.1);
  - Record / Stop button;
  - scene size indicator;
  - surface distance prompt (optimal 0.3–3 m);
  - detail toggle (Standard / High), adjusting voxel size;
  - "Bound region" (optional box);
  - elapsed timer.
- **States:** recording; paused; finalizing (≤ 5 s, progress); thermal (adaptive rate reduction with notice); too far or too close; moving too fast.
- **Interactions:** Stop → finalize → straight into `Viewer`.

### S13 · Area — Capture — v1.0
Variant of S09 without the object bounding box. Prompt: "Shoot from multiple angles with 70% frame overlap." Warning when the region exceeds ~2 m: "For large areas, `Quick LiDAR` works better."

### S14 · Room — Capture and Review — v1.0
- **Goal:** floor plan and 3D model of a room.
- **Capture:**
  - RoomPlan coaching (our style or system `RoomCaptureView`, decided after the S-spike);
  - live 3D outline (walls, doors, windows, furniture);
  - room list;
  - "Add room";
  - "Finish".
- **Review:**
  - **Plan** (2D, wall dimensions, area) and **3D** (textured mesh or parametric) tabs;
  - edit room names;
  - **calibration**: "Measure one wall with a tape measure" → scale correction;
  - export: PNG / PDF / DXF plan, USDZ / OBJ.
- **States:** missed areas ("turn into the corner"), multi-room merge failure offering to save rooms separately.

### S15 · Processing Queue — MVP
- **Goal:** transparency for long-running jobs.
- **Elements:** task list: preview, name, **stages** (Preparing frames → Reconstruction → Textures → Saving), %, ETA; "Cancel"; "Process on Mac instead".
- **States:**
  - in background: Live Activity (§13);
  - **error**: plain-language cause + action, e.g., "Not enough overlapping frames → Add more shots / Try on Mac". Raw data is always preserved;
  - resumed after interruption;
  - waiting for Mac.
- **Notifications:** "Model ready" with preview. Notification permission is requested after the first processing job, not at app launch.

### S16 · Model Viewer — MVP (Key Screen)
- **Goal:** deliver the "wow" moment from the result + a fast path to the user's goal.
- **Elements:**
  - full-screen 3D scene (§10.7);
  - top bar: back, title, "…";
  - **bottom glass action bar**: `Edit` · `Measure` · `Print` · `AR` · `Export`;
  - display switcher: Texture · Clay (matcap) · Wireframe · Accuracy (confidence heatmap);
  - collapsible info overlay: W×D×H dimensions in current units, triangle count, file size, quality (On-device / Max).
- **Interactions:** 1-finger orbit, pinch zoom, 2-finger pan, double-tap to focus a point, "reset view" button. On first open, a smooth 1-turn turntable animation plays unless Reduce Motion is enabled.
- **States:** loading (preview thumbnail → model); heavy model (seamless LOD switching); corrupted file ("Reprocess from raw data").
- **iPad:** right-side inspector with `Scan details` (S05) and display controls; keyboard shortcuts (`R` reset, `1–4` display modes).

### S17 · Edit — MVP (Basic) / v1.0 (Advanced)
- **Goal:** clean up a model in under a minute.
- **Tools** (bottom glass toolbar, one active at a time):

| Tool | Behavior | Priority |
|---|---|---|
| **Crop (box)** | 3D box with face and corner handles, X/Y/Z axis colors + labels | MVP |
| **Plane slice** | plane with rotation gizmo, "keep above / below" | MVP |
| **Remove floor** | automatic plane detection, single tap | MVP |
| **Align** | "to ground" (auto) + free rotation with 15° snapping | MVP |
| **Scale** | "known distance": 2 points → enter real measurement in mm | MVP |
| **Simplify** | triangle slider with live triangle count and file size | v1.0 |
| **Fill holes** | auto + preview of added geometry (distinct color) | v1.0 |
| **Remove islands** | remove small detached fragments (threshold slider) | v1.0 |

- **General:** Undo / Redo (also three-finger gesture and shake per OS settings); "Done" opens a choice between "Save as new version" (default) or "Overwrite". The original is never lost.
- **States:** operation in progress (non-blocking progress); operation impossible (explanation).

### S18 · Measure — v1.0
- Surface pin points (magnifier loupe while dragging, Apple Pencil on iPad), labeled segments, bounding-box dimensions, area (`Room`).
- **"Check accuracy"**: enter an actually measured value → show error → "Calibrate scale".
- Units: mm / cm / m / inches (locale default, toggleable).

### S19 · Print Prep — v1.0
- **Goal:** go from scan to slicer-ready file without Meshmixer.
- **Elements — checklist** (each item: status ✓ / ⚠ / ✕ + "Fix"):
  1. Closed mesh (watertight);
  2. Flat base: slice-height slider + plane preview;
  3. Scale: mm input for the largest dimension or % + aspect-ratio lock;
  4. Thin walls: heatmap on the model, threshold in mm;
  5. Build-plate orientation.
- **Actions:** "Fix all" (auto) → **Export 3MF** (primary) / STL → share sheet with suggested Bambu Studio / Bambu Handy / PrusaSlicer.
- **States:** unable to close mesh → suggestion "Process on Mac in Max quality" or "Rescan with flipping".

### S20 · Export (Sheet) — MVP
- **Goal:** produce the right file without needing to know 3D formats.
- **Presets** (large cards):
  - **3D Printing** — STL / 3MF;
  - **AR & Web** — USDZ + GLB;
  - **Game / 3D Editor** — GLB / OBJ + textures;
  - **Point Cloud** — PLY;
  - **Raw data** — images + poses (COLMAP / Nerfstudio).
- **"Advanced"** (expandable):
  - format;
  - detail level (slider with **live** triangle count and file size);
  - texture size (1K / 2K / 4K / original);
  - units;
  - up axis (Y / Z);
  - center at origin;
  - filename.
- **Destination:** Share (share sheet) · Save to Files · AirDrop.
- **States:** generating (progress); format unavailable for this scan type (e.g., STL for a point cloud) with explanation; complete (toast + "Show in Files").
- **Absent by principle:** locks, "Pro" badges, limits.

### S21 · AR — MVP
System AR Quick Look (USDZ) at 1:1 scale. We only specify entry (the AR button in S16) and return. First-time hint: "Model at true size: compare it side-by-side with the original."

### S22 · Mac Pairing (iOS) — v1.0
- **Elements:** list of nearby Macs (name, status), "How to install Mac Companion" (link + QR for Mac), 6-digit PIN entry (autofill), list of paired devices with "Forget".
- **States:** not found (checklist: same Wi-Fi, app open on Mac, local network permission); connection lost during transfer (auto-resume); Mac busy (queued, position shown).

### S23 · Settings — MVP
- **Sections:**
  - **Scanning**: auto capture, frame haptics, audio prompts, open directly to camera;
  - **Processing**: default quality, "process only while charging" (optional);
  - **Export**: preset, units, up axis;
  - **Storage** (S24);
  - **Mac Companion** (S22);
  - **Language** (system link to app settings);
  - **Help**: tips (S26), report an issue;
  - **About** (S25).
- **Excluded:** account, sign-in, "Rate us".

### S24 · Storage — MVP
Storage usage chart (models / raw data / cache), list of scans sorted by size, batch action "Delete raw data older than N days" with warning, "Clear cache".

### S25 · About · Public Source · Privacy — MVP
- Version.
- **"Source on GitHub"**.
- License (**PolyForm Perimeter 1.0.1**).
- Third-party library licenses (list).
- Plain-language privacy manifesto: "We collect no data at all. Nothing is sent off your device except transfers to your own Mac."
- Contributors.
- "Support the project" link — website / GitHub Sponsors only, no IAP.

### S26 · Scanning Tips — MVP (Minimal Content) / v1.0
Article cards: small objects, shiny and transparent items, dark items, turntables, flipping, rooms, lighting, troubleshooting errors. Format: short video or 3D visual + 3–5 bullet points. Contextually linked from error messages and hints.

### S27 · Limited Mode (Device Without LiDAR) — MVP
- **Goal:** the app stays useful and honest on every device (required for App Review).
- **Elements:**
  - `Library` with a demo model and file import (Files / AirDrop / "Open in");
  - `Viewer`, `Export`, and AR work in full;
  - in place of "Scan" — a card: "Scanning requires an iPhone Pro or iPad Pro with LiDAR" + list of compatible devices + (v2) "Photo mode coming soon".
- **Tone:** no blame and no hardware upsell.

### S28 · Import — MVP
"Open in…" / share-to-app / document picker for USDZ, OBJ (+ZIP with textures), GLB, PLY, STL, SPZ (v2), and `.scan` (our package). Shows progress, format errors with clear explanations, and opens `Viewer` upon completion.

### S29 · Global States and Interruptions — MVP
A unified set of patterns for: camera in use by another app, incoming phone call, critical thermal state, low storage, low battery, tracking lost, crash during processing (recovery), and missing file. For each: icon, title ≤ 5 words, explanation ≤ 2 sentences, **one** primary action.

---

### Mac Companion — v1.0

| Screen | Contents |
|---|---|
| **M01 · Main Window** | sidebar: Queue · Completed · Devices; task detail: preview, stages, parameters, log; drag & drop a folder of photos (bonus for desktop users) |
| **M02 · Pairing** | large PIN (6 digits) + QR; list of paired devices |
| **M03 · Task Settings** | detail level (Medium / Full / Raw / Custom: polygon count, textures up to 16K), quad-mesh, **train splat** (v2), "send back to iPhone automatically" |
| **M04 · Settings** | output folder, resource limits ("at most N GPU tasks"), launch at login |
| **Menu bar extra** | queue status, % of current job, "Open" |

## 9. Component Inventory

Every component includes: variants, states (default / pressed / disabled / focused / loading), light / dark / capture themes, Dynamic Type (up to AX5, except HUD up to XXXL), and RTL mirroring.

| Component | Notes |
|---|---|
| `ScanButton` (floating, Library) | Liquid Glass, ≥ 64 pt, icon + label |
| `ShutterButton` (camera) | 72–80 pt; states: idle / recording / processing / disabled |
| `ModeSwitcher` | horizontal, like Camera; unavailable mode is dimmed |
| `FeedbackChip` | icon + ≤ 3 words; types: info / warning / blocking |
| `PassIndicator` | "Pass 1 of 3" + mini illustration of object state |
| `CaptureCounter` | monospaced digits, "84 / 200" |
| `ThermalBanner` / `StorageBanner` | non-blocking HUD banners |
| `ScanCard` | preview, name, metadata, status badge, size |
| `StatusBadge` | Processing (with %) / Error / Max / Raw data / Imported |
| `ProgressStages` | linear stages + % + ETA |
| `QualityPicker` | 3 cards explaining time and output |
| `PresetCard` (Export) | goal icon + formats + estimated size |
| `FormatRow` | format name, description, extension |
| `LiveEstimate` | triangle count + file size, updating as the slider moves |
| `ChecklistRow` (Print) | status ✓ / ⚠ / ✕ + "Fix" |
| `DeviceCapabilityRow` | feature + status + explanation |
| `AccuracyBadge` | "±2 mm" + method (LiDAR / calibrated / Mac) |
| `DimensionLabel` (3D) | in-scene dimension labels, always legible (billboard, outline) |
| `Gizmo3D` | box, plane, rotation; axis colors + **letters X / Y / Z** |
| `MeasurePin` | pin, magnifier loupe while dragging |
| `StorageMeter` | segmented bar with legend |
| `EmptyState` | illustration / 3D + title + 1 action |
| `InterruptState` | for S29 |
| `Toast` | brief confirmations ("Saved to Files") |
| `TipCard` | scanning tips |
| `LiveActivity` / `Widget` | see §13 |

## 10. Visual System

### 10.1 Color — Semantic Tokens (values proposed by the designer in the concept)

| Group | Tokens | Notes |
|---|---|---|
| Backgrounds | `bg.primary` · `bg.secondary` · `bg.elevated` · `bg.capture` (near-black) · `bg.viewer` (scene gradient) | |
| Text | `fg.primary` · `fg.secondary` · `fg.tertiary` · `fg.onAccent` | AA contrast |
| Brand | `accent` · `accent.pressed` · `accent.subtle` | single accent |
| Semantic | `state.success` · `state.warning` · `state.danger` · `state.info` | system hues as baseline |
| **Coverage / confidence** | `coverage.none` · `coverage.partial` · `coverage.good` | **never red/green**; distinguish by both luminance and pattern (`none` uses hatching or translucency) |
| Accuracy (heatmap) | 5-step sequential scale | colorblind-safe (e.g., viridis/cividis), with a legend in mm |
| Axes | `axis.x` · `axis.y` · `axis.z` | R / G / B convention + mandatory letter labels |
| Measurement | `measure.line` · `measure.label.bg` | legible over any texture |

Themes: **Light**, **Dark**, **Capture** (always dark, maximum contrast over the camera feed). Light mode is required for `Library` and `Settings`; `Viewer` defaults to dark (configurable).

### 10.2 Typography
- **SF Pro** (system) with Dynamic Type. Custom typeface is used only in the wordmark, never in the UI: performance, Cyrillic support, and accessibility are non-negotiable.
- Numbers (dimensions, counters, %, mm) — **monospaced digits** (`monospacedDigit`). Technical values (triangle counts, formats) — SF Mono.
- Scale: system text styles (Large Title … Caption 2). No arbitrary font sizes.

### 10.3 Grid and Spacing
- **4 pt** base grid; screen margins 16 / 20 pt (iPhone), 24+ pt (iPad).
- Touch targets ≥ 44 × 44 pt. Primary camera actions ≥ 56 pt.
- Key actions sit in the bottom third of the screen (one-handed reach).

### 10.4 Shape and Materials
- Concentric corner radii (iOS 26): cards 20–24 pt, buttons capsule.
- **Liquid Glass** for floating controls over camera and 3D views. Never stack glass on glass. Always verify legibility over busy camera backgrounds.
- **Reduce Transparency** → solid backdrops.

### 10.5 Iconography
- **SF Symbols 7** as the foundation. Custom symbols only where SF has no match: scanning modes, "flip object", "watertight", file formats. Deliver as custom SF Symbol templates (all weights / scales).
- File format icons (USDZ / GLB / OBJ / STL / 3MF / PLY / SPZ) — one unified family.

### 10.6 Illustrations
In Direction A — **3D renders and point clouds** instead of flat illustrations. Use live RealityKit wherever possible (the same renderer as the app), otherwise short HEVC loops ≤ 3 s. No third-party animation runtimes.

### 10.7 3D Viewer Scene
- Background: soft vertical gradient (`bg.viewer`), in both light and dark modes.
- Lighting: neutral studio IBL + subtle contact shadow. Optional floor grid.
- Modes: Texture · Clay (matcap for inspecting geometry) · Wireframe · Accuracy.
- Camera: orbit around bounding-box center, smooth inertia; initial framing is 3/4 overhead.

### 10.8 Motion and Haptics

| Event | Animation | Haptics |
|---|---|---|
| Frame captured | arc segment fills | light tick (optional) |
| Coverage segment complete | segment pulse | medium impact |
| Pass complete | ring closes | **success** |
| New issue | chip drops in from top (spring) | **warning** (≤ 1 / 2 s) |
| Error / blocking state | blocking chip + dimming | **error** |
| Mode switch | switcher scrolls | selection |
| Model ready | reveal: point cloud assembles into model, ≤ 1.2 s | success |
| Export complete | toast | light |

Springs — system presets (`.smooth` / `.snappy`). **Reduce Motion**: reveal → crossfade, no auto-rotation. Sound: optional coverage tones (accessibility), no shutter sound by default unless required by region.

## 11. Accessibility (Required, Not "Later")

- **VoiceOver** across all screens. During capture, announce progress (every 25%) and issues, prioritizing blocking ones. Capture controls are reachable via rotor / Magic Tap (pause/resume).
- **Dynamic Type** up to AX5 (camera HUD up to XXXL with reflow).
- Contrast: text ≥ 4.5:1, UI elements ≥ 3:1; verify over live camera footage.
- **Color is never the sole carrier of meaning:** coverage, accuracy, axes, and statuses.
- Reduce Motion, Reduce Transparency, Bold Text, Button Shapes, Increase Contrast — verify on all key screens.
- Switch Control / Full Keyboard Access on iPad.
- Touch targets ≥ 44 pt; ≥ 56 pt in camera mode.

## 12. Copywriting and Localization

- **Launch languages:** Ukrainian and English. Verify +35% length pseudolocalization and RTL mirroring.
- **Tone:** concise, direct ("you"), imperative phrasing for prompts, no jargon in the primary UI. Technical terms belong in "Learn more".
- **Units:** locale-based (metric / imperial) with a manual toggle; always mm for 3D printing.

**Glossary (locked):**

| Term | Meaning |
|---|---|
| Scan | project: raw data + models |
| Model | reconstruction output |
| Pass | one full circle around the object |
| Coverage | how completely all sides have been captured (`captured`, `partial`, `missing`) |
| Processing | reconstruction from captured frames |
| Raw data | frames, depth maps, poses |
| Max (Mac) | full-quality processing on Mac |
| Accuracy | error estimate (±mm) |

**Microcopy examples:**

| Situation | Copy |
|---|---|
| Moving too fast | Slow down |
| Too dark | More light |
| Pass complete | Lap done! Turn the object on its side |
| Cannot be flipped | Then do another lap from higher up |
| Processing error | Not enough overlapping shots. Add more? |
| No LiDAR | Scanning needs an iPhone Pro or iPad Pro with LiDAR. You can still view and export models |
| Privacy | Nothing leaves your device |

## 13. System Surfaces

- **App icon:** Icon Composer, layered, Default / Dark / Clear / Tinted; previewed on every background and size.
- **Live Activity / Dynamic Island** (processing):
  - compact — % ring + preview;
  - minimal — ring;
  - expanded — name, stage, ETA, "Open";
  - Lock Screen — preview, stage, progress bar.
- **Widgets:** Small — "New Scan"; Medium — 3 recent scans.
- **Control Center / Lock Screen control & Action button:** "New Scan" (with mode choice).
- **Shortcuts / App Intents:** New Scan (mode), Export Latest Scan (format), Open Library.
- **Quick Look in Files** (v1.x): thumbnail styling for `.scan`, PLY, GLB, SPZ.

## 14. Marketing and Public-Source Artifacts

- **App Store screenshots:** iPhone 6.9″ (1320 × 2868 px) and iPad 13″ (2064 × 2752 px), 6–8 frames in UK + EN. Key messages:
  1. Scan anything;
  2. Free forever, no ads;
  3. Ready to print;
  4. True-to-scale AR;
  5. Every format;
  6. Private, on-device;
  7. Source on GitHub.
- **App Preview video** (15–30 s): raw flow "mug → AR → STL".
- **GitHub:** README hero (1600 × 600), social preview (1280 × 640), release banners.
- **Optional:** single-page website.

## 15. Handoff Format (Figma)

**File structure:**
`00 Cover & changelog` · `01 Brand concepts` · `02 Foundations` (Variables: color [Light / Dark / Capture], spacing, radius; text styles) · `03 Icons` · `04 Components` · `05 Flows` · `06 iPhone` · `07 iPad` · `08 Mac Companion` · `09 System surfaces` · `10 Prototype` · `11 Marketing` · `12 Handoff`

**Rules:**
- Auto Layout everywhere; components with variants / properties; component names = future SwiftUI names (`ScanCard`, `FeedbackChip`), tokens — `color.bg.primary`.
- Every screen: light + dark (capture — capture only), all states from §8 as separate frames or variants.
- Prototype: F1, F2, F3 with realistic transitions.
- Handoff:
  - motion specs (duration, spring, trigger);
  - haptics (table §10.8);
  - custom SF Symbols export (SVG templates);
  - app icon (`.icon`);
  - illustrations (PDF / HEVC).

**Acceptance criteria:**
- [ ] All MVP screens from §8 in every state, light / dark, iPhone + iPad.
- [ ] Design system covers 100% of screen elements (no detached layers).
- [ ] Contrast checks passed; colorblind simulation verified for coverage, heatmap, and axes.
- [ ] Screens verified at Dynamic Type AX5 (non-HUD) and XXXL (HUD).
- [ ] Real UI copy in mockups (no lorem ipsum), +35% pseudolocalization without breaks.
- [ ] F2 prototype tested with 5 participants using real objects; findings and revisions documented.
- [ ] App icon is legible at 29 pt and across all variants.

## 16. Milestones and Checkpoints

| Phase | Deliverable | Duration (estimate) | Review |
|---|---|---|---|
| 1. Kickoff & immersion | moodboard, questions, competitor audit (flow screenshots of Polycam / Scaniverse / RealityScan / Qlone) | 3 days | ✓ |
| 2. Brand concepts | 3 directions: icon, accent, key screen in each | 1 wk | **direction choice** |
| 3. IA, flows, wireframes | low-fi F1–F4, S04, S09, S16, S20 | 1 wk | ✓ |
| 4. System foundation | variables, typography, core components | 1–1.5 wk | ✓ |
| 5. Hi-fi MVP (iPhone) + prototype | all MVP screens, prototype F1–F3 | 2 wk | **usability test** |
| 6. iPad, limited mode, states, v1.0 | S13, S14, S18, S19, S22, Mac | 2 wk | ✓ |
| 7. System surfaces, marketing, handoff | §13–15 | 1 wk | **sign-off** |

Design runs in parallel with M0 technical spikes. Phases 3–5 should wrap up by mid-M1.

## 17. References

| What to study | Why |
|---|---|
| Apple Camera | mode switcher, HUD minimalism |
| Apple Measure | AR measuring, dimension labels |
| Object Capture (Reality Composer / Apple sample) | capture dial, passes, flipping |
| RealityScan Mobile | point cloud of uncovered zones, thermal handling, focus peaking |
| Qlone | AR "dome" as a coverage map |
| Scaniverse Classic | "shoot → done" simplicity |
| Halide | pro camera without clutter |
| Bambu Handy | sending a model to print |

**Anti-references:** paywall screens and discount countdowns (Qlone, 3d Scanner App), overloaded editors (KIRI), "Pro" export locks (Polycam Free), social feed instead of a tool (newer Scaniverse).

## 18. Out of Scope for This Brief
Website (other than the optional landing page) · Android · visionOS viewer (v2) · Splat mode and Photo mode (v2, separate brief addendum) · TrueDepth mode.
