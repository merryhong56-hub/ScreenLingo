# ScreenLingo 1.3.2 — 屏幕翻译

## 中文

1.3.2 修复 1.3.1 审查指出的状态机、取消语义和几何边界问题。

### 锁屏与唤醒

- 普通锁屏改用 `CGSessionCopyCurrentDictionary()` 的 `CGSSessionScreenIsLocked`，并监听 `com.apple.screenIsLocked` / `screenIsUnlocked`。
- 会话暂停和屏幕锁定是两个状态；`systemDidWake` 先判断是否仍锁屏，锁屏不扫描；所有恢复路径都会重新启动定时器，不会出现“显示正在翻译但定时器已停”的状态。

### 取消与隐私

- 截屏返回后、OCR 前、翻译前、UI 更新前检查 `Task.isCancelled` 和 generation。
- OCR 的 `Task.detached` 句柄被保存，锁屏/切屏/切应用时取消；翻译服务内部也检查取消，旧任务不会继续 OCR、翻译或向 MyMemory 发送上一个界面的文字。

### 长译文几何

- `Analyzer` 返回本次 OCR 的全部文字矩形（含被过滤的 CJK、公式、路径行）。
- 覆盖层使用已显示译文、全部源行和输入保护区共同计算上下边界；没有邻居时最多扩展到当前行高的 2.5 倍，不再退化为整屏。
- 输入保护区参与高度限制，位于输入框上方的译文不会向下长进输入框。

### 其余修复

- 菜单栏刷新间隔、语言、引擎、背景填充修改会同步控制窗和 `removalDelay`。
- 句内嵌邮箱/URL/路径整行跳过；`Continue.`、`Done.`、`(Optional)`、`Copy/Paste`、`On/Off` 不再被误判为代码。
- Focus 缓存按前台 PID 区分，切应用即失效。
- 在线负缓存全部命中时显示“冷却中”橙色状态，不再静默返回空。
- 翻译缓存 key 加入引擎类型，本地/在线缓存不串。
- 自动检测启动时检查候选语言包，缺失会明确提示。
- 控制窗刷新不再覆盖橙色错误/暂停状态；白名单零勾选文案明确说明不会翻译任何窗口。
- README/技术说明对齐；README `⌘R` 说明改为“菜单项快捷键，菜单未展开时不生效”；构建命令换成真实仓库地址。

### 安装

1. 下载 `ScreenLingo-1.3.2.zip`，解压后把 `ScreenLingo.app` 拖进 `/Applications`。
2. 首次打开如遇 Gatekeeper 提示，右键选择 **打开**。
3. 授权 **屏幕录制**；需要输入框保护时再授权 **辅助功能**。
4. 校验：`shasum -a 256 ScreenLingo-1.3.2.zip`，应与 `SHA256.txt` 一致。

版本：1.3.2 / build 8。SHA256 见 Release 附件 `SHA256.txt`。

## English

1.3.2 fixes the state-machine, cancellation and geometry boundary issues from the 1.3.1 review.

### Lock and wake

- Normal screen lock uses `CGSSessionScreenIsLocked` from `CGSessionCopyCurrentDictionary()` plus `com.apple.screenIsLocked` / `screenIsUnlocked`.
- Session pause and screen lock are separate states; `systemDidWake` checks lock state first and does not scan while locked. Every resume path restarts the timer, so the app cannot show “translating” while the timer is stopped.

### Cancellation and privacy

- Checks `Task.isCancelled` and generation after capture, before OCR, before translation and before UI updates.
- The detached OCR task is stored and cancelled on lock/scene/app changes; the translator also checks cancellation, so an old task does not keep OCRing, translating or sending the previous app/lock-screen text to MyMemory.

### Long-translation geometry

- `Analyzer` returns every OCR text rect, including filtered CJK/formula/path lines.
- The overlay combines visible translations, all source rows and protected fields to compute vertical bounds. With no neighbours it grows to at most 2.5× the original row height, never the whole screen.
- Protected fields constrain height, so a translation above an input field cannot grow down into it.

### Other fixes

- Menu-bar changes to interval, language, engine and cover now sync the control window and `removalDelay`.
- Lines with embedded emails/URLs/paths are skipped; `Continue.`, `Done.`, `(Optional)`, `Copy/Paste`, `On/Off` are no longer treated as code.
- Focus cache is keyed by frontmost PID and invalidated on app activation.
- When all texts are in the online negative cache, an orange “cooling down” status is shown instead of silently returning empty.
- Translation cache keys include the engine.
- Auto-detect checks candidate language packs at start and reports missing ones.
- Control-window refresh no longer overwrites orange error/pause status; whitelist-zero-selection copy says no windows will be translated.
- README/technical docs aligned; README `⌘R` wording fixed; clone command uses the real repository URL.

### Install

1. Download `ScreenLingo-1.3.2.zip`, unzip and drag `ScreenLingo.app` to `/Applications`.
2. If Gatekeeper warns, right-click and choose **Open**.
3. Allow **Screen Recording**; allow **Accessibility** for typing protection.
4. Verify with `shasum -a 256 ScreenLingo-1.3.2.zip` against `SHA256.txt`.

Version: 1.3.2 / build 8. SHA256 is in the `SHA256.txt` asset.
