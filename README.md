<p align="center"><img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" alt="ScrCtl macOS screenshot and screen recorder app icon"></p>
<h1 align="center">ScrCtl</h1>
<p align="center"><b>Free &amp; open-source native macOS screenshot, offline Live Text OCR, trackpad signature, annotation, scrolling capture, pin &amp; screen recorder.</b><br>Lightweight Swift / AppKit menu bar utility for Apple Silicon and Intel Macs (macOS 15+).</p>
<p align="center">
<img src="https://img.shields.io/badge/macOS-15%2B-111827?logo=apple&logoColor=white" alt="macOS 15+">
<img src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-06b6d4" alt="Universal binary">
<img src="https://img.shields.io/badge/Swift-6%20Native-f97316?logo=swift&logoColor=white" alt="Native Swift">
<a href="https://github.com/bloodkilory/ScrCtl/releases/latest"><img src="https://img.shields.io/badge/Release-v1.2.0-F59E0B" alt="Latest Release v1.2.0"></a>
<a href="https://github.com/jaywcjlove/awesome-mac#screenshot-tools"><img src="https://img.shields.io/badge/Awesome%20Mac-Featured-fc60a8?logo=awesomelists&logoColor=white" alt="Featured in Awesome Mac"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-8b5cf6" alt="MIT License"></a>
</p>
<p align="center"><a href="README.md">English</a> · <a href="README.zh.md">中文</a> · <a href="https://bloodkilory.github.io/ScrCtl/">Website</a> · <a href="#real-machine-screenshots">Screenshots</a> · <a href="#installation">Download</a> · <a href="#features">Features</a> · <a href="#faq">FAQ</a> · <a href="#support">Sponsor</a></p>
<p align="center">
<a href="https://bloodkilo.gumroad.com/l/scrctl-coffee"><img src="docs/assets/btn-coffee-en.png" height="54" alt="Buy Me a Coffee on Gumroad ($3+)"></a>
</p>

<p align="center">
<a href="docs/assets/screenshot-capture.png"><img src="docs/assets/screenshot-capture.png" width="840" alt="ScrCtl real-machine macOS screenshot — freeze capture, smooth freehand markup, outside floating toolbar, offline Live Text OCR and tooltips"></a>
<br><sub>Real macOS capture: instant multi-display freeze · gentle curve smoothing · outside floating toolbar · offline Live Text OCR &amp; compact tooltips</sub>
</p>

---

**ScrCtl** is a free, open-source (MIT) macOS menu bar utility built natively with Swift 6, AppKit, SwiftUI, Apple's `ScreenCaptureKit`, and offline `VisionKit` — no Electron, no subscriptions, and no analytics telemetry.

Designed as an all-in-one, lightweight open-source alternative to tools like **Shottr, CleanShot X, and Snipaste**, ScrCtl packs instant multi-display freeze screenshots, unobstructed window capture, **offline Live Text OCR directly on capture overlays, desktop pins, and the image editor**, **native trackpad handwriting signatures**, fast markup & pixelation, paginated scrolling long screenshots, freely draggable desktop pins, MP4 & GIF screen recording, and a local image editor into a ~3.0 MB Universal macOS app.

**v1.2.0 Release Highlights**: Signed with an **Apple Developer ID certificate and notarized by Apple**; Universal DMG for Apple Silicon (M1 / M2 / M3 / M4) and Intel Macs. Introduces **native macOS trackpad handwriting signatures** (1:1 physical trackpad mapping, multi-stroke lift-and-continue, optional `Shift` hover-aim precision, `Enter / Esc` keyboard-only save, multi-signature library, and lossless vector scaling) and an **overhauled scrolling screenshot stitching engine** for paginated documents (`.docx`, PDF, WPS, WeChat preview) with blank margins and dark sidebars — featured in [Awesome Mac](https://github.com/jaywcjlove/awesome-mac#screenshot-tools). [Download v1.2.0](https://github.com/bloodkilory/ScrCtl/releases/latest) · [Project Website](https://bloodkilory.github.io/ScrCtl/) · [中文文档](README.zh.md)

## Real-Machine Screenshots

All screenshots below are captured directly from ScrCtl's real macOS UI across 1:1 trackpad handwriting signatures, screenshot capture, MP4/GIF screen recording, desktop pin Live Text OCR, and local image editing:

<table>
  <tr>
    <td colspan="2" valign="top">
      <a href="docs/assets/screenshot-signature.png"><img src="docs/assets/screenshot-signature.png" alt="ScrCtl native 1:1 macOS trackpad handwriting signature pad, multi-signature library bar, and placed vector signature"></a>
      <br><b>Native 1:1 Trackpad Handwriting Signatures &amp; Multi-Signature Library (New in v1.2.0)</b><br>
      <sub>Sign directly on your Mac trackpad with 1:1 coordinate mapping, multi-stroke lift-and-continue, optional <code>Shift</code> hover-aim precision, and <code>Enter / Esc</code> keyboard save; reuse saved signatures from the toolbar and scale losslessly on any screenshot or document.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-recording.png"><img src="docs/assets/screenshot-recording.png" alt="ScrCtl live region screen recording selection and MP4/GIF pre-record bar"></a>
      <br><b>Live Region &amp; Window Recording (MP4 &amp; GIF)</b><br>
      <sub>Select regions on a live desktop without freezing; switch MP4 / GIF, 1080p social / 1440p HD quality, and system audio in one compact pre-record bar.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-recording-active.png"><img src="docs/assets/screenshot-recording-active.png" alt="ScrCtl active screen recording perimeter frame and live HUD stop bar"></a>
      <br><b>Active Recording Border &amp; Live HUD</b><br>
      <sub>Crisp red recording frame with a compact live timer HUD; press <code>Enter</code> to stop, save, and copy the output file straight to your clipboard.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-pin-ocr.png"><img src="docs/assets/screenshot-pin-ocr.png" alt="ScrCtl freely draggable desktop pin with Apple VisionKit Live Text selection"></a>
      <br><b>Freely Draggable Desktop Pin + Live Text OCR</b><br>
      <sub>Drag pinned cards anywhere across displays; drag directly over text to select and copy with <code>⌘C</code>, or extract all text with <code>⇧⌘C</code>.</sub>
    </td>
    <td width="50%" valign="top">
      <a href="docs/assets/screenshot-editor.png"><img src="docs/assets/screenshot-editor.png" alt="ScrCtl multi-window local image and long screenshot editor"></a>
      <br><b>Multi-Window Local Image &amp; Long Screenshot Editor</b><br>
      <sub>Native darkroom window with crop, 90° rotate, vector markup, mosaic, and automatic Live Text OCR; <code>⌘S</code> saves in place, <code>⇧⌘S</code> saves a copy.</sub>
    </td>
  </tr>
</table>

## Features

- **Instant Freeze Screenshot & Unobstructed Window Capture**: Freeze all displays immediately to capture hover menus and transient UI; Window mode highlights hovered windows and captures a clean unobstructed window image in the background.
- **Offline Live Text OCR (Capture Overlay, Pins & Editor)**: Powered by native Apple `VisionKit` (with `Vision` fallback), running 100% locally offline with bilingual Chinese/English support:
  - **Direct Mouse Text Selection Everywhere**: Drag right across text on the **post-capture freeze overlay**, **floating desktop pins**, or **local image editor** and press `⌘C` to copy selected text (falls back to copying the image when no text is selected). Press `⇧⌘C` to copy all recognized text or `⌘A` to select all text.
  - **Seamless Markup Handoff**: Select text freely when no drawing tool is active; pick any annotation tool to draw immediately without input conflicts.
- **Unobtrusive Smart Floating Toolbar & Compact Tooltips**:
  - Automatically docks outside your selection (**below → above → right → left → compact outside**) so action buttons stay clear of your content.
  - When a full-screen or maximized selection requires docking inside, the toolbar **automatically fades out while you draw lines or boxes and reappears on release**. Drag the leading grip handle to move it anywhere, or double-click the handle to reset.
  - Every toolbar button features a restrained Darkroom hover tooltip with shortcut keycaps that automatically avoids screen edges and secondary style bars.
- **Fast Annotation, Redaction & Gentle Curve Smoothing**:
  - Vector rectangles, ellipses, lines, arrows, freehand ink, real-time pixel mosaic blur, and frameless transparent inline text (full IME support).
  - **Gentle Freehand Smoothing**: Removes mouse/trackpad tremor while keeping your hand-drawn contours, endpoints, and corners natural — never forcefully replacing sketches with rigid geometric shapes.
  - **Continuous Precision Sliders & Smart Sizing**: Automatically scales default stroke width and font size to match your canvas, with smooth slider drag, scroll-wheel fine-tuning, and one-click auto reset.
- **Native Trackpad Handwriting Signatures & Multi-Signature Library (New in v1.2.0)**:
  - **1:1 Physical Trackpad Surface Mapping**: Slide a single finger on your Mac trackpad to sign with natural velocity-weighted vector strokes. The dashed signing frame maps 1:1 to your physical trackpad with subtle alignment hairlines, lift-point anchors, Tap-to-Click immunity, and optional **`Shift` hover-aim** for pixel-exact multi-stroke continuation. Press `Enter` or `Esc` to save cleanly without moving the cursor, with mouse-drag mode built in as a fallback.
  - **Multi-Signature Reuse & Lossless Scaling**: Save multiple signatures locally, insert directly into the visible viewport (ideal for page 2+ of long scrolling screenshots), move, proportionally scale via corner handles at crisp vector resolution, customize ink color/thickness independently of other annotation tools, and undo/redo seamlessly.
- **Paginated Scrolling Screenshot Stitching & Freely Draggable Desktop Pins**: Select any scrollable region to stitch tall pages live — now powered by vertical gradient texture scoring, blank-margin-aware sticky bar detection, multi-anchor global matching, and 1px Retina refinement for paginated documents (`.docx`, PDF, WPS, WeChat preview). Pin any screenshot on top of your desktop, **drag it freely anywhere across multiple displays**, scroll-zoom 25%–300%, double-click to copy the image, or drag over text to copy straight from the pin.
- **Live Region & Window Screen Recording (MP4 & GIF)**: Select your recording area without freezing the live desktop. Supports H.264 presets (`1080p` social-friendly and `1440p` HD), system audio capture, and compact GIF export with static-frame merging (automatically falls back to MP4 if duration exceeds limit). Copies the finished file straight to your clipboard for instant paste.
- **Local Image Quick Editor**: Registers in Finder's "Open With" menu without hijacking Preview as default. Open multiple PNG, JPEG, WebP, HEIC, TIFF, BMP, GIF (first frame), ICO, or AVIF files via menu, drag-and-drop, or Finder for interactive cropping, 90° rotation, annotation, Live Text OCR, and unified undo/redo.

## How ScrCtl Compares

| Capability | ScrCtl | Built-in macOS Screenshot | Commercial / Closed-Source Tools (CleanShot X / Shottr / Snipaste) |
| --- | --- | --- | --- |
| License & Cost | **Free & Open-Source (MIT)** | Built-in, closed-source | Closed-source; paid or subscription for full features |
| Architecture & Size | Native Swift 6 + AppKit / ScreenCaptureKit / VisionKit (~3.0 MB DMG) | System built-in | Varies by vendor |
| Freeze Capture + Markup + Mosaic | **Yes (outside-first toolbar + auto-hide + gentle curve smoothing)** | Basic markup only | Basic markup supported by most |
| Native Trackpad Handwriting Signatures | **Yes (1:1 trackpad mapping + `Shift` hover-aim + multi-signature vector library)** | Preview app only | Rarely built in |
| Offline Live Text OCR Selection | **Yes (Capture overlay, desktop pins & image editor)** | Preview app only | Paid tier or separate tool |
| Scrolling Screenshot Stitching | Yes | No | Available in select paid tools |
| Always-on-Top Freely Draggable Pin | **Yes (multi-display drag + zoom + text selection)** | No | Separate tool or paid suite |
| Region / Window Recorder (MP4 + GIF) | Yes (compressed & auto-copied) | MOV only, no GIF | Only in selected paid suites |
| Local Image Crop / Rotate / Annotate | Yes (Finder "Open With", multi-window) | Requires Preview | Mostly screenshot-focused |

## Installation

**Requires macOS 15.0 or later.** The DMG ships a Universal binary for both Apple Silicon and Intel Macs.

1. Download `ScrCtl-1.2.0-macOS-universal.dmg` (Developer ID signed & Apple notarized) from **[GitHub Releases](https://github.com/bloodkilory/ScrCtl/releases/latest)**.
2. Open the DMG and drag **ScrCtl.app** into **Applications**.
3. Launch ScrCtl from Applications; it runs quietly in your menu bar.

Verify the download against `SHA256SUMS.txt`:

```sh
shasum -a 256 ~/Downloads/ScrCtl-1.2.0-macOS-universal.dmg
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

### Capture Overlay, Desktop Pin & Image Editor Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘C` | Smart copy: copies selected Live Text when highlighted, otherwise copies the image |
| `⇧⌘C` | Copy all recognized text from the image (offline OCR) |
| `⌘A` | Select all recognized text |
| `Enter` | Finish and copy image to clipboard (or stop & save recording) |
| `⌘S` | Save image (safely overwrites local file or opens Save As for captures) |
| `⇧⌘S` | Save a copy (Image Editor) |
| `⌘Z` / `⇧⌘Z` | Undo / Redo |
| `⌘L` / `⌘R` | Rotate 90° left / right (Image Editor) |
| `[` / `]` | Decrease / increase active stroke width or font size (Image Editor) |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / out / reset zoom (Desktop Pin & Image Editor) |
| `Shift` (Trackpad Sign) | Hover-aim crosshair without inking to align multi-stroke signatures |
| `Esc` | Clear text selection, exit overlay, or cancel recording |

## macOS Permissions

ScrCtl includes a built-in permission check & guided setup:

- **Screen Recording (Required)**: Needed for multi-display freeze capture, window picking, scrolling capture, and screen recording.
- **Accessibility (Recommended)**: Enhances cross-app window detection and shortcut responsiveness.
- **Input Monitoring / Microphone (Optional)**: Used for scroll tracking assistance and optional microphone voiceover during recording.

Opening and editing local image files works without Screen Recording permission.

## FAQ

### Is ScrCtl signed and notarized for macOS Gatekeeper?

Yes. Starting with `v1.1.0`, official GitHub Releases are signed with an **Apple Developer ID certificate and notarized by Apple**, so ScrCtl opens directly after dragging into Applications. If you build locally from source without a signing certificate, you can allow it once via **System Settings → Privacy & Security → Open Anyway**.

### How do I sign a document or screenshot with my Mac trackpad?

Click the **Signature** icon in the screenshot toolbar or image editor and click **+ New**. The dashed pad maps 1:1 to your physical Mac trackpad — lift your finger anytime to continue multi-stroke signatures, hold `Shift` to hover-aim before inking, and press `Enter` or `Esc` to save into your reusable signature library. Once placed, drag to position and use corner handles for lossless vector scaling.

### How do I take a scrolling screenshot on macOS with ScrCtl?

Press `⇧⌘A` (region) or `⇧⌘W` (window) to select the scrollable area, click the **Scrolling Capture** icon in the floating toolbar, and scroll down smoothly. Press `Esc` when finished to open the stitched long image in the editor.

### What if the toolbar covers what I want to annotate on a full-screen capture?

ScrCtl docks the toolbar outside the selection whenever space permits. On full-screen captures where it must dock inside, drag the grip handle on the left edge to move it anywhere (double-click to reset). While you actively draw a line, box, or brush stroke, an overlapping toolbar automatically fades out so you always have an unobstructed view.

### How do I record a GIF on macOS and paste it directly into chat apps?

Press `⇧⌘D` or `⇧⌘Z`, select the target region or window, switch the format pill to **GIF**, and start recording. Press `Enter` to finish — ScrCtl merges static frames for a small file size and copies the file straight to your clipboard so `⌘V` pastes it directly.

### Does ScrCtl support Apple Silicon (M1–M4) and Intel Macs?

Yes. `ScrCtl-1.2.0-macOS-universal.dmg` is a native Universal (`arm64` + `x86_64`) binary for macOS 15.0+.

## Building from Source

Requires macOS 15+ and Xcode 16+ (use [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you modify `project.yml`).

```sh
# Run the full test suite
xcodebuild test -project ScrCtl.xcodeproj -scheme ScrCtl -derivedDataPath build.noindex -destination 'platform=macOS,arch=arm64'

# Build Release and install to /Applications/ScrCtl.app
./Scripts/deploy_to_applications.sh

# Package Universal DMG + SHA256SUMS.txt into dist/
./Scripts/package_release_dmg.sh 1.2.0
```

## Follow Updates

Release notes, short demos, and new tools: [Bluesky](https://bsky.app/profile/miravalebuilds.bsky.social) · [YouTube](https://www.youtube.com/@miravalebuilds)

## Support

ScrCtl is **free and open-source (MIT)** with no subscriptions and no telemetry, and every official release is signed with an **Apple Developer ID certificate and notarized by Apple** so it opens smoothly out of the box.

If ScrCtl saves you time every day, you can optionally [Buy Me a Coffee on Gumroad](https://bloodkilo.gumroad.com/l/scrctl-coffee) (\$3 / \$5 / \$10 or any custom amount via card or Apple Pay). Every cup helps cover the \$99/year Apple Developer Program membership and fuels ongoing macOS updates — starring the repo or sharing ScrCtl with a friend also helps a lot!

<p>
<a href="https://bloodkilo.gumroad.com/l/scrctl-coffee"><img src="docs/assets/btn-coffee-en.png" height="54" alt="Buy Me a Coffee on Gumroad ($3+)"></a>
</p>

## License

Released under the [MIT License](LICENSE).
