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
