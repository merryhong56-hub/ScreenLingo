# ScreenLingo 1.3.1 — 屏幕翻译

## 中文

1.3.1 是针对 1.3.0 只读审查的稳定版，重点修复状态复位、并发边界和覆盖层溢出。

### P0 修复

- **重试真正生效**：`TranslationService.resetFailures()` 接入“重试翻译”和语言包准备成功回调；重试会清空离线失败记录、在线 45 秒负缓存、本地会话和节流时间。
- **扫描并发**：`busy` 按 generation 复位；stop/切屏/切应用取消旧任务并递增 generation；`ScreenScanner` 改为 actor，截屏缓存与窗口过滤串行访问。
- **锁屏暂停**：锁屏/会话非活动时停止定时器、取消扫描并清空覆盖层；恢复后清零退避并立即扫描。
- **公式过滤**：数学符号检查提前到 CJK 分支之前；`面积=长×宽`、`∠ABC`、`∑` 不再被翻译覆盖。
- **长译文溢出**：按相邻块可用间距限制高度，字号最低 55%，仍放不下用省略号截断，在有相邻源行/译文块且空间足够时，底板不再盖住邻行原文；该版本没有处理“没有邻居”和输入保护区绕过，已在 1.3.2 修复。
- **淡出保留**：正在淡出的块保留到下一轮，0.1–0.5 秒档不会被截断。

### P1 修复

- 修改刷新间隔时同步更新 `overlay.removalDelay`。
- 准备语言包不再静默把引擎改成 local；成功后清除失败记录和缓存。
- 绝对路径、`~/`、Windows 路径、`::`/`->`、带下划线/点号/括号的单 token、PascalCase 标识符不再翻译。
- 新安装默认排除 Xcode、Terminal、iTerm、Warp、VS Code、Sublime Text、Android Studio、JetBrains IDE、Photoshop、1Password、Bitwarden、钥匙串访问。
- `PixelBuffer` 延迟到第一次颜色采样前创建；没有可翻译行时不复制整屏 RGBA。
- AX 超时 0.08 秒，焦点保护缓存 0.5 秒。
- README/技术说明与实现对齐，补回隐私章节；README 中英文分文件互链；zip 不再包含 `__MACOSX`。

### 安装

1. 下载 `ScreenLingo-1.3.1.zip`，解压后把 `ScreenLingo.app` 拖进 `/Applications`。
2. 首次打开如遇 Gatekeeper 提示，右键选择 **打开**。
3. 授权 **屏幕录制**；需要输入框保护时再授权 **辅助功能**。
4. 校验：`shasum -a 256 ScreenLingo-1.3.1.zip`，应与 `SHA256.txt` 一致。

版本：1.3.1 / build 7。SHA256：`86d879783598ed118c155ff3baad1fe021582451bf3fd8d4e189a09dfdcca13b`（见 Release 附件 `SHA256.txt`）。

## English

1.3.1 is a stability release for the 1.3.0 read-only review, focused on state reset, concurrency boundaries and overlay overflow.

### P0

- **Retry works**: `TranslationService.resetFailures()` is wired into Retry and language-pack success; it clears offline failures, the 45 s online negative cache, local sessions and throttle time.
- **Scan concurrency**: `busy` is reset by generation; stop/scene/app changes cancel the old task and bump generation; `ScreenScanner` is an actor, serializing capture cache and window filters.
- **Lock pause**: scanning stops while the session is inactive and resumes with backoff cleared.
- **Math filtering**: math checks run before the CJK branch, so formulas such as `面积=长×宽`, `∠ABC`, `∑` are not painted over.
- **Long translations**: height is bounded by neighbouring blocks, font shrinks to 55%, then truncates with an ellipsis; background patches stay inside the gap.
- **Fade-out retention**: removing blocks survive the next ingest, so 0.1–0.5 s fade-outs are not cut short.

### P1

- Refresh interval now updates `overlay.removalDelay`.
- Preparing a language pack no longer silently switches the engine to local; success resets failures/cache.
- Absolute paths, `~/`, Windows paths, `::`/`->`, single tokens with underscores/dots/parentheses and PascalCase identifiers are skipped.
- New installs exclude Xcode, Terminal, iTerm, Warp, VS Code, Sublime Text, Android Studio, JetBrains IDEs, Photoshop, 1Password, Bitwarden and Keychain Access by default.
- `PixelBuffer` is created lazily before the first colour sample; frames with no translatable lines skip the full-screen RGBA copy.
- AX timeout is 0.08 s; focus protection is cached for 0.5 s.
- Docs aligned with implementation; README files are linked rather than duplicated; zip uses `ditto --sequesterRsrc` and has no `__MACOSX`.

### Install

1. Download `ScreenLingo-1.3.1.zip`, unzip and drag `ScreenLingo.app` to `/Applications`.
2. If Gatekeeper warns, right-click and choose **Open**.
3. Allow **Screen Recording**; allow **Accessibility** for typing protection.
4. Verify with `shasum -a 256 ScreenLingo-1.3.1.zip` against `SHA256.txt`.

Version: 1.3.1 / build 7. SHA256: `86d879783598ed118c155ff3baad1fe021582451bf3fd8d4e189a09dfdcca13b` (also in the `SHA256.txt` asset).
