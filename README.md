# OpenSnap

[![CI](https://github.com/danyo1399/open-snap/actions/workflows/ci.yml/badge.svg)](https://github.com/danyo1399/open-snap/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/danyo1399/open-snap?include_prereleases)](https://github.com/danyo1399/open-snap/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A native macOS menu bar app for screenshots, annotation and screen recordings.

> **Status:** early scaffold. Area, window and fullscreen capture, OCR, a basic annotation editor,
> MP4/GIF recording and the Quick Access overlay are wired up end to end. Most of the polish is
> still to come. See [docs/ROADMAP.md](docs/ROADMAP.md).

## Features (current)

| | |
|---|---|
| **Capture** | Area (drag), previous area, window (hover + click), fullscreen, scrolling capture (manual or auto-scroll), self-timer, text/OCR → clipboard |
| **After capture** | Save to disk, copy to clipboard, floating Quick Access thumbnail (drag out, copy, annotate, reveal, pin), pin to the screen as an always-on-top window |
| **Annotate** | Arrow, line, rectangle, ellipse, text, numbered counters, highlighter, pixelate, blur, pen; select/move/delete; undo/redo |
| **Record** | Area or fullscreen → MP4 (H.264/HEVC) or GIF, optional cursor, system audio, microphone (macOS 15+) |
| **System** | Menu bar app, customisable global shortcuts, launch at login, capture history |

## Install

Download the latest `OpenSnap-x.y.z.dmg` from [Releases](https://github.com/danyo1399/open-snap/releases)
and drag OpenSnap to Applications. If a release isn't notarized yet (its notes will say so), macOS
blocks the first launch. Click **Open Anyway** in System Settings › Privacy & Security, or run:

```bash
xattr -dr com.apple.quarantine /Applications/OpenSnap.app
```

## Building from source

### Requirements

- macOS 14 Sonoma or later (ScreenCaptureKit screenshot API)
- Xcode 16 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Getting started

```bash
make bootstrap   # installs XcodeGen, creates Config/Local.xcconfig
```

Optionally, uncomment `OPENSNAP_DEVELOPMENT_TEAM` in `Config/Local.xcconfig` and set it to your Apple
team ID (Xcode › Settings › Accounts). A free personal team works. Without it the app is ad-hoc signed, and macOS will ask for Screen Recording permission again
after every rebuild.

```bash
make open        # generate OpenSnap.xcodeproj and open it in Xcode, then ⌘R
# or
make run         # build from the command line and launch
```

Run `make help` to see every target. `OpenSnap.xcodeproj` is generated from `project.yml` and
git-ignored. Change targets, settings and dependencies in `project.yml`, not in Xcode.

#### Permissions

On first launch macOS asks for **Screen & System Audio Recording** permission. Grant it in System
Settings › Privacy & Security, then relaunch OpenSnap. The microphone permission is only requested
when microphone recording is turned on. **Input Monitoring** is only requested when "Show keystrokes"
is turned on for a recording. **Accessibility** permission is only requested when you use
auto-scroll in a scrolling capture, which posts scroll events into the captured area. It also lets
Esc and ↩ cancel or finish a scrolling capture while another app is active.

#### Replacing the system screenshot shortcuts

The defaults use ⌥⇧⌘ + number so they don't clash with macOS:

| Action | Default |
|---|---|
| Capture text (OCR) | ⌥⇧⌘2 |
| Capture fullscreen | ⌥⇧⌘3 |
| Capture area | ⌥⇧⌘4 |
| Capture window | ⌥⇧⌘5 |
| Start / stop recording | ⌥⇧⌘6 |

Capture previous area, Scrolling capture, Self-timer and the one-step shortcuts (Capture area & copy to clipboard /
save / annotate / pin to the screen) have no default. Record your own in Settings › Shortcuts.

To use ⇧⌘3 / ⇧⌘4 / ⇧⌘5 instead, first turn off the built-in ones in System Settings › Keyboard ›
Keyboard Shortcuts › Screenshots. Then rebind them in OpenSnap › Settings › Shortcuts.

## Project layout

```
open-snap/
├── project.yml                 XcodeGen spec (app target, signing, dependencies)
├── Makefile                    bootstrap / generate / build / run / test
├── Config/                     xcconfig files; Local.xcconfig holds your team ID (git-ignored)
├── scripts/                    release packaging (sign, DMG, notarize) and coverage report
├── .github/workflows/          CI (tests, build, unsigned DMG) and Release (tag → GitHub Release)
├── App/                        The app target: thin UI layer + orchestration
│   ├── Sources/
│   │   ├── OpenSnapApp.swift       @main, MenuBarExtra + Settings scenes
│   │   ├── AppCoordinator.swift    Runs every flow: capture → save/copy → Quick Access/editor
│   │   ├── Menu/                   Menu bar dropdown
│   │   ├── QuickAccess/            Floating post-capture thumbnail panel
│   │   ├── Pin/                    Screenshots pinned as always-on-top windows
│   │   ├── SelfTimer/              Self-timer countdown overlay
│   │   ├── Settings/               Settings window (General, Shortcuts, Recording)
│   │   └── Support/                Preferences model, global shortcut definitions
│   └── Resources/              Info.plist, entitlements, asset catalog
├── Packages/OpenSnapKit/       Local Swift package with all the real logic
│   ├── Sources/
│   │   ├── OpenSnapCore/           Pure Swift: models, preferences, naming, history, geometry,
│   │   │                           annotation document + undo (builds on Linux too)
│   │   ├── OpenSnapPlatform/       macOS glue: permissions, pasteboard, image writing, login item
│   │   ├── OpenSnapCapture/        ScreenCaptureKit screenshots, selection overlay, window list, OCR
│   │   ├── OpenSnapRecording/      SCStream → AVAssetWriter recorder, GIF export
│   │   └── OpenSnapAnnotation/     Renderer + SwiftUI annotation editor
│   └── Tests/
└── docs/                       Architecture, roadmap, release process
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the pieces fit together.

## Testing

```bash
make test        # all package tests (macOS)
make test-core   # just OpenSnapCore; also runs on Linux
make coverage    # tests + line-coverage report
```

On every push and pull request, CI (`.github/workflows/ci.yml`):

- runs the package tests on macOS, uploading JUnit results and a coverage summary,
- runs the core tests on Linux,
- builds the app,
- packages an unsigned DMG you can download from the run.

## Releasing

Push a version tag (`git tag v0.2.0 && git push origin v0.2.0`). The Release workflow tests,
builds, signs, notarizes (once secrets are configured) and publishes a GitHub Release with the DMG.
See [docs/RELEASING.md](docs/RELEASING.md) for setting up signing and for local release builds.

## License

MIT. See [LICENSE](LICENSE).
