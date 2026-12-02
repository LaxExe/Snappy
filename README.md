<p align="center">
  <img src="docs/icon.png" width="120" height="120" alt="Snappy App Icon" />
</p>

<h1 align="center">Snappy</h1>

<p align="center">
  <strong>iPadOS-style magnetic cursor for macOS.</strong><br/>
  Move roughly toward a button, tab, or link — Snappy glides the pointer onto it and releases the instant you move away.
</p>

<p align="center">
  <a href="https://github.com/LaxExe/Snappy/releases/latest">Download Latest Release</a> ·
  <a href="https://laxexe.github.io/Snappy/">Project Page</a>
</p>

---

## What Snappy Does

- **Forward-only magnetic aim assist** — Gently pulls the pointer toward nearby clickable elements (buttons, tabs, links, toolbar icons) only when you are moving toward them at aiming speed. Fast sweeps across the screen pass right through without snagging.
- **Instant, zero-resistance release** — Once settled on a target, even a sub-pixel movement immediately lets you leave without fighting the cursor or getting re-trapped.
- **Native, Browser & Electron support** — Uses macOS Accessibility (`AXUIElement`) with viewport-pruned scanning and automatic `AXManualAccessibility` activation for Chromium browsers (Chrome, Arc, Brave, Edge) and Electron apps (VS Code, Slack, Discord).
- **Lightweight menu bar utility** — Runs quietly in the menu bar (`LSUIElement`), pauses background scanning completely when idle, and suspends automatically during dragging, scrolling, password input, or while holding `Option`.

## Install

1. Download `Snappy-v0.1.0-macOS-arm64.zip` from the [Latest Release](https://github.com/LaxExe/Snappy/releases/latest).
2. Unzip and move `Snappy.app` to `/Applications`.
3. Open `Snappy.app` and grant **Accessibility** permission when prompted (System Settings → Privacy & Security → Accessibility).

> **Note:** `Snappy.app` is currently ad-hoc signed. On first launch, right-click `Snappy.app` → **Open** (or allow it in **System Settings → Privacy & Security**) if macOS Gatekeeper prompts.

## Controls

| Action | Default |
| :--- | :--- |
| Global On / Off Toggle | `⌘⌥S` |
| Temporarily Bypass Snapping | Hold `Option (⌥)` |
| Presets & Sliders | Click the Snappy icon in the menu bar |
| Exclude Current App | One-click **Exclude** button in the popover |
| Debug Overlay HUD | Toggle **Show Debug Overlay HUD** in the popover |

## Build From Source

Requires macOS 13+ and Swift 6 (Xcode Command Line Tools or Xcode):

```bash
# Run unit tests (SnappyCore physics, coordinates, spatial index)
./scripts/test.sh

# Build release Snappy.app bundle
./scripts/build-app.sh release
open build/Snappy.app

# Optional: run the interactive hitbox test bench
swift run HitboxTestBench
```

## Project Structure

```text
Sources/
├── SnappyCore/          # Physics, spatial grid, Quartz<->Cocoa geometry, AXScanner, EventTapController
├── SnappyApp/           # Menu bar UI, onboarding, click-through highlight & Debug HUD, coordinator
└── HitboxTestBench/     # Standalone SwiftUI window for feel tuning
Tests/SnappyCoreTests/   # Swift Testing unit suite
Resources/               # Info.plist & AppIcon.icns
docs/                    # Minimal project page (GitHub Pages)
scripts/                 # build-app.sh & test.sh
```

## License

MIT
