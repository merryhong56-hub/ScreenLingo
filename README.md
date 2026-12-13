# ScreenLingo · 屏幕翻译

[中文](README.md) | [English](README.en.md)

ScreenLingo 是一个原生 macOS 屏幕翻译工具：实时截屏，用 Vision 识别屏幕上的英文，用 Apple Translation 在本地翻译，然后把中文直接覆盖在原文位置。覆盖层不接收鼠标和键盘，翻译时仍可正常点击、输入和滚动。

![ScreenLingo 效果](docs/效果示例.jpg)

## 功能

- **原位覆盖、样式跟随**：按原文字框定位译文，采样原文附近的背景色盖住原文，再按原字号、颜色和位置画中文。
- **平滑跟随、减少闪烁**：窗口移动、缩放时译文位置、大小和字号平滑过渡；滚动或切页时快速归位，未匹配的旧译文按时间淡出，不再按扫描次数计时。
- **只翻译特征明显的英文**：默认跳过中文、日文、韩文、数学公式/符号、邮箱、网址、路径和技术标识；中文界面被 OCR 误识别出的伪英文碎片会被低置信度/英文句子特征拦掉。产品名、型号、缩写（ProRes、HEIF、C15、FX/DX、Pixel-shift 等）不会再让整行漏翻。
- **软件范围黑名单/白名单**：可以选“不翻译勾选的软件”或“只翻译勾选的软件”，两种模式各自保存勾选列表；列表支持一键反转勾选。Finder（桌面）单独列出，所以桌面背景、桌面图标文字也能控制。
- **键盘输入保护**：读取当前焦点输入框/文本区，输入框内的英文不翻译、不覆盖，保证能看清自己输入的内容。保护区域会向外扩 8pt，并按矩形相交剔除，减少只盖住半行的情况（需要 macOS 辅助功能权限）。
- **长文本段落**：不再按“行数”误杀高文本框。Vision 把多行当成单个段落返回时，会按可见行高估算字号并完整绘制，不再只翻出第一行或截成半句。
- **多显示器**：每块屏幕一个独立透明覆盖层；对重复 displayID 做去重，镜像/扩展屏下不会因重复字典键崩溃。
- **本地优先**：默认 Apple 离线翻译（英→简中语言包需已安装）；也可选在线 MyMemory。在线失败有 45 秒负缓存和请求节流，不会每 0.1 秒反复打同一个失败请求。
- **失败可恢复**：单条/单组翻译失败只隐藏失败块，其余照常显示；控制窗口有“重试翻译”，菜单栏也有“重试翻译”（⌘R 菜单项）。部分失败时状态栏会提示，不会让整个会话停掉。
- **不挡操作**：覆盖层 `ignoresMouseEvents`，点击会穿透到原来的应用；控制窗和本应用自己的窗口被 OCR 硬保护区排除。
- **性能与稳定性**：静止画面不复制整屏 RGBA 像素；覆盖层只在窗口创建/尺寸变化时重排层级；睡眠唤醒、锁屏恢复、切换显示器会重新初始化；安全输入（密码框）时自动暂停覆盖。

## 刷新间隔说明

控制窗口和菜单栏都可以设置 **0.1–3.0 秒** 的目标刷新间隔，0.1 秒是允许的最小值。

0.1 秒是“目标间隔”，不是保证每 0.1 秒一定完成一次 OCR + 翻译：实际更新率取决于屏幕复杂度、OCR 耗时、语言包和机型。复杂画面/4K 多屏时实际可能是每秒几次；静止画面会跳过不变屏幕，开销更低。

## 系统要求

- macOS 26 或更高版本（使用 Apple Translation 框架）。
- Apple Silicon（arm64）。当前构建脚本目标是 `arm64-apple-macos26.0`。
- 从源码构建需要 Xcode 或 Xcode Command Line Tools（含 macOS 26 SDK）。

## 安装

1. 下载 Release 里的 `ScreenLingo-1.3.0.zip`。
2. 解压，把 `ScreenLingo.app` 拖进 `/Applications`。
3. 第一次打开时，如果 macOS 提示“无法验证开发者”，在 Finder 里右键应用 → **打开**；或到 系统设置 › 隐私与安全性 里点 **仍要打开**。
4. 打开后会出现控制窗口；点 **开始屏幕翻译**。
5. 按系统提示允许 **屏幕录制**。没有这个权限，应用无法读取任何画面。
6. 如果需要“输入框内容不翻译”，再按提示允许 **辅助功能**。授权后如果状态没有立即变化，退出并重新打开应用。

> 应用使用 ad-hoc 签名，没有 notarize。Gatekeeper 的提示是正常的，不影响功能。

### 权限问题排查

如果系统设置 › 隐私与安全性 › 屏幕录制 里的开关明明是开的，应用却提示“未授权”：

1. 完全退出应用（⌘Q）。
2. 把 `ScreenLingo` 的开关**关掉，再打开**。
3. 重新打开应用，再点开始。

仍然不行时，在终端执行：

```bash
tccutil reset ScreenCapture com.merryhong.screentranslator
tccutil reset Accessibility com.merryhong.screentranslator
```

然后重新打开应用授权。ad-hoc 签名每次重建都会改变 cdhash，macOS 可能把旧授权判定为无效，这是 TCC 的行为，不是应用本身读不到屏幕。

## 使用

控制窗口里有：

- **开始 / 停止屏幕翻译**
- **源语言**、**目标语言**
- **翻译引擎**：本地 Apple / 在线 MyMemory
- **刷新间隔**：0.1–3.0 秒
- **用背景色盖住原文**
- **准备翻译语言包…**
- **软件范围**：选择“不翻译勾选的软件”或“只翻译勾选的软件”，再点 **选择软件…** 勾选应用；点 **反转勾选** 一键翻转列表勾选状态
- **屏幕录制权限…**
- **键盘输入保护…**
- **重试翻译**：翻译失败或在线额度用尽后重新尝试

勾选 **Finder（桌面）** 可以控制桌面背景和桌面图标文字是否翻译。黑名单模式下勾选 Finder 会关闭桌面翻译；白名单模式下勾选 Finder 会只翻译桌面（以及其他勾选软件）。

默认是 **英语 → 简体中文**。首次使用其他语言对时，需要先下载对应的 Apple 翻译语言包。菜单栏也保留开始/停止、引擎、间隔、重试和退出入口；带刘海的 MacBook 如果菜单栏图标被挡住，直接点 Dock 里的 `ScreenLingo` 图标即可打开控制窗口。

## 已知限制

- 键盘输入保护依赖 macOS 辅助功能（AX）返回的焦点元素。极少数网页/自绘输入框不暴露焦点元素时，保护可能不完整；保护区域会按 8pt 外扩和矩形相交尽量兜底。
- Apple 离线语言包需要提前安装；在线 MyMemory 有匿名额度，额度用尽后需要换引擎或等额度恢复。
- 长段落按可见行高估算字号；极端窄窗口里中文译文仍可能换行到相邻留白，但不会再主动截断文字。
- 应用是 ad-hoc 签名，重建后可能需要重新授权；正式分发建议使用固定开发者证书并 notarize。

## 从源码构建

```bash
git clone <repo-url>
cd ScreenLingo
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

构建产物是 `ScreenLingo.app`。`build.sh` 使用 `swiftc` 直接编译 `Sources/*.swift`，并做 ad-hoc 签名。

## 许可证

MIT License，见 [LICENSE](LICENSE)。

---

# ScreenLingo

ScreenLingo is a native macOS screen translator: it captures the screen in real time, runs Vision OCR on English text, translates locally with Apple Translation, and paints the translation directly over the original text. The overlay ignores mouse and keyboard events, so you can keep clicking, typing and scrolling while it translates.

## Features

- **In-place overlay**: each translation is positioned over the original text box, with background-color sampling and matching font size/color.
- **Smooth tracking**: moving or resizing windows animates position, size and font size; scrolling/page changes settle quickly. Old blocks fade by elapsed time, not by scan count.
- **Clear-English filter**: skips CJK text, math formulas/symbols, emails, URLs, paths and technical tokens; rejects OCR fragments from Chinese UI using spelling/case/vowel heuristics.
- **Per-app include/exclude lists**: choose “translate only checked apps” or “never translate checked apps”; the two modes keep separate selections and support one-click invert. Finder/Desktop is listed separately, so desktop wallpaper and icon labels can be controlled.
- **Typing protection**: reads the focused text field/area via Accessibility and removes translations that intersect the protected region (expanded by 8pt), so you can read what you type. Requires Accessibility permission.
- **Long paragraphs**: no longer drops tall text boxes based on a line-count heuristic; multi-line Vision observations are laid out using visible line height instead of being clipped to the first line.
- **Multi-display**: one transparent overlay per screen, with duplicate displayID de-duplication for mirroring/docks.
- **Local-first translation**: Apple offline translation by default (install the English→Simplified Chinese pack first); optional MyMemory online engine with a 45-second negative cache and request throttling.
- **Recoverable failures**: a failed line/group is hidden while the rest keep running; the control window and menu both expose “Retry translation”. A partial failure shows a status message instead of stopping the whole session.
- **Non-blocking**: the overlay uses `ignoresMouseEvents`; the control window and ScreenLingo's own windows are hard-protected from OCR.
- **Performance/stability**: unchanged screens do not allocate a full RGBA buffer; overlay window ordering only changes when a panel is created or resized; wake/lock/screen changes reinitialize; secure input pauses the overlay.

## Refresh interval

The control window and menu let you choose a target interval from **0.1 to 3.0 seconds**. 0.1 s is the minimum target, not a guarantee that OCR + translation finishes every 0.1 s; real throughput depends on screen complexity, OCR cost, language pack and hardware. Static screens skip unchanged captures, so they are cheaper.

## Requirements

- macOS 26 or later (Apple Translation framework).
- Apple Silicon (arm64); the build script targets `arm64-apple-macos26.0`.
- Xcode or Command Line Tools with the macOS 26 SDK to build from source.

## Install

1. Download `ScreenLingo-1.3.0.zip` from Releases.
2. Unzip and drag `ScreenLingo.app` into `/Applications`.
3. On first launch, if Gatekeeper blocks it, right-click → **Open**, or use System Settings › Privacy & Security › **Open Anyway**.
4. Open the control window and click **Start**.
5. Allow **Screen Recording**. Without it the app cannot read the screen.
6. For typing protection, also allow **Accessibility**. If the status does not update immediately, quit and relaunch the app.

The app is ad-hoc signed and not notarized; Gatekeeper warnings are expected.

### Permission troubleshooting

If Screen Recording looks enabled but the app reports “not authorized”:

1. Quit the app completely (⌘Q).
2. Toggle `ScreenLingo` off and on in System Settings › Privacy & Security › Screen Recording.
3. Relaunch and press Start.

If it still fails, reset this app's TCC entries:

```bash
tccutil reset ScreenCapture com.merryhong.screentranslator
tccutil reset Accessibility com.merryhong.screentranslator
```

Then re-authorize. Ad-hoc re-signing changes the cdhash, so macOS may treat old grants as stale.

## Usage

The control window contains Start/Stop, source/target language, engine (Apple local / MyMemory online), refresh interval, background cover, language-pack preparation, per-app scope (include/exclude + invert), Screen Recording permission, Accessibility permission and Retry.

Finder/Desktop is listed separately: in exclude mode checking it stops desktop translation; in include mode checking it translates only the desktop (plus other checked apps).

Default pair is **English → Simplified Chinese**. Other pairs require the corresponding Apple language pack. The menu bar also has start/stop, engine, interval, retry and quit entries; if the menu-bar icon is hidden by the notch, click the Dock icon to reopen the control window.

## Known limitations

- Typing protection depends on the Accessibility focus element. A few web/custom text fields do not expose one, so protection may be incomplete; the 8pt expansion and rectangle-intersection check are best-effort safeguards.
- Apple offline packs must be installed; MyMemory has an anonymous quota, so switch engines or wait when exhausted.
- Long paragraphs estimate font size from visible line height; in extremely narrow windows Chinese may still wrap into adjacent whitespace, but text is no longer intentionally clipped.
- Ad-hoc signing means re-authorization may be needed after rebuilds; production distribution should use a stable Developer ID and notarization.

## Build from source

```bash
git clone <repo-url>
cd ScreenLingo
chmod +x build.sh
./build.sh
open ScreenLingo.app
```

## License

MIT License. See [LICENSE](LICENSE).
