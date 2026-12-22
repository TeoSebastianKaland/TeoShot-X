# TeoShot X

A native macOS app for screenshots and screen recording. It lives in the menu bar, runs on hotkeys, and does everything on the device.

https://github.com/user-attachments/assets/4d9ed981-225d-4cba-a3e4-1dfee6e062c0

<sub>The demo shows Wikipedia (CC BY-SA 4.0). Robot photo: ClarkH, PID diagram: Arturo Urquizo, both CC BY-SA 3.0. Tuning animation: Physicsch, CC0. Wallpaper: Etienne Bösiger on Unsplash.</sub>

## Why I built it

I thought the built-in screenshot tool on the Mac was poor. The preview disappears after a few seconds, and drawing on a picture takes too much work. I wanted to take a screenshot, mark it up quickly, and have the finished picture wait at the side of the screen until I drag it to where I need it.

It mattered most when I started making iPhone apps. I would take a picture of a screen, circle what I wanted changed, and give it to Claude or Codex to fix.

TeoShot X is inspired by CleanShot X, a paid app, and that is where the name comes from. Instead of buying it, I made my own version. The two are not connected.

## What it does

- **Capture:** area, window, fullscreen, or a long page while you scroll. You can freeze the screen, set a timer, or repeat the previous area.
- **Record:** a region, a window or the whole screen, with system audio, microphone, webcam bubble, clicks and keystrokes. Trim it afterwards or export a GIF.
- **Annotate:** arrows, shapes, text, numbered badges, blur, pixelate and crop. A highlighter snaps to the words you drag across. Projects can be saved and edited again later.
- **After a capture:** a small card appears in the corner and does not time out. From there you can save, copy, annotate, pin or drag the file into another app.
- **Copy text:** select an area and get the text on the clipboard, using Apple's Vision framework.
- **History:** browse earlier captures, reopen them in the editor, and set how much disk space they may use.

| Default hotkey | Action |
|---|---|
| ⌥⇧4 | Capture area |
| ⌥⇧1 | Capture previous area |
| ⌥⇧5 | Capture window |
| ⌥⇧3 | Capture fullscreen |
| ⌥⇧8 | Scrolling capture |
| ⌥⇧7 | Copy text from screen |
| ⌥⇧6 | Record screen |
| ⌥⇧9 | Record window |

## Three problems that were harder than they looked

**Stitching a scrolling page into one image.** Each new frame overlaps the last one, and the app has to find by how much. Comparing rows of pixels exactly works on test images but fails on real apps, because smooth scrolling redraws text at slightly different positions. So `ScrollStitcher` tries an exact match first. If that fails, it compares the average brightness of 16 sections per row and picks the overlap with the smallest difference. Blank rows don't count, since they match anything. If two overlaps fit almost equally well, as in a striped table, the join is flagged and the user is told.

**Noticing that permission was granted.** On macOS 26, a running app keeps seeing its old screen recording permission, even after you change it in System Settings. The app gets around this by starting a short-lived copy of itself that checks the permission and reports back, so no restart is needed.

**Recording a screen where nothing moves.** macOS only sends a new frame when something changes. A recording of a still screen therefore ended seconds too early. The recording is now closed at the time you press stop, so the file is as long as the timer says.

## How it is put together

- `TeoShotKit/` is a Swift package with the logic: capture, recording, stitching, annotations, text recognition and history.
- `TeoShotX/` is the app itself: menu bar, windows and SwiftUI views.

Screenshots and recordings share the same card, so saving, copying and dragging work the same way everywhere. The editor and the exported image use the same drawing code, so what you see is what you get.

Written in Swift 6 with SwiftUI, AppKit, ScreenCaptureKit, AVFoundation, Vision and SwiftData. No third-party dependencies. The package has 276 tests.

## How I built it

I built this with Claude Code, which is why it is listed as co-author on the commits.

I used the project to experiment with loops. Claude built one feature at a time, then tested it by taking control of my Mac and taking real screenshots. It kept fixing and testing until the feature worked the way it should, and then went on to the next one.

The stitching problem above was found this way. The tests on made-up images passed, but scrolling in a real window did not work.

The rules Claude worked under are in [CLAUDE.md](CLAUDE.md).

## Run it

You need macOS 15 or later and Xcode 26.

1. Open `TeoShotX.xcodeproj`.
2. Choose your own team under Signing & Capabilities. If Xcode refuses the bundle ID, change it to one of your own.
3. Run, and allow Screen Recording when macOS asks.

To run the tests:

```sh
cd TeoShotKit && swift test
```

## Known limits

- It is a personal project that you build yourself. There is no signed download.
- Scrolling capture only works downwards.
- Some editor buttons are cut off when the window is narrower than about 800 points.

More detail for developers is in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
