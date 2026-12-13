# ScreenLingo

[中文](README.md) | [English](README.en.md)

ScreenLingo is a native macOS screen translator: it continuously captures the screen, runs Vision OCR, translates with the engine you choose, and draws the translation in place over the source text. The overlay never intercepts mouse or keyboard events, so you can keep clicking, typing and scrolling while it translates.

![ScreenLingo](docs/效果示例.jpg)

Current version: **1.4.0 / build 16**.

## Three translation engines

- **Local (Apple, offline)**: the default. Uses Apple Translation on-device; no network. Install the required Apple language pack first.
- **Local AI (OpenAI-compatible)**: connects to Bionic / LM Studio, Ollama or LocalAI. Default endpoint `http://127.0.0.1:1235/v1`, default model `qwen2.5-1.5b-instruct`. Supports API key, temperature, max output tokens, context and a connection test.
- **Online (MyMemory)**: fallback when no local model is available. Sends only OCR text, never screenshots; asks for consent on first use.

Switch engines in the control window. For Local AI, open “Local AI Settings…” to set the endpoint and model.

## Features

- **In-place, style-matched overlay** with background-color sampling and original font size/color. Since 1.4.0 the background covers the union of the source-text rect and the translated-text rect, so shorter Chinese translations do not leave English visible at the right or top/bottom edges.
- **Two-frame stability gate**: the first frame only records a candidate; translation starts when the second frame has the same text and a close position. Scrolling, animated captions and video do not trigger a request every frame. Candidates reset when the frontmost app or window changes. Can be disabled in the UI.
- **Paragraph merge**: short lines from the same paragraph, with similar font size, enough horizontal overlap and small vertical spacing, are merged before translation. Lists, tables and different font sizes keep line-level boundaries. Can be disabled in the UI.
- **Persistent translation memory**: results are stored in a local JSON memory file, up to 3000 entries, FIFO-trimmed, directory `0700`, file `0600`, atomic writes. Survives restarts; normal settings changes do not clear it.
- **Per-app include/exclude lists**: choose “do not translate selected apps” or “only translate selected apps”; each mode keeps its own selection and supports one-click invert. New installs exclude Xcode, Terminal, iTerm, Warp, VS Code, Sublime Text, Android Studio, JetBrains IDEs, Photoshop, 1Password, Bitwarden and Keychain Access by default. Finder/Desktop is listed separately.
- **Optional typing protection**: reads the focused text field/area through Accessibility and skips text intersecting it (expanded by 8pt). It needs Accessibility permission, but not granting it does not block translation; the permission is requested only when you open “Typing Protection…”.
- **Long text boxes**: tall multi-line Vision observations use an estimated single-line height; paragraph frames and nested single-line frames are deduplicated. Long translations shrink to 55% first, then truncate with an ellipsis using neighbouring spacing; without neighbours they are capped at 2.5× the estimated single-line height.
- **Multi-display** transparent overlays with duplicate-displayID handling.
- **Recoverable failures**: only failed lines/groups are hidden. Retry in the control window or menu clears offline failure records, the 45 s online negative cache and translation caches. Partial online batches show “missing N/M translations” instead of a false green status.
- **Local AI suspicious-line retry**: if the model echoes an English line unchanged or returns a translation with no Chinese characters, that line is retried separately; if it still fails it is dropped instead of drawing the English source as a translation. A partial failure does not discard the rest of the screen.
- **Non-blocking**: `ignoresMouseEvents` overlay; the app's own windows are excluded from OCR.
- **Performance/stability**: lazy RGBA buffers for unchanged screens, less window reordering, wake/lock/screen-change recovery, scanning pauses while the session is inactive, and secure-input pause.
- **Edge protection**: half-lines within 2 pt of the top/bottom screen edge are neither translated nor cached; capture windows are re-enumerated every frame so the overlay is not OCR'd again.

## Privacy

- Screenshots are processed in memory only and are never uploaded.
- Apple Translation runs on-device.
- Online MyMemory sends only OCR text, never screenshots, window titles or app metadata.
- Local AI sends OCR text to the endpoint you configure. The default is a local `127.0.0.1` service; if you point it at a LAN or public endpoint, text leaves the machine — verify that the endpoint is trustworthy.
- API keys are stored only in the local app settings.
- No telemetry, account or analytics. `ST_LOG=1` writes local logs; `ST_DUMP=1` writes full screenshots to `/tmp/st_capture_<displayID>.png`, which may contain private information. Both are off by default; `0` does not enable them.

## Requirements

- macOS 26 or later (Apple Translation framework).
- Apple Silicon (arm64); the build targets `arm64-apple-macos26.0`.
- Xcode or Xcode Command Line Tools with the macOS 26 SDK to build from source.

## Install

1. Download `ScreenLingo-1.4.0.dmg` from Releases, or unzip `ScreenLingo-1.4.0.zip`.
2. Drag `ScreenLingo.app` into `/Applications`.
3. On first launch, if macOS says the developer cannot be verified, right-click the app in Finder → **Open**, or use System Settings › Privacy & Security › **Open Anyway**.
4. Open the control window and click **Start Screen Translation**.
5. Allow **Screen Recording** when prompted. Without it the app cannot read the screen.
6. If you want typing protection, open **Typing Protection…** and allow Accessibility. It is optional.

> The app is ad-hoc signed and not notarized. Gatekeeper warnings are expected and do not affect functionality.

### Permission troubleshooting

If Screen Recording is enabled in System Settings but the app still reports “not authorized”:

1. Quit the app completely (⌘Q).
2. Turn the ScreenLingo switch **off and on again**.
3. Reopen the app and start translation.

If that fails, run:

```bash
tccutil reset ScreenCapture com.merryhong.screentranslator
tccutil reset Accessibility com.merryhong.screentranslator
```

Then reopen and grant permission again. Ad-hoc signing changes the cdhash on every rebuild, so macOS may invalidate the old grant; this is normal TCC behaviour.

## Usage

The control window contains:

- **Start / Stop**
- **Source language**, **target language**
- **Engine**: Local (Apple) / Local AI (OpenAI-compatible) / Online (MyMemory)
- **Local AI Settings…**: endpoint, model, API key, temperature, max tokens, connection test
- **Refresh interval**: 0.1–3.0 s
- **Translate after two stable frames**
- **Merge short lines in the same paragraph**
- **Cover the source with background colour**
- **Prepare language pack…**
- **App scope**: exclude selected apps or only translate selected apps; **Select apps…**, **Invert selection**
- **Screen Recording permission…**
- **Typing Protection…**
- **Retry translation**

Default is **English → Simplified Chinese**. Install the corresponding Apple language pack before using another pair. The menu bar also has start/stop, engine, interval, retry and quit entries.

## Local AI setup

1. Start Bionic or LM Studio and make sure its OpenAI-compatible server is running.
2. Bionic uses port **1235**, not the common LM Studio port 1234.
3. In ScreenLingo choose **Local AI (OpenAI-compatible)** and open **Local AI Settings…**.
4. Endpoint: `http://127.0.0.1:1235/v1`; model: `qwen2.5-1.5b-instruct`.
5. Click **Test connection**, then save.
6. Return to the main window and click **Start Screen Translation**.

Qwen2.5-1.5B-Instruct Q4_K_M is about 1.1 GB and is a lightweight offline fallback. `qwen/qwen3.5-9b` gives better quality but is a reasoning model; send `reasoning_effort: "none"` for real-time translation.

## Known limitations

- Typing protection depends on the focused element exposed by macOS Accessibility. A few web/custom-drawn fields do not expose it; the 8pt expansion and rect intersection are best-effort fallbacks.
- Apple language packs must be installed; MyMemory has an anonymous quota and may need another engine when exhausted.
- The 1.5B local model is clearly below Apple's on-device quality; use 9B if quality matters, at higher latency.
- A full-page Local AI regression was interrupted by a full-screen video and has not produced a 30-paragraph pass report.
- Line-oriented UIs (lists, dialogs) are still translated line by line; a sentence may be split. Long translations shrink first, then truncate.
- Ad-hoc signing may require re-authorization after a rebuild. Use a fixed Developer ID certificate and notarization for distribution.

## Build from source

```bash
git clone https://github.com/merryhong56-hub/ScreenLingo.git
cd ScreenLingo
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

`build.sh` compiles `Sources/*.swift` with `swiftc` and applies an ad-hoc signature.

## License

MIT License, see [LICENSE](LICENSE).
