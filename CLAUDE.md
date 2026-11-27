# OpenSnap: notes for contributors and coding agents

Native macOS screenshot, annotation and screen-recording app.
Start with `README.md`, `docs/ARCHITECTURE.md` and `docs/ROADMAP.md`.

## Ground rules

- The Xcode project is **generated**. Edit `project.yml`, then run `make generate`. Never commit
  `OpenSnap.xcodeproj`.
- Put logic in `Packages/OpenSnapKit`, not in `App/`. The app target should stay a thin layer of
  wiring and UI.
- `OpenSnapCore` must import only Foundation, so it keeps building on Linux. Gate any
  macOS-only targets in `Package.swift` inside the `#if os(macOS)` block.
- Coordinate conversions go in `ScreenGeometry`, with tests. Annotation geometry is in image
  pixels with a top-left origin.
- Every new `Preferences` property needs a default value.
- Minimum deployment target is macOS 14. Guard newer APIs with `if #available(macOS 15.0, *)`.
- When a roadmap item lands, update `docs/ROADMAP.md`.

## Commands

```bash
make test-core   # OpenSnapCore tests — works on Linux with a Swift toolchain
make test        # all package tests (macOS only)
make build       # generate project + xcodebuild (macOS only)
make release     # Release DMG via scripts/release/package.sh (macOS only)
```

Releases are tag-driven (`v1.2.3`, `v1.2.3-beta.1`). See `docs/RELEASING.md`. Never commit signing
material. Certificates and notarization keys live only in GitHub Actions secrets.

On Linux (e.g. cloud agents) only `OpenSnapCore` can be compiled. GitHub Actions
(`.github/workflows/ci.yml`) builds the full app on macOS, so check its result after pushing.
