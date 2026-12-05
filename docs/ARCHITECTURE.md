# Architecture

## Goals

- **Native and fast.** Swift, SwiftUI for UI, AppKit where SwiftUI falls short (overlay windows,
  panels, event handling), and ScreenCaptureKit for every pixel captured.
- **Logic out of the app target.** The app target only wires services together and draws UI.
  Everything that can be tested lives in `Packages/OpenSnapKit`.
- **A framework-free core.** `OpenSnapCore` imports only Foundation. It builds and tests on Linux,
  so models and edge cases can be checked without a Mac.

## Module graph

```
                 ┌──────────────────── App (OpenSnap.app) ────────────────────┐
                 │ AppCoordinator · MenuBar · QuickAccess · Settings · Shortcuts │
                 └───┬──────────────┬───────────────┬───────────────┬────────┘
                     │              │               │               │
             OpenSnapCapture  OpenSnapRecording  OpenSnapAnnotation  KeyboardShortcuts (SPM)
                     │              │               │
              OpenSnapPlatform      │               │
                     │              │               │
                     └──────────────┴───────┬───────┘
                                       OpenSnapCore
```

| Module | Frameworks | Responsibility |
|---|---|---|
| `OpenSnapCore` | Foundation | `Preferences` + `PreferencesStore` (forward-compatible JSON), `CaptureDestination` / `SelfTimer`, `ScrollStitcher` / `AutoScroll` (scrolling capture), `FileNameTemplate`, `OutputLocation`, `CaptureHistoryStore`, `ScreenGeometry`, `SelectionEditing` (move/resize/preset/panel-placement maths for adjustable selections), `PauseTimeline`, `VideoEncoding` decisions, `KeystrokeDisplay` (keystroke overlay text), `TrimRange` / `VideoExportSettings` / `VideoDimensions` (video editor maths), `AnnotationDocument` / `Annotation` / `UndoHistory` |
| `OpenSnapPlatform` | AppKit, AudioToolbox, AVFoundation, ImageIO, ServiceManagement | TCC permissions, pasteboard, `ImageWriter` (PNG/JPEG/HEIC with Retina DPI), launch at login, sounds, `NSScreen` helpers |
| `OpenSnapCapture` | ScreenCaptureKit, Vision | `ScreenshotService` (display/region/window via `SCScreenshotManager`), `ScrollingCapture` + `ScrollingCaptureHUD` (stream, auto-scroll, live preview), `SelectionOverlay` (area/window picker), `RecordingAreaPicker` (adjustable recording area + control panel), `WindowList`, `TextRecognizer` |
| `OpenSnapRecording` | ScreenCaptureKit, AVFoundation | `ScreenRecorder` (`SCStream` → `AVAssetWriter`, pause/resume), `RecordingHUD` (recording frame + controls), `KeystrokeOverlay` + `KeystrokeMonitor` (event tap), `VideoEditorWindowController` + `VideoExporter` (trim / re-encode), `GIFExporter`, `VideoThumbnail` |
| `OpenSnapAnnotation` | AppKit, CoreImage, SwiftUI | `AnnotationRenderer` (one Core Graphics renderer for the canvas and for export), `AnnotationEditorModel`, `AnnotationEditorView`, window controller |

## Main flows

### Screenshot

1. A trigger (menu item, global shortcut) calls `AppCoordinator.capture(_:destination:)`, or
   `captureWithSelfTimer()`, which shows a `SelfTimerCountdown` between selection and capture.
2. Area/window modes show `SelectionOverlay`, one borderless window per display, which returns a
   `ScreenSelection` or `WindowCandidate` (or `nil` if cancelled with Esc).
3. `ScreenshotService` captures with ScreenCaptureKit. OpenSnap's own windows are excluded through
   the content filter, so the overlay and panels never show up in captures.
4. `AppCoordinator.handleScreenshot` asks the `CaptureDestination` for its `PostCaptureSteps`.
   `.afterCaptureSettings` follows the "After capture" preferences. The one-step shortcuts
   (`.clipboard`, `.file`, `.annotator`, `.pin`) each do exactly one thing. It then saves
   (`ImageWriter`), copies (`Pasteboard`), opens the editor, shows Quick Access, or pins the image
   (`PinnedImageController`) over the area it came from.

### Scrolling capture

1. `CaptureMode.scrolling` shows `SelectionOverlay` without a frozen screen, since the capture has
   to see the content move.
2. `ScrollingCapture` streams the area through an `SCStream` (30 fps, BGRA) and shows
   `ScrollingCaptureHUD`: a frame around the area, a control bar and a live preview beside it.
   OpenSnap then deactivates so the captured app keeps keyboard focus.
3. Each complete frame is copied into a `PixelImage` and passed to `ScrollStitcher` on the stream's
   queue. The stitcher hashes every row in 8 vertical bands. Rows that didn't change at the top
   and bottom are a fixed header and footer. Band hashes vote for the shift that lines the rest of
   the frame up with the previous one, and the best candidates are checked row by row (70% of
   bands per row, 85% of rows). Newly revealed rows are appended, and the latest footer is kept
   at the bottom. A frame that doesn't line up is skipped, and the next one is compared with the
   same reference.
4. Auto-scroll (needs Accessibility) parks the pointer in the area and posts pixel scroll-wheel
   events every 1/30 s. `AutoScroll` reverses the direction once if the content first moves up,
   and ends the capture when the image stops growing for 1.5 s.
5. Done returns a `CapturedImage`, and it goes through `handleScreenshot` like any other screenshot.

### Recording

1. Area recordings show `RecordingAreaPicker`: drag (or click a window / the desktop) to select,
   then move and resize the selection, type a size or pick a preset, toggle microphone / system
   audio / cursor, and press Record Video (↩) or Record GIF (⌥↩). The toggles are saved back to
   `Preferences.recording`. Fullscreen recordings skip the picker.
2. `ScreenRecorder.start` configures an `SCStream` at the target's pixel size. Its sample buffers
   go straight into an `AVAssetWriter`. Large Retina captures switch from H.264 to HEVC
   automatically (`VideoEncoding.codec`).
3. While recording, `RecordingHUD` dims everything outside the area, frames it, and shows a control
   bar (timer/stop, pause/resume, restart, discard). Both are OpenSnap windows, so the content
   filter keeps them out of the video. Pausing drops samples and shifts later timestamps back by
   the paused time (`PauseTimeline`), so the file has no gap.
4. With "Show keystrokes" on, a `KeystrokeOverlay` window sits over the recorded area. A listen-only
   event tap (Input Monitoring permission) feeds `KeystrokeDisplay`, and the recorder's content
   filter lists the overlay in `includedWindowIDs`, so it is the one OpenSnap window that ends up in
   the video. Keys typed while secure event input is on (password fields) never reach it.
5. `stop()` finalizes the temporary MP4. The coordinator then moves it to the save folder or
   converts it with `GIFExporter`.
6. Quick Access "Edit Video" (or the "Open video editor after recording" setting) opens
   `VideoEditorWindowController`. "Trim Only" is a passthrough `AVAssetExportSession`; "Trim &
   Convert" re-encodes with `AVAssetReader` → `AVAssetWriter` (scaled through a video composition,
   all audio tracks mixed, optional mono and gain). Either way the result replaces the file.

### Annotation

`AnnotationEditorModel` holds an `UndoHistory<AnnotationDocument>`. Drags produce a *draft*
annotation, which is committed once on mouse-up. Each gesture is therefore exactly one undo step.
The SwiftUI `Canvas` calls `AnnotationRenderer` through `withCGContext`, and export calls the same
renderer into a bitmap. What you see is exactly what you get.

Cropping is part of the document (`AnnotationDocument.cropRect`), so it is undoable and
non-destructive: annotations keep full-image coordinates and the crop only chooses which region the
canvas shows and export renders. The crop tool shows the whole image so a crop can grow again.

## Coordinate systems

Capture code juggles three coordinate spaces. All conversions live in `ScreenGeometry` and are
unit-tested:

- **AppKit global:** bottom-left origin of the primary display (`NSScreen.frame`, `NSEvent.mouseLocation`).
- **Quartz global:** top-left origin of the primary display (`CGWindowListCopyWindowInfo`, `SCWindow.frame`).
- **Display-local:** top-left origin of one display, in points (`SCStreamConfiguration.sourceRect`).

Annotation documents use **image pixels with a top-left origin**.

## Distribution

The app is unsandboxed with hardened runtime. It is meant to be
shipped with a Developer ID signature and notarization. Auto-update (Sparkle) and a release
workflow are on the roadmap.

## Conventions

- Swift 5 language mode for now. Moving to Swift 6 strict concurrency is a roadmap item.
- UI-facing types are `@MainActor`. `ScreenRecorder` confines its writer state to its sample queue.
- New preferences need a default value. `PreferencesStore` merges stored JSON over the defaults,
  so older settings files keep working.
