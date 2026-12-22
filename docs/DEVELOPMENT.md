# TeoShot X: developer notes

Native macOS menu-bar screenshot + screen-recording utility (CleanShot-class feature set,
original UI). Swift 6, SwiftUI-first with AppKit interop, ScreenCaptureKit for all capture,
targeting macOS 15+ with macOS 26 Liquid Glass behind availability checks. **Personal-use dev
build by design**: it runs signed-for-development on the owner's machine only — no notarization,
packaging, or distribution work exists or is planned (M6 "release readiness" explicitly scoped
that out). These notes orient; [CLAUDE.md](../CLAUDE.md) is the governing contract — read it
before changing anything.

## Build & run

`xcode-select` points at CommandLineTools on this machine, so **every** `xcodebuild` needs the
override:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project TeoShotX.xcodeproj -scheme TeoShotX build
```

Business logic lives in a plain SPM package with its own tests (no `DEVELOPER_DIR` needed):

```sh
cd TeoShotKit && swift test   # 276 tests / 44 suites, Swift Testing (@Test)
```

Things that will bite you:

- **The real project is `TeoShotX.xcodeproj` at the repo root.** An orphan `TeoShot X/` folder
  (with a space) has appeared in the past when Xcode opened the wrong path — if it reappears,
  delete it, don't build it. Canonical debug builds live in DerivedData, never a repo-root
  `build/` dir; a stale `build/Build/Products/Debug/TeoShotX.app` once caused a phantom-bug hunt.
- **Signing**: Apple Development, personal team `BN3DW68N29`, set in the pbxproj. Do not revert
  to ad-hoc — TCC grants are bound to the code signature and ad-hoc re-signs every build,
  silently revoking them.
- **TCC grants** (System Settings → Privacy & Security): Screen Recording (required for all
  capture; bundle ID `com.teokaland.TeoShotX`) and Input Monitoring (only for the
  clicks/keystrokes recording overlay — without it, recordings simply omit the overlay). A fresh
  Input Monitoring grant takes effect only after app relaunch. Reset for first-run testing:
  `tccutil reset ScreenCapture com.teokaland.TeoShotX`.

## Architecture

Two targets: a thin `LSUIElement` app (`TeoShotX/`, no dock icon, no main window) over the
`TeoShotKit` SPM package. All ScreenCaptureKit, Vision, and SwiftData code is isolated in the
Kit; the app target's only capture-framework import is one `AVFoundation` in
`WebcamOverlayController.swift` (the webcam preview layer). UI never talks to ScreenCaptureKit.

One pipeline, no bypasses: **CaptureEngine → CaptureResult → Quick Access Overlay → (save |
copy | annotate | pin | share)**. Every capture kind implements the `Capturable` protocol
(`TeoShotKit/Sources/TeoShotKit/Capture/Capturable.swift`).

Where things live in the Kit (`TeoShotKit/Sources/TeoShotKit/`):

| Area | Types |
|---|---|
| `Capture/` | `CaptureEngine`, `CaptureResult`, `AreaCapture`, `WindowCapture`, `FullscreenCapture`, `FrozenAreaCapture`, `CountdownTimer` (self-timer), `DesktopIconWindows`, `PinGeometry`, `QuickAccessEviction` |
| `Annotations/` | `AnnotationDocument` (non-destructive layer model), `AnnotationRenderer`, `EditorSession`, `DocumentHistory` (undo/redo), `ProjectFile` (`.teoshot` re-editable format), `AnnotationHitTester` |
| `Recording/` | `RecordingSession`, `SCStreamFrameSource`, `AVCaptureMicrophoneSource`, `WebcamFeed`/`WebcamGeometry`, `VideoTrimmer`/`TrimSelection`, `GIFExporter`, `KeystrokeFormatter` (+ `InputMonitoringPermission`) |
| `Scrolling/` | `ScrollCaptureSession`, `ScrollStitcher` |
| `History/` | `CaptureHistoryStore` (SwiftData; full images on disk under `HistoryImages/`) |
| `OCR/` | `TextRecognizer` (Vision), `WordSnap` (highlighter word-snap) |
| `Hotkeys/` | `HotkeyRegistry`, `HotkeyActionID`, `CarbonHotkeyRegistrar`, `HotkeyBindingsStore` |
| `Settings/` | `SettingsStore` — the single typed UserDefaults-backed store; every configurable behavior goes here |
| `Saving/` | `CaptureSaver`, `ImageWriter`, `FilenameTemplateRenderer`, `CapturedImageLoader` (DPI→scale recovery) |
| `Permissions/` | `PermissionsModel`, `ScreenRecordingPermission`/`Prober`/`Requester` |

The app target (`TeoShotX/`) is thin controllers and SwiftUI views: `AppDelegate` (hotkey
handlers, pipeline wiring), `StatusMenu`/`MenuBarState`, `Capture/` (area selection overlay,
window pick, scroll capture driver, toasts), `QuickAccess/` (`QuickAccessOverlayController`,
`CaptureDragSource`, `DragOutTempStore`), `Editor/` (`EditorView`, `EditorCanvas`,
`EditorWindowController`), `History/` (`HistoryView`, `HistoryBrowserModel`), `Pins/`,
`Recording/` (recording HUD, `InputOverlayController`, trim window), `Settings/`, `Onboarding/`.

## Invariants and why

These will look arbitrary until you know the reasoning. Full authority: CLAUDE.md.

- **Honest disposition model.** History records are born `pending` at delivery and resolved by
  the card's actual exit (saved/copied/dismissed/…). The store never claims what disk can't
  back. Editing a history entry mints a **new** record — rebinding the original would overwrite
  its concluded disposition and orphan its file. Evicted/legacy cells say "Original no longer
  available"; nothing is ever resurrected or upscaled from a thumbnail.
- **preview == export by construction.** The editor canvas and the export path both go through
  `AnnotationRenderer.draw(_:in:)` — one flatten path, so on-screen and flattened output can't
  drift.
- **Full bitmaps on disk, not in SwiftData.** The original S3 rule was "no full bitmaps in
  history" (40KB thumbnail cap). Editable history reversed that **for storage only**: full
  images live at `HistoryImages/<recordID>.png` (path *derived* from the record ID, never
  stored), behind a disk budget (`historyImageBudgetBytes`, 500MB default). Prune is two-pass:
  time retention, then budget eviction — oldest full images drop to thumbnail-only and the
  record survives as reveal-only. The 40KB thumbnail cap and no-blobs-in-SwiftData rule are
  unchanged.
- **Scale is DPI-derived, not schema.** `CapturedImageLoader` recovers the pixels-per-point
  scale from the PNG's embedded DPI when reconstructing a `CaptureResult` — there is no scale
  field to keep in sync.
- **Drag-out is a real file URL.** `CaptureDragSource` writes an actual file (via
  `DragOutTempStore`) to the pasteboard at drag-start — not an `NSFilePromiseProvider`, because
  browsers and terminals don't redeem promises. History cells and the QAO share this one drag
  source; a drag cancels the click.
- **Non-destructive annotation.** Original bitmap + annotation layer list, serializable to a
  `.teoshot` project file and re-editable later. There is exactly one editor path — history
  edits reconstruct a `CaptureResult` and use the same editor and Done round-trip.
- **Everything on-device.** OCR never leaves the machine. Cloud upload is deferred indefinitely.

## Traps (already paid for once)

- **A green build does not mean the running app has the change.** The old instance keeps running
  until quit+relaunch. Quit, relaunch, then test; verify with `ps aux | grep -i teoshot`, and
  when behavior looks like an old milestone check which bundle is actually running:
  `ps -o lstart,comm -p $(pgrep -x TeoShotX)`.
- **Pixels vs points.** `TextRecognizer` boxes (and word boxes generally) are image-space
  pixels; the annotation document is points (pixels ÷ scale). Forget the divide and everything
  lands at 2× offset on retina — see `WordSnap.toPoints`.
- **Proof drives must not touch live user data.** To demo against the history store: quit the
  app, move `~/Library/Application Support/TeoShotX` aside untouched, let the app mint a fresh
  store, seed, demo, quit, swap the real container back. A backup+restore approach once lost two
  real captures created mid-demo.
- **Toolbar debt (open, deliberately deferred).** Below ~800pt editor width the fixed toolbar
  inventory clips trailing controls; workaround is resizing the window. Adaptive labels cover
  ≥~800pt. Fix requires collapsing tool groups into popovers or a two-row toolbar.
- **Floating-panel and SCK quirks** (never-key panels, `movableByWindowBackground` eating
  clicks, static-frame starvation) and macOS 26 Screen Recording TCC behavior are written up in
  the Claude memory notes; CLAUDE.md's Gotchas section has the repo-level rules.

## Process

The git history reads as many small commits because the contract is slice-and-approve: ground in
the actual code before planning, land one reviewable slice at a time, `swift test` /
`xcodebuild build test` green before every commit, visual features proven with a screenshot or
recording of the running app (never "it compiles"), one concern per report, then stop for
approval. Work that isn't committed doesn't exist.

## State (as of 2026-12-22)

**Done:** M0 shell → M1 core capture + QAO → M2 annotation editor → M3 recording (incl. the
clicks/keystrokes overlay debt, closed via commit 683d6c3) → M4 precision + utility (freeze,
timer, hide icons, pin, OCR) → M5 scrolling capture + history → editable history (post-M5,
commits 07f9a06/bdd2cbb/dbcdd2e) → M6 "release readiness" (owner's machine only; no packaging,
signing, notarization or distribution), closed 2026-07-13: CLAUDE.md truth pass, settings
completeness (history retention/budget UI with live usage, GIF fps/max-width settings),
capture-previous-area (`⌥⇧1`, region persisted as `lastAreaCaptureRegion` in `SettingsStore`),
a cold-start orientation doc (this file), and the close-out.

**Since M6 (unsliced fixes):** hover action overlay on the QAO card (8a47632); onboarding
"Open Settings" button fix (3a3de60); history thumbnails no longer spill into neighboring cells
(123604e); QAO cards are kept out of new screenshots (5c51bd2); the QAO stack scrolls when it
outgrows the screen (1445cee); pins get a Done button that sends the capture back to the stack
(cd5c595).

**Cut (2026-07-13, never built):** all-in-one mode, wallpaper override, merge-screenshots
canvas, background tool — personal-use tool, never missed across five milestones. **Deferred
indefinitely:** cloud upload/sharing — no backend commitment for a solo local-first utility;
reversible if it ever goes commercial.

**Genuinely open:** the editor toolbar clipping debt (above), and a known non-scheduled issue —
one app instance twice returned 0 OCR lines on text-rich captures (2026-07-06), gone after
relaunch, never recurred; mitigations shipped ("No text found" toast, word-snap degrades to
freehand). Reopen only if OCR-empty reports cluster again.
