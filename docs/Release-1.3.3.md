# ScreenLingo 1.3.3 — 屏幕翻译

1.3.3 修复第二轮只读审查的锁屏/最终 UI 隐私边界，以及语言脚本、缓存、在线取消和长译文几何问题。

## P0

- **锁屏状态不再被未知查询覆盖**：`screenLockedNow()` 改为 `Bool?`；唤醒、会话恢复、启动扫描只在查询到明确值时更新，查询不可用保留已知状态。`scanOnce` 入口再次查锁屏；`hasBlockingSystemUI()` 增加 `loginwindow`、`ScreenSaverEngine`，并记录 owner。锁屏通知、唤醒、扫描入口均有日志。
- **最终 UI 硬 guard**：apply 前检查取消、generation、暂停、安全输入、系统模态和锁屏；任一条件失败调用 `overlay.clear()`，避免扫描中途出现密码框/授权弹窗后旧译文仍盖上去。安全输入和系统模态分支改为清空，不再只是隐藏；暂停也清空旧译文，恢复时不闪回。

## P1

- **语言脚本**：俄语/阿拉伯语/泰语等非拉丁脚本和带变音的拉丁文本不再被 `latin >= 3`/拉丁占比门槛误杀；自动检测补齐 ar/th/vi，并给短俄语/阿拉伯语/泰语/日/韩加脚本兜底。`shouldTranslate` 先按源语言脚本决定过滤策略。
- **缓存与重试**：服务层 `resetFailures()` 同步清空翻译缓存；重试和语言包 ready 不再拿到旧译文。
- **在线取消/部分失败**：取消不再被吞成 nil，也不会写 45 秒负缓存；批量只成功一部分时显示橙色“缺少 N/M 条译文”，不再误报绿色。
- **OCR 取消**：`handler.perform` 后、observation 循环、颜色采样前、去重前都有取消检查。Vision `perform` 本身不可中断，文档不再承诺“旧任务不会继续 OCR”。
- **长译文几何**：按估算单行高计算 `maxHeight`，`hardCap = 单行高 × 2.5`；段落框与内部单行框按包含关系排除，近似重复框去重；识别结果也按包含关系去重，避免整段和内部单行同时各画一层。
- **UI 词与技术标识**：`OK/No/On` 在拉丁门槛前放行；`foo/bar`、`src/main` 拦截，`Copy/Paste`、`On/Off` 放行；`MINFI` 使用原始 token 判断全大写。
- **语言包与自动检测**：语言包 ready 后自动重启扫描；自动检测提示在语言变化时重置，候选从 `AppLanguage` 派生并打开实际缺失语言对；源语言=目标语言显式拦截。
- **迁移与选择器**：默认黑名单只对真正新安装生效；应用选择器列出 `/Applications`、`/System/Applications`、`~/Applications` 的已安装应用，白名单可添加未运行应用。
- **旧任务与保护状态**：显示器移除异步闭包加 generation guard；保护集合变化时强制重扫；持久缓存保留大小写和句末标点；`→` 不再单独判为公式。

## 安装

1. 下载 `ScreenLingo-1.3.3.zip`，解压后把 `ScreenLingo.app` 拖进 `/Applications`。
2. 首次启动按提示允许屏幕录制；输入框保护需要辅助功能权限。
3. 校验：`shasum -a 256 ScreenLingo-1.3.3.zip`，应与 `SHA256.txt` 一致。

版本：1.3.3 / build 9。
SHA256：`7e64c068109fd16c313a948e0135fcbe335b7cf7744d03fa16ed8ba87822c4c6`
体积：1,285,763 bytes

## English

1.3.3 fixes the second review's lock-screen/final-UI privacy boundaries plus script filtering, service cache, online cancellation and long-text geometry.

- Lock query is optional and never overwrites a known locked state with unknown; `scanOnce` rechecks the lock; `loginwindow`/`ScreenSaverEngine` are blocking system UI with owner logging.
- Final overlay apply checks cancellation, generation, pause, secure input, system modal and lock; failure clears the overlay. Secure-input/modal branches clear instead of hide.
- Script-aware filtering supports Russian/Arabic/Thai and accented Latin; auto OCR includes ar/th/vi with script fallbacks.
- Service cache is cleared on reset; online cancellation no longer writes a negative cache; partial batches show “missing N/M translations”.
- OCR cancellation checkpoints are added, but Vision `perform` itself is not interruptible; docs are corrected.
- Long-text geometry uses an estimated single-line height (2.5× cap), excludes paragraph/nested-line containment and deduplicates near-identical rects.
- `OK/No/On`, `foo/bar`/`src/main`, `MINFI`, language-pack readiness, auto-detect prompts, source==target, default-list migration, installed-app picker, generation guards and protection signatures are fixed.

Download `ScreenLingo-1.3.3.zip`, unzip and drag `ScreenLingo.app` to `/Applications`, launch, click Start, and allow Screen Recording. Version: 1.3.3 / build 9. Size: 1,285,763 bytes. SHA256: `7e64c068109fd16c313a948e0135fcbe335b7cf7744d03fa16ed8ba87822c4c6`.
