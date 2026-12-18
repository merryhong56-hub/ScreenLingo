# ScreenLingo

[中文](README.md) | [English](README.en.md)

ScreenLingo is a native macOS screen translator: it continuously captures the screen, runs Vision OCR, translates with the engine you choose, and draws the translation in place over the source text. The overlay never intercepts mouse or keyboard events, so you can keep clicking, typing and scrolling while it translates.

![ScreenLingo](docs/效果示例.jpg)

Current build: **1.4.3 / build 20** (compiled locally on macOS with all four self-test suites passing; real capture/translation regression still needs Screen Recording to be re-granted for the ad-hoc rebuild).

Build 20 fixes the four pre-release P1 findings and a set of P2 findings from the read-only audit: Retry no longer deletes persistent translation memory; a failed Keychain read cannot overwrite the stored key with an empty value; endpoints with query parameters such as `?api-version=` build request URLs correctly and cache signatures no longer contain credentials; memory/glossary imports now enforce size limits, confirm destructive replace imports and report real added/updated/skipped counts. See `CHANGELOG.en.md` and `docs/Release-1.4.3.md` for details.

## Three translation engines

- **Local (Apple, offline)**: the default. Uses Apple Translation on-device; no network. Install the required Apple language pack first.
- **Local AI (OpenAI-compatible)**: connects to Bionic / LM Studio, Ollama or LocalAI. Default endpoint `http://127.0.0.1:1235/v1`, default model `qwen2.5-1.5b-instruct`. Supports API key, temperature, max output tokens, context, a connection test, service presets, fetching the server's available model list, and live loopback/remote endpoint hints.
- **Online (MyMemory)**: fallback when no local model is available. Sends only OCR text, never screenshots; asks for consent on first use.
- **Optional fallback chain**: when a primary batch fails, lines are retried individually and any still-missing lines can fall back to Apple on-device translation and/or online MyMemory. Online fallback requires both the switch to be enabled and explicit online consent; it never uploads silently. Apple local primary has no default fallback. The status shows “fallback: …” when used.

Switch engines in the control window. For Local AI, open “Local AI Settings…” to set the endpoint and model.

## Features

- **In-place, style-matched overlay** with background-color sampling and original font size/color. Since 1.4.0 the background covers the union of the source-text rect and the translated-text rect, so shorter Chinese translations do not leave English visible at the right or top/bottom edges.
- **Two-frame stability gate**: the first frame only records a candidate; translation starts when the second frame has the same text and a close position. Scrolling, animated captions and video do not trigger a request every frame. Candidates reset when the frontmost app or window changes. Can be disabled in the UI.
- **Paragraph merge**: short lines from the same paragraph, with similar font size, enough horizontal overlap and small vertical spacing, are merged before translation. List/number markers and different font sizes are kept line-level where detected. Table handling remains heuristic; disable paragraph merge for complex tables. Can be disabled in the UI.
- **Persistent translation memory**: results are stored in a local JSON memory file, up to 3000 entries, FIFO-trimmed, directory `0700`, file `0600`, atomic writes. Survives restarts; normal settings changes, app-scope changes and capture-scope changes do not clear it. The “Translation Memory…” window shows the latest 300 records and supports export, merge import, replace import and confirmed clear.
- **Latest-frame-first queue**: while a scan is busy, timer ticks are coalesced into a pending rescan and a 0.2–0.5 s probe compares the newest frame with the in-flight frame. Only a clear visual change (≥6% thumbnail pixels) or a protection-region change cancels the old task, clears the old overlay and immediately rescans with the prefetched frame. Cursor blink/clock ticks do not thrash translation, and only one scan is in flight at a time.
- **Custom glossary**: add/update, delete, enable/disable per target language (or all languages), and import (merge/update) or export JSON in the “Glossary…” window. Terms match a whole line after trimming whitespace and trailing ellipsis/colons and ignoring case; a hit overrides built-in glossary and model output. Local AI also receives matched terms as a mandatory prompt glossary. Stored at `~/Library/Application Support/ScreenLingo/glossary.json`, up to 2000 entries, `0600`, atomic writes.
- **Capture scope**: “Full screen” or “Front window only”. Front-window mode allows only the frontmost non-own normal window region on its display; other windows and the desktop are excluded, while the app's own control windows stay protected.
- **Per-app include/exclude lists**: choose “do not translate selected apps” or “only translate selected apps”; each mode keeps its own selection and supports one-click invert. New installs exclude Xcode, Terminal, iTerm, Warp, VS Code, Sublime Text, Android Studio, JetBrains IDEs, Photoshop, 1Password, Bitwarden and Keychain Access by default. Finder/Desktop is listed separately.
- **Optional typing protection**: reads the focused text field/area through Accessibility and skips text intersecting it (expanded by 8pt). It needs Accessibility permission, but not granting it does not block translation; the permission is requested only when you open “Typing Protection…”.
- **Long text boxes**: tall multi-line Vision observations use an estimated single-line height; paragraph frames and nested single-line frames are deduplicated. Long translations shrink to 55% first, then truncate with an ellipsis using neighbouring spacing; without neighbours they are capped at 2.5× the estimated single-line height.
- **Multi-display** transparent overlays with duplicate-displayID handling.
- **Recoverable failures**: only failed lines/groups are hidden. Retry in the control window or menu clears offline failure records, in-memory caches and current screen state, then rescans; it **never deletes persistent translation memory** (only the confirmed “Clear All” in the Translation Memory window does). Partial online batches show “missing N/M translations” instead of a false green status.
- **Local AI suspicious-line retry**: if the model echoes an English line unchanged or returns a translation with no Chinese characters, that line is retried separately; if it still fails it is dropped instead of drawing the English source as a translation. A partial failure does not discard the rest of the screen.
- **Non-blocking**: `ignoresMouseEvents` overlay; the app's own windows are excluded from OCR.
- **Performance/stability**: lazy RGBA buffers for unchanged screens, less window reordering, wake/lock/screen-change recovery, scanning pauses while the session is inactive, and secure-input pause.
- **Edge protection**: half-lines within 2 pt of the top/bottom screen edge are neither translated nor cached; capture windows are re-enumerated every frame so the overlay is not OCR'd again.
- **Redacted diagnostics export**: “Export Diagnostics…” creates a plain-text report with version, OS, displays, running state, permission state, key settings, memory/glossary counts and the last 200 log lines. Bearer tokens, `sk-…` values, api_key/token/password/secret fields (including JSON-quoted keys), Authorization headers, URL userinfo and the user home directory are redacted. Reports do not include screenshots or API keys; the log tail may contain brief model-response snippets. Files are written with `0600` permissions.
- **Control-window UX**: content sits in a scroll view, the window is resizable (minimum 430×480), and key controls/status expose VoiceOver labels and help text.

## Privacy

- Screenshots are processed in memory only and are never uploaded.
- Apple Translation runs on-device.
- Online MyMemory sends only OCR text, never screenshots, window titles or app metadata.
- Local AI sends OCR text to the endpoint you configure. Only loopback endpoints are treated as local by default. Saving or activating a LAN/public endpoint requires explicit consent and explains that OCR text and the API key will be sent to that server. HTTP is unencrypted.
- Local AI API keys are stored in the macOS Keychain; only if the Keychain is unavailable does the app fall back to local preferences and log it.
- Local AI context is off by default. When enabled, up to 6 recent OCR lines and translations are sent with requests; switching app, window, language or engine clears the context. Context-dependent results skip the cross-launch translation cache. API keys are stored in macOS Keychain when available; otherwise the UI warns that the local preferences fallback is plaintext.
- The custom glossary, translation memory and exported memory JSON stay on the local machine at the path you choose; they contain source text and translations, so store them carefully. The diagnostics report is redacted and contains no screenshots or API keys, but the log tail may include brief model-response snippets; treat it as sensitive.
- No telemetry, account or analytics. `ST_LOG=1` writes local logs; `ST_DUMP=1` writes full screenshots to `~/Library/Logs/ScreenLingo/capture-<displayID>.png`, which may contain private information. Both are off by default; `0` does not enable them.

## Requirements

- macOS 26 or later (Apple Translation framework).
- Apple Silicon (arm64); the build targets `arm64-apple-macos26.0`.
- Xcode or Xcode Command Line Tools with the macOS 26 SDK to build from source.

## Build and install

This directory also contains the built **1.4.3 / build 20** `ScreenLingo.app` for macOS 26+ Apple Silicon (installed into `/Applications` and published to GitHub as `v1.4.3`). You can also rebuild on any Apple Silicon Mac with macOS 26+:

```bash
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

The build script runs four self-test suites (scan-state policy, persistent cache, 1.4.3 pipeline/glossary/memory/diagnostics redaction, and local AI config/cache signature/proper-name classification) before compiling with the macOS 26 SDK and applying an ad-hoc signature. Grant **Screen Recording** on first launch. Typing protection is optional and requests Accessibility only when enabled.

> 1.4.3 / build 20 compiled cleanly (0 errors / 0 warnings) on this Mac and passed all four self-test suites. UI automation from the build 19 pass checked the control window, glossary add/delete, translation memory, Local AI settings and diagnostic export; build 20 has not re-run UI automation or real capture regression yet. Re-signing ad-hoc invalidates the previous Screen Recording grant, so the real capture/OCR/translation regression must run after re-granting permission. The ad-hoc signature is not notarized, so Gatekeeper may show a warning.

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
- **Local AI Settings…**: presets, endpoint, model and available-model fetch, API key, temperature, max tokens, context switch, connection test, loopback/remote hints
- **Refresh interval**: 0.1–3.0 s
- **Capture scope**: full screen / front window only
- **Fallback to Apple local translation** and **allow fallback to online MyMemory (requires online consent)**; ticking online fallback without consent shows a confirmation dialog
- **Translate after two stable frames**
- **Merge short lines in the same paragraph**
- **Cover the source with background colour**
- **Prepare language pack…**
- **App scope**: exclude selected apps or only translate selected apps; **Select apps…**, **Invert selection**
- **Typing Protection…**
- **Glossary…**: add/update, delete, enable/disable, import/export JSON
- **Translation Memory…**: view latest 300, export, merge import, replace import, confirmed clear
- **Export Diagnostics…**: redacted plain-text report
- **Screen Recording permission…**
- **Retry translation**

Default is **English → Simplified Chinese**. Install the corresponding Apple language pack before using another pair. The menu bar also has start/stop, engine, interval, capture scope, glossary, translation memory, diagnostics export, retry and quit entries.

## Local AI setup

1. Start Bionic or LM Studio and make sure its OpenAI-compatible server is running.
2. Bionic uses port **1235**, not the common LM Studio port 1234. The “presets” menu can fill Bionic (1235), LM Studio (1234) or Ollama (11434).
3. In ScreenLingo choose **Local AI (OpenAI-compatible)** and open **Local AI Settings…**.
4. Endpoint: `http://127.0.0.1:1235/v1`; model: `qwen2.5-1.5b-instruct`, or click **Fetch model list** to pick from the server's `/models`.
5. Click **Test connection**, then save. The hint below the endpoint distinguishes loopback, plaintext-HTTP remote and invalid addresses in real time.
6. Return to the main window and click **Start Screen Translation**.

Matched glossary terms are sent to Local AI as a “Mandatory user glossary” prompt; whole-line exact overrides work without any extra network access.

Qwen2.5-1.5B-Instruct Q4_K_M is about 1.1 GB and is a lightweight offline fallback. `qwen/qwen3.5-9b` gives better quality but is a reasoning model; send `reasoning_effort: "none"` for real-time translation.

## Known limitations

- Typing protection depends on the focused element exposed by macOS Accessibility. A few web/custom-drawn fields do not expose it; the 8pt expansion and rect intersection are best-effort fallbacks.
- Apple language packs must be installed; MyMemory has an anonymous quota and may need another engine when exhausted.
- The 1.5B local model is clearly below Apple's on-device quality; use 9B if quality matters, at higher latency.
- Whole-line glossary overrides apply to all three engines; only Local AI gets prompt constraints for terms inside longer sentences. Matching normalizes case/whitespace/trailing ellipsis or colon and does not do stemming or synonyms.
- Front-window scope relies on CGWindowList ordering to pick the frontmost non-own normal window; menu-bar panels, floating panels, the desktop and windows on other displays are not translated.
- 1.4.3 / build 20 compiled cleanly on this Mac (macOS 27.2.1 (26B131) arm64, 0 errors / 0 warnings) and passed all four self-test suites; it was installed into `/Applications/ScreenLingo.app` and launched to verify the control window, and GitHub `main` plus the `v1.4.3` Release were updated. UI automation from the build 19 pass checked the control window, glossary add/delete, translation memory (1257 entries), Local AI settings and diagnostic export (`0600`, redacted, no key/screenshot); build 20 has not re-run UI automation yet. Real capture, OCR→translation→overlay, latest-frame preemption, fallback chain and front-window filtering still need Screen Recording/Accessibility re-authorization for the ad-hoc rebuild, then the checklist in `docs/Release-1.4.3.md`.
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
