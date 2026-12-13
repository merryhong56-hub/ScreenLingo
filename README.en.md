# ScreenLingo

[中文](README.md) | [English](README.en.md)

ScreenLingo is a native macOS screen translator: real-time screen capture → Vision OCR → Apple Translation (or MyMemory) → transparent overlay that replaces the original English in place. The overlay never intercepts mouse or keyboard events, so you can keep working while it translates.

## Features

- **In-place, style-matched overlay** with background-color sampling and original font size/color.
- **Smooth tracking**: window moves/resizes animate position, size and font size; scene changes clean stale blocks quickly. Fade-out is time-based, not scan-count-based.
- **Script-aware filtering**: skips math formulas/symbols, emails, URLs, absolute paths and code identifiers (e.g. `/Users/...`, `SCContentFilter`, `VNRecognizeTextRequest`). Explicit Russian/Arabic/Thai sources and short auto-detected Cyrillic/Arabic/Thai lines no longer fail the Latin-ratio gate; English sources still reject OCR fragments from Chinese UI.
- **Per-app include/exclude lists** with independent selections and one-click invert. New installs exclude Xcode, Terminal, iTerm, Warp, VS Code, Sublime Text, Android Studio, JetBrains IDEs, Photoshop, 1Password, Bitwarden and Keychain Access by default; Finder/Desktop is listed separately.
- **Typing protection** through Accessibility: translations intersecting the focused text field/area (expanded by 8pt) are removed.
- **Long text boxes**: tall multi-line Vision observations use an estimated single-line height instead of the whole paragraph height. Paragraph frames and their nested single-line frames are excluded from each other's boundaries. Long translations shrink to 55% first, then truncate with an ellipsis using the space between neighbouring rows; without neighbours they are capped at 2.5× the estimated single-line height, never the whole screen.
- **Multi-display** transparent overlays with duplicate-displayID handling.
- **Local-first** Apple translation; optional MyMemory online engine with a negative cache and throttling.
- **Recoverable failures**: only failed lines/groups are hidden; Retry clears offline failure records, the 45 s online negative cache and both app/service translation caches. A successful language-pack preparation restarts scanning, so static pages recover. Partial online failures show “missing N/M translations” instead of a false green status.
- **Non-blocking**: `ignoresMouseEvents` overlay; the app's own windows are protected from OCR.
- **Performance/stability**: lazy RGBA buffers for unchanged screens, less window reordering, wake/lock/screen-change recovery, scanning pauses while the session is inactive, and secure-input pause.

## Privacy

Screenshots are processed in memory only and are never uploaded. The online MyMemory engine sends only OCR text (no screenshots, window titles or app metadata) and asks for consent first. Apple Translation runs on-device. There is no telemetry or account system; `ST_LOG=1` writes local logs. `ST_DUMP=1` writes full screenshots to `/tmp/st_capture_<displayID>.png`, which may contain private on-screen information. Both are disabled by default; `0` does not enable them. Delete diagnostic screenshots after debugging.

## Refresh interval

Choose a target interval from **0.1–3.0 s** in the control window or menu. 0.1 s is a target, not a guaranteed OCR+translation throughput; actual FPS depends on screen complexity, OCR cost, language pack and hardware.

## Requirements

macOS 26+, Apple Silicon (arm64), Xcode/Command Line Tools with macOS 26 SDK for source builds.

## Install

Download `ScreenLingo-1.3.3.zip` from Releases, unzip, drag `ScreenLingo.app` to `/Applications`, launch, click Start, and allow Screen Recording. Allow Accessibility for typing protection. The app is ad-hoc signed and not notarized.

### Permission troubleshooting

Quit the app, toggle `ScreenLingo` off/on in System Settings › Privacy & Security › Screen Recording, relaunch and Start. If needed:

```bash
tccutil reset ScreenCapture com.merryhong.screentranslator
tccutil reset Accessibility com.merryhong.screentranslator
```

## Usage

Control window: Start/Stop, source/target language, engine, refresh interval, background cover, language pack, per-app scope (include/exclude + invert), Screen Recording, Accessibility, Retry.

Default pair: English → Simplified Chinese. Other pairs need Apple language packs. The menu bar also has start/stop, engine, interval, retry and quit; if the icon is hidden by the notch, click the Dock icon.

## Known limitations

- Typing protection is best-effort and depends on the Accessibility focus element; some custom/web fields may not expose one.
- Apple packs must be installed; MyMemory has an anonymous quota.
- UI rows returned separately by Vision are still translated line by line, so a sentence can be split across rows. Long translations shrink first and truncate to the nearest source/translated row when one exists; with no neighbours they can grow to at most 2.5× the original row height.
- Ad-hoc signing may require re-authorization after rebuilds.

## Build

```bash
git clone https://github.com/merryhong56-hub/ScreenLingo.git
cd ScreenLingo
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

## License

MIT License. See [LICENSE](LICENSE).
