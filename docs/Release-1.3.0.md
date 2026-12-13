# ScreenLingo 1.3.0 · 屏幕翻译

## 中文

### 本版重点

- 修复 **5 行以上长文本只翻一小段**：不再按 OCR observation 的行数丢弃高文本框，高框上限放宽到 900pt；多行段落按可见行高估算字号并完整绘制。
- 修复长段落里只有第一行有译文：英文过滤不再因为 ProRes、HEIF、C15、FX/DX 等技术词/型号整行拒译，改为按功能词、词典词和可发音词打分；低置信度伪英文碎片仍过滤。
- 修复 **输入框仍可能被译文盖住**：焦点输入框保护区域外扩 8pt，OCR 过滤改为“文本矩形与保护区相交即剔除”，不再只看中心点；自身控制窗口继续硬保护。
- 控制窗口新增 **刷新间隔** 选择（0.1–3.0 秒）和 **重试翻译**；菜单栏仍保留重试入口。
- 静止画面不再复制整屏 RGBA 像素；覆盖层只在窗口创建/尺寸变化时重排层级，降低 0.1 秒档的 CPU/内存带宽。
- 在线翻译失败保留 45 秒负缓存和 0.65 秒节流；失败块单独隐藏，不再让整个翻译会话停掉。
- 新增睡眠唤醒、锁屏恢复、屏幕参数变化后的重新初始化；多显示器重复 displayID 去重。
- 应用显示名改为 **ScreenLingo**，版本 1.3.0 / build 6；README、安装说明和技术说明补中英双语。

### 已知限制

- 输入框保护依赖辅助功能返回的焦点元素，极少数网页/自绘控件可能不暴露焦点；8pt 外扩和矩形相交是兜底，不是 100% 覆盖。
- 0.1 秒是目标间隔，实际更新率取决于 OCR、翻译、屏幕复杂度和机型。
- Apple 离线语言包需提前安装；MyMemory 在线有匿名额度。
- ad-hoc 签名，重建后 macOS TCC 可能需要重新授权。

### 安装

下载 `ScreenLingo-1.3.0.zip`，解压后把 `ScreenLingo.app` 放进 `/Applications`；首次启动允许屏幕录制，需要输入保护时再允许辅助功能。

## English

### Highlights

- Fixed long text (5+ lines) being only partially translated: removed the line-count height rejection, raised the tall-box cap to 900pt, and estimate font size from visible line height for multi-line paragraph observations.
- Fixed paragraphs where only the first line was translated: the English filter no longer rejects lines with product names/model numbers like ProRes, HEIF, C15 or FX/DX; it scores function words, dictionary words and pronounceable words while filtering low-confidence pseudo-English.
- Fixed input fields being covered: the focused-field protection region is expanded by 8pt and OCR now rejects any block whose rectangle intersects the protected area, not only blocks whose center is inside it. The app's own control window remains hard-protected.
- The control window now has a refresh-interval popup (0.1–3.0 s) and a Retry button; the menu keeps its Retry entry.
- Static screens no longer allocate a full RGBA buffer; overlay panels only re-order when created or resized, reducing CPU/memory bandwidth at 0.1 s.
- Online failures keep a 45-second negative cache and a 0.65-second throttle; failed blocks are hidden individually instead of stopping the session.
- Added wake/lock/screen-change recovery and duplicate-displayID de-duplication.
- App display name is ScreenLingo; version 1.3.0 / build 6. README, install and technical docs are bilingual.

### Known limitations

- Typing protection depends on the Accessibility focus element; a few custom/web fields do not expose one. The 8pt expansion and rectangle-intersection check are best-effort, not 100% coverage.
- 0.1 s is a target interval; actual throughput depends on OCR, translation, screen complexity and hardware.
- Apple offline language packs must be installed; MyMemory has an anonymous quota.
- Ad-hoc signing may require re-authorization after rebuilds.

### Install

Download `ScreenLingo-1.3.0.zip`, unzip and place `ScreenLingo.app` in `/Applications`. Allow Screen Recording on first launch; allow Accessibility for typing protection.

---

SHA256: `2be585accafff92a303972a3f3da702a7a8c34152090e762b7694a8f1bf55349`
