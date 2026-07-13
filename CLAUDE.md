# TeoShot X — CLAUDE.md (project contract)

## What this is
TeoShot X is a native macOS screenshot + screen recording utility in the spirit of
best-in-class tools like CleanShot X: menu-bar-resident, hotkey-driven, with a
capture → overlay → annotate → share pipeline. Feature parity with the state of
the art; ORIGINAL visual design — do not copy any existing app's UI layout, icons,
or branding. Design language: native macOS 26, SwiftUI, system Liquid Glass
materials, translucency, spring animations. Polished, fast, invisible until needed.

## Stack (locked)
- Swift 6, SwiftUI-first (AppKit interop where SwiftUI can't reach: global hotkeys,
  NSPanel overlays, screen-edge windows)
- ScreenCaptureKit for all capture and recording (no deprecated CGWindowList APIs)
- Vision framework for on-device OCR
- AVFoundation for recording pipeline; GIF export via CGImageDestination
- SwiftData for capture history metadata; files on disk in app container
- No third-party dependencies without asking first
- Min target: macOS 15; use macOS 26 glass APIs behind availability checks

## Architecture invariants
- Menu bar app (LSUIElement). No dock icon, no main window.
- Every capture flows through one delivery pipeline: capture → CaptureResult
  (RecordingResult for recordings) → Quick Access Overlay
  (QuickAccessOverlayController) → (save | copy | annotate | pin | share). No
  feature bypasses it.
- Still captures are protocol-driven: AreaCapture, WindowCapture,
  FullscreenCapture, FrozenAreaCapture implement one Capturable protocol, run via
  CaptureEngine.perform. Scrolling (ScrollCaptureSession) and recording
  (RecordingSession) are session types that deliver into the same pipeline.
- Framework isolation (stated precisely, 2026-07-13): ScreenCaptureKit, Vision,
  and SwiftData are fully isolated in TeoShotKit — the app target never imports
  them. AVFoundation appears in the app target in exactly one file
  (WebcamOverlayController, for the webcam preview layer).
- Hotkeys: one HotkeyRegistry, user-remappable, persisted. No hardcoded shortcuts
  scattered in features.
- Settings: single typed SettingsStore (UserDefaults-backed). Every behavior that
  CleanShot-class apps make configurable should be configurable here.
- All processing on-device. OCR never leaves the machine. Cloud upload (deferred
  indefinitely — see M6) would be opt-in and isolated behind an Uploader protocol.
- Annotation documents are non-destructive: original bitmap + annotation layer list,
  serializable to a project file format (re-editable later).

## Feature scope (built milestone by milestone, NOT all at once)
Capture: area, window (smart window detection, clean edges, optional shadow),
fullscreen, scrolling capture, self-timer capture, freeze screen,
crosshair + magnifier for precision, hide desktop icons during capture,
capture previous area again.
Recording: video + optimized GIF; region/window/fullscreen; mic, system audio,
webcam overlay (position/size/shape); show mouse clicks and keystrokes; pause/resume;
trim after recording.
Annotate: arrow, line, rectangle, ellipse, freehand, highlighter (smart word-snap),
text, auto-numbered counter badges, blur + pixelate redaction, crop,
undo/redo, save as re-editable project file.
Post-capture: Quick Access Overlay (thumbnail slides into corner; drag out, copy,
save, annotate, pin, dismiss; stacks multiple captures), pin capture as floating
always-on-top window, OCR text capture (select area → text to clipboard, on-device).
Organization: capture history (retention up to 1 month, filter by type,
restore/delete), per-action configurable hotkeys, file naming templates, save
location, format (PNG/JPEG), retina scaling options.
Parity cuts (decided 2026-07-13): all-in-one mode, wallpaper override,
merge-multiple-screenshots canvas, and the background tool (padding,
gradient/color/image backdrop, aspect presets for social) are CUT — never
missed across five milestones; TeoShot X is a personal-use tool, not a
commercial product. None were ever built (no code, no commits). KEPT from
the not-yet-built list: capture-previous-area-again — a genuine daily
accelerator, scheduled as an M6 slice.
Deferred indefinitely: cloud upload with shareable link (see the M6 redefinition).

## Milestones (one at a time; do not start a milestone early)
- M0 App shell: menu bar app, HotkeyRegistry, SettingsStore, permissions onboarding
  flow (Screen Recording TCC request + status detection), settings window skeleton.
- M1 Core capture: area (crosshair + magnifier), window, fullscreen via
  ScreenCaptureKit; Quick Access Overlay with save/copy/drag/dismiss; file naming +
  save location settings. This milestone defines the pipeline everything else rides on.
- M2 Annotation editor: full tool set above, non-destructive layer model, project
  file format, undo/redo.
- M3 Recording: video first, then GIF export; region/window/fullscreen; audio +
  webcam; clicks/keystrokes overlay.
  - M3 DEBT CLOSED (shipped 2026-07-06 as an M4 slice, commit 683d6c3; the
    long-standing "still open" note here was stale). Click ripples + keystroke
    HUD, driven by a listen-only CGEventTap that exists only during a recording
    with an overlay enabled; Input Monitoring TCC via InputMonitoringPermission
    (fresh grant takes effect only after relaunch — settings caption says so).
    Settings "Show mouse clicks" / "Show keystrokes", default off; no grant →
    records without overlays. Verified live per the commit. M3 is fully closed.
- M4 Precision + utility: freeze screen, self-timer, hide desktop icons, pin
  capture, OCR.
  - KNOWN ISSUE (downgraded from tracked debt 2026-07-13; not scheduled
    anywhere): rare per-process Vision hiccup — one app instance returned
    0 OCR lines on text-rich captures twice (2026-07-06), unreproducible
    after relaunch, never recurred since. Mitigations already shipped: "No
    text found" toast + user retry; highlighter word-snap degrades
    gracefully to freehand when OCR returns nothing (M5 S10). REOPEN
    CONDITION: build the retry-once fallback (or fast-level rerun) only if
    OCR-empty reports cluster again.
- M5 Scrolling capture + history — DONE 2026-07-11. Delivered: scrolling capture
  (S1-S2, stitching engine); the full history arc (store S3, browse UI S4a, cell
  actions S4b, record-at-delivery + disposition wiring S4c, live-refresh S9);
  drag-out overhaul (file-URL payload replacing promise-only, file-provider
  crash fix, dead-promise cleanup); editor Done round-trip (annotated card back
  to the stack); window-target recording with auto-stop-on-window-close; pin
  punch-list (crash fix, chrome contrast scrim + pin-local save feedback,
  small-pin default + hover resize grip); editor toolbar disambiguation (S8,
  Save Project into overflow menu — closed the S6 confusability note);
  highlighter word-snap (S10, snaps to OCR word runs, freehand fallback).
  - CLOSED 2026-07-08 (S5a, not reproducible): the M3-era "first click on a
    fresh never-key panel is swallowed" papercut. Instrumented replicas and
    real-app first-click tests fired correctly on all probed panels (QAO,
    pin; panel config exonerated for all four), and the owner's manual test
    confirmed first clicks act — with and without DockDoor running, ruling
    it out as cause. No code changed. Reopen only with a concrete repro
    recipe (which panel, cursor path, what was clicked).
  - CARRY-FORWARD CLOSED by M6 Slice 2 (2026-07-13, commit 2d5e7e1): GIF
    export fps and max width, formerly Kit constants (GIFExportSettings
    defaults 10fps/640pt), are now SettingsStore-backed user settings with UI.
- TOOLBAR DEBT (logged 2026-07-13, deliberately deferred): editor toolbar —
  below ~800pt the row's fixed inventory (12 tools + redact group + stroke
  menu + undo cluster + 4 actions) exceeds the width; trailing controls
  clip on small area captures. Resolving it needs collapsing the tool
  groups into popovers (~280pt) or a two-row toolbar — deliberately
  deferred; workaround is resizing the editor window. Adaptive labels
  (full text ≥~970, icon-only ~800-970) cover window/fullscreen widths.
- Editable history (post-M5 feature, DONE 2026-07-12, commits 07f9a06/bdd2cbb/
  dbcdd2e). Any history cell with a surviving master opens in the annotation
  editor, drags out as a file, and previews on click. Delivered:
  - Full-image storage on disk (HistoryImages/<recordID>.png, path DERIVED
    from the record ID, never stored) behind a configurable disk budget
    (500MB default, historyImageBudgetBytes). Prune is two-pass: time
    retention, then budget eviction — oldest full images drop to
    thumbnail-only, the record survives → reveal-only.
  - This REVERSES the S3 no-full-bitmaps rule FOR STORAGE ONLY. The 40KB
    thumbnail cap is unchanged; SwiftData holds no image blobs beyond it.
    Saved captures reference the user's own file — never a duplicate
    (resolving .saved deletes the history copy).
  - Click-into-editor: reconstruct a CaptureResult — image from savedPath
    if extant, else the history master; scale recovered from embedded DPI
    (CapturedImageLoader, no schema field). Same editor, same Done
    round-trip; no second editor path.
  - History-edit produces a NEW record (born pending on Done, resolved by
    the card's exit; Save mints one resolved .saved). The original record's
    disposition and file are NEVER mutated — rebinding would overwrite its
    concluded disposition and orphan its file.
  - Drag-out from history cells via HistoryCellDragSource, wrapping the same
    shared DragSourceView engine as the QAO card's CaptureDragSource (file-URL
    payload closure; QAO path unchanged; a drag cancels the click).
  - Hover action row (Edit/Copy/Reveal) + click-to-preview overlay;
    right-click menu retained unchanged.
  - Honesty preserved: evicted/legacy cells show "Original no longer
    available" — never resurrected, never upscaled from the thumbnail.
- M6 REDEFINED (2026-07-12): cloud sharing is DEFERRED INDEFINITELY — not
  the next milestone. Rationale: TeoShot X is a polished local-first Mac
  utility / portfolio piece; a backend + auth + hosting cost + privacy/
  liability surface is a disproportionate commitment for a solo dev with no
  demand pulling for it. Reversible: reopen if TeoShot goes commercial and
  users ask — the design-doc-first + owner-backend-approval gate still
  applies in that future case.
  M6 "RELEASE READINESS" — DONE 2026-07-13. Scope was deliberately the
  owner's own machine only: NO packaging, signing, notarization, or
  distribution work (that stays the rule if this ever changes — see
  Process). Delivered:
  - Slice 1 (f69b95a): CLAUDE.md truth pass — stale M3 debt cleared,
    Vision OCR downgraded to known issue, parity cut list recorded.
  - Slice 2 (2d5e7e1): settings completeness — History tab with retention
    + disk budget + live usage readout, each change re-syncing the live
    store at runtime (no relaunch); GIF fps/max-width promoted from Kit
    constants to SettingsStore entries (closed the M5 carry-forward).
  - Slice 3 (bc4a4ce): capture previous area again — ⌥⇧1, region persisted
    as lastAreaCaptureRegion; refuses with a toast rather than clamps when
    the display arrangement no longer fits the saved region.
  - Slice 4 (1582295): README.md — cold-start orientation doc (build/run,
    architecture map, invariants with rationale, traps). README orients;
    this file governs.
  - Slice 5: this close-out — naming-drift fixes (Capturable conformer
    list, pipeline type names, drag-source precision) and the framework-
    isolation claim stated precisely.
  Pre-M6 fixes that landed alongside (unsliced): history preview overlay
  dead-end fixed with a visible dismiss control, model-owned state
  (ab5e767); editor toolbar color-well palette + adaptive action labels
  (eb428b0).
  OPEN AFTER M6 (the complete list; nothing else is tracked):
  - Editor toolbar clips below ~800pt (TOOLBAR DEBT above — deferred,
    workaround is resizing the window).
  - Vision 0-lines OCR hiccup (M4 KNOWN ISSUE above — reopen only if
    reports cluster).
  - Cloud sharing (deferred indefinitely per the redefinition above —
    reversible under the design-doc-first + owner-approval gate).
  Closed-with-reopen-conditions, not open: the S5a first-click papercut
  (needs a concrete repro recipe).

## Gotchas (learned the hard way)
- Stale artifacts have caused wrong-target detours (2026-07-08: a July-4
  binary from a since-deleted build/ dir ran instead of the current build and
  produced phantom "regressions"; an orphan "TeoShot X/" folder opened in
  Xcode instead of the real TeoShotX.xcodeproj). RULE: before chasing a
  suspected regression, verify which bundle is actually running
  (`ps -o lstart,comm -p $(pgrep -x TeoShotX)`) and which project is open.
  The orphan "TeoShot X/" husk regenerates whenever Xcode opens the wrong
  path — if it reappears, delete it, don't build it. Canonical debug build
  lives in DerivedData, never a repo-root build/ dir.
- Proof drives must NOT mutate live user data (owner rule, 2026-07-13). The
  settings-slice eviction/retention demo ran against the REAL history store
  under backup+restore; the restore was bit-clean, but two real entries
  created mid-demo fell inside the backup window and were lost. Instead:
  with the app quit, move ~/Library/Application Support/TeoShotX aside
  UNTOUCHED, let the app mint a fresh store, seed the throwaway, demo, quit,
  swap the real container back.
- xcodebuild/swift build success does NOT mean the running app has the change
  — the old instance keeps running until quit+relaunch. Stale running
  instances caused repeated phantom failures (drag payload, wedged UI) this
  milestone. After any rebuild, quit and relaunch before testing behavior;
  verify with `ps aux | grep -i teoshot` if unsure.

## Process (non-negotiable)
- GROUNDING FIRST: before proposing any plan for a milestone, read the actual
  current codebase and report what exists. Never plan from assumptions.
- Slice-and-approve: work lands in small reviewable commits. After each commit:
  build green, all tests green, report with screenshot or screen recording of the
  running feature, then STOP and wait for approval before the next slice.
- Build gate: `xcodebuild build test` (or `swift build && swift test` for the core
  package) must pass before any commit. A broken existing test means behavior moved
  — that's a bug, not a pass.
- Commit every completed slice to git. Work that isn't committed doesn't exist.
- Visual features require visual proof: attach a screenshot of the rendered UI or
  a recording of the interaction. "It compiles" is not proof.
- One concern per report, not a list. Resolve your own questions where the contract
  answers them; escalate only genuine judgment calls.
- Permissions, signing, notarization, and any System Settings steps are the owner's
  lane — tell me what to click, don't attempt workarounds.
- Separate business logic (capture engine, annotation model, stitching, OCR) into a
  testable Swift package with unit tests; UI layer stays thin.

## Design bar
Read like a native Apple utility: SF Symbols, system materials, Liquid Glass where
available, spring animations, dark/light mode, full keyboard navigation. Every
overlay and panel gets deliberate design attention — no default-styled placeholder
UI. When building any visual surface, render it and look at it before reporting.
