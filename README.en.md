# ScreenLingo

[中文](README.md) | [English](README.en.md)

ScreenLingo is a native macOS screen translator: real-time screen capture → Vision OCR → Apple Translation (or MyMemory) → transparent overlay that replaces the original English in place. The overlay never intercepts mouse or keyboard events, so you can keep working while it translates.

## Features

- **In-place, style-matched overlay** with background-color sampling and original font size/color.
- **Smooth tracking**: window moves/resizes animate position, size and font size; scene changes clean stale blocks quickly. Fade-out is time-based, not scan-count-based.
- **Clear-English filtering**: skips CJK, math formulas/symbols, emails, URLs, paths and technical tokens; rejects OCR fragments from Chinese UI.
- **Per-app include/exclude lists** with independent selections and one-click invert; Finder/Desktop is listed separately.
- **Typing protection** through Accessibility: translations intersecting the focused text field/area (expanded by 8pt) are removed.
- **Long paragraphs**: tall multi-line Vision observations are laid out by visible line height instead of being dropped or clipped to one line.
- **Multi-display** transparent overlays with duplicate-displayID handling.
- **Local-first** Apple translation; optional MyMemory online engine with a negative cache and throttling.
- **Recoverable failures**: only failed lines/groups are hidden; Retry is available in both the control window and menu.
- **Non-blocking**: `ignoresMouseEvents` overlay; the app's own windows are protected from OCR.
- **Performance/stability**: lazy RGBA buffers for unchanged screens, less window reordering, wake/lock/screen-change recovery, secure-input pause.

## Refresh interval

Choose a target interval from **0.1–3.0 s** in the control window or menu. 0.1 s is a target, not a guaranteed OCR+translation throughput; actual FPS depends on screen complexity, OCR cost, language pack and hardware.

## Requirements

macOS 26+, Apple Silicon (arm64), Xcode/Command Line Tools with macOS 26 SDK for source builds.

## Install

Download `ScreenLingo-1.3.0.zip` from Releases, unzip, drag `ScreenLingo.app` to `/Applications`, launch, click Start, and allow Screen Recording. Allow Accessibility for typing protection. The app is ad-hoc signed and not notarized.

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
- Very narrow windows may still wrap long Chinese into adjacent whitespace, but text is no longer intentionally clipped.
- Ad-hoc signing may require re-authorization after rebuilds.

## Build

```bash
git clone <repo-url>
cd ScreenLingo
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

## License

MIT License. See [LICENSE](LICENSE).
