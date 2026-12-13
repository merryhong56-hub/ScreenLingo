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
