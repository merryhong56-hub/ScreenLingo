# Windows 参考项目部署与测试报告

测试日期：2026-12-13
虚拟机：Parallels Desktop，Windows 11 ARM64（26200）
交互用户：`MERRYHONGACAB\merryhong`，Session 1
宿主：macOS 26，Apple Silicon

## 一、OKTW / Translator-Overlay

### 部署

- 源码：`reference-projects/oktw-translator-overlay`，HEAD `08c5483`，许可证 Unlicense。
- 发行包：`TranslatorOverlay-0.9.0-win-x64.zip`，60,947,541 bytes。
- VM 内路径：`C:\Tools\TranslatorOverlay\app\TranslatorOverlay\translator-app.exe`。
- 启动方式：计划任务 `RunOKTW`，`LogonType Interactive`，确保落在 Session 1；`prlctl exec` 默认在 Session 0，GUI 不显示。

### 实测

- 主仪表板正常显示，包含窗口下拉、设置、OCR、Overlay、快捷键导航。
- 窗口下拉能枚举：`English Sample`、`sample.txt - Notepad`、`Translator Overlay`、`Windows 输入体验`、`设置`。
- WinUI 与窗口枚举可用，说明 x64 应用在 ARM64 Windows 11 上能正常启动。

### 未完成

- 窗口选中与 OCR/翻译端到端未完成。UIA 枚举弹窗会卡住，鼠标 `mouse_event` / `SendInput` 点不中弹窗行，键盘事件会被前台 PowerShell 控制台截走，OKTW 多次显示“未响应”。
- 结论：部署与启动验证通过，完整交互链路受 VM 输入注入限制，暂不作为稳定性结论。

## 二、asitass / Translation-Overlay

### 部署

- 源码：`reference-projects/asitass-translation-overlay`，HEAD `25d8824`，许可证 AGPL-3.0-or-later。
- 发行包：`Translation.Overlay.1.1.0.exe`，311,886,120 bytes。
- VM 内路径：`C:\Tools\TranslationOverlay\TranslationOverlay.exe`。
- 启动方式：计划任务 `AsitassApp`，交互式 Token。

### 实测

- 首次启动极慢：CPU 约 35 秒，十几分钟没有窗口；判断为 x64-on-ARM64 便携包解包与 Electron 原生模块初始化慢。
- 最终出现 `Translation Overlay - Settings`（1200×1040）与全屏 `translation-overlay`（3456×2072）。
- 界面显示：
  - `Bergamot Status: Engine: ready (Offline, en→zh)`
  - `Target Language: Chinese (Simplified)`
  - `Pipeline: connecting...`
- 右下角出现 `Locked` 锁指示，说明 Bergamot 离线引擎、覆盖层与锁定状态已实际运行。
- 未验证译文质量与 OCR 准确率；界面停在 `Pipeline: connecting...`，没有完成端到端翻译。

### 结论

部署、离线引擎加载、全屏覆盖层与锁定指示验证通过；完整 OCR→翻译→覆盖链路仍需在输入注入更稳定的环境中继续。

## 三、可迁移到 Mac 的优点

### 已落地

1. **持久翻译记忆**：来自 asitass 的缓存思路，落成 JSON 持久化、FIFO 裁剪、权限 0600、原子写。
2. **贴边半行保护**：来自 OKTW 的稳定闸门思路，贴屏幕上下边缘 2 pt 的半行不翻译、不缓存，避免伪英文和碎片。
3. **截图排除自身覆盖层**：每轮重新枚举窗口，避免新面板被当成原文再次 OCR。

### 待评估

- OKTW 的窗口/区域捕获与滚动跟随；
- OKTW 的两帧稳定闸门（连续两帧文本与位置一致才绘制）；
- asitass 的段落合并、并排/悬停显示、SQLite 缓存、多引擎降级；
- asitass 的 Bergamot 离线引擎不能直接搬到 macOS，Apple Translation 已覆盖离线需求。

## 四、许可证注意

- OKTW 为 Unlicense，可直接借鉴与复用。
- asitass 为 AGPL-3.0-or-later。若直接复制其代码到 ScreenLingo，需要处理 copyleft 义务；当前只借鉴思路与交互设计，未复制其代码。

## 五、证据文件

- `reference-projects/vm-shots/oktw-session1.jpg`
- `reference-projects/vm-shots/asitass2.jpg`
- `reference-projects/vm-shots/clean.jpg`
