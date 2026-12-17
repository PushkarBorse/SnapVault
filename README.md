# SnapperVault (macOS)

Fast, lightweight, native macOS screenshot, annotation, scroll-capture, and screenshot-library app built with Swift, SwiftUI, AppKit, and `ScreenCaptureKit`.

## Features
- **Dock & menu-bar app** — stays warm in RAM with zero cold-start lag, pinnable in the Dock with quick-capture menus.
- **Capture modes:**
  - **Region Capture** (`⌃⇧S`) — crosshair selector with live dimensions
  - **Scroll Capture** (`⌃⇧4`) — auto-scrolls and stitches frames vertically using overlap detection (stops automatically at bottom or on `Esc` / Stop)
  - **Full Screen Capture** (`⌃⇧2`) — captures active display at Retina resolution
- **Non-destructive annotations (auto-saved):**
  - Select (`V`), Box (`R`), Arrow (`A`), Highlighter (`H`), Text Callout (`T`), Gaussian Blur & Pixelate Redaction (`B`), Crop (`C`)
  - Drag to move, corner/endpoint handles to resize, double-click text to edit, live Color/Stroke/Blur editing
  - Undo (`⌘Z` / `⌃Z`) & Redo (`⌘⇧Z` / `⌃⇧Z`), Delete (`⌫`) selected annotation
  - One-click **Copy** (`⌘C`), right-click **Copy Image**, **Drag-and-Drop Out**, **Save As** (`⌘S` — PNG, JPEG, WebP, PDF), or **Reveal in Finder**
- **Settings (`⌘,`):**
  - Customizable global hotkeys with live shortcut recorder
  - Launch at Login (`SMAppService`)
  - Auto-copy screenshot to clipboard on capture
  - Configurable default export format and JPEG/WebP quality
- **Unified Library Tray** (`⌃⇧L`) — Snagit-style bottom thumbnail strip of all captures sorted newest-first, searchable, stored cleanly in `~/Pictures/SnapperVault/`.

## Build & Install on macOS (Apple Silicon / Intel, macOS 14+)

Requires Xcode Command Line Tools (`xcode-select --install`).

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh --install          # Build & install to /Applications/SnapperVault.app
./scripts/build_app.sh --install --dmg    # Also package dist/SnapperVault-<version>-macOS.dmg
open "/Applications/SnapperVault.app"
```

## Permissions (First Run)
1. **Screen Recording** (*System Settings → Privacy & Security → Screen & System Audio Recording*): required for all captures.
2. **Accessibility** (*System Settings → Privacy & Security → Accessibility*): optional — enables auto-scrolling during Scroll Capture (without it, Scroll Capture still works as you scroll manually).

## Storage Layout
All captures live in `~/Pictures/SnapperVault/`:
- `<Title>.png` — clean, human-readable PNG reflecting your latest annotations, blurs, and crops
- `.meta/<uuid>.json` — hidden non-destructive annotation & crop metadata
- `.meta/<uuid>_original.png` — untouched original Retina PNG (stored only for edited captures)
