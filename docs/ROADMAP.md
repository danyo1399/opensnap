# Roadmap

✅ done (scaffolded) · 🟡 partial · ⬜ not started · 🚫 out of scope

## Capture

- ✅ Area capture with drag selection and a live pixel-size label
- ✅ Capture previous area
- ✅ Window capture (hover to highlight, click to capture)
- ✅ Fullscreen capture (display under the cursor)
- ✅ Capture text (OCR via Vision) → clipboard
- ✅ Freeze the screen while selecting (capture first, select on the frozen image), so menus and
  popovers that close when OpenSnap activates still end up in area captures and Capture Text
- ⬜ Magnifier loupe, crosshair guides, arrow-key nudging, hold Space to move the selection, Shift for a square
  (screenshots; the recording area picker already has nudging, Shift-square and movable selections)
- ⬜ Window capture options: include/exclude shadow, padding, background (wallpaper/gradient), rounded corners
- ✅ Scrolling capture: select an area, scroll it yourself or click Auto-scroll, live preview beside
  the area, Done (↩) / Cancel (Esc). Sticky headers and footers appear once; scrolling back up is fine
- ⬜ Scrolling capture: horizontal scrolling, content above the starting point, hiding the overlay
  scroll bar
- ✅ Self-timer capture (select an area, countdown of 3/5/10 s, Esc or the shortcut again cancels)
- ⬜ Hide desktop icons / clutter while capturing
- ⬜ Capture all displays at once
- ✅ Pin a screenshot as an always-on-top floating window: from the Capture Area & Pin shortcut, Quick Access and the editor
- ✅ One-step shortcuts: Capture Area & Copy to Clipboard / Save / Annotate / Pin to the Screen

## After capture

- ✅ Save to a configurable folder with a file-name template
- ✅ Copy to clipboard (image at its point size; file reference for videos)
- ✅ Clipboard also carries the file path, so captures paste into terminals / TUI apps
- 🟡 Quick Access overlay: single item with annotate, copy, reveal and drag-out
- ⬜ Quick Access: stack multiple captures, swipe to dismiss, choose the screen corner
- ✅ Capture history (menu bar "Recent Captures")
- ⬜ History browser window with thumbnails and search
- 🚫 Cloud upload / shareable links: out of scope

## Annotation

- ✅ Arrow, line, rectangle, filled rectangle, ellipse, text, counters, highlighter, pixelate, blur, spotlight, pen, pixel color inspector (magnifier loupe + HEX/RGB/HSL copy)
- ✅ Select / move / delete, resize handles, undo / redo, colour, stroke and font-size menus, fill, arrow styles (filled, open, double, tapered), per-tool remembered settings
- ✅ Type text directly on the canvas with auto-growing input; click a text to edit it
- ✅ Tools in the title bar; bottom bar with zoom, undo/redo, Drag Me, Share, Pin and Copy
- ✅ Save As… (PNG/JPEG/HEIC) and Save & Exit (overwrites the capture's file); asks before closing with unsaved changes
- ✅ Zoom: fit, fixed steps, ⌘+ / ⌘− / ⌘0, scrolling when zoomed in
- ✅ Sharp preview at any zoom: the canvas sits on whole screen pixels and the screenshot is resampled (Lanczos) to its on-screen size
- ✅ Crop (non-destructive and undoable: drag to draw, handles to resize, drag inside to move)
- ✅ Background ("beautify"): gradients, wallpapers, blurred, plain colour, padding, inset + auto-balance, shadow, corners, alignment, ratio, presets
- ✅ Add image: combine pictures beside the screenshot (or drop files on the canvas), then move and resize them
- ✅ Dock icon and ⌘-Tab entry while an annotation or video editor window is open
- ⬜ Crop aspect-ratio presets, font picker, rotation, curved arrows
- ✅ Single-key tool shortcuts for every tool (V, C, R, F, O, L, A, T, X, B, S, N, P, H, E, plus I to add an image and G for Background), ignored while typing in text fields
- ⬜ Smart pixelate: detect text or faces and redact them
- ⬜ Pinch to zoom and pan with the trackpad
- ⬜ Save the editable project (the `AnnotationDocument` is already Codable)

## Recording

- ✅ Area / fullscreen → MP4 (H.264, HEVC for >4K)
- ✅ Recording area picker: click a window or drag an area, then move / resize with handles, arrow-key
  nudging, typed W × H, size and aspect-ratio presets, mic / system audio / cursor toggles, Record
  Video (↩) / Record GIF (⌥↩)
- ✅ System audio, microphone (macOS 15+), show/hide cursor, frame rate
- 🟡 GIF export (ImageIO, no palette optimisation; consider gifski for smaller files)
- ✅ Recording frame around the area and a controls HUD: timer/stop, pause/resume, restart, discard
- ✅ Show keystrokes: typing collects into one line, shortcuts show as ⇧⌘4 (with ×N repeats), optional
  shortcuts-only filter; keys typed into password fields (secure input) are never shown. Needs Input Monitoring
- ⬜ Highlight clicks
- ⬜ Webcam overlay (picture-in-picture bubble)
- ⬜ Mix mic and system audio into one track; pick the microphone device
- ✅ Video editor (Quick Access "Edit Video", "Open Video in Editor…", or automatically after recording):
  filmstrip with trim handles, Trim Only (no re-encode) or Trim & Convert with quality steps, dimensions,
  and audio (mono / mute / 0–200 % volume, mic and system audio mixed into one track)
- ⬜ Video editor: export to GIF, crop, speed, cut out a middle section
- ⬜ Do Not Disturb while recording

## App & platform

- ✅ Menu bar app, settings window, launch at login
- ✅ Customisable global shortcuts (KeyboardShortcuts)
- ⬜ Onboarding / permissions walkthrough window
- ⬜ App icon and menu bar template icon
- ✅ Release workflow: tag → test → universal build → DMG → GitHub Release
- 🟡 Developer ID signing + notarization (wired up; needs the secrets in docs/RELEASING.md)
- ⬜ Sparkle auto-updates (appcast + signed ZIP)
- ⬜ Custom DMG background / window layout
- ⬜ URL scheme / AppleScript / Shortcuts actions for automation
- ⬜ Swift 6 language mode with strict concurrency
- ⬜ UI tests for the capture → Quick Access flow
