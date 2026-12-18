<p align="center"><img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="ScrCtl macOS screenshot and screen recorder app icon"></p>
<h1 align="center">ScrCtl</h1>
<p align="center"><b>Free &amp; open-source native macOS screenshot, annotation, scrolling capture, pin &amp; screen recorder.</b><br>Lightweight Swift / AppKit menu bar utility for Apple Silicon and Intel Macs (macOS 15+).</p>
<p align="center">
<img src="https://img.shields.io/badge/macOS-15%2B-111827?logo=apple&logoColor=white" alt="macOS 15+">
<img src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-06b6d4" alt="Universal binary">
<img src="https://img.shields.io/badge/Swift-6%20Native-f97316?logo=swift&logoColor=white" alt="Native Swift">
<a href="https://github.com/bloodkilory/ScrCtl/releases/latest"><img src="https://img.shields.io/badge/Release-v1.0.0-F59E0B" alt="Latest Release v1.0.0"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-8b5cf6" alt="MIT License"></a>
</p>
<p align="center"><a href="README.md">中文</a> · <a href="README.en.md">English</a> · <a href="https://bloodkilory.github.io/ScrCtl/en/">Website</a> · <a href="#installation">Download</a> · <a href="#features">Features</a> · <a href="#faq">FAQ</a></p>

<p align="center">
<a href="https://bloodkilory.github.io/ScrCtl/en/"><img src="docs/assets/og-preview.png" width="760" alt="ScrCtl — Open-source macOS screenshot, annotation, scrolling capture, pin to desktop, and MP4/GIF screen recorder"></a>
</p>

---

**ScrCtl** is a free, open-source (MIT) macOS menu bar utility built natively with Swift 6, AppKit, SwiftUI, and Apple's `ScreenCaptureKit` — no Electron, no subscriptions, and no analytics telemetry.

Designed as an all-in-one, lightweight open-source alternative to tools like **Shottr, CleanShot X, and Snipaste**, ScrCtl packs instant multi-display freeze screenshots, unobstructed window capture, fast markup & pixelation, scrolling long screenshots, floating desktop pins, MP4 & GIF screen recording, and a local image editor into a ~2.3 MB Universal macOS app.

**v1.0.0 Release**: Universal DMG for Apple Silicon (M1 / M2 / M3 / M4) and Intel Macs; outside-first smart toolbar placement with drag-to-reposition and auto-hide while drawing; Shottr-style gentle freehand curve smoothing. [Download v1.0.0](https://github.com/bloodkilory/ScrCtl/releases/tag/v1.0.0) · [中文文档](README.md)

## Features

- **Instant Freeze Screenshot & Unobstructed Window Capture**: Freeze all displays immediately to capture hover menus and transient UI; Window mode highlights hovered windows and captures a clean unobstructed window image in the background.
- **Unobtrusive Smart Floating Toolbar**:
  - Automatically docks outside your selection (**below → above → right → left → compact outside**) so action buttons stay clear of your content.
  - When a full-screen or maximized selection requires docking inside, the toolbar **automatically fades out while you draw lines or boxes and reappears on release**. Drag the leading grip handle to move it anywhere, or double-click the handle to reset.
- **Fast Annotation, Redaction & Gentle Curve Smoothing**:
  - Vector rectangles, ellipses, lines, arrows, freehand ink, real-time pixel mosaic blur, and frameless transparent inline text (full IME support).
  - **Gentle Freehand Smoothing**: Removes mouse/trackpad tremor while keeping your hand-drawn contours, endpoints, and corners natural — never forcefully replacing sketches with rigid geometric shapes.
  - **Continuous Precision Sliders & Smart Sizing**: Automatically scales default stroke width and font size to match your canvas, with smooth slider drag, scroll-wheel fine-tuning, and one-click auto reset.
- **Scrolling Screenshot Stitching & Desktop Pins**: Select any scrollable region, scroll through the page to stitch a tall screenshot live, or pin any screenshot on top of your desktop as a floating reference window.
- **Live Region & Window Screen Recording (MP4 & GIF)**: Select your recording area without freezing the live desktop. Supports H.264 presets (`1080p` social-friendly and `1440p` HD), system audio capture, and compact GIF export with static-frame merging (automatically falls back to MP4 if duration exceeds limit). Copies the finished file straight to your clipboard for instant paste.
- **Local Image Quick Editor**: Registers in Finder's "Open With" menu without hijacking Preview as default. Open multiple PNG, JPEG, WebP, HEIC, TIFF, BMP, GIF (first frame), ICO, or AVIF files via menu, drag-and-drop, or Finder for interactive cropping, 90° rotation, annotation, and unified undo/redo.

## How ScrCtl Compares

| Capability | ScrCtl | Built-in macOS Screenshot | Commercial / Closed-Source Tools (CleanShot X / Shottr / Snipaste) |
| --- | --- | --- | --- |
| License & Cost | **Free & Open-Source (MIT)** | Built-in, closed-source | Closed-source; paid or subscription for full features |
| Architecture & Size | Native Swift 6 + AppKit / ScreenCaptureKit (~2.3 MB DMG) | System built-in | Varies by vendor |
| Freeze Screenshot + Markup + Mosaic | Yes (outside-first toolbar + auto-hide while drawing) | Basic markup, no freeze flow | Supported by most |
| Scrolling Screenshot Stitching | Yes | No | Available in select paid tools |
| Pin Screenshot to Desktop | Yes | No | Separate tool or paid suite |
| Region / Window Recorder (MP4 + GIF) | Yes (compressed & auto-copied) | MOV only, no GIF | Only in selected paid suites |
| Local Image Crop / Rotate / Annotate | Yes (Finder "Open With", multi-window) | Requires Preview | Mostly screenshot-focused |

## Installation

**Requires macOS 15.0 or later.** The DMG ships a Universal binary for both Apple Silicon and Intel Macs.

1. Download `ScrCtl-1.0.0-macOS-universal.dmg` from **[GitHub Releases](https://github.com/bloodkilory/ScrCtl/releases/latest)**.
2. Open the DMG and drag **ScrCtl.app** into **Applications**.
3. Launch ScrCtl from Applications; it runs quietly in your menu bar.

Verify the download against `SHA256SUMS.txt`:

```sh
shasum -a 256 ~/Downloads/ScrCtl-1.0.0-macOS-universal.dmg
```

## Keyboard Shortcuts

All global hotkeys can be customized in **Preferences & Shortcuts…** from the menu bar.

### Global Hotkeys

| Default Shortcut | Action | Description |
| --- | --- | --- |
| `⇧⌘A` | Region Screenshot | Freeze displays, drag to capture, annotate, pin, or scroll-stitch |
| `⇧⌘W` | Window Screenshot | Hover to pick any window and capture an unobstructed frame |
| `⇧⌘D` | Region Recording | Live selection without freezing; record compressed MP4 or GIF |
| `⇧⌘Z` | Window Recording | Pick a live window to record and auto-copy the output file |

### Capture Overlay & Image Editor Shortcuts

| Shortcut | Action |
| --- | --- |
| `Enter` / `⌘C` | Finish and copy image to clipboard (or stop & save recording) |
| `⌘S` | Save image (safely overwrites local file or opens Save As for captures) |
| `⇧⌘S` | Save a copy (Image Editor) |
| `⌘Z` / `⇧⌘Z` | Undo / Redo |
| `⌘L` / `⌘R` | Rotate 90° left / right (Image Editor) |
| `[` / `]` | Decrease / increase active stroke width or font size (Image Editor) |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / out / fit to window (Image Editor) |
| `Esc` | Cancel current action, exit overlay, or discard recording |

## macOS Permissions

ScrCtl includes a built-in permission check & guided setup:

- **Screen Recording (Required)**: Needed for multi-display freeze capture, window picking, scrolling capture, and screen recording.
- **Accessibility (Recommended)**: Enhances cross-app window detection and shortcut responsiveness.
- **Input Monitoring / Microphone (Optional)**: Used for scroll tracking assistance and optional microphone voiceover during recording.

Opening and editing local image files works without Screen Recording permission.

## FAQ

### macOS says the developer cannot be verified on first launch?

Community releases are ad-hoc signed rather than notarized with an Apple Developer ID. After attempting to open ScrCtl once, go to **System Settings → Privacy & Security → Open Anyway** to allow it without disabling Gatekeeper.

### How do I take a scrolling screenshot on macOS with ScrCtl?

Press `⇧⌘A` (region) or `⇧⌘W` (window) to select the scrollable area, click the **Scrolling Capture** icon in the floating toolbar, and scroll down smoothly. Press `Esc` when finished to open the stitched long image in the editor.

### What if the toolbar covers what I want to annotate on a full-screen capture?

ScrCtl docks the toolbar outside the selection whenever space permits. On full-screen captures where it must dock inside, drag the grip handle on the left edge to move it anywhere (double-click to reset). While you actively draw a line, box, or brush stroke, an overlapping toolbar automatically fades out so you always have an unobstructed view.

### How do I record a GIF on macOS and paste it directly into chat apps?

Press `⇧⌘D` or `⇧⌘Z`, select the target region or window, switch the format pill to **GIF**, and start recording. Press `Enter` to finish — ScrCtl merges static frames for a small file size and copies the file straight to your clipboard so `⌘V` pastes it directly.

### Does ScrCtl support Apple Silicon (M1–M4) and Intel Macs?

Yes. `ScrCtl-1.0.0-macOS-universal.dmg` is a native Universal (`arm64` + `x86_64`) binary for macOS 15.0+.

## Building from Source

Requires macOS 15+ and Xcode 16+ (use [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you modify `project.yml`).

```sh
# Run the full test suite
xcodebuild test -project ScrCtl.xcodeproj -scheme ScrCtl -derivedDataPath build.noindex -destination 'platform=macOS,arch=arm64'

# Build Release and install to /Applications/ScrCtl.app
./Scripts/deploy_to_applications.sh

# Package Universal DMG + SHA256SUMS.txt into dist/
./Scripts/package_release_dmg.sh 1.0.0
```

## License

Released under the [MIT License](LICENSE).
