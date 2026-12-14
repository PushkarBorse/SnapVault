# SnapVault (macOS)

Fast, lightweight, native macOS screenshot, annotation, scroll-capture, and screenshot-library app built with Swift, SwiftUI, AppKit, and `ScreenCaptureKit`.

## Features
- **Instant menu-bar app** — stays warm in RAM with zero cold-start lag.
- **Capture modes:**
  - **Region Capture** (`⌃⇧3`) — crosshair selector with live dimensions
  - **Scroll Capture** (`⌃⇧4`) — auto-scrolls and stitches frames vertically using overlap detection (stops automatically at bottom or on `Esc` / Stop)
  - **Full Screen Capture** (`⌃⇧2`) — captures active display at Retina resolution
- **Non-destructive annotations (auto-saved):**
  - Box / Rectangle, Arrow / Pointer, Highlighter, Text Callout, Pixelate/Blur Redaction, Crop
  - Undo (`⌘Z`) / Redo (`⌘⇧Z`), delete selected annotation
  - One-click **Copy PNG** (`⌘C`), **Save As** (`⌘S`), or **Reveal in Finder**
- **Unified Library Tray** (`⌃⇧L`) — Snagit-style bottom thumbnail strip of all captures sorted newest-first, searchable, stored cleanly in `~/Pictures/SnapVault/`.

## Build & Install on macOS (Apple Silicon / Intel, macOS 14+)

Requires Xcode Command Line Tools (`xcode-select --install`).

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh --install
open "/Applications/SnapVault.app"
```

## Permissions (First Run)
1. **Screen Recording** (*System Settings → Privacy & Security → Screen & System Audio Recording*): required for all captures.
2. **Accessibility** (*System Settings → Privacy & Security → Accessibility*): optional — enables auto-scrolling during Scroll Capture (without it, Scroll Capture still works as you scroll manually).

## Storage Layout
All captures live in `~/Pictures/SnapVault/`:
- `<uuid>.png` — untouched original Retina PNG
- `<uuid>.json` — non-destructive annotations & crop metadata
- `<uuid>_edited.png` — flattened PNG with annotations/crop applied (created automatically on edit)
