## 1.4.3 / build 20 — 2026-12-18 (audit fixes)

### P1

- **Retry no longer deletes persistent translation memory**: `retryTranslation()` only clears the in-memory translation cache, recent context and failure state, then restarts scanning; it no longer calls the `translationMemory.clear()` path. The control-window tooltip says so explicitly.
- **Keychain read caching and delete protection**: new `KeychainReadResult` / `readResult` distinguishes `found / notFound / failed`; the API key is read once on first access and cached, so 0.1 s scans no longer hit Keychain synchronously. On read failure the legacy plaintext fallback is kept and saving an empty field returns `preservedAfterReadFailure` instead of deleting the key; the settings window shows an orange hint and outcome-specific save messages.
- **Endpoint construction and cache signatures**: `chatCompletionsURL` / `modelsURL` use `URLComponents`, preserving query (e.g. Azure `api-version`) and request userinfo while supporting `host`, `host/v1`, `host/v1/chat/completions` and custom prefixes. `cacheSignature` strips userinfo/query and keeps only an FNV digest of the query, so credentials never enter persistent memory keys or exported JSON.
- **Import safety**: 20 MB limit for translation-memory imports and 5 MB for glossary imports; replace-import of translation memory asks for confirmation with filename and current count; imports return `added / updated / skipped / effective` and the UI reports real counts.

### P2

- Scan queue: `prefetched` is consumed after the `!busy` guard; a front window becoming `nil` also clears the overlay; the stability gate stops forcing rescans after 4 consecutive pending rounds per display.
- Status and signatures: partial-failure status includes the fallback note; `localAIConfig` and context setting are snapshotted per scan; cache misses also check fallback-engine persistent tags.
- Translation memory: `flushAsync` debounces 0.8 s; merge import refreshes overridden keys to most-recent order; language codes unified as `KnownTargetCodes`; saving Local AI settings purges entries with stale signatures.
- Local AI: `probe` falls back to a direct chat test when `/models` returns 404/405 or an empty list; `reasoning_effort` is sent only for reasoning models and retried once without it on a matching 400; batch 400/413/422 errors also fall back per line; `looksLikeProperName` no longer treats CANCEL/SAVE/NEXT/DONE or “Version 2” as proper names; settings validate a non-empty model, fetching models no longer overwrites current input, and test/fetch do not persist remote consent (only Save does).
- Glossary: `"*"` and `""` normalized to `""`, updates preserve enabled state, import dedupes and validates `version == 1`, terms shorter than 4 characters match whole lines only, longer substring matches use ASCII word boundaries, full-width/case folding, save failures are surfaced, and unreadable files are renamed to `glossary.corrupt-*.json` first.
- Diagnostics/other: redacts JSON-quoted keys and URL userinfo; wording changed to “no screenshots or API keys; the log tail may contain brief model-response snippets”; Translator cache parameters unified and canceled online slots returned; language-pack menu item always enabled; `DebugLog` directory check cached; windows center only on first show.
- Release ZIPs exclude `__MACOSX/` and `.DS_Store`.

### Verification

- All four `Tools/RunSelfTests.sh` suites PASS: new `SettingsSelfTest` (query/userinfo endpoints, redacted cache signatures, consent identity, proper-name classification, language-code consistency) and expanded `PipelineSelfTest` (full-width folding, short-term hints, wildcard dedupe, version rejection, import counts, memory merge ordering, JSON/URL redaction).
- `./build.sh` 0 errors / 0 warnings, `codesign --verify --deep --strict` passes; Info.plist is 1.4.3 / build 20.
- Build 20 has not re-run UI automation or real screen regression; use the 12-step checklist in `docs/Release-1.4.3.md` after re-granting permissions.

## 1.4.3 / build 19 — 2026-12-18 (initial)

### Latest-frame-first single-flight queue

- When a scan is busy, timer ticks are coalesced into `queuedScan` instead of being dropped. A probe captures the newest frame every 0.2–0.5 s and compares it with the in-flight frame's thumbnail.
- Preemption happens only when the hash differs and at least 6% of thumbnail pixels changed, or when the display set/protection signature changes. The app bumps the generation, cancels the old task, clears the old overlay/state and rescans immediately with the prefetched frame.
- `scanAttemptID` isolates probe callbacks from newer scan attempts so an old probe cannot preempt a scan that just started; coalesced ticks trigger a follow-up scan when the current task ends.

### Custom glossary

- New `CustomGlossary.swift` and “Glossary…” window: add/update, delete, enable/disable per target language or all languages, JSON import (merge/update) and export.
- Whole-line matching ignores case, extra whitespace and trailing ellipsis/colon; language-specific entries override wildcard entries; a hit overrides built-in glossary/model output and bypasses translation caches.
- Local AI receives up to 12 matched terms as a `Mandatory user glossary` prompt; the local AI runtime cache key includes a glossary fingerprint.
- Stored at `~/Library/Application Support/ScreenLingo/glossary.json`, up to 2000 entries, directory `0700`, file `0600`, atomic writes.

### Translation memory management UI and data safety

- New “Translation Memory…” window shows the latest 300 records (engine, language pair, source, translation) and supports JSON export, merge import, replace import and confirmed clear; cache is synchronized after import/clear.
- `TranslationMemoryStore` adds record parsing (localAI engine tags and source containing `|`), import/export and recent-record helpers.
- Fix: changing app scope (include/exclude mode or selected apps) and the new capture scope no longer clear translation memory; only the current screen state resets. User data can only be deleted explicitly via “Clear All” in the memory window.

### Optional fallback chain and privacy guard

- On batch failure, lines are retried individually; remaining missing lines follow the fallback chain. Local AI/online primaries may fall back to Apple on-device; online fallback requires both the switch and explicit consent and never uploads silently.
- Status shows “fallback: …”; each engine's results are stored under its own cache/memory key.
- Fix: the online fallback checkbox is no longer disabled before consent; ticking it shows a confirmation dialog.

### Capture scope

- New `CaptureScope` setting, control-window popup and menu submenu.
- “Front window only” allows only the globally frontmost non-own normal window on its display; other windows, the desktop and other displays are excluded, while the app's own windows stay protected.

### Local AI settings

- Presets for Bionic (`127.0.0.1:1235`), LM Studio (`127.0.0.1:1234`) and Ollama (`127.0.0.1:11434`).
- Live endpoint hint (loopback / remote plain-HTTP / invalid) and window title changes with the endpoint.
- “Fetch model list” reads the server's `/models`, deduplicates and sorts, and fills the model popup; failures show the server/error state.

### Redacted diagnostics export

- New `DiagnosticRedactor` and “Export Diagnostics…”: report includes version, OS, displays, running/permission state, key settings, memory/glossary counts and the last 200 log lines.
- Redacts Bearer tokens, `sk-…`, api_key/token/password/secret, Authorization headers and the user home directory; contains no screenshots, OCR text or API keys; written with `0600` permissions.

### Control window and accessibility

- Control window now uses a scroll view and is resizable (min 430×480), with capture scope, fallback checkboxes and glossary/memory/diagnostics buttons.
- VoiceOver labels/help added for key controls, status, tables and dialogs.

### Verification

- All three `Tools/RunSelfTests.sh` suites PASS: scan-state policy; persistent cache (2205 entries reload, FIFO, 0600, clear, flush order); 1.4.3 pipeline policy (consent guard, preemption threshold, wildcard/specific glossary priority, 0600, import/export, memory parsing with `|`, diagnostics redaction).
- `./build.sh` compiled cleanly on macOS 27.2.1 (26B131) arm64 with 0 errors / 0 warnings; ad-hoc signature verifies.
- UI automation checked the control window (scroll view, enabled fallback checkbox), glossary add/delete, translation memory (1257 entries), Local AI settings and diagnostic export content/permissions; user memory and preferences were restored afterwards.
- Screen Recording and Accessibility are not granted for the ad-hoc rebuild yet, so real capture→OCR→translation→overlay, latest-frame preemption, fallback chain and front-window filtering still need re-authorization and the checklist in `docs/Release-1.4.3.md`.

## 1.4.2 — 2026-12-13 (source repair draft)

### P0 scan state machine

- Adds an independent `needsRecheck` state. Any OCR result still pending forces the next scan to re-run OCR, regardless of hash or thumbnail changes; pending lines on a static screen can no longer be skipped forever.
- Splits UI commit decisions into `discard / clearCurrent / apply`. Cancelled, paused or stale-generation callbacks cannot clear a newer overlay; only a current-generation callback blocked by secure input, blocking system UI or lock screen clears current state.
- Resets stability candidates, screen state and recent context on stability-setting changes, app/window transitions, lock/pause/wake, display hot-plug, secure input and capture failures.
- Secure-input and system-security-window checks now run before the `busy` guard; timer checks can cancel the active generation during translation so later batches do not continue sending screen text. An in-flight request already delivered to a remote service cannot be guaranteed retractable.

### Cache, context and endpoint privacy

- Local AI context is off by default; context is isolated by app/window/source/target/engine and kept in recent input order. Context-dependent translations bypass the cross-launch persistent cache.
- API keys use Keychain where available; legacy UserDefaults keys are migrated when possible. The UI warns when Keychain failure forces plaintext local-preferences fallback.
- Remote endpoint consent is bound to scheme, host, port and API path; connection tests also require consent. Loopback recognition includes IPv4 127/8, IPv6 ::1 and localhost subdomains.
- Synchronous translation-memory flushes now use the same serial I/O queue as async writes, preventing an older queued snapshot from overwriting the latest exit-time snapshot.

### Release checks

- Adds pure `ScanStatePolicy` and `ScanStateSelfTest` for static-frame pending rechecks, unchanged-frame skipping, protection changes and stale-generation isolation.
- Extends `CacheSelfTest` for FIFO trim, reload, 0600 permissions, clear persistence and async/sync flush ordering.
- `build.sh` runs self-tests, then compiles/signs into a temporary bundle and replaces the previous app only after success. An explicit user stop resets the status label instead of retaining an old orange partial-failure message. README, English README, install guide and Info.plist are synchronized to 1.4.2 / build 18. Complex table recognition remains heuristic and cannot guarantee that every table layout stays unmerged.

### Verification and limits

- `Tools/RunSelfTests.sh`: scan-state tests PASS; cache tests PASS (2205 entries reloaded consistently, FIFO trim, 0600 permissions, clear persistence and latest flush wins).
- `swiftc -parse Sources/*.swift`: PASS.
- This execution environment is Linux and cannot use the macOS 26 AppKit, Vision, ScreenCaptureKit, Translation or Security SDKs. No 1.4.2 app, DMG or installer ZIP was generated, and real three-engine, lock/wake, secure-input, multi-display and TCC regressions were not performed.
- Build on the target Mac with `./build.sh`, then complete the device checklist in `docs/Release-1.4.2.md`.

## 1.4.1 — 2026-12-13

### Scope

A separate fix copy based on 1.4.0 / build 16, keeping the original 1.4.0 intact. Focus: scan state machine, Local AI recursion/cancellation, context isolation, Keychain, paragraph over-merge, cache identity and release consistency.

### P0 state machine

- When the stability gate is still pending after the second frame, the stored hash remains 0 instead of the real hash, so unstable lines are re-OCR'd and eventually translated.
- Final UI guard failure now clears `screenStates`, `stabilityFollowups`, `stabilityGate` and recent context. Transient secure input, system dialogs or lock-screen recovery no longer leave a stale hash that suppresses rescanning.
- App, window, display, source, target and engine changes reset stability and context; display hot-plug also resets front-window state.

### Local AI and privacy

- `LocalAIClient` separates batch and single-line paths; a single line retries at most once and never re-enters batch fallback recursively.
- Cancellation is checked before chunks, single retries and HTTP requests; cancellation is no longer swallowed by `try?` and followed by more uploads.
- `max_tokens` respects the user cap instead of using `max()` as a minimum.
- Explicit dictionary writes replace `Dictionary(uniqueKeysWithValues:)`, avoiding a duplicate-key crash.
- Context is keyed by `bundleID + windowID + source + target + engine`; it is cleared on app/window/language/engine change, stop and cache clear.
- The Local AI context switch is exposed in settings, explains that up to 6 recent lines are sent, and context-dependent translations skip the cross-launch persistent cache.
- API keys move to the macOS Keychain, with migration of 1.4.0 UserDefaults keys; fallback is used only when Keychain fails and is logged.
- Non-loopback endpoints require explicit consent on save and on engine activation; the dialog explains OCR text, recent context and API key egress, and flags plain HTTP.
- Local AI cache identity includes temperature, max tokens, context switch, key presence and a version prefix.
- Suspicious-line detection now targets only punctuation/case echoes and obvious English explanations; product names such as GitHub, iPhone 15 and API abbreviations may remain unchanged.

### OCR, paragraphs and overlay

- Paragraph merge adds list/number marker checks, left-edge alignment and sentence-ending punctuation followed by a capital; geometrically close but semantically uncertain lines are not merged.
- `FocusProtector` cache includes the input frame; moving, resizing or scrolling no longer protects a stale rect.
- The language-pack window detaches the old delegate before closing, so `windowWillClose` cannot clear the new `onReady`; its close button closes its own window.
- Overlay `retarget` includes background and text colour changes in the epsilon test.

### Cache and termination

- Translation memory file version 2 persists insertion `order`; version 1 files load compatibly, FIFO survives restart, and directory/file permissions are re-tightened to 0700/0600.
- MyMemory 429 returns successful partial results and sets cooldown; only an empty result throws the cooldown error.
- In-memory translation cache is capped at 6000 entries and falls back to the disk memory set.
- `applicationWillTerminate` performs a synchronous `translationMemory.flush()`.

### Docs and release

- Version is 1.4.1 / build 17; README, CHANGELOG, install guide and release notes are synchronized.
- `ST_DUMP` documentation points to the actual `~/Library/Logs/ScreenLingo/capture-<displayID>.png`.
- Release ZIP uses `ditto --norsrc --noextattr` / `zip -r -X` to avoid `__MACOSX` resource forks.
- Build links `-framework Security`.

### Verification

- `swiftc -parse Sources/*.swift` passes; `build.sh` compiles with 0 errors and 0 warnings.
- `CacheSelfTest`: `entries=2204 reload=2204 permissions=0600 clear=empty`.
- Keychain write/read/delete passes.
- Local AI 12-line batch passes, including chunking, short labels and GitHub / iPhone 15 preservation.
- A mock endpoint that always returns an explanation plus a translation receives only 3 requests and returns without recursion.
- 1.4.1 installed at `/Applications/ScreenLingo.app`; a real Safari test page shows Chinese in-place overlays while GitHub and iPhone 15 remain unchanged.
- Still recommended: 30-paragraph full-page, secure input, online 429, lock/wake and multi-display hot-plug regression on the target Mac.

## 1.4.0 — 2026-12-13

### Three engines

- Added `EngineKind.localAI` and `LocalAIClient.swift` for any OpenAI-compatible `/v1/chat/completions` endpoint.
- Added `LocalAISettingsWindow.swift`: endpoint, model, API key, temperature, max tokens, connection test and Bionic defaults.
- Default Local AI endpoint `http://127.0.0.1:1235/v1`, model `qwen2.5-1.5b-instruct`.
- Local AI requests a JSON string array; count mismatches retry line by line.
- Suspicious-line retry: if the model echoes English or returns no CJK characters, retry that line separately; drop it if it still fails instead of painting the English source as a translation.
- A partial failure keeps the rest of the screen's successful translations.

### Stability and paragraphs

- Added `TextStabilityGate.swift`: two-frame gate; translation starts when the second frame matches the text and has IoU ≥ 0.62 or is within the centre tolerance. Resets on app/window change.
- `Analyzer.mergeParagraphLines`: same source language, font-size difference ≤ 1.5, horizontal overlap ≥ 55%, vertical gap ≤ 0.35 line height, total length ≤ 600.
- Control window adds “translate after two stable frames” and “merge short lines in the same paragraph”.

### Overlay and interaction

- Overlay background now covers the union of the source-text rect and translated-text rect, fixing English leaking at the right/top/bottom when Chinese is shorter.
- Multi-line hard height is at least the source paragraph height instead of only 2.5× a single line.
- Typing protection is optional: no Accessibility prompt at launch; requested only when “Typing Protection…” is opened.
- Control window is 460×748, engine menu uses `EngineKind.allCases`, and a “Local AI Settings…” button is added.

### Retained 1.3.3.2 fixes

- Persistent translation memory: JSON, up to 3000 entries, FIFO, dir 0700, file 0600, atomic writes.
- Capture windows are re-enumerated every frame so the overlay is not OCR'd again.
- Half-lines within 2 pt of the top/bottom edge are neither translated nor cached.
- Lock screen, system modal and secure input are handled separately; capture, OCR, translation and UI apply check cancellation/generation.
- `FocusProtector` AX queries run on a serial queue, off the main thread.
- Language-pack lifecycle, case/punctuation-preserving cache keys, log permissions and rotation are retained.

### Verification

- `/Applications/ScreenLingo.app` is 1.4.0 / build 16 and passes `codesign --verify --deep --strict`.
- Apple engine: Safari 30-paragraph page, paragraphs 16–18 translated in place; line spacing and bold preserved, no English ghosting on translated lines.
- Local AI connection test: `连接成功，模型 qwen2.5-1.5b-instruct；测试译文：你好，这是一个连接测试。`
- Local AI self-test: 3 English lines → Chinese in 0.37 s; 9B model 1.62 s for the same batch.
- Online MyMemory: `Hello world` → `你好世界`.
- Stability gate and paragraph merge appear in logs as `stability gate`, `groups` and merged block counts.
- Full-page Local AI regression was interrupted by a full-screen video; no 30-paragraph pass report yet.

### Limitations

- Ad-hoc signing may require re-authorization after a rebuild.
- The 1.5B local model is below Apple on-device quality; it is a low-spec/offline fallback. 9B is better but slower.
- Both Windows reference projects were deployed in Parallels Windows 11 ARM and their UI, engines and overlay were verified; the full OCR→translation pipeline was limited by VM UIA/input injection and was not verified end to end.
- No asitass source was copied (AGPL-3.0-or-later); only architecture and interaction ideas were used.

## 1.3.3 — 2026-12-13

### P0 lock-screen and final UI boundaries

- `screenLockedNow()` now returns `Bool?`; wake/session/start paths never overwrite a known `true` with an unknown/false query. `scanOnce()` rechecks the lock state at entry; `loginwindow` and `ScreenSaverEngine` are added to blocking system UI, with owner logging.
- The final main-queue apply now guards cancellation, generation, pause, secure input, blocking system UI and lock state; failure calls `overlay.clear()`. Secure-input and system-modal branches now clear instead of only hiding, and pause also clears stale translations.

### P1 language, cache and recovery

- Script-aware filtering: Russian/Arabic/Thai and accented Latin no longer fail the Latin-ratio gate; auto OCR languages are derived from `AppLanguage` (ar/th/vi included), with Cyrillic/Arabic/Thai/Japanese/Korean script fallbacks when NL misclassifies short text.
- `resetFailures()` clears the service translation cache too; retry and language-pack readiness no longer return stale translations.
- Online cancellation is rethrown instead of swallowed; a cancelled request writes no 45 s negative cache. Partial batch failures are counted and shown as orange “missing N/M translations” rather than green.
- OCR cancellation checkpoints after `handler.perform`, inside the observation loop, before color sampling and dedupe. Vision `perform` itself is not interruptible, so docs now say cancellation stops later stages rather than claiming OCR is aborted.
- Long-text geometry is based on an estimated single-line height, with paragraph/nested-line containment excluded and near-duplicate rects removed. Recognition results are also deduplicated by containment so a paragraph and its inner lines do not paint two layers.
- `OK/No/On` are allowed before the three-letter Latin gate; `foo/bar`/`src/main` are rejected while `Copy/Paste`/`On/Off` pass; `MINFI` uses the original token for the uppercase check.
- Language-pack readiness restarts a running scan; auto-detection prompts reset on language changes and open the first actually missing pair; source == target is rejected; default exclusion lists only apply to genuinely new installs; the app picker lists installed non-running apps; display removal has a generation guard and protection changes force a rescan.
- Persistent cache keys keep case and terminal punctuation; workflow arrows (`→`) no longer count as math formulas.

### Version

- 1.3.3 / build 9. Package: `ScreenLingo-1.3.3.zip`.

## 1.3.2 — 2026-12-13

### Boundary fixes (review P0)

- **Lock/wake state machine**: normal screen lock no longer relies on `sessionDidResign`; it reads `CGSSessionScreenIsLocked` from `CGSessionCopyCurrentDictionary()` and listens to `com.apple.screenIsLocked` / `screenIsUnlocked`. Session pause and screen lock are separate states; `systemDidWake` checks lock state first and does not scan while locked; every resume path funnels through `resumeScanningIfPossible()` so the timer is restarted.
- **Cancellation**: checks `Task.isCancelled` and generation after capture, before OCR, before translation and before UI updates. The detached OCR task is stored as `analysisTask` and cancelled on stop/scene/app changes; the translator also checks cancellation, so online requests are not sent for an old app or lock screen.
- **Long-translation geometry**: `Analyzer` now returns all OCR text rects, including untranslated CJK/formula lines. The overlay computes top/bottom bounds from visible translations, all source rows and protected fields. With no neighbours it grows to at most 2.5× the original row height instead of the full screen; protected fields also constrain height.

### P1

- Menu-bar interval changes sync `removalDelay` and refresh the control window; source/target/engine/cover changes also refresh it.
- Technical filtering: lines with embedded emails/URLs/paths are skipped; `Continue.`, `Done.`, `(Optional)`, `Copy/Paste`, `On/Off` are no longer mistaken for code.
- `FocusProtector` cache is keyed by frontmost PID and cleared on app activation.
- When all texts are in the online negative cache, a “cooling down” error is thrown instead of silently returning empty and showing green. Local `.supported` missing-pair is recorded in `failedPairs` to avoid repeated LanguageAvailability checks.
- Translation cache keys include the engine, so local/online cache entries do not cross.
- Auto-detect checks candidate language packs at start and explains missing ones; it no longer silently only prepares English.
- Control-window status is separate from `running`; `refresh()` no longer overwrites orange error/pause status. Whitelist-with-zero-selection copy now says no windows will be translated unless Finder/apps are selected.

### Version

- 1.3.2 / build 8. Package: `ScreenLingo-1.3.2.zip`.

## 1.3.1 — 2026-12-13

### Stability fixes (review P0)

- **Retry now works**: `TranslationService.resetFailures()` is wired into Retry and the language-pack success callback. It clears `failedPairs`, `onlineFailureUntil`, local sessions and the throttle timestamp, so offline/online failures no longer require quitting the app.
- **Scan concurrency**: `busy` is cleared only when the generation is unchanged; stop/scene/app changes cancel the old `Task` and bump generation, so a stale task cannot clear the new task's `busy`. `ScreenScanner` is now an actor, serializing `cachedContent`/`filters`.
- **Lock pause**: `sessionDidResign` stops the timer, cancels scanning and clears overlays; `sessionDidBecomeActive` resets backoff, restarts the timer and scans immediately. `scanOnce` also checks `sessionInactive`.
- **Math filtering**: `containsMathSymbols` now runs before the CJK branch, so auto/Chinese-source formulas such as `面积=长×宽`, `∠ABC`, `∑` are not translated and painted over.
- **Long translations**: height is limited by neighbouring blocks, font shrinks to 55%, and overflow is truncated with an ellipsis; the background patch stays inside the available gap, so adjacent source lines are no longer covered.
- **Fade-out retention**: `ingest` appends `removing` blocks to the next frame, so 0.1–0.5 s intervals no longer cut fades short.

### P1

- Refresh-interval changes now update `overlay.removalDelay`.
- “Prepare language pack” no longer silently switches the engine to local; success resets failures/cache; auto-detect explains that only the English pack is prepared first.
- Path/code-identifier filtering covers absolute paths, `~/`, Windows paths, `::`/`->`, single tokens with underscores/dots/parentheses, and PascalCase identifiers.
- Default exclusions: Xcode, Terminal, iTerm, Warp, VS Code, Sublime Text, Android Studio, JetBrains IDEs, Photoshop, 1Password, Bitwarden, Keychain Access.
- `PixelBuffer` is created lazily before the first colour sample; frames with no translatable lines no longer copy a full-screen RGBA buffer.
- AX timeout reduced to 0.08 s and focus protection cached for 0.5 s.
- Docs aligned with implementation; README English body removed and replaced with two linked files; privacy section restored; zip packaging uses `ditto --sequesterRsrc` to avoid `__MACOSX`.

### Version

- 1.3.1 / build 7. Package: `ScreenLingo-1.3.1.zip`.

# Changelog

## 1.3.0 — 2026-12-13

### Translation & overlay

- Fixed long text (5+ lines) being only partially translated: removed the line-count height rejection, raised the tall-box cap to 900pt and estimate font size from visible line height when Vision returns a multi-line paragraph as one observation.
- Fixed paragraphs where only the first line was translated: the English filter no longer rejects a whole line because of product names/model numbers such as ProRes, HEIF, C15, FX/DX; it now scores function words, dictionary words and pronounceable words, while filtering low-confidence pseudo-English fragments in English-source mode.
- Fixed input fields still being translated: the focused-field protection region is expanded by 8pt and OCR filtering now rejects blocks whose rectangle intersects the protected area, not just blocks whose center is inside it. The app's own control window remains hard-protected.
- Auto-detect no longer drops every CJK line; script detection routes Chinese/Japanese/Korean source through language detection.
- Online translation failures now keep a 45-second negative cache and a 0.65-second request throttle instead of re-requesting the same failures at 10 Hz.
- Failures degrade per line/group: failed blocks are hidden while the rest keep running; the control window and menu both expose Retry.
- The overlay only re-orders its panels when a panel is created or resized; unchanged protection does not trigger a full redraw.
- Fade-out is time-based, removing the “3-second setting leaves old text for 6 seconds” bug.

### Performance & stability

- Static screens no longer allocate a full RGBA buffer every frame; buffers are created only for frames that actually run OCR.
- Duplicate displayIDs are de-duplicated, avoiding crashes on mirrored/docked displays.
- Wake/lock/screen-change recovery was added.
- Permission waiting was shortened from a silent 20-second poll to about 5 seconds with explicit status messages.

### Controls & app scope

- The control window now has a refresh-interval popup (0.1–3.0 s), not just the menu.
- Include/exclude lists remain independently stored; mode switching does not invert the old selection. One-click invert remains.
- Finder/Desktop is listed separately so desktop wallpaper and icon labels can be controlled.
- App display name is now ScreenLingo; version is 1.3.0 / build 6.

### Docs

- Bilingual README, English README, bilingual release notes, and updated install/technical docs.
